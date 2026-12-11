#!/usr/bin/env bash
# shellcheck source-path=SCRIPTDIR
# shellcheck disable=SC2016  # jq programs in single quotes
# feeder.sh -- the stream feeders of a monitor lane (references/monitor.md, "Feeders"). A feeder is
# a background process, not the agent: it runs one read-only read on an interval and pushes what it
# read to one data stream with monitor.sh push. The monitor agent's wake-up then only checks that
# each feeder runs and that its stream got fresh points (check). The read passes the same guard as a
# probe (src/probe.sh: probe_guard, monitor_allow rules, production words) before the feeder starts
# and before every run. A feeder takes no tick lock and writes no lane file.
#
# Usage (every command takes --repo DIR, default: the current directory, and --monitor M):
#   feeder.sh list --monitor M
#       one JSON line per declared feeder (the feeders: list of M's probes file, checked and filled
#       with its defaults); BAD FEEDER <stream>: <why> for each refused one (exit 6)
#   feeder.sh start --monitor M [--stream S] [--no-wait]
#       starts each declared feeder that does not run: STARTED S pid N, RUNNING S pid N, REFUSED S:
#       <guard verdict>, NEEDS APPROVAL S: <verdict>. Exit 0, 6 when one is refused, unapproved or
#       bad, or the lane is not monitoring (NOT MONITORING). --no-wait does not wait for the pid file
#   feeder.sh ensure --monitor M [--no-wait]
#       the engine's step: start what does not run, restart a feeder whose declaration changed
#       (RESTARTED S pid N), stop a feeder no longer declared, and stop every feeder of a lane that
#       is not monitoring. Prints only what it changed
#   feeder.sh check --monitor M [--restart]
#       the agent's wake-up: FEEDER S ok pid N last Ks (every Es), FEEDER S silent (no point for
#       Ks, the bar Bs; its last error), FEEDER S dead, FEEDER S refused, or FEEDER S stopped (the
#       lane is not monitoring). A feeder no longer declared is stopped (STOPPED). --restart starts a
#       dead feeder and restarts a silent one (RESTARTED). Exit 0 all ok (or NO FEEDERS), 1 one
#       silent, dead or refused: a finding, also when --restart restarted it
#   feeder.sh stop --monitor M [--stream S]
#       STOPPED S pid N for each feeder that ran, NO FEEDER RUNS when none did
#   feeder.sh run --monitor M --stream S --repo DIR
#       the feeder itself (start runs it in the background). It ends by itself when the lane is no
#       longer monitoring (DONE, a STOP, paused, closed or renamed), when its stream is no longer declared,
#       when a push is refused, after 3 failed pushes in a row, or when its read is refused
#
# The declaration, in the probes file next to probes: (references/monitor.md, "Feeders"):
#   feeders:
#     - stream: engine-rss          # the data stream id
#       read: "graph: health"       # cmd: <command>, file: <path> or graph: health
#       parse: "jq:.engine_rss_mb"  # jq:PATH or regex:RE; default the whole read
#       as: value                   # value (a number: a point; an object of numbers: a pts record),
#                                   # lines (monitor.sh push --format lines) or json (records)
#       every: 10                   # seconds; never under HERDR_GRAPH_FEEDER_MIN (5), at most 3600
#       limit: 10                   # seconds a read may take; default min(every, 30), at most 60
#       stale: 3                    # silent past stale x every seconds with no point (2 to 20)
#       changes: false              # true: push only when the read changed
#       after: .ts                  # as: json only: push only records whose key is past the last one
#                                   # pushed (<stream>.cursor; else the stream's last record)
#       kind: line                  # the stream's kind, title, unit and series (monitor.sh push)
#       unit: MB
#       series: engine
#
# Files: <lane folder>/feeders/<lane>/<stream>.pid ("pid start-epoch checksum every stale", written by
# the feeder, removed when it ends) and <stream>.err (its last error, removed at its next push).
# <stream>.cursor: the after key of the last record pushed (kept after the feeder ends).
# One feeder per stream: a feeder is found by its command line (feeder.sh run --monitor M --stream S
# --repo DIR), never by the folder of the plugin, so two copies of the plugin (an installed one and
# a checkout) never start a second one, and a start holds the stream's lock.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$HERE/src/common.sh"
# shellcheck source=src/copies.sh
. "$HERE/src/copies.sh"
# started from another copy of the plugin: run the copy the loop runs (src/copies.sh)
copy_handover feeder.sh ${1+"$@"}
epoch_guard
. "$HERE/src/probe.sh"
. "$HERE/src/health.sh"

USAGE="feeder.sh list|start|ensure|check|stop|run --monitor M [--stream S] [--restart] [--no-wait] [--repo DIR]"
cmd="${1:-}"
[ -n "$cmd" ] || usage "$USAGE"
shift
repo="$(pwd)" mon="" sid="" restart=0 nowait=0
while [ $# -gt 0 ]; do
    case "$1" in
        --repo) need_value "$1" $#; repo="$2"; shift 2 ;;
        --monitor) need_value "$1" $#; mon="$2"; shift 2 ;;
        --stream) need_value "$1" $#; sid="$2"; shift 2 ;;
        --restart) restart=1; shift ;;
        --no-wait) nowait=1; shift ;;
        *) usage "$USAGE" ;;
    esac
done
require_tools jq yq git
[ -n "$mon" ] || usage "$USAGE"
[[ "$mon" =~ ^[A-Za-z0-9][A-Za-z0-9_.-]*$ ]] && [[ "$mon" != *..* ]] || die "BAD LANE NAME: $mon" 2
repo="$(cd "$repo" 2>/dev/null && pwd)" || die "no such directory: $repo" 2
dir="$(lane_dir "$repo")" || die "not a git repository: $repo" 2
fdir="$dir/feeders/$mon"
FEED_MIN="${HERDR_GRAPH_FEEDER_MIN:-5}"
case "$FEED_MIN" in '' | *[!0-9]* | 0) FEED_MIN=5 ;; esac

# the probes file of the lane: its input probes, else the default (as monitor.sh probes_file)
probes_file() {
    local p top
    p="$(yq -r '.inputs.probes // ""' "$dir/$mon.yaml" 2>/dev/null)"
    if [ -z "$p" ] || [ "$p" = none ]; then printf '%s' "$dir/reports/$mon-probes.yaml"; return; fi
    case "$p" in /*) printf '%s' "$p" ;; *) top="$(git -C "$repo" rev-parse --show-toplevel 2>/dev/null)"; printf '%s/%s' "${top:-$repo}" "$p" ;; esac
}

# specs: one JSON line per feeder, {ok: spec} or {bad: "BAD FEEDER ..."}; the first feeder of a
# stream wins
specs() {
    local pf j
    pf="$(probes_file)"
    [ -f "$pf" ] || return 0
    j="$(yq -o=json -I=0 'if type == "!!map" then (.feeders // []) else [] end' "$pf" 2>/dev/null)" || { printf '{"bad":"BAD FEEDER *: the probes file %s is no YAML"}\n' "$pf"; return 0; }
    jq -c --argjson min "$FEED_MIN" '
        def clamp($lo; $hi): if . < $lo then $lo elif . > $hi then $hi else . end;
        def num($d): (tonumber? // $d) | floor;
        if type != "array" then [{bad: "BAD FEEDER *: feeders: is a list"}] else
        reduce .[] as $f ({seen: [], out: []};
            ($f.stream // "" | tostring) as $s
            | ($f.read // "" | tostring) as $r
            | if ($f | type) != "object" then .out += [{bad: "BAD FEEDER *: each feeder is a map"}]
              elif ($s | test("^[a-z0-9][a-z0-9_-]{0,63}$") | not) then .out += [{bad: "BAD FEEDER \($s): a stream id is ^[a-z0-9][a-z0-9_-]{0,63}$"}]
              elif any(.seen[]; . == $s) then .out += [{bad: "BAD FEEDER \($s): one feeder per stream"}]
              elif ($r | test("^(cmd|file):\\s*\\S") or test("^graph:\\s*health\\s*$")) | not then .out += [{bad: "BAD FEEDER \($s): read is cmd:, file: or graph: health"}]
              elif (($f.parse // "") | tostring | (. == "" or startswith("jq:") or startswith("regex:"))) | not then .out += [{bad: "BAD FEEDER \($s): parse is jq:PATH or regex:RE"}]
              elif (($f.as // "value") | IN("value", "lines", "json")) | not then .out += [{bad: "BAD FEEDER \($s): as is value, lines or json"}]
              elif $f.after != null and (($f.as // "value") != "json") then .out += [{bad: "BAD FEEDER \($s): after needs as: json"}]
              elif $f.after != null and (($f.after | tostring | test("^(\\.[A-Za-z_][A-Za-z0-9_]*)+$")) | not) then .out += [{bad: "BAD FEEDER \($s): after is a jq path (.key or .a.b)"}]
              else
                (($f.every // 10) | num(10) | clamp($min; 3600)) as $e
                | .seen += [$s]
                | .out += [{ok: ({stream: $s, read: $r, parse: (($f.parse // "") | tostring), as: ($f.as // "value"),
                    every: $e, limit: (($f.limit // ([$e, 30] | min)) | num(30) | clamp(1; 60)),
                    stale: (($f.stale // 3) | num(3) | clamp(2; 20)), changes: ($f.changes == true),
                    kind: (($f.kind // "") | tostring), title: (($f.title // "") | tostring), unit: (($f.unit // "") | tostring),
                    series: (($f.series // "") | tostring), production: ($f.production == true),
                    production_ok: (($f.production_ok // "") | tostring)}
                    # after only when declared: the checksum of every other feeder stays as it was
                    + (if $f.after != null then {after: ($f.after | tostring)} else {} end))}]
              end) | .out[] end' <<<"$j"
}
spec_of() { specs | jq -c --arg s "$1" 'select(.ok.stream == $s) | .ok' | head -1; }
spec_sum() { jq -cS . <<<"$1" | cksum | cut -d' ' -f1; }

# lane_state: "monitoring" when the lane is an open monitor lane that watches and was neither
# stopped nor paused, else its state (closed when its file is not in the open folder)
lane_state() {
    local f="$dir/$mon.yaml"
    [ -f "$f" ] || { printf 'closed'; return; }
    read_json "$f" 2>/dev/null | jq -r 'if .pattern != "monitor" then "no monitor lane" elif .stop != null then "stopped" elif .paused != null then "paused" else (.state // "") end' 2>/dev/null
}

marker() { printf 'feeder.sh run --monitor %s --stream %s --repo %s' "$mon" "$1" "$repo"; }
# live_pid STREAM: the pid of the feeder of that stream that runs, else nothing (exit 1). The pid
# file first; else a feeder's command line in ps (a pid file lost, or a start under way); a subshell
# of a feeder, which carries the same command line, is not counted. Of several feeders it names the
# smallest pid, so feeders started at once agree on the one that stays. Every ps here reads with -ww:
# with COLUMNS set (a tick started from a terminal pane), ps cuts a command line to that width, the
# marker is lost, and each ensure started a second feeder
live_pid() {
    local p m
    m="$(marker "$1")"
    if [ -f "$fdir/$1.pid" ]; then
        read -r p _ <"$fdir/$1.pid" 2>/dev/null
        case "$p" in '' | *[!0-9]*) ;; *)
            if kill -0 "$p" 2>/dev/null && ps -ww -p "$p" -o args= 2>/dev/null | grep -qF -- "$m"; then printf '%s' "$p"; return 0; fi ;;
        esac
    fi
    # the marker reaches awk through its environment: in its arguments, awk would find itself
    p="$(ps -ww -A -o pid=,ppid=,args= 2>/dev/null | FEEDER_M="$m" awk 'index($0, ENVIRON["FEEDER_M"]) {p[$1] = $2}
        END {for (k in p) if (!(p[k] in p) && (m == "" || k + 0 < m + 0)) m = k; if (m != "") print m}')"
    [ -n "$p" ] || return 1
    printf '%s' "$p"
}
pid_field() { awk -v n="$2" 'NR == 1 {printf "%s", $n}' "$fdir/$1.pid" 2>/dev/null; } # stream field-number

lock() { # stream: the stream's start lock, at most 5 s; a lock older than a minute is a dead start's
    local i=0 l="$fdir/$1.lock"
    mkdir -p "$fdir" 2>/dev/null
    while ! lock_mkdir "$l"; do
        if [ -n "$(find "$l" -maxdepth 0 -mmin +1 2>/dev/null)" ]; then lock_rmdir "$l"; continue; fi
        i=$((i + 1)); [ "$i" -lt 50 ] || return 1
        sleep 0.1
    done
}
unlock() { lock_rmdir "$fdir/$1.lock"; }

# verdict SPEC: 0 when the read may run; else prints REFUSED or NEEDS APPROVAL and returns 6
verdict() {
    local s="$1" r arg out url why
    r="$(jq -r .read <<<"$s")"
    arg="$(printf '%s' "${r#*:}" | sed 's/^[[:space:]]*//; s/[[:space:]]*$//')"
    url="$(printf '%s' "$arg" | grep -Eo 'https?://[^[:space:]"'"'"']+' | head -1)"
    why=""
    if [ "$(jq -r .production <<<"$s")" = true ]; then why="a production target"
    elif [ -n "$url" ] && why="$(url_forbidden "$url" "$repo")"; then why="a production target ($why)"
    else why=""; fi
    if [ -n "$why" ] && [ -z "$(jq -r .production_ok <<<"$s")" ]; then printf 'REFUSED %s: it needs the user'"'"'s words (production_ok)' "$why"; return 6; fi
    # the data rules: before setup, no read of an outside system (src/probe.sh probe_reach)
    case "$r" in cmd:*) out="$(probe_reach "$r")" || { printf '%s' "$out"; return 6; } ;; esac
    # the data rules, phase 5: a read that reaches a marked system marks the lane before it runs; a feeder
    # is bash, with no model, so it needs no profile (its pushes are protected or released: monitor.sh push)
    case "$r" in cmd:*) PROBE_NO_PROFILE=1 probe_mark "$r" "$mon/$(jq -r .stream <<<"$s")" "$mon" "$repo" || { printf '%s' "$PROBE_MARK_WHY"; return 6; } ;; esac
    case "$r" in
        cmd:*)
            out="$(probe_guard "$arg" "$repo")"
            case $? in 0) return 0 ;; *) printf '%s' "$out"; return 6 ;; esac ;;
        file:*)
            local fp="$arg" top
            case "$fp" in /*) ;; *) top="$(git -C "$repo" rev-parse --show-toplevel 2>/dev/null)"; fp="${top:-$repo}/$fp" ;; esac
            if probe_secret_path "$arg" || { [ -e "$fp" ] && probe_secret_path "$(probe_resolve "$fp")"; }; then
                printf 'REFUSED %s: it looks like a secret or credential file (by name or by link): never read' "$arg"; return 6
            fi ;;
    esac
    return 0
}

spawn() { # stream
    # the subshell execs the feeder: no shell of the starter stays behind, holding its output
    if command -v setsid >/dev/null 2>&1; then
        (cd / && exec setsid bash "$HERE/feeder.sh" run --monitor "$mon" --stream "$1" --repo "$repo") </dev/null >/dev/null 2>&1 &
    else
        (cd / && exec nohup bash "$HERE/feeder.sh" run --monitor "$mon" --stream "$1" --repo "$repo") </dev/null >/dev/null 2>&1 &
    fi
}

# start_one SPEC WORD: start the feeder of SPEC unless it runs; prints "<WORD> S pid N" or why not.
# 0 started or running, 6 refused, 1 it did not start
start_one() {
    local s="$1" word="${2:-STARTED}" st v p i
    st="$(jq -r .stream <<<"$s")"
    v="$(verdict "$s")" || { case "$v" in NEEDS\ APPROVAL*) printf 'NEEDS APPROVAL %s: %s\n' "$st" "$v" ;; *) printf 'REFUSED %s: %s\n' "$st" "$v" ;; esac; return 6; }
    if p="$(live_pid "$st")"; then printf 'RUNNING %s pid %s\n' "$st" "$p"; return 0; fi
    spawn "$st"
    if [ "$nowait" -eq 1 ]; then printf '%s %s\n' "$word" "$st"; return 0; fi
    # the pid file, which the feeder writes under the stream's lock, not only its process
    for ((i = 0; i < 50; i++)); do
        if [ -f "$fdir/$st.pid" ] && p="$(live_pid "$st")" && [ "$(pid_field "$st" 1)" = "$p" ]; then printf '%s %s pid %s\n' "$word" "$st" "$p"; return 0; fi
        sleep 0.1
    done
    printf 'FAILED %s: the feeder did not start (feeder.sh run --monitor %s --stream %s)\n' "$st" "$mon" "$st"
    return 1
}

stop_one() { # stream: stop its feeder; prints STOPPED S pid N
    local p i
    p="$(live_pid "$1")" || { rm -f "$fdir/$1.pid"; return 1; }
    kill -TERM "$p" 2>/dev/null
    for ((i = 0; i < 30; i++)); do kill -0 "$p" 2>/dev/null || break; sleep 0.1; done
    if kill -0 "$p" 2>/dev/null; then pkill -KILL -P "$p" 2>/dev/null; kill -KILL "$p" 2>/dev/null; fi
    rm -f "$fdir/$1.pid"
    printf 'STOPPED %s pid %s\n' "$1" "$p"
}

# running: the streams with a pid file or a feeder process of this lane
running() {
    {
        for f in "$fdir"/*.pid; do [ -f "$f" ] && basename "$f" .pid; done
        ps -ww -A -o args= 2>/dev/null | FEEDER_M="feeder.sh run --monitor $mon --stream " FEEDER_R=" --repo $repo" awk '
            index($0, ENVIRON["FEEDER_M"]) && index($0, ENVIRON["FEEDER_R"]) {
                s = substr($0, index($0, ENVIRON["FEEDER_M"]) + length(ENVIRON["FEEDER_M"])); sub(/ .*/, "", s); print s }'
    } | sort -u
}

stop_undeclared() { # declared-streams (space separated): stop every other feeder of the lane
    local s
    while IFS= read -r s; do
        [ -n "$s" ] || continue
        case " $1 " in *" $s "*) continue ;; esac
        stop_one "$s"
    done <<<"$(running)"
}

# the newest point of a stream: the mtime of its newest file, else 0
last_point() {
    local d="$dir/streams/lanes/$mon/s/$1" m best=0 f
    for f in "$d/active.jsonl" "$d/state.json" "$d/old.jsonl"; do
        [ -f "$f" ] || continue
        m="$(graph_mtime "$f")"
        [ "${m:-0}" -le "$best" ] || best="$m"
    done
    printf '%s' "$best"
}

do_list() {
    local line rc=0
    while IFS= read -r line; do
        [ -n "$line" ] || continue
        if jq -e 'has("bad")' >/dev/null <<<"$line"; then jq -r .bad <<<"$line"; rc=6
        else jq -c .ok <<<"$line"; fi
    done <<<"$(specs)"
    return "$rc"
}

do_start() {
    local line rc=0 st s
    st="$(lane_state)"
    [ "$st" = monitoring ] || die "NOT MONITORING: lane $mon is $st: a feeder runs only while its lane watches" 6
    while IFS= read -r line; do
        [ -n "$line" ] || continue
        if jq -e 'has("bad")' >/dev/null <<<"$line"; then jq -r .bad <<<"$line"; rc=6; continue; fi
        s="$(jq -c .ok <<<"$line")"
        [ -z "$sid" ] || [ "$(jq -r .stream <<<"$s")" = "$sid" ] || continue
        start_one "$s" STARTED || { case $? in 6) rc=6 ;; *) [ "$rc" -eq 6 ] || rc=1 ;; esac; }
    done <<<"$(specs)"
    return "$rc"
}

do_ensure() {
    local line s st declared="" out want have
    if [ "$(lane_state)" != monitoring ]; then
        while IFS= read -r st; do [ -z "$st" ] || stop_one "$st"; done <<<"$(running)"
        return 0
    fi
    while IFS= read -r line; do
        [ -n "$line" ] || continue
        jq -e 'has("ok")' >/dev/null <<<"$line" || continue
        s="$(jq -c .ok <<<"$line")" st="$(jq -r .stream <<<"$s")"
        declared="$declared $st"
        if live_pid "$st" >/dev/null; then
            want="$(spec_sum "$s")" have="$(pid_field "$st" 3)"
            [ -z "$have" ] || [ "$have" = "$want" ] && continue
            stop_one "$st" >/dev/null
            start_one "$s" RESTARTED
            continue
        fi
        out="$(start_one "$s" STARTED)"
        case "$out" in RUNNING*) ;; *) printf '%s\n' "$out" ;; esac
    done <<<"$(specs)"
    stop_undeclared "$declared"
    return 0
}

do_check() {
    local line s st declared="" rc=0 n=0 p every stale lim last start age bar err v lstate
    lstate="$(lane_state)"
    while IFS= read -r line; do
        [ -n "$line" ] || continue
        if jq -e 'has("bad")' >/dev/null <<<"$line"; then jq -r .bad <<<"$line"; rc=1; continue; fi
        s="$(jq -c .ok <<<"$line")" st="$(jq -r .stream <<<"$s")"
        declared="$declared $st" n=$((n + 1))
        every="$(jq -r .every <<<"$s")" stale="$(jq -r .stale <<<"$s")" lim="$(jq -r .limit <<<"$s")"
        if [ "$lstate" != monitoring ]; then printf 'FEEDER %s stopped (lane %s is %s)\n' "$st" "$mon" "$lstate"; continue; fi
        err="$(cut -c1-300 "$fdir/$st.err" 2>/dev/null)"
        if ! p="$(live_pid "$st")"; then
            if v="$(verdict "$s")"; then printf 'FEEDER %s dead (no feeder process)%s\n' "$st" "${err:+; last error: $err}"
            else printf 'FEEDER %s refused: %s\n' "$st" "$v"; rc=1; continue; fi
            rc=1
            [ "$restart" -eq 0 ] || start_one "$s" RESTARTED
            continue
        fi
        last="$(last_point "$st")" start="$(pid_field "$st" 2)"
        case "$start" in '' | *[!0-9]*) start=0 ;; esac
        [ "$last" -ge "$start" ] || last="$start"
        age=$(( $(date +%s) - last ))
        bar=$((stale * every))
        [ "$bar" -ge $((every + lim)) ] || bar=$((every + lim))
        if [ "$(jq -r '.changes or ((.after // "") != "")' <<<"$s")" = true ]; then
            # a changes-only feeder, or one that pushes only new records (after), may stay quiet:
            # only an error since its last push is silence
            if [ -z "$err" ]; then printf 'FEEDER %s ok pid %s (%s; last %ss, every %ss)\n' "$st" "$p" "$(jq -r 'if (.after // "") != "" then "new records only" else "changes only" end' <<<"$s")" "$age" "$every"; continue; fi
        elif [ "$age" -le "$bar" ]; then
            printf 'FEEDER %s ok pid %s last %ss (every %ss)\n' "$st" "$p" "$age" "$every"; continue
        fi
        printf 'FEEDER %s silent pid %s (no point for %ss, the bar %ss)%s\n' "$st" "$p" "$age" "$bar" "${err:+; last error: $err}"
        rc=1
        if [ "$restart" -eq 1 ]; then stop_one "$st" >/dev/null; start_one "$s" RESTARTED; fi
    done <<<"$(specs)"
    stop_undeclared "$declared"
    [ "$n" -gt 0 ] || [ "$rc" -ne 0 ] || printf 'NO FEEDERS declared for %s (%s)\n' "$mon" "$(probes_file)"
    return "$rc"
}

do_stop() {
    local st any=0
    while IFS= read -r st; do
        [ -n "$st" ] || continue
        [ -z "$sid" ] || [ "$st" = "$sid" ] || continue
        stop_one "$st" && any=1
    done <<<"$(running)"
    [ "$any" -eq 1 ] || printf 'NO FEEDER RUNS for %s\n' "$mon"
    return 0
}

# --- the feeder itself ---
feed_err() { # message: the feeder's last error (masked, one line)
    mkdir -p "$fdir" 2>/dev/null
    printf '%s %s\n' "$(now)" "$(printf '%s' "$1" | probe_mask | tr '\n' ' ' | cut -c1-300)" >"$fdir/$sid.err.tmp" 2>/dev/null &&
        mv -f "$fdir/$sid.err.tmp" "$fdir/$sid.err" 2>/dev/null
}
feed_end() {
    local p
    pkill -TERM -P $$ 2>/dev/null
    if [ -f "$fdir/$sid.pid" ]; then read -r p _ <"$fdir/$sid.pid" 2>/dev/null; [ "$p" != "$$" ] || rm -f "$fdir/$sid.pid"; fi
    rmdir "$fdir" 2>/dev/null
}

# the cursor of a feeder with after: the key of the last record it pushed, as JSON, in
# <stream>.cursor. With no cursor file (a first start, a lost file) the stream's own last record gives it,
# so a restart never pushes a record again; else null (every record of the read is new)
cursor_load() { # after-path
    local c f
    c="$(head -c 200 "$fdir/$sid.cursor" 2>/dev/null)"
    if [ -n "$c" ] && jq -e 'type == "number" or type == "string"' >/dev/null 2>&1 <<<"$c"; then printf '%s' "$c"; return; fi
    for f in "$dir/streams/lanes/$mon/s/$sid/active.jsonl" "$dir/streams/lanes/$mon/s/$sid/old.jsonl"; do
        [ -s "$f" ] || continue
        c="$(tail -n 1 "$f" | jq -c "try ($1) catch null | select(type == \"number\" or type == \"string\")" 2>/dev/null)"
        [ -z "$c" ] || { printf '%s' "$c"; return; }
    done
    printf 'null'
}
cursor_save() { # json-value
    mkdir -p "$fdir" 2>/dev/null
    printf '%s\n' "$1" >"$fdir/$sid.cursor.tmp" 2>/dev/null && mv -f "$fdir/$sid.cursor.tmp" "$fdir/$sid.cursor" 2>/dev/null
}

do_run() {
    local s sum every lim as parse r kind arg tmp txt val rc failed payload readok=0 last="" fails=0 lmt="" m lst p after cur nc
    [ -n "$sid" ] || usage "feeder.sh run --monitor M --stream S --repo DIR"
    # a feeder holds no file of its starter: an inherited pipe (a process substitution, a command
    # substitution of the engine) would keep that reader waiting while the feeder runs
    local i
    for ((i = 3; i < 255; i++)); do eval "exec $i>&-" 2>/dev/null; done
    s="$(spec_of "$sid")"
    [ -n "$s" ] || exit 0
    [ "$(lane_state)" = monitoring ] || exit 0
    lock "$sid" || exit 1
    if p="$(live_pid "$sid")" && [ "$p" != "$$" ]; then unlock "$sid"; exit 0; fi
    sum="$(spec_sum "$s")" every="$(jq -r .every <<<"$s")" lim="$(jq -r .limit <<<"$s")"
    printf '%s %s %s %s %s\n' "$$" "$(date +%s)" "$sum" "$every" "$(jq -r .stale <<<"$s")" >"$fdir/$sid.pid"
    unlock "$sid"
    trap 'feed_end; exit 0' TERM INT HUP
    as="$(jq -r .as <<<"$s")" parse="$(jq -r .parse <<<"$s")" r="$(jq -r .read <<<"$s")"
    after="$(jq -r '.after // ""' <<<"$s")" cur=null
    [ -z "$after" ] || cur="$(cursor_load "$after")"
    kind="${r%%:*}" arg="$(printf '%s' "${r#*:}" | sed 's/^[[:space:]]*//; s/[[:space:]]*$//')"
    local push=(bash "$HERE/monitor.sh" push --repo "$repo" --monitor "$mon" --stream "$sid" --from-read "$r")
    local v
    for v in kind title unit; do
        [ -z "$(jq -r ".$v" <<<"$s")" ] || push+=("--$v" "$(jq -r ".$v" <<<"$s")")
    done
    # herdr checks out each update into a new copy folder beside this one (src/common.sh
    # newest_scripts): at each wake a glob, with no process, reads which copies are there; when that
    # set changed and this copy is old (copy_old), the feeder runs again from the live copy, with
    # the same pid and arguments, so no old code runs past one wake
    local croot="${XDG_CONFIG_HOME:-$HOME/.config}/herdr/plugins/github-installations" crel cpat="" cset="" cnow c
    case "$HERE" in "$croot"/*/*/*) crel="${HERE#"$croot"/}" && cpat="$croot/${crel%%/*}" && crel="${crel#*/}" && crel="${crel#*/}" ;; esac
    tmp="$(mktemp "${TMPDIR:-/tmp}/feeder.XXXXXX")" || exit 1
    while :; do
        if [ -n "$cpat" ]; then
            cnow=""
            for c in "$cpat"/*/"$crel"/engine.sh "$cpat"/*/"${crel%/scripts}"/.claude-plugin/plugin.json; do cnow="$cnow|$c"; done
            if [ "$cnow" != "$cset" ]; then
                cset="$cnow"
                if copy_old; then
                    rm -f "$tmp" "$tmp.push" "$tmp.timeout"
                    exec bash "$(newest_scripts)/feeder.sh" run --monitor "$mon" --stream "$sid" --repo "$repo"
                fi
            fi
        fi
        # the lane: read again only when its file changed
        m="$(graph_mtime "$dir/$mon.yaml")"
        if [ "$m" != "$lmt" ]; then
            lmt="$m" lst="$(lane_state)"
            [ "$lst" = monitoring ] || break
            # a removed declaration ends the feeder here; a changed one is restarted by ensure
            [ -n "$(spec_of "$sid")" ] || break
        fi
        [ -f "$fdir/$sid.pid" ] && read -r p _ <"$fdir/$sid.pid" && [ "$p" = "$$" ] || break
        # the guard before every run: a rule the user removed stops the feeder
        if ! v="$(verdict "$s")"; then feed_err "$v"; break; fi
        txt="" failed="" rc=0 readok=0
        case "$kind" in
            cmd) probe_run_cmd "$lim" "$tmp" "$arg"; rc="$PROBE_RC" failed="$PROBE_FAILED"; txt="$(cat "$tmp")"
                 [ "$rc" -ne 124 ] || failed="TIMEOUT after ${lim}s" ;;
            file) local fp="$arg" top
                  case "$fp" in /*) ;; *) top="$(git -C "$repo" rev-parse --show-toplevel 2>/dev/null)"; fp="${top:-$repo}/$fp" ;; esac
                  if [ -f "$fp" ]; then txt="$(head -c 1000000 "$fp")"; else failed="no such file: $arg"; fi ;;
            graph) txt="$(graph_health_json "$repo")" || failed="graph: health could not be read" ;;
        esac
        payload=""
        if [ -n "$failed" ]; then feed_err "$failed; $(printf '%s' "$txt" | tail -n 2)"
        else
            case "$parse" in
                jq:*) val="$(jq -c "${parse#jq:}" <<<"$txt" 2>&1)" || { feed_err "parse $parse failed: $(head -1 <<<"$val")"; val=""; failed=1; } ;;
                regex:*) local re="${parse#regex:}"
                         if [[ "$txt" =~ $re ]]; then val="${BASH_REMATCH[1]:-${BASH_REMATCH[0]}}"; else val=""; feed_err "regex $re matched nothing"; failed=1; fi ;;
                *) val="$txt" ;;
            esac
            if [ -z "$failed" ]; then
                case "$as" in
                    value)
                        val="$(printf '%s' "$val" | sed -e 's/^[[:space:]]*//; s/[[:space:]]*$//; s/^"//; s/"$//')"
                        if [[ "$val" =~ ^-?[0-9]+([.][0-9]+)?([eE][-+]?[0-9]+)?$ ]]; then payload="value $val" readok=1
                        elif jq -e 'type == "object" and length > 0 and all(.[]; type == "number")' >/dev/null 2>&1 <<<"$val"; then payload="$(jq -c '{t: "pts", y: .}' <<<"$val")" readok=1
                        else feed_err "no number to push: $(printf '%s' "$val" | head -c 120)"; fi ;;
                    lines) payload="$val" readok=1 ;;
                    json)
                        if [ -z "$after" ]; then payload="$val" readok=1
                        # after: only the records whose key is past the cursor, oldest first
                        elif payload="$(jq -c -s --argjson c "$cur" "map(select((try ($after) catch null) as \$k | (\$k | type) as \$t | (\$t == \"number\" or \$t == \"string\") and (\$c == null or \$k > \$c))) | sort_by($after) | .[]" <<<"$val" 2>&1)"; then readok=1
                        else feed_err "after $after failed: $(head -1 <<<"$payload")"; payload=""; fi ;;
                esac
            fi
        fi
        if [ -n "$payload" ] && { [ "$(jq -r .changes <<<"$s")" != true ] || [ "$payload" != "$last" ]; }; then
            case "$payload" in
                "value "*) local sr; sr="$(jq -r .series <<<"$s")"
                           ${push[@]+"${push[@]}"} --value "${payload#value }" ${sr:+--series "$sr"} >/dev/null 2>"$tmp.push"; rc=$? ;;
                *) if [ "$as" = lines ]; then printf '%s\n' "$payload" | ${push[@]+"${push[@]}"} --format lines >/dev/null 2>"$tmp.push"; rc=$?
                   else printf '%s\n' "$payload" | ${push[@]+"${push[@]}"} >/dev/null 2>"$tmp.push"; rc=$?; fi ;;
            esac
            case "$rc" in
                0 | 3) last="$payload" fails=0; [ ! -e "$fdir/$sid.err" ] || rm -f "$fdir/$sid.err"
                       if [ -n "$after" ] && nc="$(jq -c -s "map($after) | max" <<<"$payload" 2>/dev/null)" && [ -n "$nc" ] && [ "$nc" != null ]; then cur="$nc"; cursor_save "$cur"; fi ;;
                4) feed_err "the stream lock stayed busy; next run" ;;
                6) feed_err "push refused: $(head -1 "$tmp.push")"; break ;;
                *) fails=$((fails + 1)); feed_err "push failed (exit $rc): $(head -1 "$tmp.push")"; [ "$fails" -lt 3 ] || break ;;
            esac
        elif [ "$readok" -eq 1 ]; then
            # a good read with nothing new to push (the same value of a changes-only feeder, an
            # empty lines or json read) ends the last error too: the feeder works again
            [ ! -e "$fdir/$sid.err" ] || rm -f "$fdir/$sid.err"
        fi
        sleep "$every" &
        wait $! 2>/dev/null
    done
    rm -f "$tmp" "$tmp.push" "$tmp.timeout"
    feed_end
}

case "$cmd" in
    list) do_list ;;
    start) do_start ;;
    ensure) do_ensure ;;
    check) do_check ;;
    stop) do_stop ;;
    run) do_run ;;
    *) usage "$USAGE" ;;
esac
