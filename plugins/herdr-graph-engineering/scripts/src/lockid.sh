#!/usr/bin/env bash
# src/lockid.sh -- sourced by common.sh and coalesce.sh: the lock folders' owner rules. Bash 3.2.
# A lock is a folder (mkdir is atomic everywhere) holding the owner's pid (`pid`) and the owner's
# identity (`ident`, proc_ident): a pid alone can name a later process after a reboot or a long
# uptime (pid reuse), so a lock whose pid is alive but whose identity differs is stale too. A lock
# with no `ident` (written by an older release) keeps the rule of the pid alone.
# A lock whose process is gone is stale and is taken over. Only the holder of the guard folder
# <lock>.reap removes a stale lock. A waiter gives up after about 10 s on one holder; each new
# holder starts the count again, within a total of HERDR_GRAPH_LOCK_WAIT s (30) for the whole wait.
LOCK_DIR="${LOCK_DIR:-}"
# For diagnosis only: with HERDR_GRAPH_LOCK_TRACE=FILE, each lock event is a line appended to
# FILE, so the line order is the event order. "acquired" is written after the lock is taken and
# "releasing" and "removing-stale" before it is removed: two "acquired" lines for one folder
# with neither between them are two holders. Builtins only, to change the timing little.
lock_trace() { # event [detail]
    [ -n "${HERDR_GRAPH_LOCK_TRACE:-}" ] || return 0
    printf '%s pid=%s lock=%s%s\n' "$1" "$$" "$LOCK_DIR" "${2:+ $2}" 2>/dev/null >>"$HERDR_GRAPH_LOCK_TRACE" || true
}

# proc_ident PID: a text that names this process and no later one with the same pid: with /proc
# (Linux, WSL) the boot id and the start time in clock ticks since boot (builtins only), else the
# start time `ps -o lstart=` gives (macOS, BSD). Nothing (exit 1) when the process is gone.
# HERDR_GRAPH_TEST_PROC points a test at a folder without /proc.
proc_ident() { # pid
    local p="$1" proc="${HERDR_GRAPH_TEST_PROC:-/proc}" s b="" t
    case "$p" in '' | *[!0-9]*) return 1 ;; esac
    if [ -d "$proc/self" ] || [ -d "$proc/1" ]; then
        { read -r s <"$proc/$p/stat"; } 2>/dev/null || return 1
        # the fields after the command name, which may hold spaces: state is the 3rd field, the
        # start time the 22nd, so the 20th from here
        s="${s##*) }"
        set -f
        # shellcheck disable=SC2086
        set -- $s
        set +f
        [ $# -ge 20 ] || return 1
        { read -r b <"$proc/sys/kernel/random/boot_id"; } 2>/dev/null
        printf '%s:%s\n' "$b" "${20}"
        return 0
    fi
    t="$(ps -o lstart= -p "$p" 2>/dev/null)" || return 1
    set -f
    # shellcheck disable=SC2086
    set -- $t
    set +f
    [ $# -gt 0 ] || return 1
    printf '%s\n' "$*"
}

# lock_mkdir LOCK: take the lock folder LOCK; 0 for one taker only. mkdir alone is not exclusive
# everywhere: uutils coreutils mkdir (Ubuntu 26.04's default) can report success to two callers
# that create one folder at the same moment. A claim file made by the shell itself with noclobber
# (an exclusive create, no external tool) decides: only its maker holds the lock. A loser leaves
# the folder alone. Release a lock with rm -rf, or with lock_rmdir.
lock_mkdir() { # lock folder
    mkdir "$1" 2>/dev/null || return 1
    (set -C; : >"$1/claim") 2>/dev/null
}

# lock_rmdir LOCK: remove a lock folder taken with lock_mkdir and emptied of its other files
lock_rmdir() { # lock folder
    rm -f "$1/claim"
    rmdir "$1" 2>/dev/null
}

# lock_pid_write LOCK [PID]: the owner's identity, then its pid (PID, else $$), each by a rename,
# so a reader never sees half a file
lock_pid_write() { # lock folder [pid]
    local l="$1" p="${2:-$$}" id
    id="$(proc_ident "$p")" && printf '%s\n' "$id" >"$l/ident.$p" 2>/dev/null && mv -f "$l/ident.$p" "$l/ident" 2>/dev/null
    printf '%s\n' "$p" >"$l/pid.$p" 2>/dev/null && mv -f "$l/pid.$p" "$l/pid"
}

# lock_pid_live LOCK PID: 0 while PID runs and is the process that took the lock (its identity, when
# the lock holds one)
lock_pid_live() { # lock folder, pid
    local id="" cur
    kill -0 "$2" 2>/dev/null || return 1
    { read -r id <"$1/ident"; } 2>/dev/null
    [ -n "$id" ] || return 0
    cur="$(proc_ident "$2")" || return 0
    [ "$cur" = "$id" ]
}

# pid_is PID IDENT: 0 while PID runs and is the process IDENT names (proc_ident); an empty IDENT (written by an
# older release) keeps the rule of the pid alone. A pid of 0 or none names no process: kill -0 0 would signal
# the whole group and always succeed
pid_is() {
    local cur
    case "$1" in '' | 0 | *[!0-9]*) return 1 ;; esac
    kill -0 "$1" 2>/dev/null || return 1
    [ -n "${2:-}" ] || return 0
    cur="$(proc_ident "$1")" || return 0
    [ "$cur" = "$2" ]
}

# proc_age PID: the seconds since the process started, from `ps -o etime=` ([[dd-]hh:]mm:ss), which
# counts by the system's own clock since the start: a jump of the wall clock (after a sleep of the
# machine) does not move it. Nothing (exit 1) when ps cannot tell.
proc_age() { # pid
    local e d=0 h=0 m=0 s=0
    e="$(ps -o etime= -p "$1" 2>/dev/null)" || return 1
    e="${e// /}"
    [ -n "$e" ] || return 1
    case "$e" in *-*) d="${e%%-*}" e="${e#*-}" ;; esac
    case "$e" in
        *:*:*) h="${e%%:*}" e="${e#*:}" m="${e%%:*}" s="${e#*:}" ;;
        *:*) m="${e%%:*}" s="${e#*:}" ;;
        *) return 1 ;;
    esac
    case "$d$h$m$s" in *[!0-9]*) return 1 ;; esac
    printf '%s\n' $(( (10#$d * 86400) + (10#$h * 3600) + (10#$m * 60) + 10#$s ))
}

# lock_reap LOCK [MAX-AGE]: remove LOCK when its holder is gone; 0 when it did. Its pid is not alive
# or names another process (lock_pid_live), or it has no pid file and is older than 2 min (the
# holder died between mkdir and writing its pid). With MAX-AGE: also a live holder that has run for
# more than MAX-AGE seconds by its own clock (proc_age; a hung holder blocks nobody past it).
# Only the holder of the guard folder LOCK.reap removes: it reads the owner again first, since the
# first read may be old and the lock a live process's by now.
lock_reap() { # lock folder [max age]
    local l="$1" pid age
    pid="$(cat "$l/pid" 2>/dev/null)"
    if [ -n "$pid" ]; then
        if lock_pid_live "$l" "$pid"; then
            [ -n "${2:-}" ] || return 1
            # by the holder's own clock; without ps etime, by its since file (epoch seconds)
            age="$(proc_age "$pid")" || { age="$(cat "$l/since" 2>/dev/null)"; case "$age" in '' | *[!0-9]*) return 1 ;; esac; age=$(($(date +%s) - age)); }
            [ "$age" -gt "$2" ] || return 1
        fi
    else
        [ -n "$(find "$l" -maxdepth 0 -mmin +2 2>/dev/null)" ] || return 1
    fi
    if ! lock_mkdir "$l.reap"; then
        reap_guard_stale "$l.reap" && lock_mkdir "$l.reap" || return 1
    fi
    printf '%s\n' "$$" >"$l.reap/pid" 2>/dev/null
    if [ "$(cat "$l/pid" 2>/dev/null)" = "$pid" ]; then
        LOCK_DIR="${LOCK_DIR:-$l}" lock_trace removing-stale "owner=${pid:-none}"
        rm -rf "$l"
        rm -rf "${l:?}.reap"
        return 0
    fi
    rm -rf "${l:?}.reap"
    return 1
}

# reap_guard_stale GUARD: 0 when it removed a guard folder (LOCK.reap) whose reaper is gone, so a
# killed reaper never blocks the stale rule for good. Its pid is not alive, or it has no pid and is
# older than 10 s (a reaper holds it for a few milliseconds). The guard is renamed first (one
# rename wins), then removed.
reap_guard_stale() { # guard folder
    local g="$1" p="" t
    { read -r p <"$g/pid"; } 2>/dev/null
    if [ -n "$p" ]; then
        ! kill -0 "$p" 2>/dev/null || return 1
    else
        t="$(stat -c %Y "$g" 2>/dev/null || stat -f %m "$g" 2>/dev/null)" || return 1
        case "$t" in '' | *[!0-9]*) return 1 ;; esac
        [ $(($(date +%s) - t)) -gt 10 ] || return 1
    fi
    mv "$g" "$g.stale.$$" 2>/dev/null || return 1
    rm -rf "${g:?}.stale.$$"
}

# low_priority: this process and everything it starts from now on give way to the user's programs (nice
# 10): the event passes, the waiter and the timer's ticks. A nicer process stays as it is
low_priority() { renice 10 -p "$$" >/dev/null 2>&1 || true; }

# self_pid: SELF_PID, the pid of the current shell or subshell: BASHPID (bash 4+); in bash 3.2,
# where a subshell's $$ is still the top shell's pid, the parent pid of a sh that this shell execs
# into from a command substitution. Set as a variable, never read from $(self_pid) (a subshell).
self_pid() {
    if [ -n "${BASHPID:-}" ]; then SELF_PID="$BASHPID"; return 0; fi
    SELF_PID="$(exec sh -c 'echo "$PPID"')"
    case "$SELF_PID" in '' | *[!0-9]*) SELF_PID="$$" ;; esac
}
