#!/usr/bin/env bash
# src/tickgate.sh -- sourced by engine.sh before it loads the engine; not run by itself. Bash 3.2.
# tick_gate ARGS...: the cheap first step of `engine.sh tick` that does not wait (no --wait, or
# HERDR_GRAPH_EVENT set), with every repository named by --repo. Per lane folder it writes the
# again flags first (the same flags as tick_request, src/ticklock.sh), then looks for a tick that
# will serve them: the tick lock (.tick) held by a live process, or the start slot (.tick-start)
# held by another live request that has not taken the lock yet. When each folder has one, the
# request is folded into that tick: it prints COALESCED and returns 0, and engine.sh exits at once,
# before it loads the engine or starts its time-limit child. So a burst of requests keeps one tick
# running and at most one starting, not one process per request (monitor finding: 5 to 7 at once).
# Else it returns 1 and the tick runs as before; a free start slot is taken (its pid: this process,
# exported as HERDR_GRAPH_TICK_START_PID) and freed by tick() once the tick lock is taken or refused
# (tick_start_free), or by tick_gate_end when this process ends.
# Why no event is lost: the flags are written before the look. A live holder checks the flags after
# it frees the lock (tick_finish, tick_release); a starter takes the lock and runs tick_run after
# it, or, refused, frees its slot and takes a lock that is free by then (engine.sh tick).
# Anything it cannot tell cheaply (no --repo, a plain folder, a folder with no lane folder, a
# repository a test run may not touch, --act, an unknown option) returns 1: the full path decides.

tick_start_dir() { printf '%s/.tick-start' "$1"; }

# tick_gate_dir REPO: the lane folder of REPO (<git common dir>/herdr-graph), when it exists. It runs
# before the tick's time limit, so it reads REPO/.git itself and starts no git (a git that hangs on a
# slow drive would hold the request past the limit): a .git folder, or a linked worktree's .git file
# (gitdir:, then that folder's commondir). Anything else returns 1: the full path decides.
tick_gate_dir() {
    local g="$1/.git" c=""
    [ -d "$1" ] || return 1
    if [ -f "$g" ]; then
        { read -r c <"$g"; } 2>/dev/null
        case "$c" in "gitdir: "?*) g="${c#gitdir: }" ;; *) return 1 ;; esac
        case "$g" in /*) ;; *) g="$1/$g" ;; esac
        c=""
        { read -r c <"$g/commondir"; } 2>/dev/null
        case "$c" in "") ;; /*) g="$c" ;; *) g="$g/$c" ;; esac
    fi
    [ -d "$g/herdr-graph" ] || return 1
    g="$(cd "$g/herdr-graph" 2>/dev/null && pwd)" || return 1
    printf '%s\n' "$g"
}

# tick_gate_busy DIR: 0 when a live tick holds DIR's lock, or another live request holds its start
# slot; 1 when this process took the free slot (or the slot is its own already)
tick_gate_busy() {
    local d="$1" l s p
    l="$d/.tick" s="$(tick_start_dir "$d")"
    p="$(cat "$l/pid" 2>/dev/null)"
    [ -z "$p" ] || ! lock_pid_live "$l" "$p" || return 0
    if lock_mkdir "$s"; then
        lock_pid_write "$s"
        TICK_GATE_TOOK="${TICK_GATE_TOOK:-}$s"$'\n'
        return 1
    fi
    p="$(cat "$s/pid" 2>/dev/null)"
    [ "$p" != "$$" ] || return 1
    if [ -n "$p" ] && lock_pid_live "$s" "$p"; then return 0; fi
    # a slot with no pid yet: its request is between mkdir and the write
    [ -n "$p" ] || [ -z "$(find "$s" -maxdepth 0 -mmin -1 2>/dev/null)" ] || return 0
    # a dead request's slot: take it over (one remover by the .reap guard, src/lockid.sh)
    lock_reap "$s" || return 1
    lock_mkdir "$s" || return 1
    lock_pid_write "$s"
    TICK_GATE_TOOK="${TICK_GATE_TOOK:-}$s"$'\n'
    return 1
}

tick_gate() { # engine.sh's arguments
    local lane="" wait=0 r d dirs="" busy=1 t="${TMPDIR:-/tmp}"
    local gate_repos=()
    [ "${1:-}" = tick ] || return 1
    shift
    while [ $# -gt 0 ]; do
        case "$1" in
            --lane | --task) [ $# -ge 2 ] || return 1; lane="$2"; shift 2 ;;
            --repo) [ $# -ge 2 ] || return 1; gate_repos+=("$2"); shift 2 ;;
            --wait) wait=1; shift ;;
            --no-gh) shift ;;
            *) return 1 ;;
        esac
    done
    [ "$wait" -eq 0 ] || [ -n "${HERDR_GRAPH_EVENT:-}" ] || return 1
    [ ${#gate_repos[@]} -gt 0 ] || return 1
    for r in ${gate_repos[@]+"${gate_repos[@]}"}; do
        r="$(cd "$r" 2>/dev/null && pwd)" || return 1
        # a test run or a trial acts only on a repository in its own folders (trial_repos, src/common.sh)
        if [ -n "${HERDR_GRAPH_TEST_RUN:-}${HERDR_STUB_DIR:-}" ]; then
            case "$r/" in "${HERDR_GRAPH_TEST_RUN:-/dev/null}"/* | "${HERDR_STUB_DIR:-/dev/null}"/* | "${t%/}"/*) ;; *) return 1 ;; esac
        fi
        d="$(tick_gate_dir "$r")" || return 1
        dirs="$dirs$d"$'\n'
    done
    while IFS= read -r d; do
        [ -n "$d" ] || continue
        [ -n "$lane" ] || : >"$d/.tick-again-all"
        printf '%s\n' "$lane" >>"$d/.tick-again" # the lane, as tick_request (src/ticklock.sh) writes it
        tick_gate_busy "$d" || busy=0
    done <<<"$dirs"
    if [ "$busy" -eq 1 ]; then
        printf 'COALESCED a running tick takes this request\n'
        return 0
    fi
    [ -z "${TICK_GATE_TOOK:-}" ] || export HERDR_GRAPH_TICK_START_PID="$$"
    return 1
}

# tick_gate_end: the slots this process took and still holds are freed (a tick that ended early)
tick_gate_end() {
    local s
    while IFS= read -r s; do
        [ -n "$s" ] || continue
        [ "$(cat "$s/pid" 2>/dev/null)" = "$$" ] || continue
        rm -f "$s/pid" "$s/ident"
        lock_rmdir "$s"
    done <<<"${TICK_GATE_TOOK:-}"
}

# tick_start_free DIR PID: the tick run (engine.sh tick) frees the start slot its gate took; 0 when
# it did
tick_start_free() {
    local s
    [ -n "${2:-}" ] || return 1
    s="$(tick_start_dir "$1")"
    [ "$(cat "$s/pid" 2>/dev/null)" = "$2" ] || return 1
    rm -f "$s/pid" "$s/ident"
    lock_rmdir "$s"
    return 0
}
