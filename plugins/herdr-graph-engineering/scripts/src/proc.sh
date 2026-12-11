#!/usr/bin/env bash
# src/proc.sh -- process helpers, sourced: kill_tree, run_limit (a watchdog that needs no
# timeout(1): macOS has none), run_group_limit and git_limit. Bash 3.2.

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
# sleeps; the caller's stdin, stdout and stderr go to CMD. It sleeps in steps of at most 5 s and ends,
# with CMD stopped, once the caller's shell ($$) is gone: an engine loop stopped during a tick left its
# watchdog (a copy of the loop's shell, "bash engine.sh loop") in a 630 s sleep with no parent (F36).
run_limit() {
    local lim="$1" pid dog rc drc top=$$
    shift
    case "$lim" in '' | *[!0-9]* | 0) lim=60 ;; esac
    "$@" &
    pid=$!
    # exit 9 only when the sleep ran out and the watchdog stopped CMD: a watchdog stopped by the
    # caller exits 0 by its TERM trap. Its stderr goes nowhere: a stopped sleep is reported there
    # ("Terminated") when the subshell runs between kill_tree's two kills. The trap stops its current
    # sleep ($! is set before a trap can run): a TERM that came while it started its next sleep, after
    # kill_tree or stop_loops listed its children, left that sleep with no parent (LEFTOVER sleep 5)
    (
        : &
        # $! is now this subshell's own (it was CMD's), so a TERM before the first sleep spares CMD
        trap 'kill $! 2>/dev/null; exit 0' TERM
        w=0
        while [ "$w" -lt "$lim" ]; do
            s=$((lim - w)); [ "$s" -le 5 ] || s=5
            sleep "$s" &
            wait $!
            w=$((w + s))
            kill -0 "$top" 2>/dev/null || { kill_tree "$pid"; exit 0; }
        done
        kill_tree "$pid" && exit 9
    ) 2>/dev/null &
    dog=$!
    # the caller's EXIT trap may stop both at once (engine.sh loop does: run_limit_stop)
    RUN_LIMIT_KIDS="$pid $dog"
    wait "$pid"; rc=$?
    RUN_LIMIT_KIDS=""
    # the watchdog's TERM trap stops its sleep: one kill, no pgrep for a command that ended in time
    kill "$dog" 2>/dev/null
    wait "$dog" 2>/dev/null; drc=$?
    [ "$drc" -ne 9 ] || rc=124
    return "$rc"
}

# run_limit_stop: stops the command and the watchdog of a run_limit still running (an EXIT trap)
run_limit_stop() {
    local k
    for k in ${RUN_LIMIT_KIDS:-}; do kill_tree "$k"; done
    RUN_LIMIT_KIDS=""
    return 0
}

# group_stop PID: stop the process group PID leads, and every process under PID: kill_tree first,
# while the tree is whole, then TERM to the group (a child whose parent ended is re-parented to PID 1
# and leaves the tree, never the group), then KILL to what is left of the group after 2 s
group_stop() {
    local i=0
    kill_tree "$1"
    kill -TERM -- "-$1" 2>/dev/null || return 0
    while kill -0 -- "-$1" 2>/dev/null && [ "$i" -lt 20 ]; do sleep 0.1; i=$((i + 1)); done
    kill -KILL -- "-$1" 2>/dev/null
    return 0
}

# run_group_limit SECONDS CMD...: as run_limit, but CMD runs in a process group of its own (set -m)
# with stdin from /dev/null, and past SECONDS the whole group is stopped (group_stop): a child CMD
# leaves behind (git fetch's rev-list connectivity check, re-parented to PID 1 when git is killed)
# stops too. Past the limit it prints "TIMEOUT: CMD ran over SECONDS s; ..." on stderr and returns 124.
run_group_limit() {
    local lim="$1" pid dog rc drc top=$$ m=""
    shift
    case "$lim" in '' | *[!0-9]* | 0) lim=60 ;; esac
    case "$-" in *m*) m=1 ;; esac
    set -m
    "$@" </dev/null &
    pid=$!
    [ -n "$m" ] || set +m
    (
        : &
        trap 'kill $! 2>/dev/null; exit 0' TERM
        w=0
        while [ "$w" -lt "$lim" ]; do
            s=$((lim - w)); [ "$s" -le 5 ] || s=5
            sleep "$s" &
            wait $!
            w=$((w + s))
            kill -0 "$top" 2>/dev/null || { group_stop "$pid"; exit 0; }
        done
        # CMD ends at group_stop's first kill and the caller then stops this watchdog: it must still
        # stop the rest of the group and exit 9, so the caller's TERM is ignored from here on
        trap '' TERM
        group_stop "$pid"
        exit 9
    ) 2>/dev/null &
    dog=$!
    RUN_LIMIT_KIDS="$pid $dog"
    # a job started under job control is reported when stopped ("Terminated"): not the caller's output
    wait "$pid" 2>/dev/null; rc=$?
    RUN_LIMIT_KIDS=""
    kill_tree "$dog"
    wait "$dog" 2>/dev/null; drc=$?
    if [ "$drc" -eq 9 ]; then
        rc=124
        printf 'TIMEOUT: %s ran over %s s; it and every process it started were stopped\n' "$*" "$lim" >&2
    fi
    return "$rc"
}

# git_limit ARGS...: git ARGS for at most HERDR_GRAPH_GIT_LIMIT s (300), its process group stopped
# past it (run_group_limit), with no auto maintenance or auto gc (in a large partial clone they
# lazily fetch for hours and hold gc.pid; the user's own maintenance stays theirs) and no terminal
# prompt (a process group in the background cannot answer one). For every git fetch, pull, ls-remote
# and worktree add or remove the scripts run. git_limit_s SECONDS ARGS...: the same with its own limit.
git_limit_s() {
    local lim="$1"
    shift
    run_group_limit "$lim" env GIT_TERMINAL_PROMPT=0 git -c maintenance.auto=false -c gc.auto=0 "$@"
}
git_limit() { git_limit_s "${HERDR_GRAPH_GIT_LIMIT:-300}" "$@"; }
