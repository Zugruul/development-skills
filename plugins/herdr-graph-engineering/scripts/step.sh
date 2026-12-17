#!/usr/bin/env bash
# shellcheck source-path=SCRIPTDIR
# step.sh -- the generic step node (references/steps.md): its conditions, the user step's window,
# the snapshot preset, a command step's run, and the engine's per-tick work on running steps.
# Usage:
#   step.sh cond --json COND [--dir D]          a condition (until, check): exit 0 met, 1 not met; prints
#                                               MET <what> or NOT MET <what>. Forms (one per condition):
#                                               {file: P, size_min: BYTES, sha256: HEX}, {port: N | "host:port"},
#                                               {process_gone: NAME | PID}, {cmd: C, shell: bash|powershell},
#                                               {json: P, key: a.b, equals: V}. Paths are relative to D.
#                                               A cmd or port condition has a time limit,
#                                               HERDR_GRAPH_COND_TIMEOUT seconds (10): past it, NOT MET.
#   step.sh open --what X [--dir D]             opens a URL, a file or a folder for the user (wslview,
#                                               explorer.exe, open, xdg-open; HERDR_GRAPH_OPENER overrides),
#                                               or starts a program line detached in D; prints OPENED X
#   step.sh snapshot before|after [--dir D] -- PATH...   before: hashes every file under the paths
#                                               (<lane dir>/snapshots/<lane>.tsv; files over
#                                               HERDR_GRAPH_SNAPSHOT_HASH_MAX bytes, 512 MiB, by size and
#                                               time); after: prints and writes the added, removed and
#                                               changed files (<lane dir>/reports/<lane>-snapshot.md). Run
#                                               by a command step (GRAPH_REPO, GRAPH_LANE from gate.sh).
#   step.sh view --file GRAPH.yaml              a written graph (the task survey's): checked as lane.sh graph checks it
#                                               (PROBLEM lines, exit 6), then its chain (name and mode of each step) and a
#                                               mermaid block
#   step.sh run --repo R --lane L --node N      runs a command step (what gate.sh runs for it): cmd in
#                                               the step folder with its shell, within its timeout
#                                               (past it: STEP N: timed out after S s, exit 124)
#   step.sh dir --repo R --lane L               the step folder: the lane's target input, else its
#                                               checkout, else the repository
#   step.sh tick --repo R --lane L              the engine's step work in a tick: a running wait step
#                                               whose until is met is done (past its timeout, 3600 s by
#                                               default, it failed); a running user step whose question
#                                               the user answered is done (done, yes, ok) or failed; a
#                                               step done with pass whose check is not recorded for its
#                                               run gets it (lane.sh checked). Prints DID lines.
# Exit codes: 0 ok (cond: met), 1 not met or failed, 2 usage, 6 no such lane or node.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=src/common.sh
. "$HERE/src/common.sh"
# the storage epoch fence: act on nothing in a storage this release does not know (src/epoch.sh)
epoch_guard

USAGE="step.sh cond --json COND [--dir D] | open --what X [--dir D] | snapshot before|after [--dir D] -- PATH... | view --file GRAPH.yaml | run|dir|tick --repo R --lane L [--node N]"
sub="${1:-}"; [ -n "$sub" ] || usage "$USAGE"; shift
json="" dir="" what="" repo="" lane="" node="" phase="" gfile="" paths=()
if [ "$sub" = snapshot ]; then phase="${1:-}"; shift || true; fi
while [ $# -gt 0 ]; do
    case "$1" in
        --json) need_value "$1" $#; json="$2"; shift 2 ;;
        --file) need_value "$1" $#; gfile="$2"; shift 2 ;;
        --dir) need_value "$1" $#; dir="$2"; shift 2 ;;
        --what) need_value "$1" $#; what="$2"; shift 2 ;;
        --repo) need_value "$1" $#; repo="$2"; shift 2 ;;
        --lane) need_value "$1" $#; lane="$2"; shift 2 ;;
        --node) need_value "$1" $#; node="$2"; shift 2 ;;
        --) shift; paths=("$@"); break ;;
        *) usage "$USAGE" ;;
    esac
done
require_tools jq

lane_json() { # -> the lane file as JSON (repo, lane set)
    local f
    f="$(lane_file "$repo" "$lane")"
    [ -f "$f" ] || die "NO LANE: $lane" 6
    read_json "$f"
}

# the step folder of a lane JSON: its target input, else its owned checkout, else the repository
step_dir_of() {
    local t
    t="$(jq -r '(.inputs.target // "") | select(. != "none")' <<<"$1")"
    [ -n "$t" ] && [ -d "$t" ] && { printf '%s\n' "$t"; return 0; }
    t="$(jq -r '[(.owned // [])[] | select(.status == "owned" and (.kind == "worktree" or .kind == "workspace") and (.path // "") != "" and (.extra | not))][-1].path // ""' <<<"$1")"
    [ -n "$t" ] && [ -d "$t" ] && { printf '%s\n' "$t"; return 0; }
    printf '%s\n' "$repo"
}

sha256_of() { # file -> its sha256
    if command -v sha256sum >/dev/null 2>&1; then sha256sum "$1" | cut -d' ' -f1
    else shasum -a 256 "$1" | cut -d' ' -f1; fi
}

size_of() { wc -c <"$1" | tr -d ' '; }

mtime_of() { stat -c %Y "$1" 2>/dev/null || stat -f %m "$1" 2>/dev/null || echo 0; }

shell_run() { # shell command: runs it, bash or powershell (pwsh, else powershell.exe)
    case "$1" in
        powershell)
            local ps
            ps="$(command -v pwsh || command -v powershell.exe || command -v powershell || true)"
            [ -n "$ps" ] || { echo "no PowerShell (pwsh or powershell.exe) on PATH"; return 127; }
            "$ps" -NoProfile -NonInteractive -Command "$2" ;;
        *) bash -c "$2" ;;
    esac
}

# run_limited SECS CMD...: runs the command within SECS seconds. Past them its whole process group
# is stopped (TERM, then KILL after 1 s) and the exit is 124. Portable: it needs no timeout command
# (a stock macOS has none). The command runs in a process group of its own (set -m), so a shell
# line stops with every process it started.
run_limited() {
    local to="$1"
    shift
    (
        set -m
        "$@" &
        pid=$! i=0 lim=$((to * 10))
        while kill -0 "$pid" 2>/dev/null; do
            if [ "$i" -ge "$lim" ]; then
                kill -TERM -- "-$pid" 2>/dev/null || kill -TERM "$pid" 2>/dev/null
                sleep 1
                kill -KILL -- "-$pid" 2>/dev/null
                wait "$pid" 2>/dev/null
                exit 124
            fi
            sleep 0.1
            i=$((i + 1))
        done
        wait "$pid"
    )
}

# the time limit of one condition (cmd, port): a condition runs inside the engine tick, so it must be quick
cond_limit() {
    case "${HERDR_GRAPH_COND_TIMEOUT:-}" in "" | *[!0-9]* | 0) echo 10 ;; *) echo "$HERDR_GRAPH_COND_TIMEOUT" ;; esac
}

# cond_check COND-JSON DIR -> exit 0 met; prints MET/NOT MET with what
cond_check() {
    local c="$1" d="$2" p v k e host port pid name short pn sh lim
    lim="$(cond_limit)"
    cd "$d" 2>/dev/null || { echo "NOT MET folder $d does not exist"; return 1; }
    if p="$(jq -er '.file // empty' <<<"$c")"; then
        [ -f "$p" ] || { echo "NOT MET file $p does not exist"; return 1; }
        if v="$(jq -er '.size_min // empty' <<<"$c")" && [ "$(size_of "$p")" -lt "${v%.*}" ]; then
            echo "NOT MET file $p has $(size_of "$p") bytes, less than $v"; return 1
        fi
        if v="$(jq -er '.sha256 // empty' <<<"$c")" && [ "$(sha256_of "$p" | tr 'A-F' 'a-f')" != "$(tr 'A-F' 'a-f' <<<"$v")" ]; then
            echo "NOT MET file $p has another sha256"; return 1
        fi
        echo "MET file $p"; return 0
    elif p="$(jq -er '.json // empty' <<<"$c")"; then
        k="$(jq -r '.key' <<<"$c")" e="$(jq -r '.equals | tostring' <<<"$c")"
        [ -f "$p" ] || { echo "NOT MET file $p does not exist"; return 1; }
        v="$(jq -r --arg k "$k" 'getpath($k | split(".")) | if type == "string" then . else tojson end' "$p" 2>/dev/null)" ||
            { echo "NOT MET $p is not JSON"; return 1; }
        [ "$v" = "$e" ] || { echo "NOT MET $p: $k is ${v:-missing}, not $e"; return 1; }
        echo "MET $p: $k is $e"; return 0
    elif v="$(jq -er '.port // empty | tostring' <<<"$c")"; then
        host=127.0.0.1 port="$v"
        case "$v" in *:*) host="${v%:*}" port="${v##*:}" ;; esac
        # shellcheck disable=SC2016  # $1 and $2 are the inner shell's
        run_limited "$lim" bash -c 'exec 3<>"/dev/tcp/$1/$2"' _ "$host" "$port" 2>/dev/null </dev/null
        case $? in
            0) echo "MET port $host:$port answers"; return 0 ;;
            124) echo "NOT MET port $host:$port took more than $lim s to answer"; return 1 ;;
        esac
        echo "NOT MET port $host:$port does not answer"; return 1
    elif v="$(jq -er '.process_gone // empty | tostring' <<<"$c")"; then
        case "$v" in
            *[!0-9]*) name="$v"
                # the system keeps a process name cut to 15 characters (Linux comm); macOS's pgrep
                # matches the full name on recent systems (up to 32 characters) and the 16 of p_comm
                # on older ones, and pgrep -x matches nothing for a longer pattern: each form is tried
                short="$name"
                if [ "$(uname -s)" = Darwin ]; then short="${name:0:16}"; else short="${name:0:15}"; fi
                # shellcheck disable=SC2009  # no pgrep here: ps is the fallback
                if command -v pgrep >/dev/null 2>&1; then
                    for pn in "$name" "${name:0:32}" "$short"; do
                        pgrep -x "$pn" >/dev/null 2>&1 && { echo "NOT MET process $name runs"; return 1; }
                    done
                elif ps -A -o comm= 2>/dev/null | awk -v a="$name" -v b="$short" '{ sub(/.*\//, "") } $0 == a || $0 == b { f = 1 } END { exit !f }'; then
                    echo "NOT MET process $name runs"; return 1
                fi
                echo "MET process $name is gone"; return 0 ;;
            *) pid="$v"
                kill -0 "$pid" 2>/dev/null && { echo "NOT MET process $pid runs"; return 1; }
                echo "MET process $pid is gone"; return 0 ;;
        esac
    elif v="$(jq -er '.cmd // empty' <<<"$c")"; then
        sh="$(jq -r '.shell // "bash"' <<<"$c")"
        run_limited "$lim" shell_run "$sh" "$v" >/dev/null 2>&1 </dev/null
        case $? in
            0) echo "MET command exits 0: $v"; return 0 ;;
            124) echo "NOT MET command took more than $lim s: $v"; return 1 ;;
        esac
        echo "NOT MET command fails: $v"; return 1
    fi
    echo "NOT MET unknown condition: $c"; return 1
}

cond_text() { # COND-JSON -> one line for a person
    jq -r 'if .file then "file \(.file)" + (if .size_min then " of at least \(.size_min) bytes" else "" end) + (if .sha256 then " with its sha256" else "" end)
        elif .json then "\(.json): \(.key) = \(.equals)" elif .port then "port \(.port) answers"
        elif .process_gone then "process \(.process_gone) is gone" elif .cmd then "command exits 0: \(.cmd)" else tojson end' <<<"$1"
}

# snapshot lines of the paths: sha256 (or size:mtime above the hash limit) TAB size TAB path
snap_lines() {
    local p f max="${HERDR_GRAPH_SNAPSHOT_HASH_MAX:-536870912}" s
    for p in "$@"; do
        [ -e "$p" ] || continue
        find "$p" -type f 2>/dev/null
    done | LC_ALL=C sort -u | while IFS= read -r f; do
        s="$(size_of "$f")"
        if [ "$s" -gt "$max" ]; then printf 'size:%s:%s\t%s\t%s\n' "$s" "$(mtime_of "$f")" "$s" "$f"
        else printf '%s\t%s\t%s\n' "$(sha256_of "$f")" "$s" "$f"; fi
    done
}

case "$sub" in
cond)
    [ -n "$json" ] || usage "$USAGE"
    jq -e 'type == "object"' >/dev/null 2>&1 <<<"$json" || die "--json must be a condition map" 2
    cond_check "$json" "${dir:-$(pwd)}" ;;
open)
    [ -n "$what" ] || usage "$USAGE"
    d="${dir:-$(pwd)}"
    open_guard "$what" || die "NOT OPENED: $OPEN_WHY" 1
    if [ -n "${HERDR_GRAPH_OPENER:-}" ]; then ( cd "$d" 2>/dev/null || exit 1; $HERDR_GRAPH_OPENER "$what" ) >/dev/null 2>&1 </dev/null &
    elif [[ "$what" =~ ^https?:// ]] || [ -e "$what" ] || [ -e "$d/$what" ]; then
        # never the system opener under the tests (src/common.sh open_in_browser): HERDR_GRAPH_OPENER there
        if [ -n "${HERDR_GRAPH_TEST_RUN:-}" ]; then
            printf 'REAL OPENER refused under the tests: %s\n' "$what" >>"${HERDR_GRAPH_REAL_OPENER_LOG:-/dev/null}" 2>/dev/null
            die "NOT OPENED: no real opener under the tests (set HERDR_GRAPH_OPENER)" 1
        fi
        if command -v wslview >/dev/null 2>&1; then opener=wslview
        elif command -v explorer.exe >/dev/null 2>&1; then opener=explorer.exe
        elif [ "$(uname -s)" = Darwin ]; then opener=open
        elif command -v xdg-open >/dev/null 2>&1; then opener=xdg-open
        else die "NOT OPENED: no opener (wslview, explorer.exe, open, xdg-open) for $what" 1; fi
        ( cd "$d" 2>/dev/null || exit 1; nohup "$opener" "$what" ) >/dev/null 2>&1 </dev/null &
    else
        # a program line: started detached in the step folder; it stays open for the user
        ( cd "$d" 2>/dev/null || exit 1; nohup bash -c "$what" ) >/dev/null 2>&1 </dev/null &
    fi
    printf 'OPENED %s\n' "$what" ;;
snapshot)
    case "$phase" in before | after) ;; *) usage "$USAGE" ;; esac
    [ "${#paths[@]}" -gt 0 ] || usage "$USAGE"
    repo="${repo:-${GRAPH_REPO:-}}" lane="${lane:-${GRAPH_LANE:-}}"
    [ -n "$repo" ] && [ -n "$lane" ] || die "snapshot needs the lane: run it from a command step (GRAPH_REPO, GRAPH_LANE) or pass --repo and --lane" 2
    ld="$(lane_dir "$repo")" || die "no lane folder for $repo" 6
    cd "${dir:-$(pwd)}" 2>/dev/null || die "no such folder: $dir" 2
    mkdir -p "$ld/snapshots" "$ld/reports"
    sf="$ld/snapshots/$lane.tsv"
    if [ "$phase" = before ]; then
        snap_lines ${paths[@]+"${paths[@]}"} >"$sf.tmp" && mv "$sf.tmp" "$sf"
        printf 'SNAPSHOT before: %s files under %s (%s)\n' "$(wc -l <"$sf" | tr -d ' ')" "${paths[*]}" "$sf"
        exit 0
    fi
    [ -f "$sf" ] || die "NO SNAPSHOT: no before snapshot of lane $lane ($sf): a snapshot-before step runs first" 6
    now_lines="$(snap_lines ${paths[@]+"${paths[@]}"})"
    rf="$ld/reports/$lane-snapshot.md"
    added="$(LC_ALL=C comm -13 <(cut -f3 "$sf" | LC_ALL=C sort) <(cut -f3 <<<"$now_lines" | sed '/^$/d' | LC_ALL=C sort))"
    removed="$(LC_ALL=C comm -23 <(cut -f3 "$sf" | LC_ALL=C sort) <(cut -f3 <<<"$now_lines" | sed '/^$/d' | LC_ALL=C sort))"
    changed="$(LC_ALL=C join -t "$(printf '\t')" -j 1 -o 1.2,2.2,0 <(awk -F'\t' '{print $3"\t"$1}' "$sf" | LC_ALL=C sort) \
        <(awk -F'\t' 'NF {print $3"\t"$1}' <<<"$now_lines" | LC_ALL=C sort) | awk -F'\t' '$1 != $2 {print $3}')"
    {
        printf '# Snapshot of lane %s\n\nPaths: %s\n\n' "$lane" "${paths[*]}"
        for part in added removed changed; do
            printf '## %s\n' "$part"
            list="${!part}"
            if [ -n "$list" ]; then printf '%s\n' "$list" | sed 's/^/- /'; else echo "- none"; fi
            echo
        done
    } >"$rf"
    printf 'SNAPSHOT after: %s added, %s removed, %s changed (%s)\n' "$(grep -c . <<<"$added")" "$(grep -c . <<<"$removed")" "$(grep -c . <<<"$changed")" "$rf"
    [ -z "$added" ] || printf '%s\n' "$added" | sed 's/^/ADDED /'
    [ -z "$removed" ] || printf '%s\n' "$removed" | sed 's/^/REMOVED /'
    [ -z "$changed" ] || printf '%s\n' "$changed" | sed 's/^/CHANGED /'
    exit 0 ;;
view)
    # a written graph file (the task survey's): checked as lane.sh graph checks it, then its view
    [ -n "$gfile" ] || usage "$USAGE"
    [ -f "$gfile" ] || die "NO FILE: $gfile" 2
    # shellcheck source=src/pattern.sh
    . "$HERE/src/pattern.sh"
    g="$(yq -o=json '.' "$gfile" 2>/dev/null)" || g=""
    jq -e '(.nodes | type) == "object" and (.nodes | length) > 0' >/dev/null 2>&1 <<<"$g" || die "PROBLEM: $gfile is no YAML map with nodes" 6
    pat="$(jq -c '{when: "A task lane'"'"'s written graph.", inputs: (["idea"] + [.. | strings | scan("\\{([a-z_]+)\\}") | .[0]] | unique), nodes: .nodes, done: ["report"]}' <<<"$g")"
    problems="$( { jq -r '.nodes | to_entries[] | select((.value | type) != "object" or ((.value | has("run")) or (.value | has("preset")) | not))
        | "node \(.key): a written graph has only step nodes (run or preset)"' <<<"$g"; jq -r "$ROOT_PROBLEM_JQ" <<<"$g"; pattern_problems "$pat" "${repo:-$(pwd)}"; } | sed '/^$/d')"
    [ -z "$problems" ] || die "$(printf '%s\n' "$problems" | sed 's/^/PROBLEM: /')" 6
    jq -r '.nodes | to_entries | map("\(.key) (\(.value.run // "command"))") | join(" -> ")' <<<"$g"
    echo
    echo '```mermaid'
    echo 'graph LR'
    jq -r '.nodes | to_entries[] | .key as $k | (.value.run // "command") as $m
        | "  \($k | gsub("-"; "_"))[\"\($k) (\($m))\"]",
          (if ((.value.needs // []) | length) == 0 then "  approve --> \($k | gsub("-"; "_"))" else (.value.needs[] | "  \(gsub("-"; "_")) --> \($k | gsub("-"; "_"))") end),
          (if .value.retry then "  \($k | gsub("-"; "_")) -. retry .-> \(.value.retry.to | gsub("-"; "_"))" else empty end)' <<<"$g"
    echo '```' ;;

dir)
    [ -n "$repo" ] && [ -n "$lane" ] || usage "$USAGE"
    repo="$(cd "$repo" && pwd)" || die "no such directory: $repo" 2
    step_dir_of "$(lane_json)" ;;
run)
    [ -n "$repo" ] && [ -n "$lane" ] && [ -n "$node" ] || usage "$USAGE"
    repo="$(cd "$repo" && pwd)" || die "no such directory: $repo" 2
    lj="$(lane_json)"
    g="$(jq -c --arg n "$node" '.graph[$n] // empty' <<<"$lj")"
    [ -n "$g" ] && [ "$(jq -r '.run // ""' <<<"$g")" = command ] || die "NOT A COMMAND STEP: $node in lane $lane" 6
    d="$(step_dir_of "$lj")"
    cd "$d" || die "no such folder: $d" 1
    c="$(jq -r '.cmd' <<<"$g")" sh="$(jq -r '.shell // "bash"' <<<"$g")" to="$(jq -r '.timeout // ""' <<<"$g")"
    printf 'STEP %s: %s (%s, in %s)\n' "$node" "$c" "$sh" "$d"
    [ -n "$to" ] || { shell_run "$sh" "$c"; exit $?; }
    run_limited "$to" shell_run "$sh" "$c"
    rc=$?
    [ "$rc" -ne 124 ] || printf 'STEP %s: timed out after %s s\n' "$node" "$to"
    exit "$rc" ;;
tick)
    [ -n "$repo" ] && [ -n "$lane" ] || usage "$USAGE"
    repo="$(cd "$repo" && pwd)" || die "no such directory: $repo" 2
    lj="$(lane_json)"
    d="$(step_dir_of "$lj")"
    lsh() { bash "$HERE/lane.sh" "$@" --repo "$repo" --lane "$lane"; }
    nowsec="$(date +%s)"
    # running wait steps: until met, or past the timeout
    while IFS=$'\t' read -r n c to started; do
        [ -n "$n" ] || continue
        if out="$(cond_check "$c" "$d")"; then
            lsh node --node "$n" --status "done" --result pass --note "wait met: ${out#MET }" >/dev/null 2>&1 &&
                printf 'DID %s step %s done: %s\n' "$lane" "$n" "${out#MET }"
        elif [ $((nowsec - ${started:-$nowsec})) -ge "$to" ]; then
            lsh node --node "$n" --status failed --result fail --note "wait timed out after ${to}s: ${out#NOT MET }" >/dev/null 2>&1 &&
                printf 'DID %s step %s failed: timed out after %ss (%s)\n' "$lane" "$n" "$to" "${out#NOT MET }"
        fi
    done < <(jq -r '. as $l | .graph | to_entries[] | select(.value.run == "wait" and ($l.nodes[.key].status // "") == "running")
        | [.key, (.value.until | tojson), (.value.timeout // 3600 | tostring), (($l.nodes[.key].run // "") | split("-")[0])] | @tsv' <<<"$lj")
    # running user steps: the user answered their question
    while IFS=$'\t' read -r n a; do
        [ -n "$n" ] || continue
        if grep -qiE '^[[:space:]]*(done|yes|ok)\b' <<<"$a"; then
            lsh node --node "$n" --status "done" --result pass --note "the user said: $a" >/dev/null 2>&1 &&
                printf 'DID %s step %s done: the user said %s\n' "$lane" "$n" "$a"
        else
            lsh node --node "$n" --status failed --result fail --note "the user said: $a" >/dev/null 2>&1 &&
                printf 'DID %s step %s failed: the user said %s\n' "$lane" "$n" "$a"
        fi
    done < <(jq -r '. as $l | .graph | to_entries[] | select(.value.run == "user" and ($l.nodes[.key].status // "") == "running") | .key as $k
        | ([($l.questions // [])[] | select(.node == $k and (.source // "") == "step:\($k):\($l.nodes[$k].run // "")")] | last) as $q
        | select($q != null and $q.answer != null) | [$k, ($q.answer | tostring | gsub("[\t\n]"; " "))] | @tsv' <<<"$lj")
    # a step done with pass whose check is not recorded for its run
    lj="$(lane_json)"
    while IFS=$'\t' read -r n c; do
        [ -n "$n" ] || continue
        if out="$(cond_check "$c" "$d")"; then
            lsh checked --node "$n" --result pass --text "${out#MET }" >/dev/null 2>&1 && printf 'DID %s step %s check met: %s\n' "$lane" "$n" "${out#MET }"
        else
            lsh checked --node "$n" --result fail --text "${out#NOT MET }" >/dev/null 2>&1 && printf 'DID %s step %s check failed: %s\n' "$lane" "$n" "${out#NOT MET }"
        fi
    done < <(jq -r '. as $l | .graph | to_entries[] | select(.value.run != null and .value.check != null) | .key as $k | $l.nodes[$k] as $s
        | select(($s.status // "") == "done" and ($s.result // "pass") == "pass" and (($s.check // null) == null or $s.check.run != ($s.run // "")))
        | [$k, (.value.check | tojson)] | @tsv' <<<"$lj")
    exit 0 ;;
*) usage "$USAGE" ;;
esac
