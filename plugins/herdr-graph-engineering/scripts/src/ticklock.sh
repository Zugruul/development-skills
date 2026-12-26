#!/usr/bin/env bash
# src/ticklock.sh -- sourced by engine.sh; not run by itself.
# One tick at a time per lane folder, and no event lost (plan E.9). Three steps:
#   tick_request DIR [LANE]
#                      a caller: write the `again` flag (with no LANE, a full request, also the full
#                      flag .tick-again-all; with a LANE, the flag names it, one line a request:
#                      tick_asked), then try to take the lock (mkdir). On
#                      success it writes its pid through a temporary file renamed to `pid` (a reader
#                      sees no pid file or a whole one) and returns 0: the caller runs the tick.
#                      On failure the stale rule runs, and it returns 1.
#   tick_run DIR [LANE]
#                      the holder, before it reads facts: removes the flag; only a full run (no
#                      LANE) removes the full flag. A lane-scoped holder that sees the full flag runs
#                      its next round without its lane (engine.sh tick), and a reader hands it off
#                      without its lane, so lane writes never starve the loop's full tick
#   tick_defer DIR [LANE]
#                      a holder that defers a lane act past the budget: the again flag, and with no
#                      LANE (a full run) the full flag too
#   tick_wait DIR S    a reader (engine.sh tick --wait): waits up to S seconds for the lock, with
#                      a mark (.tick-waiter.<pid>) so the holder hands the lock over; one waiter
#                      per folder (the .tick-wait slot): a second one returns 1 at once
#   tick_release DIR   a reader after its one run: releases the lock and never runs again; the
#                      flag left goes to a tick that does not wait
#   tick_finish DIR    the holder: releases the lock first (pid file, then the folder), then checks
#                      the flag; flag present and the lock taken again: returns 0 (run once more),
#                      else 1. While a live reader waits it returns 1: the reader runs next (its
#                      tick_run covers the flag), so event requests never starve it.
#                      A reader that leaves at its deadline, or does not take the lock within 1 s,
#                      hands it back: the holder takes it and runs the flagged request
# Why no event is lost: a caller writes the flag before it tries the lock, so either its mkdir
# succeeds, or a holder has the lock after the flag exists and sees it after its rmdir (unless a
# later run already removed it, and that run started after the event).
# Stale rule (lock_reap in src/common.sh, the same code as lock_in): a lock whose pid is dead is
# taken over; a lock folder with no pid file older than 2 min is stale (its holder died between
# mkdir and the rename). A live holder is logged: "tick lock held by <pid> since <time>".

tick_lock_dir() { printf '%s/.tick' "$1"; }

tick_take() { # dir: mkdir the lock and write the pid; 0 on success
    local l
    l="$(tick_lock_dir "$1")"
    lock_mkdir "$l" || return 1
    lock_pid_write "$l"
}

tick_request() { # dir [lane]
    local d="$1" l pid held=""
    mkdir -p "$d"
    # another reader waits already: this one may fold into a run that starts after this request (tick_wait).
    # The number of the last run is read here, before the flag: any later number started after the request,
    # also when this process is slow to reach its wait. No other reader: empty, so this reader runs itself
    TICK_REQ_GEN=""
    # shellcheck disable=SC2034  # engine.sh passes it to tick_wait
    [ ! -d "$d/.tick-wait" ] || TICK_REQ_GEN="$(tick_count "$d/.tick-gen")"
    # a full request (no lane) also writes the full flag, first: a lane-scoped holder that sees it
    # runs its next round without its lane, or hands it off without its lane (engine.sh tick)
    [ -n "${2:-}" ] || : >"$d/.tick-again-all"
    printf '%s\n' "${2:-}" >>"$d/.tick-again"
    tick_take "$d" && return 0
    l="$(tick_lock_dir "$d")"
    if lock_reap "$l"; then tick_take "$d" && return 0; fi
    pid="$(cat "$l/pid" 2>/dev/null)"
    # one line per holder, not one per request (.tick-held names the holder last logged); the log
    # keeps its last 1000 lines (log_trim)
    { read -r held <"$d/.tick-held"; } 2>/dev/null
    if [ "${pid:-?}" != "$held" ]; then
        printf '%s tick lock held by %s since %s\n' "$(now)" "${pid:-?}" "$(date -u -r "$l" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || echo '?')" >>"$d/loop.log" 2>/dev/null
        printf '%s\n' "${pid:-?}" >"$d/.tick-held" 2>/dev/null
        log_trim "$d/loop.log"
    fi
    return 1
}

# tick_wait DIR SECONDS [LANE] [G]: a reader that needs the current view waits for the holder (or the
# stale rule) and takes the lock itself; 0 when it holds the lock, 1 after SECONDS.
# At most one waiter per lane folder: the slot .tick-wait (mkdir, with the waiter's pid) is taken
# first. A slot whose pid is dead is taken over. A live waiter in it: this reader takes no lock and
# runs no tick; it waits for a run that started after its request (tick_run's number, .tick-gen) to
# end with its scope (a full run, or LANE's: .tick-done) and returns 2, so it still sees a fresh view.
# G is the run number at the request (tick_request's TICK_REQ_GEN), given when another reader waited then.
# Without it this reader takes the slot when it is free, whatever run is on: its caller reads the lines of
# its own run. The slot taken by another reader meanwhile: G is the number now.
# It takes the slot when the slot frees first. The again flag the caller's tick_request wrote is run
# by the waiter, whose tick_run comes after it.
tick_wait() {
    local d="$1" end=$((SECONDS + $2)) l mark slot rc=1 p g
    self_pid
    l="$(tick_lock_dir "$d")" mark="$1/.tick-waiter.$SELF_PID" slot="$1/.tick-wait"
    g="${4:-}"
    while :; do
        # a run that started after this request (its number past g) and served this scope (a full
        # run, or LANE's) has ended: the view is fresh
        [ -z "$g" ] || ! tick_served "$d/.tick-done" "$g" "${3:-}" || return 2
        # such a run is on: wait for its end; else take the slot when it is free
        if { [ -z "$g" ] || ! tick_served "$d/.tick-gen" "$g" "${3:-}"; } && lock_mkdir "$slot"; then break; fi
        [ -n "$g" ] || g="$(tick_count "$d/.tick-gen")"
        p="$(cat "$slot/pid" 2>/dev/null)"
        # a dead waiter's slot is taken over; a slot with no pid yet: its waiter is between mkdir
        # and the write
        if [ -d "$slot" ] && ! { [ -n "$p" ] && kill -0 "$p" 2>/dev/null; } && { [ -n "$p" ] || [ -z "$(find "$slot" -maxdepth 0 -mmin -1 2>/dev/null)" ]; }; then
            rm -f "$slot/pid"; lock_rmdir "$slot"
        fi
        [ "$SECONDS" -lt "$end" ] || return 1
        sleep 0.2
    done
    printf '%s\n' "$SELF_PID" >"$slot/pid"
    : >"$mark"
    while [ "$SECONDS" -lt "$end" ]; do
        sleep 0.1
        tick_take "$d" && { rc=0; break; }
        if lock_reap "$l"; then tick_take "$d" && { rc=0; break; }; fi
    done
    rm -f "$mark" "$slot/pid"
    lock_rmdir "$slot"
    return "$rc"
}

tick_waiter() { # dir: 0 when a live reader waits for the lock
    local f
    for f in "$1"/.tick-waiter.*; do
        [ -e "$f" ] || continue
        kill -0 "${f##*.}" 2>/dev/null && return 0
        rm -f "$f"
    done
    return 1
}

# tick_run DIR [LANE]: a lane-scoped run serves only lane-scoped requests: it keeps the full flag.
# It also counts the run: .tick-gen holds the number of the last run that started (TICK_GEN) and its
# lane (none: a full run), and tick_ran writes both to .tick-done when the run ends; only the lock
# holder writes either
tick_run() {
    [ -n "${2:-}" ] || rm -f "$1/.tick-again-all"
    rm -f "$1/.tick-again"
    TICK_GEN="$(tick_count "$1/.tick-gen")"
    TICK_GEN=$((TICK_GEN + 1))
    printf '%s %s\n' "$TICK_GEN" "${2:-}" >"$1/.tick-gen.$$" && mv -f "$1/.tick-gen.$$" "$1/.tick-gen"
}

tick_ran() { # dir: the run TICK_GEN has ended, with its lane (none: a full run; lane: tick()'s own)
    printf '%s %s\n' "${TICK_GEN:-0}" "${lane:-}" >"$1/.tick-done.$$" && mv -f "$1/.tick-done.$$" "$1/.tick-done"
}

# tick_served FILE G [LANE]: 0 when FILE (.tick-gen or .tick-done: "NUMBER LANE") names a run past
# G whose scope serves LANE: a full run serves every reader, a lane run only that lane's
tick_served() {
    local n="" s=""
    { read -r n s <"$1"; } 2>/dev/null
    case "$n" in '' | *[!0-9]*) return 1 ;; esac
    [ "$n" -gt "$2" ] && { [ -z "$s" ] || [ "$s" = "${3:-}" ]; }
}

tick_count() { # file: its number (its first word), 0 when it has none
    local n=""
    { read -r n _ <"$1"; } 2>/dev/null
    case "$n" in '' | *[!0-9]*) echo 0 ;; *) echo "$n" ;; esac
}

tick_pending() { [ -e "$1/.tick-again" ] || [ -e "$1/.tick-again-all" ]; } # dir: 0 when a request waits

# tick_defer DIR [LANE]: a lane act deferred past the budget (engine.sh lane_tick). A full run's defer
# is a full request (the full flag too), so a lane-scoped holder or reader that takes the lock next
# serves it or hands it off without its lane; a lane-scoped run defers its own lane
tick_defer() {
    [ -n "${2:-}" ] || : >"$1/.tick-again-all"
    printf '%s\n' "${2:-}" >>"$1/.tick-again"
}

# tick_asked DIR: 1 when no request waits (a run that started after it took it); else 0, and prints the lane
# when every request that waits names the same one. Nothing printed: more than one lane, a full request, or
# a flag that names none (an older copy wrote it): only a full tick serves them all
tick_asked() {
    local l one=""
    tick_pending "$1" || return 1
    [ ! -e "$1/.tick-again-all" ] || return 0
    { while IFS= read -r l; do
        [ -n "$l" ] && { [ -z "$one" ] || [ "$one" = "$l" ]; } || return 0
        one="$l"
    done <"$1/.tick-again"; } 2>/dev/null || { tick_pending "$1"; return; }
    printf '%s' "$one"
}

tick_finish() { # dir
    local d="$1" l
    l="$(tick_lock_dir "$d")"
    rm -f "$l/ident" "$l/pid"
    lock_rmdir "$l"
    tick_pending "$d" || return 1
    if tick_waiter "$d"; then
        # the reader takes the lock within its next polls; a reader that leaves at its deadline,
        # or never takes it, must not leave the flagged request for the next loop tick
        local i=0
        while [ "$i" -lt 10 ]; do
            sleep 0.1
            [ ! -d "$l" ] || return 1
            tick_waiter "$d" || break
            i=$((i + 1))
        done
        tick_pending "$d" || return 1
    fi
    tick_take "$d"
}

# tick_release DIR: a reader (engine.sh tick --wait) after its one run: releases the lock and never
# takes it again, so requests that keep coming never hold the reader (a session-start hook) in the
# loop. 0 when the again flag is left: the caller hands it to a tick that does not wait.
tick_release() {
    local d="$1" l
    l="$(tick_lock_dir "$d")"
    rm -f "$l/ident" "$l/pid"
    lock_rmdir "$l"
    tick_pending "$d"
}
