#!/usr/bin/env bash
# src/coalesce.sh -- sourced by signal.sh and notify.sh; not run by itself.
# coalesce NAME CMD...: event-driven work runs at most once at a time, with at most one run
# pending, per NAME. A caller writes the `again` flag, then tries the lock (mkdir): the holder runs
# CMD while the flag is there; any other caller leaves at once, its event folded into the pending
# run. So a burst of Herdr events starts one chain, not one per event, and no event is lost (the
# same order as src/ticklock.sh). A lock whose pid is dead, or with no pid for 2 min, is stale.
# Folder: <state>/herdr-graph/coalesce/NAME.{run,again}.
coalesce() { # name cmd...
    local dir name="$1" lock flag pid
    shift
    dir="${XDG_STATE_HOME:-$HOME/.local/state}/herdr-graph/coalesce"
    mkdir -p "$dir" || { "$@"; return; }
    lock="$dir/${name//[^A-Za-z0-9_.-]/_}.run" flag="$dir/${name//[^A-Za-z0-9_.-]/_}.again"
    : >"$flag"
    while :; do
        if ! mkdir "$lock" 2>/dev/null; then
            pid="$(cat "$lock/pid" 2>/dev/null)"
            if { [ -n "$pid" ] && ! kill -0 "$pid" 2>/dev/null; } ||
                { [ -z "$pid" ] && [ -n "$(find "$lock" -maxdepth 0 -mmin +2 2>/dev/null)" ]; }; then
                rm -rf "$lock"
                continue
            fi
            return 0
        fi
        printf '%s\n' "${BASHPID:-$$}" >"$lock/pid"
        while [ -e "$flag" ]; do
            rm -f "$flag"
            "$@"
        done
        rm -f "$lock/pid"
        rmdir "$lock" 2>/dev/null
        # a caller that came between the last check and the release: its run is ours to make
        [ -e "$flag" ] || return 0
    done
}
