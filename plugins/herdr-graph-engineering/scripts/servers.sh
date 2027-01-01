#!/usr/bin/env bash
# shellcheck source-path=SCRIPTDIR
# servers.sh -- the only writer of the servers that the graph panel shows under SERVERS (README.md, "Servers").
#
# A server is a program or an environment that a person can open. It has links, a version, a state and a
# checklist of what to test there. Its type is the name of its environment:
#   local         this computer                         --type local --id my-feature --link http://localhost:4300
#   production    the environment with that name        --type production --id shop --link https://shop.example.test
#   preview       (the same)                            --type preview --id shop --link https://preview.example.test
#   staging       (the same)                            --type staging --id shop --link https://staging.example.test
#   development   (the same)                            --type development --id shop --link https://dev.example.test
#   ephemeral     only an environment that is made for a short time and then goes away
#                                                       --type ephemeral --id pr-1234 --until +8h --link https://pr-1234.example.test
# ephemeral is refused when each link is on this computer or on a private address. local gives a warning when
# each link is on another host. An entry that exists keeps its type.
# Files, in ${XDG_STATE_HOME:-~/.local/state}/herdr-graph: servers.json (the entries and the ticks),
# servers-state.json (the check results), servers-allow (the hosts that the user permits, one a line).
#
# Usage:
#   servers.sh add --type T --id I [--repo DIR] [--worktree DIR] [--project P] [--lane L] [--version V]
#                  [--until TIME] [--link [LABEL=]URL]... [--port [LABEL=][HOST:]PORT/udp|tcp]... [--check LABEL] [--pid PID]
#       adds the server, or changes only the given fields of a known one. The same command again changes
#       nothing. A link with no label is "app". TIME: 2026-01-31T18:00:00Z, +90m, +8h or +2d
#       --port: a server that is not a web page, such as a game server or a database: --port 4000/udp. No label
#       is "port", no HOST is 127.0.0.1. It shows as ":4000 udp", and nothing opens it in a browser
#       --pid: the process of the server. When it is gone, a local entry leaves the list; one with a test list
#       ends, and keeps it. With no --lane, a local server gets the open lane whose branch the current worktree
#       has. Give a local server that run did not start both --pid and --lane
#   servers.sh run --id I [--type T] [the options of add] -- COMMAND [ARGUMENT]...
#       the one call for a program that starts a server: it registers the server (type local), then becomes
#       COMMAND (exec: same process, terminal, signals and exit code). When COMMAND ends, in each way, its entry
#       leaves the list within about 2 s (one with a test list: ends). Its own lines go to standard error. A list that cannot be written gives NOT
#       REGISTERED, and COMMAND starts all the same; wrong options (exit 2) start nothing
#   servers.sh end [--type T] --id I [--repo DIR]     the server ended (type local): the entry shows "ended" and
#                                leaves the list a day later. The next add or run of it starts it again
#   servers.sh port del --type T --id I --label L
#   servers.sh link add --type T --id I [--label L] --url URL [--check]    --check: this link gives the state
#   servers.sh link del --type T --id I --label L
#   servers.sh item add --type T --id I --text TEXT [--cannot REASON]      what a person tests there; REASON:
#                                                                          why it cannot be tested there
#   servers.sh item set --type T --id I --item N [--text TEXT] [--cannot REASON | --can]
#   servers.sh item del|tick|untick --type T --id I --item N [--version V] V: refused when the server has another
#   servers.sh del --type T --id I
#   servers.sh list [--json]     a local server shows its ports (:4300), each one time: those of its links on this
#                                computer or on a private address, then its other ports (:4000 udp)
#   servers.sh apply < FILE      many servers: {"servers": [{type, id, project, repo, worktree, lane, version,
#                                until, links: [{label, url, check}], ports: [{label, host, port, proto, check}], items: [{text, cannot}]}]}. All or none.
#                                Ticks and item ids in it are ignored
# A local server is known by its type, id and repository; each other one by its type, id and project. The
# repository is --repo, else that of the current folder. --repo and --project also choose between two servers.
#   servers.sh check [--now]     finds the state of each server, and removes the ended ones. It asks an address
#                                at most once in 60 s; --now: each one now. add, link add, apply, allow, the
#                                engine loop and the panel's r key start it in the background
#   servers.sh allow HOST | --list | --del HOST     only on the user's word: a host that check may ask. This
#                                computer (localhost, 127.x.x.x, [::1]) needs none
#   servers.sh cleanup --repo R --lane L            (engine.sh close, dispose.sh) stops the local servers of that lane:
#                                the process of --pid and those under it, TERM and after 3 s KILL, only while the
#                                number is still of that process. Then it removes their entries, and does --prune-dead
#   servers.sh cleanup --prune-dead                 as check, with no state read: in the whole list, the local servers
#                                whose process or worktree is gone, or whose lane is closed
#   servers.sh lane-closed --repo R --lane L        (lane.sh) removes the local servers of that lane
#   servers.sh lane-renamed --repo R --lane L --to NEW
#   servers.sh lane-report --repo R --lane L < TEXT (report.sh) adds each server of this computer that the text
#                                names with its port (http://localhost:4300, 127.0.0.1:4000/udp), when that port is open and no server
#                                of the list has it. It looks at the first 5 ports of the text only, and stores the
#                                address with no path
# The state is that of one link or port: the one with the check, else the first link, else the first port. A link of
# a local server: up when its port is open, down when it is refused. A --port: up when a program listens on it, down
# when none does. No packet is sent: the listening sockets of this computer are read (src/sockets.sh), on WSL those
# of Linux and Windows. When a side cannot be read, or HOST is not this computer: unknown.
# A server with a --pid that runs is never down: unknown until its port is open. Others, one HTTP GET: up for 2xx and a redirect to the same host, down for 5xx
# and a refused connection. All else is unknown. A result older than 5 min counts as unknown.
# A server leaves the list with del, a day after its --until or its end, and a local one also when its process ends (with no
# test list), when its lane closes or is DONE, or when its worktree folder is gone. A server that is down stays.
# A link is only an http or https URL, and no text that looks like a credential.
# Exit codes: 0 ok, 1 error, 2 usage or refused input, 6 refused (no such server, two servers, a late tick).
# jq programs are single-quoted on purpose: $names in them are jq variables.
# shellcheck disable=SC2016
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=src/common.sh
. "$HERE/src/common.sh"
# shellcheck source=src/servers.sh
. "$HERE/src/servers.sh"
# shellcheck source=src/proc.sh
declare -F run_limit >/dev/null || . "$HERE/src/proc.sh"
# shellcheck source=src/sockets.sh
. "$HERE/src/sockets.sh"
epoch_guard
require_tools jq git

# run: becomes COMMAND, so it is before the umask and all that is not of COMMAND
if [ "${1:-}" = run ]; then
    shift
    RUN_ARGS=()
    while [ $# -gt 0 ] && [ "$1" != -- ]; do RUN_ARGS+=("$1"); shift; done
    [ $# -gt 1 ] || usage "servers.sh run --id I [--type T] [--port PORT/udp] [the options of add] -- COMMAND [ARGUMENT]..."
    shift
    command -v -- "$1" >/dev/null || die "NOT STARTED: no program $1" 2
    # a stop that comes while it registers waits for the watcher, else the entry would stay
    STOP=""
    trap 'STOP=143' TERM
    trap 'STOP=129' HUP
    bash "$HERE/servers.sh" add --type local ${RUN_ARGS[@]+"${RUN_ARGS[@]}"} --pid $$ >&2 </dev/null
    case $? in
        0) ;;
        2) exit 2 ;;
        *) [ -n "$STOP" ] || echo "NOT REGISTERED: the program starts, and the servers of the graph panel do not show it" >&2 ;;
    esac
    # the watcher: a check soon after the start, when the port opens, and the entry goes when the process is gone
    (
        trap '' INT HUP TERM
        n=0
        while kill -0 $$; do
            sleep 1
            n=$((n + 1))
            case "$n" in 2 | 5 | 10 | 30) bash "$HERE/servers.sh" check ;; esac
        done
        # only takes the entry off the list: it waits for no state
        bash "$HERE/servers.sh" cleanup --prune-dead
    ) </dev/null >/dev/null 2>&1 &
    trap - TERM HUP
    [ -z "$STOP" ] || exit "$STOP"
    exec -- "$@"
fi
umask 077

USAGE="servers.sh add|run|end|cleanup|port del|link add|link del|item add|item set|item del|item tick|item untick|del|list|apply|check|allow [options] (see the header of servers.sh)"
cmd="${1:-}"
[ -n "$cmd" ] || usage "$USAGE"
shift
case "$cmd" in link | item | port) [ $# -gt 0 ] || usage "$USAGE"; cmd="$cmd-$1"; shift ;; esac
case "$cmd" in add | end | port-del | link-add | link-del | item-add | item-set | item-del | item-tick | item-untick | del | list | apply | check | allow | cleanup | lane-closed | lane-renamed | lane-report) ;; *) usage "$USAGE" ;; esac

D="$(servers_dir)"
FILE="$D/servers.json" STATE_FILE="$D/servers-state.json" ALLOW_FILE="$D/servers-allow"
MAX=1048576 # the panel reads at most 1 MiB of a file
CLOCK="${HERDR_GRAPH_CLOCK:-$(date +%s)}"
trap 'unlock' EXIT

# CHANGE: the options as one JSON object; "given" fields only
CHANGE='{}' as_json=0 label="" url="" text="" cannot="" can=0 item="" check=0 now_=0 to="" version="" host="" del="" list=0 repo="" prune=0
label_set=0 text_set=0 cannot_set=0 version_set=0
put() { CHANGE="$(jq -c --arg k "$1" --arg v "$2" '.[$k] = $v' <<<"$CHANGE")"; }
folder() { [ -d "$2" ] || die "$1: no such folder" 2; (cd "$2" && pwd -P); }
while [ $# -gt 0 ]; do
    case "$1" in
        --type | --id | --project | --lane | --until) need_value "$1" $#; put "${1#--}" "$2"; shift 2 ;;
        --version) need_value "$1" $#; put version "$2"; version="$2" version_set=1; shift 2 ;;
        --repo) need_value "$1" $#; repo="$2"; [ -n "$2" ] || put repo ""; shift 2 ;;
        --worktree) need_value "$1" $#; w=""; [ -z "$2" ] || w="$(folder --worktree "$2")" || exit 2; put worktree "$w"; shift 2 ;;
        --link) need_value "$1" $#
            [ "$cmd" = add ] || usage "$USAGE"
            CHANGE="$(jq -c --arg v "$2" '.links += [$v | if test("^[A-Za-z][A-Za-z0-9+.-]*://") or (contains("=") | not) then {label: "app", url: .} else {label: sub("=.*"; ""; "s"), url: sub("^[^=]*="; "")} end]' <<<"$CHANGE")"
            shift 2 ;;
        --port) need_value "$1" $#
            [ "$cmd" = add ] || usage "$USAGE"
            CHANGE="$(jq -c --arg v "$2" '.ports += [{spec: $v}]' <<<"$CHANGE")"; shift 2 ;;
        --pid) need_value "$1" $#
            [ "$cmd" = add ] || usage "$USAGE"
            pid_is "$2" || die "--pid: no process $2 runs" 2
            CHANGE="$(jq -c --argjson p "$((10#$2))" --arg i "$(proc_ident "$2")" '. + {pid: $p, pid_ident: $i}' <<<"$CHANGE")"; shift 2 ;;
        --check)
            check=1
            if [ "$cmd" = add ]; then need_value "$1" $#; put check_label "$2"; shift; fi
            shift ;;
        --label) need_value "$1" $#; label="$2" label_set=1; shift 2 ;;
        --url) need_value "$1" $#; url="$2"; shift 2 ;;
        --text) need_value "$1" $#; text="$2" text_set=1; shift 2 ;;
        --cannot) need_value "$1" $#; cannot="$2" cannot_set=1; shift 2 ;;
        --can) can=1; shift ;;
        --now) now_=1; shift ;;
        --prune-dead) [ "$cmd" = cleanup ] || usage "$USAGE"; prune=1; shift ;;
        --to) need_value "$1" $#; to="$2"; shift 2 ;;
        --item) need_value "$1" $#; item="$2"; shift 2 ;;
        --json) as_json=1; shift ;;
        --list) list=1; shift ;;
        --del) need_value "$1" $#; del="$2"; shift 2 ;;
        -*) usage "$USAGE" ;;
        *) [ "$cmd" = allow ] && [ -z "$host" ] || usage "$USAGE"; host="$1"; shift ;;
    esac
done

# repo_of DIR: the primary checkout of a folder's repository, with links resolved; nothing outside a repository
repo_of() {
    local e
    e="$(repo_entry "$1" 2>/dev/null)" || return 0
    e="${e#*$'\t'}"
    [ -z "$e" ] || (cd "$e" 2>/dev/null && pwd -P)
}
# CWD: the repository and the linked worktree of the current folder ("" in the primary checkout)
CWD='{"repo":"","worktree":"","lane":""}'
here() {
    local r w l=""
    r="$(repo_of "$PWD")"
    [ -n "$r" ] || return 0
    w="$(git rev-parse --show-toplevel 2>/dev/null)" && w="$(cd "$w" 2>/dev/null && pwd -P)"
    [ "$w" != "$r" ] || w=""
    [ -z "$w" ] || l="$(lane_here "$r")"
    CWD="$(jq -cn --arg r "$r" --arg w "$w" --arg l "$l" '{repo: $r, worktree: $w, lane: $l}')"
}
# lane_here REPO: the open lane whose branch the current worktree has, when it is one lane; else nothing
lane_here() {
    local b d f found=""
    b="$(git symbolic-ref -q --short HEAD 2>/dev/null)" && d="$(lane_dir "$1" 2>/dev/null)" || return 0
    for f in "$d"/*.yaml; do
        [ -f "$f" ] || continue
        grep -qxF -e "branch: $b" -e "branch: \"$b\"" -- "$f" || continue
        [ -z "$found" ] || return 0
        found="${f##*/}"
    done
    printf '%s\n' "${found%.yaml}"
}
# known_repo PATH: a server is stored with this repository, so it names that server, also when the folder is gone
known_repo() { jq -e --arg r "$1" 'any(.servers[]; .repo == $r)' "$FILE" >/dev/null 2>&1; }
if [ -n "$repo" ]; then
    if [ "$cmd" = add ] || ! known_repo "$repo"; then
        repo="$(folder --repo "$repo")" || exit 2
        repo="$(repo_of "$repo")"
        [ -n "$repo" ] || die "--repo: that folder is in no git repository" 2
    fi
    put repo "$repo"
fi

# read_doc: DOC, the servers; a file that cannot be read stops the command, and is never written over
DOC=""
read_doc() {
    DOC='{"v":1,"servers":[]}'
    [ -e "$FILE" ] || return 0
    DOC="$(jq -ce 'select(type == "object" and .v == 1 and (.servers | type) == "array")' "$FILE" 2>/dev/null)" ||
        die "NOT CHANGED: $FILE cannot be read; repair it or move it away"
}
# results: the check results, or none
results() { local r; r="$(jq -ce '.results | arrays' "$STATE_FILE" 2>/dev/null)" || r='[]'; printf '%s\n' "$r"; }
# hosts: the permitted hosts, or none (jq prints a value and fails when the file is missing)
hosts() { if [ -r "$ALLOW_FILE" ]; then jq -Rsc 'split("\n") | map(select(. != ""))' "$ALLOW_FILE"; else echo '[]'; fi; }
# write_file FILE TEXT: a new file beside it, then a rename, so a reader never sees half of it
write_file() {
    local tmp
    { mkdir -p "$D" && tmp="$(mktemp "$1.XXXXXX")"; } || die "could not write $1"
    if ! { printf '%s\n' "$2" >"$tmp" && mv "$tmp" "$1"; }; then rm -f "$tmp"; die "could not write $1"; fi
}
# bytes TEXT: its size; ${#TEXT} counts characters
bytes() { printf '%s' "$1" | wc -c; }
# run_jq INPUT PROGRAM [--input NAME JSON]... [ARGS]: OUT, or the refusal of the program (its code and text).
# --input: $NAME from standard input, for a value that can be larger than one argument (128 KiB on Linux)
OUT=""
run_jq() {
    local in="$1" prog="$2" code inputs=""
    shift 2
    while [ "${1:-}" = --input ]; do in="$in"$'\n'"$3" inputs="${inputs}input as \$$2 | "; shift 3; done
    OUT="$(jq -c --argjson now "$CLOCK" "$@" "$SERVERS_JQ $inputs"' try ('"$prog"') catch (if type == "object" then {refused: .} else error end)' <<<"$in")" || die "servers.sh: the change could not be made"
    code="$(jq -r 'objects | .refused // empty | .code' <<<"$OUT")"
    [ -z "$code" ] || die "$(jq -r '.refused.text' <<<"$OUT")" "$code"
}
# no_secret CHANGE...: refuses a change with a text that looks like a credential. It names the server, the
# field and the word, never the value
no_secret() {
    local lines l server field word
    lines="$(printf '%s\n' "$@" | jq -r "$SERVERS_JQ"' objects | texts')"
    looks_secret "$lines" || return 0
    while IFS= read -r l; do
        IFS=$'\t' read -r server field l <<<"$l"
        looks_secret "$l" || continue
        case "$field" in type | id) server="the server" ;; esac
        word="$(printf '%s' "$l" | grep -oiE '(password|passwd|secret|token|api[_-]?key)[[:space:]]*[=:]' | head -1 | sed 's/[[:space:]]*[=:]$//')"
        [ -n "$word" ] || die "SECRET: $server: the $field looks like a token or a key; it is never stored" 2
        die "SECRET: $server: the $field has \"$word\" with : or = after it, as a credential has; it is not stored. When it is no credential, write it without : or = after that word" 2
    done <<<"$lines"
    die "SECRET: a text looks like a credential; it is never stored" 2
}
# save NEW-DOC: writes it when it is another one (the caller holds the lock)
save() {
    [ "$1" != "$DOC" ] || return 0
    [ "$(bytes "$1"$'\n')" -le "$MAX" ] || die "NOT CHANGED: the servers would take more than 1 MiB; remove some first (servers.sh del)" 6
    write_file "$FILE" "$1"
}
# change PROGRAM [--input NAME JSON]... [ARGS]: PROGRAM makes {doc, said} of the document, with $c the server named and $cwd
change() {
    local prog="$1"
    shift
    lock_in "$D/servers"
    read_doc
    run_jq "$DOC" "$prog" --input c "$CHANGE" --input cwd "$CWD" "$@"
    save "$(jq -c .doc <<<"$OUT")"
    unlock
    jq -r '.said | if type == "array" then .[] else . end' <<<"$OUT"
}
# named: --type and --id as stored (cut and cleaned)
named() {
    run_jq "$CHANGE" '. as $in | normal | {type, id} + ($in | {repo, project} | with_entries(select(.value != null)) | if .project then .project |= clean(80) else . end)'
    CHANGE="$OUT"
}
need_item() { case "$item" in '' | *[!0-9]*) die "--item needs the number of the item (servers.sh list)" 2 ;; esac; }
# at PROGRAM: PROGRAM on the server that the command names
at() { printf '%s' 'find($c; $cwd) as $at | . as $doc | (.servers[$at] | '"$1"') as $new | {doc: ($doc | .servers[$at] = $new)} + '"$2"; }

# start_check: the state check, in the background, so no command waits for a host.
# HERDR_GRAPH_SERVERS_CHECK (tests): off, or wait for it
start_check() {
    case "${HERDR_GRAPH_SERVERS_CHECK:-}" in
        off) ;;
        wait) bash "$HERE/servers.sh" check </dev/null >/dev/null 2>&1 ;;
        *) (bash "$HERE/servers.sh" check </dev/null >/dev/null 2>&1 &) ;;
    esac
}
# sweep_pids: the servers whose process is gone. A local one goes. One with a test list only ends, as its ticks
# are the user's; so does the one that add starts again, which keeps its links
sweep_pids() {
    local p i gone='[]'
    while IFS=$'\t' read -r p i; do
        pid_is "$p" "$i" || gone="$(jq -c --argjson p "$p" --arg i "$i" '. + [[$p, $i]]' <<<"$gone")"
    done < <(jq -r '.servers[] | select(.pid != null) | [.pid, .pid_ident] | @tsv' <<<"$DOC")
    [ "$gone" != '[]' ] || return 0
    change 'def gone: .pid != null and ([.pid, .pid_ident] as $p | any($gone[]; . == $p));
        def goes: gone and .type == "local" and .items == [] and ((.type == $c.type and .id == $c.id) | not);
        {said: [.servers[] | select(gone) | "\(if goes then "REMOVED" else "ENDED" end) \(name)"],
         doc: (.servers |= map(if goes then empty elif gone then end_now else . end))}' --input gone "$gone"
    read_doc
}
# sweep: removes the servers that ended a day ago and the local ones whose worktree folder is gone or whose lane is closed
sweep() {
    sweep_pids
    local gone="[]" closed="[]" w r l d prog='def goes: ended_for(86400) or (.type == "local" and ((.worktree != "" and (.worktree as $w | $gone | index($w)) != null)
        or ([.repo, .lane] as $l | any($closed[]; . == $l))));'
    while IFS= read -r w; do
        [ -d "$w" ] || gone="$(jq -c --arg w "$w" '. + [$w]' <<<"$gone")"
    done < <(jq -r '[.servers[] | select(.type == "local" and .worktree != "") | .worktree] | unique[]' <<<"$DOC")
    while IFS=$'\t' read -r r l; do
        d="$(lane_dir "$r" 2>/dev/null)" && [ -f "$d/closed/$l.yaml" ] && [ ! -f "$d/$l.yaml" ] || continue
        closed="$(jq -c --arg r "$r" --arg l "$l" '. + [[$r, $l]]' <<<"$closed")"
    done < <(jq -r '[.servers[] | select(.type == "local" and .repo != "" and .lane != "") | [.repo, .lane]] | unique[] | @tsv' <<<"$DOC")
    run_jq "$DOC" "$prog any(.servers[]; goes)" --input gone "$gone" --input closed "$closed"
    [ "$OUT" = true ] || return 0
    change "$prog"' {said: [.servers[] | select(goes) | "REMOVED \(name)"], doc: (.servers |= map(select(goes | not)))}' --input gone "$gone" --input closed "$closed"
}
# runs PID IDENT: that process is there, and is no zombie
runs() { pid_is "$1" "$2" && case "$(ps -o stat= -p "$1" 2>/dev/null)" in Z*) return 1 ;; esac; }
# stop_server PID IDENT: stops that process and each one under it, TERM and after 3 s KILL. 0 when none of them runs;
# 2, with nothing stopped, when this command runs under that process (an agent gave the number of its own shell), or
# when nothing says that it is still the recorded one
stop_server() {
    local p n=0 k pids=() ids=() tree left
    runs "$1" "$2" || return 0
    [ -n "$2" ] && [ "$(proc_ident "$1")" = "$2" ] || return 2
    # the list is taken before the first stop: a child whose parent ended is under another process
    tree="$(ps -A -o pid=,ppid= 2>/dev/null | awk -v top="$1" -v me="$$" '
        { up[$1] = $2; kid[$2] = kid[$2] " " $1 }
        END { for (p = me; p > 1 && n < 1000; n++) { if (p == top) exit 2; p = up[p] }
              q[t = 1] = top
              while (t > 0) { p = q[t--]; print p; m = split(kid[p], k, " "); for (i = 1; i <= m; i++) q[++t] = k[i] } }')" || return 2
    for p in $tree; do pids+=("$p"); ids+=("$(proc_ident "$p")"); done
    for p in ${pids[@]+"${pids[@]}"}; do kill "$p" 2>/dev/null; done
    while [ "$n" -lt 40 ]; do
        left=0
        for k in ${pids[@]+"${!pids[@]}"}; do
            [ -n "${ids[k]}" ] && runs "${pids[k]}" "${ids[k]}" || continue
            left=1
            [ "$n" -lt 30 ] || kill -KILL "${pids[k]}" 2>/dev/null
        done
        [ "$left" -eq 1 ] || return 0
        sleep 0.1
        n=$((n + 1))
    done
    return 1
}
# ask HOW URL HOST PORT: one address, at most 2 s; prints its result as JSON
ask() {
    local how="$1" url="$2" h="$3" port="$4" rc out err code to refused=0
    export LC_ALL=C
    if [ "$how" = port ]; then
        h="${h#[}"
        err="$(run_limit 2 bash -c 'exec 3<>"/dev/tcp/$1/$2"' _ "${h%]}" "$port" 2>&1)"; rc=$?
        if [ "$rc" -ne 0 ]; then
            case "$err" in *[Rr]efused*) rc=1 ;; *"not known"* | *"o address associated"* | *"esolution"* | *"nvalid host"*) rc=2 ;; *) rc=3 ;; esac
        fi
        jq -cn --argjson now "$CLOCK" --arg how "$how" --arg url "$url" --argjson rc "$rc" "$SERVERS_JQ"' {rc: $rc} | {how: $how, url: $url, at: ($now | todateiso8601)} + port_means'
        return
    fi
    if ! command -v curl >/dev/null 2>&1; then
        jq -cn --argjson now "$CLOCK" --arg how "$how" --arg url "$url" '{how: $how, url: $url, at: ($now | todateiso8601), state: "unknown", why: "curl is not installed"}'
        return
    fi
    # -q first: no .curlrc. The code alone counts, so an answer that never ends is an answer too
    { out="$(curl -q -g -s -v -o /dev/null --max-time 2 --max-redirs 0 --proto '=http,https' -w '\n%{http_code} %{redirect_url}' "$url" 2>&3)"; rc=$?; } 3>"$TMP/err.$ASK_N"
    ! grep -qi 'connection refused' "$TMP/err.$ASK_N" || refused=1
    out="$(tail -1 <<<"$out")" code="${out%% *}" to="${out#* }"
    case "$code" in [0-9][0-9][0-9]) ;; *) code=000 ;; esac
    jq -cn --argjson now "$CLOCK" --arg how "$how" --arg url "$url" --argjson rc "$rc" --argjson code "$((10#$code))" --arg to "$to" --argjson refused "$refused" "$SERVERS_JQ"' {rc: $rc, code: $code, to: $to, refused: $refused, url: $url} | {how: $how, url: $url, at: ($now | todateiso8601)} + http_means'
}
# due ALL: OUT, the addresses that are due (ALL 1: each one)
due() {
    read_doc
    run_jq "$DOC" 'addresses($results; $hosts) | {all: ., due: map(select(.due or $all == 1))}' --input results "$(results)" --input hosts "$(hosts)" --argjson all "$1"
}
# look: asks each due address, at most 4 at a time, and writes the results of the addresses still in use
look() {
    local n i=0 how url h port denied new
    n="$(jq '.due | length' <<<"$OUT")"
    rm -f "${TMP:?}"/r.*
    while IFS=$'\t' read -r how url h port denied; do
        [ "$how" != socket ] || continue
        i=$((i + 1)) ASK_N=$i
        if [ "$denied" = true ]; then
            jq -cn --argjson now "$CLOCK" --arg how "$how" --arg url "$url" --arg h "$h" '{how: $how, url: $url, state: "unknown", why: "\($h) is not permitted: servers.sh allow \($h)", at: ($now | todateiso8601), denied: true}' >"$TMP/r.$i"
            continue
        fi
        ask "$how" "$url" "$h" "$port" >"$TMP/r.$i" 2>/dev/null </dev/null &
        [ $((i % 4)) -ne 0 ] || wait
    done < <(jq -r '.due[] | [.how, .url, .host, .port, (.denied | tostring)] | @tsv' <<<"$OUT")
    wait
    [ "$n" -gt 0 ] || return 0
    # the sockets are read once for all of them
    ! jq -e 'any(.due[]; .how == "socket")' <<<"$OUT" >/dev/null || jq -c '[.due[] | select(.how == "socket")]' <<<"$OUT" | socket_states >"$TMP/r.sockets"
    # the old results, the addresses in use, then each new result
    new="$({ results; jq -c .all <<<"$OUT"; cat "$TMP"/r.* 2>/dev/null; } | jq -cs --argjson now "$CLOCK" "$SERVERS_JQ"' .[0] as $old | .[1] as $all
        | (.[2:] | map(. as $r | for_server([$all[] | select(.how == $r.how and .url == $r.url)][0]))) as $new
        | ($old | map(select(. as $o | any($new[]; .how == $o.how and .url == $o.url) | not))) + $new
        | {v: 1, results: map(select(. as $r | any($all[]; .how == $r.how and .url == $r.url)))}')" || die "the check results could not be read"
    write_file "$STATE_FILE" "$new"
}
check_all() {
    local lock="$D/servers-check/.lock" round=0 all="$1"
    [ -e "$FILE" ] || return 0
    read_doc
    sweep
    TMP="$(mktemp -d)" || die "no temporary folder"
    trap 'rm -rf "${TMP:?}"; unlock' EXIT
    mkdir -p "$D/servers-check"
    # after the lock is given back it looks again: an address that came while another command found the lock
    # held is not missed. Each round has its own time; ten rounds are the limit
    due "$all"
    while [ "$round" -lt 10 ] && [ "$(jq '.due | length' <<<"$OUT")" -gt 0 ]; do
        if ! lock_mkdir "$lock"; then
            lock_reap "$lock" && lock_mkdir "$lock" || return 0
        fi
        lock_pid_write "$lock"
        LOCK_DIR="$lock"
        due "$all"
        look
        unlock
        all=0 round=$((round + 1)) CLOCK="${HERDR_GRAPH_CLOCK:-$(date +%s)}"
        due 0
    done
}
TMP="" ASK_N=0

case "$cmd" in
add)
    no_secret "$CHANGE"
    run_jq "$CHANGE" normal; CHANGE="$OUT"
    here
    # a server that is started again: the end of its last process comes first
    read_doc
    sweep_pids
    change 'register($c; $cwd)'
    start_check ;;
apply)
    in="$(head -c $((MAX + 1)))"
    [ "$(bytes "$in")" -le "$MAX" ] || die "the input is larger than 1 MiB" 2
    in="$(jq -cse 'if length == 1 then .[0] else error end | if type == "array" then . else .servers end | select(type == "array")' <<<"$in" 2>/dev/null)" ||
        die 'the input must be JSON: {"servers": [{"type": "...", "id": "..."}]}' 2
    no_secret "$in" "$(jq -c '.[]' <<<"$in")"
    run_jq "$in" 'map(del(.check_label, .pid, .pid_ident)? // . | normal)'; list="$OUT"
    here
    # a folder of an entry is named by its primary checkout, as --repo is, when it is here
    while IFS= read -r r; do
        [ -n "$r" ] && [ -d "$r" ] && p="$(repo_of "$r")" && [ -n "$p" ] && [ "$p" != "$r" ] || continue
        list="$(jq -c --arg r "$r" --arg p "$p" 'map(if .repo == $r then .repo = $p else . end)' <<<"$list")"
    done < <(jq -r '[.[].repo // empty] | unique[]' <<<"$list")
    # its worktree is a folder, stored as --worktree stores it
    while IFS= read -r w; do
        p="$(folder "$(jq -r --arg w "$w" "$SERVERS_JQ"' [.[] | select(.worktree == $w)][0] | name' --argjson now "$CLOCK" <<<"$list"): worktree" "$w")" || exit 2
        list="$(jq -c --arg w "$w" --arg p "$p" 'map(if .worktree == $w then .worktree = $p else . end)' <<<"$list")"
    done < <(jq -r '[.[].worktree // empty | select(. != "")] | unique[]' <<<"$list")
    if jq -e 'any(.[] | objects; has("next_item") or any(.items[]?; has("tick") or has("id")))' <<<"$in" >/dev/null 2>&1; then
        echo "IGNORED ticks and item ids in the input: only a person ticks, with the panel or servers.sh item tick"
    fi
    change 'reduce $list[] as $e ({doc: ., said: []}; .said as $s | (.doc | register($e; $cwd)) | .said = $s + .said)' --input list "$list"
    start_check ;;
link-add)
    no_secret "$(jq -c --arg l "$label" --arg u "$url" '. + {links: [{label: $l, url: $u}]}' <<<"$CHANGE")"
    run_jq "$CHANGE" '. + {links: [{label: $l, url: $u, check: $k}]} | normal | .links[0]' --arg l "$label" --arg u "$url" --argjson k "$([ "$check" -eq 1 ] && echo true || echo false)"
    link="$OUT"
    named; here
    change "$(at '. as $was | merge_link($l) | right_type($was)' '{said: ["LINK \($l.label) of \($c | name)", ($new | type_warning)]}')" --argjson l "$link"
    start_check ;;
link-del)
    [ "$label_set" -eq 1 ] || die "--label names the link" 2
    named; here
    change "$(at '($l | clean(40)) as $l | if any(.links[]; .label == $l) then .links |= map(select(.label != $l)) else refuse(6; "NO LINK: \(name) has no link \($l)") end' '{said: "LINK DELETED from \($c | name)"}')" --arg l "$label" ;;
port-del)
    [ "$label_set" -eq 1 ] || die "--label names the port" 2
    named; here
    change "$(at '($l | clean(40)) as $l | if any((.ports // [])[]; .label == $l) then .ports |= map(select(.label != $l)) else refuse(6; "NO PORT: \(name) has no port \($l)") end' '{said: "PORT DELETED from \($c | name)"}')" --arg l "$label" ;;
end)
    [ "$(jq -r '.type // ""' <<<"$CHANGE")" != "" ] || put type local
    named; here
    change "$(at 'end_now' '{said: "ENDED \($c | name)"}')" ;;
item-add)
    if [ "$cannot_set" -eq 1 ]; then new="$(jq -cn --arg t "$text" --arg r "$cannot" '{text: $t, cannot: $r}')"; else new="$(jq -cn --arg t "$text" '{text: $t}')"; fi
    no_secret "$(jq -c --argjson i "$new" '. + {items: [$i]}' <<<"$CHANGE")"
    run_jq "$CHANGE" '. + {items: [$i]} | normal | .items[0]' --argjson i "$new"; new="$OUT"
    named; here
    change "$(at 'merge_item($t)' '{said: "ITEM \($new.items[] | select(.text == $t.text) | .id) of \($c | name)"}')" --argjson t "$new" ;;
item-set)
    need_item
    [ "$text_set$cannot_set$can" != 000 ] || die "item set needs --text, --cannot or --can" 2
    [ "$cannot_set$can" != 11 ] || die "--cannot and --can do not go together" 2
    # a text that is not given gets a stand-in for the checks
    new="$(jq -cn --arg t "$text" --arg r "$cannot" --argjson ts "$text_set" --argjson rs "$cannot_set" '{text: (if $ts == 1 then $t else "-" end)} + (if $rs == 1 then {cannot: $r} else {} end)')"
    no_secret "$(jq -c --argjson i "$new" '. + {items: [$i]}' <<<"$CHANGE")"
    run_jq "$CHANGE" '. + {items: [$i]} | normal | .items[0]' --argjson i "$new"; new="$OUT"
    named; here
    change "$(at 'item_at($n) as $i
        | (if $ts == 1 and .items[$i].text != $t.text then
              if any(.items[]; .text == $t.text) then refuse(6; "NOT CHANGED: \(name) has an item with that text") else .items[$i].text = $t.text | del(.items[$i].tick) end
           else . end)
        | if $can == 1 then del(.items[$i].cannot) else .items[$i] |= with_reason($t) end' '{said: "ITEM \($n) of \($c | name)"}')" --argjson n "$item" --argjson t "$new" --argjson ts "$text_set" --argjson can "$can" ;;
item-del)
    need_item; named; here
    change "$(at 'item_at($n) as $i | del(.items[$i])' '{said: "ITEM \($n) DELETED from \($c | name)"}')" --argjson n "$item" ;;
item-tick | item-untick)
    need_item; named; here
    change "$(at 'item_at($n) as $i
        | if $vs == 1 and ($v | clean(80)) != .version then refuse(6; "NOT TICKED: \(name) has a new version now (\(if .version == "" then "none" else .version end)); look at it again") else . end
        | if $on == 0 then del(.items[$i].tick)
          elif .items[$i].cannot != null then refuse(6; "NOT TICKED: it cannot be tested here: \(.items[$i].cannot)")
          elif .items[$i].tick.version? == .version then .
          else .items[$i].tick = {version: .version, at: ($now | todateiso8601)} end' '{said: "\(if $on == 1 then "TICKED" else "UNTICKED" end) \($n) of \($c | name)"}')" \
        --argjson n "$item" --argjson vs "$version_set" --arg v "$version" --argjson on "$([ "$cmd" = item-tick ] && echo 1 || echo 0)" ;;
del)
    named; here
    change 'find($c; $cwd) as $at | {doc: del(.servers[$at]), said: "DELETED \($c | name)"}' ;;
list)
    read_doc
    run_jq "$DOC" '.servers |= map(. + state_of($results) + count) | {v, servers}' --input results "$(results)"
    if [ "$as_json" -eq 1 ]; then jq . <<<"$OUT"; exit 0; fi
    jq -r "$SERVERS_JQ"' if .servers == [] then "SERVERS 0 (add one: servers.sh add --type T --id I --link URL)" else "SERVERS \(.servers | length)", (.servers[]
        | .version as $v
        | "\(name)\(port_texts | if . == [] then "" else "  " + join(" ") end)  \(.state)  \(.done)/\(.total)  \([(.project | select(. != "")), (if .lane == "" then "no lane" else "lane \(.lane)" end), (.version | select(. != "") | "version \(.)")] | join(" · "))\(if .state == "up" then "" else "  (\(.why))" end)",
          (.links[] | "  \(.label)  \(.url)"),
          ((.ports // [])[] | "  \(.label)  \(.host):\(.port) \(.proto)"),
          (.items[] | if .cannot != null then "  [-] \(.id) \(.text) (cannot be tested here: \(.cannot))"
              elif .tick == null then "  [ ] \(.id) \(.text)"
              elif .tick.version == $v then "  [x] \(.id) \(.text)"
              else "  [~] \(.id) \(.text) (tested on the version before)" end)) end' --argjson now "$CLOCK" <<<"$OUT" ;;
allow)
    if [ "$list" -eq 1 ]; then [ ! -f "$ALLOW_FILE" ] || cat "$ALLOW_FILE"; exit 0; fi
    h="$(printf '%s' "${del:-$host}" | tr '[:upper:]' '[:lower:]')"
    [[ "$h" =~ ^[a-z0-9]([a-z0-9.-]*[a-z0-9])?$ || "$h" =~ ^\[[0-9a-f:.]+\]$ ]] || die "allow needs one host name, such as pr-1234.example.test: no scheme, port, path or wildcard" 2
    lock_in "$D/servers"
    old="$(cat "$ALLOW_FILE" 2>/dev/null)"
    new="$({ [ -z "$old" ] || printf '%s\n' "$old"; [ -n "$del" ] || printf '%s\n' "$h"; } | { if [ -n "$del" ]; then grep -vxF -- "$h"; else cat; fi; } | sort -u)"
    write_file "$ALLOW_FILE" "$new"
    unlock
    if [ -n "$del" ]; then printf 'NOT ALLOWED %s\n' "$h"; else printf 'ALLOWED %s\n' "$h"; fi
    start_check ;;
check) check_all "$now_" ;;
lane-report)
    lane="$(jq -r '.lane // ""' <<<"$CHANGE")"
    [ -n "$repo" ] && [ -n "$lane" ] || usage "$USAGE"
    text="$(head -c "$MAX")"
    # each port one time, in the order of the text. A server listens on 0.0.0.0, but a person opens 127.0.0.1
    found="$(printf '%s\n' "$text" | LC_ALL=C grep -aoiE 'https?://(localhost|127(\.[0-9]{1,3}){3}|0\.0\.0\.0|\[::1\]):[0-9]+' | tr '[:upper:]' '[:lower:]' |
        sed 's/0\.0\.0\.0/127.0.0.1/' | awk -F: '$NF >= 1 && $NF <= 65535 && !seen[$NF + 0]++' | head -5)"
    # a server that is not a web page: 127.0.0.1:4000/udp or udp://127.0.0.1:4000, as HOST:PORT/PROTO
    others="$(printf '%s\n' "$text" | LC_ALL=C grep -aoiE '(udp|tcp)://(localhost|127(\.[0-9]{1,3}){3}|0\.0\.0\.0|\[::1\]):[0-9]{1,5}|(localhost|127(\.[0-9]{1,3}){3}|0\.0\.0\.0|\[::1\]):[0-9]{1,5}/(udp|tcp)' | tr '[:upper:]' '[:lower:]' |
        sed -E 's,^(udp|tcp)://(.*)$,\2/\1,; s/^0\.0\.0\.0/127.0.0.1/' | awk '{ k = $0; sub(/^.*:/, "", k); if (!seen[k]++) print }' | head -5)"
    [ -n "$found$others" ] || exit 0
    here
    [ "$(jq -r .worktree <<<"$CWD")" = "" ] || ! v="$(git rev-parse --short HEAD 2>/dev/null)" || put version "$v"
    no_secret "$CHANGE"
    base="$CHANGE" added=0
    # report_id PORT: OUT, the id of a server of the lane that is not in the list. The lane's name is the id of its
    # first server, as the roles say; another one has its port in the id
    report_id() {
        run_jq "$DOC" 'if any(.servers[]; .type == "local" and .repo == $b.repo and .id == $b.lane) then "\($b.lane)-\($p)" else $b.lane end' --argjson b "$base" --argjson p "$1"
    }
    while IFS= read -r url; do
        [ -n "$url" ] || continue
        p="$((10#${url##*:}))" h="${url#*://}"
        read_doc
        run_jq "$DOC" 'any(.servers[]; has_port("tcp"; $p))' --argjson p "$p"
        [ "$OUT" = false ] || continue
        [ "$(ask port "$url" "${h%:*}" "$p" </dev/null | jq -r .state)" = up ] || continue
        report_id "$p"
        run_jq "$base" '. + {type: "local", id: $id, links: [{label: "app", url: $u}]} | normal' --argjson id "$OUT" --arg u "$url"
        CHANGE="$OUT" added=1
        change 'register($c; $cwd) | .said = "SERVER ADDED \($c | name)  \($c.links[0].url)  (the report names it, and it was not in the list; when nobody tests it: servers.sh del --type local --id \($c.id))"'
    done <<<"$found"
    while IFS= read -r o; do
        [ -n "$o" ] || continue
        read_doc
        run_jq "$base" '. + {type: "local", id: "x", ports: [{spec: $o}]} | normal | .ports[0] + address' --arg o "$o"
        a="$OUT"
        run_jq "$DOC" 'any(.servers[]; has_port($a.proto; $a.port))' --argjson a "$a"
        [ "$OUT" = false ] || continue
        [ "$(jq -c '[.]' <<<"$a" | socket_states | jq -r .state)" = up ] || continue
        report_id "$(jq .port <<<"$a")"
        run_jq "$base" '. + {type: "local", id: $id, ports: [{spec: $o}]} | normal' --argjson id "$OUT" --arg o "$o"
        CHANGE="$OUT" added=1
        change 'register($c; $cwd) | .said = "SERVER ADDED \($c | name)  \($c.ports[0] | "\(.host):\(.port) \(.proto)")  (the report names it, and it was not in the list; when nobody tests it: servers.sh del --type local --id \($c.id))"'
    done <<<"$others"
    [ "$added" -eq 0 ] || start_check ;;
cleanup)
    lane="$(jq -r '.lane // ""' <<<"$CHANGE")"
    [ -n "$lane" ] || [ "$prune" -eq 1 ] || usage "servers.sh cleanup --repo R --lane L | --prune-dead"
    if [ -n "$lane" ] && [ -z "$repo" ]; then
        here; repo="$(jq -r .repo <<<"$CWD")"
        [ -n "$repo" ] || die "--repo: the current folder is in no git repository" 2
        put repo "$repo"
    fi
    [ -e "$FILE" ] || exit 0
    read_doc
    if [ -n "$lane" ]; then
        over='[]' rc=0
        while IFS=$'\t' read -r p id i; do
            live=0; ! runs "$p" "$i" || live=1
            stop_server "$p" "$i"
            case $? in
                0) [ "$live" -eq 0 ] || echo "STOPPED local - $id" ;;
                2) echo "NOT STOPPED local - $id: its process $p is not known for sure, or this command runs under it" ;;
                *) echo "NOT STOPPED local - $id: its process $p still runs" >&2; rc=1; continue ;;
            esac
            over="$(jq -c --argjson p "$p" --arg i "$i" '. + [[$p, $i]]' <<<"$over")"
        done < <(jq -r --argjson c "$CHANGE" '.servers[] | select(.type == "local" and .repo == $c.repo and .lane == $c.lane and .pid != null) | [.pid, .id, .pid_ident] | @tsv' <<<"$DOC")
        # an entry whose process still runs stays, also one that came meanwhile
        change 'def goes: .type == "local" and .repo == $c.repo and .lane == $c.lane and (.pid == null or ([.pid, .pid_ident] as $p | any($over[]; . == $p)));
            {said: [.servers[] | select(goes) | "REMOVED \(name)"], doc: (.servers |= map(select(goes | not)))}' --input over "$over"
        read_doc
    fi
    sweep
    exit "${rc:-0}" ;;
lane-closed | lane-renamed)
    lane="$(jq -r '.lane // ""' <<<"$CHANGE")"
    [ -n "$repo" ] && [ -n "$lane" ] || usage "$USAGE"
    [ -e "$FILE" ] || exit 0
    if [ "$cmd" = lane-closed ]; then
        change 'def goes: .type == "local" and .repo == $c.repo and .lane == $c.lane;
            {said: [.servers[] | select(goes) | "REMOVED \(name)"], doc: (.servers |= map(select(goes | not)))}'
    else
        [ -n "$to" ] || usage "$USAGE"
        change '{said: [], doc: (.servers |= map(if .repo == $c.repo and .lane == $c.lane then .lane = $to else . end))}' --arg to "$to"
    fi ;;
esac
