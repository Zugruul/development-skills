#!/usr/bin/env bash
# src/coalesce.sh -- sourced by signal.sh and notify.sh; not run by itself.
# coalesce NAME CMD...: event-driven work runs at most once at a time, with at most one run
# pending, per NAME. A caller writes the `again` flag, then tries the lock (mkdir): the holder runs
# CMD while the flag is there; any other caller leaves at once, its event folded into the pending
# run. So a burst of Herdr events starts one chain, not one per event, and no event is lost (the
# same order as src/ticklock.sh). A lock is stale by lock_reap (src/lockid.sh: its pid is dead or
# names another process, or it has no pid for 2 min, one remover by the .reap guard), or when its
# live holder has run for more than HERDR_GRAPH_COALESCE_MAX seconds (600) by its own clock (ps
# etime, so a jump of the wall clock after a sleep takes no live holder): a live holder that hangs
# blocks no later event past that age. A holder releases only a lock that still names its pid, so
# a hung holder that wakes after a takeover leaves the new holder's lock alone.
# Folder: <state>/herdr-graph/coalesce/NAME.{run,again}; the lock holds `pid` and `since` (epoch s).
# shellcheck source-path=SCRIPTDIR source=testguard.sh
. "$(dirname "${BASH_SOURCE[0]}")/testguard.sh"
# shellcheck source=lockid.sh
. "$(dirname "${BASH_SOURCE[0]}")/lockid.sh"
coalesce() { # name cmd...
    local dir name="$1" lock flag pid me max
    shift
    dir="${XDG_STATE_HOME:-$HOME/.local/state}/herdr-graph/coalesce"
    mkdir -p "$dir" || { "$@"; return; }
    lock="$dir/${name//[^A-Za-z0-9_.-]/_}.run" flag="$dir/${name//[^A-Za-z0-9_.-]/_}.again"
    max="${HERDR_GRAPH_COALESCE_MAX:-600}"
    case "$max" in '' | *[!0-9]*) max=600 ;; esac
    self_pid; me="$SELF_PID"
    : >"$flag"
    while :; do
        if ! mkdir "$lock" 2>/dev/null; then
            lock_reap "$lock" "$max" && continue
            return 0
        fi
        lock_pid_write "$lock" "$me"
        date +%s >"$lock/since"
        while [ -e "$flag" ]; do
            rm -f "$flag"
            "$@"
        done
        # taken over while CMD ran (past the maximum age): that holder runs the pending flag
        [ "$(cat "$lock/pid" 2>/dev/null)" = "$me" ] || return 0
        rm -f "$lock/ident" "$lock/pid" "$lock/since"
        rmdir "$lock" 2>/dev/null
        # a caller that came between the last check and the release: its run is ours to make
        [ -e "$flag" ] || return 0
    done
}
