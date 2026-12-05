#!/usr/bin/env bash
# src/proc.sh -- process helpers, sourced: kill_tree and run_limit, a watchdog that needs no
# timeout(1) (macOS has none). Bash 3.2.

# kill_tree PID: stop a process and every process under it: its children from pgrep -P, else (Git
# Bash, a minimal Linux without procps) from one `ps -A -o pid=,ppid=` read
kill_tree() {
    local c
    if command -v pgrep >/dev/null 2>&1; then
        for c in $(pgrep -P "$1" 2>/dev/null); do kill_tree "$c"; done
        kill "$1" 2>/dev/null
        return 0
    fi
    # the whole tree from one process list, collected before any process is stopped
    for c in $(ps -A -o pid=,ppid= 2>/dev/null | awk -v top="$1" '
        { kid[$2] = kid[$2] " " $1 }
        END { n = split(top, q, " "); out = ""
              while (n > 0) { p = q[n]; n--; out = out " " p; m = split(kid[p], k, " "); for (i = 1; i <= m; i++) { n++; q[n] = k[i] } }
              print out }'); do
        kill "$c" 2>/dev/null
    done
    kill "$1" 2>/dev/null
    return 0
}

# run_limit SECONDS CMD...: run CMD (a command or a shell function) with its own exit code, for at
# most SECONDS (a whole number; 0 or not a number: 60). Past it, CMD and every process under it are
# stopped and the exit code is 124, as timeout(1) gives. The watchdog is a background subshell that
# sleeps; the caller's stdin, stdout and stderr go to CMD.
run_limit() {
    local lim="$1" pid dog rc drc
    shift
    case "$lim" in '' | *[!0-9]* | 0) lim=60 ;; esac
    "$@" &
    pid=$!
    # exit 9 only when the sleep ran out and the watchdog stopped CMD: a watchdog stopped by the
    # caller exits by its signal. Its stderr goes nowhere: a stopped sleep is reported there
    # ("Terminated") when the subshell runs between kill_tree's two kills
    ( sleep "$lim" && kill_tree "$pid" && exit 9 ) 2>/dev/null &
    dog=$!
    wait "$pid"; rc=$?
    kill_tree "$dog"
    wait "$dog" 2>/dev/null; drc=$?
    [ "$drc" -ne 9 ] || rc=124
    return "$rc"
}
