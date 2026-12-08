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
# coalesce --gap S NAME CMD... (whole seconds, default 0): at least S seconds between the end of
# one run of NAME and the start of the next, whichever process holds the lock (NAME.last holds the
# end of the last run, epoch s). The holder waits with the lock held, so every event of the wait folds into that one
# run: a steady stream of events runs CMD once per gap, not back to back. A last time in the future
# (a wall-clock jump) waits no more than S. The gap is an argument, never an exported variable, so no
# command below CMD inherits it.
# Folder: <state>/herdr-graph/coalesce/NAME.{run,again,last}; the lock holds `pid` and `since` (epoch s).
# shellcheck source-path=SCRIPTDIR source=testguard.sh
. "${BASH_SOURCE[0]%/*}/testguard.sh"
# shellcheck source=lockid.sh
. "${BASH_SOURCE[0]%/*}/lockid.sh"
coalesce() { # [--gap S] name cmd...
    local dir name lock flag pid me max gap=0 last="" p
    if [ "$1" = --gap ]; then gap="$2"; shift 2; fi
    name="$1"
    shift
    dir="${XDG_STATE_HOME:-$HOME/.local/state}/herdr-graph/coalesce"
    mkdir -p "$dir" || { "$@"; return; }
    lock="$dir/${name//[^A-Za-z0-9_.-]/_}.run" flag="$dir/${name//[^A-Za-z0-9_.-]/_}.again" last="$dir/${name//[^A-Za-z0-9_.-]/_}.last"
    max="${HERDR_GRAPH_COALESCE_MAX:-600}"
    case "$max" in '' | *[!0-9]*) max=600 ;; esac
    case "$gap" in "" | *[!0-9]*) gap=0 ;; esac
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
            coalesce_wait "$last" "$gap"
            # taken over during the run or the wait (past the maximum age): that holder runs on
            p=""; { read -r p <"$lock/pid"; } 2>/dev/null
            [ "$p" = "$me" ] || return 0
            rm -f "$flag"
            "$@"
            [ "$gap" -eq 0 ] || date +%s >"$last" 2>/dev/null
        done
        # taken over while CMD ran (past the maximum age): that holder runs the pending flag
        [ "$(cat "$lock/pid" 2>/dev/null)" = "$me" ] || return 0
        rm -f "$lock/ident" "$lock/pid" "$lock/since"
        rmdir "$lock" 2>/dev/null
        # a caller that came between the last check and the release: its run is ours to make
        [ -e "$flag" ] || return 0
    done
}

# coalesce_wait LAST GAP: sleep until GAP seconds after the time in LAST (at most GAP; none when GAP
# is 0 or LAST is missing). Builtins and one date. LAST and now are whole seconds, cut down: the
# run really ended up to 1 s after LAST, and now is up to 1 s later than it reads, so the wait is
# one second more than the difference (else the real gap could be almost 1 s short of GAP). A LAST
# in the future (a wall-clock jump) waits GAP.
coalesce_wait() {
    local t="" w now
    [ "$2" -gt 0 ] || return 0
    { read -r t <"$1"; } 2>/dev/null
    case "$t" in '' | *[!0-9]*) return 0 ;; esac
    now="$(date +%s)"
    if [ "$t" -gt "$now" ]; then w="$2"; else w=$((t + $2 + 1 - now)); fi
    [ "$w" -le 0 ] || sleep "$w"
}
