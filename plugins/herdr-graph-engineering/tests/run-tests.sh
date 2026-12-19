#!/usr/bin/env bash
# run-tests.sh -- runs the plugins/herdr-graph-engineering test suite.
#
#   run-tests.sh [--jobs N] [--timeout S] [--shard I/N] [SECTION ...]
#       Runs every section-*.sh, the largest first (or only the SECTIONs named: "gate", "section-gate" or a path);
#       a section marked "# run-tests: alone" (a timing bench) runs last, by itself; --shard I/N runs
#       only every Nth section of that order, from the Ith (CI splits the suite over N machines);
#       each in its own process with its own scratch folder, at most N at a time: N is --jobs, else
#       HERDR_GRAPH_TEST_JOBS, else max(2, CPUs / 2). N is a pool for the whole host: each section
#       takes a token first (${XDG_CACHE_HOME:-~/.cache}/herdr-graph/test-pool, HERDR_GRAPH_TEST_POOL),
#       so runs that overlap share N; a dead run's tokens are freed. The first line names N.
#       A section also starts only while the host's 1-minute load average is under L (default
#       the CPU count; HERDR_GRAPH_TEST_MAX_LOAD, 0 is off); one always runs, so other work on
#       the host slows the run instead of timing its sections out. The second line names L.
#       Each section has a hard time limit of S seconds (HERDR_GRAPH_TEST_TIMEOUT; default 900, or
#       900 for each 5 ms the host takes to start a process, at most 3600: the run names it):
#       past it, its processes are stopped and it is one FAIL line ("FAIL <section>: timed out
#       after S s"). Each section's output is printed whole when it ends, then one line
#       "SECTION <name> <seconds>s <ok|N FAIL>[, N SKIP]" (its SKIP lines: checks it did not run);
#       at the end the 10 slowest sections and the wall time. Exits nonzero if any check failed.
#   run-tests.sh --one SECTION-FILE
#       Runs one section in this process (what each parallel job runs). Sets HERE/PLUGIN/FIX,
#       sources _lib.sh (check/check_rc/check_absent) and the section. A section with a syntax error,
#       one that ends before its last line (return, exit, a here-document with no end) and one that
#       runs no check is a FAIL that names the file.
#   run-tests.sh --load | --spawn-ms
#       Prints the host's 1-minute load average, or the time it takes to start a process (ms).
#
# Hermetic: a stub `herdr` on PATH stands in for the real one, so the suite never touches a live
# Herdr session and passes where herdr is not installed. The suite reads nothing outside
# plugins/herdr-graph-engineering. Bash 3.2: no wait -n, no associative arrays.
# Linux and macOS alike: TMPDIR and every mktemp path are resolved (macOS's /var/folders/... is a
# link into /private/var, and the scripts print resolved paths), and where the system has no
# timeout or setsid (macOS), the stand-ins in fixtures/stub-compat are on each section's PATH.
set -uo pipefail
if TMPDIR="$(cd "${TMPDIR:-/tmp}" 2>/dev/null && pwd -P)"; then export TMPDIR; else unset TMPDIR; fi
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck disable=SC2034  # PLUGIN is used by the section-*.sh files
PLUGIN="$(cd "$HERE/.." && pwd)"
# shellcheck disable=SC2034  # FIX is used by the section-*.sh files
FIX="$HERE/fixtures"
fails=0

# Each section runs in a process group of its own (set -m at its start), and every process it starts
# stays in that group, a detached "( ... &)" child too, whatever its command line: the runner finds
# them by the group (ps -A, on Linux and macOS alike), and a descendant that starts a group of its
# own (set -m) by its parent, with every process of that new group. Where /proc exists (Linux) it also finds each
# process whose environment carries the section's HERDR_GRAPH_TEST_RUN mark, so one that left the
# group (setsid) is found too. HERDR_GRAPH_TEST_PROC: a test points it at a missing folder to run
# the path of a system without /proc (macOS).
PROC="${HERDR_GRAPH_TEST_PROC:-/proc}"

# group_pids PGID [ARGS-TOO]: every process in process group PGID but this one, and every descendant
# of them that started a process group of its own (hook-run.sh uses set -m) with that whole group,
# to a fixed point (with ARGS-TOO: "pid args"). No /proc needed: ps gives pid, ppid and pgid.
group_pids() {
    ps -A -o pid=,ppid=,pgid=,args= 2>/dev/null | awk -v g="$1" -v me="$$" -v a="${2:-}" '
        { pid[NR] = $1; pp[NR] = $2; pg[NR] = $3; line = $0; sub(/^ *[0-9]+ +[0-9]+ +[0-9]+ +/, "", line); arg[NR] = line }
        END {
            grp[g] = 1
            do {
                more = 0
                for (i = 1; i <= NR; i++) {
                    if (in_[i]) continue
                    if ((pg[i] in grp) || (pp[i] in got)) {
                        in_[i] = 1; got[pid[i]] = 1; more = 1
                        if (!(pg[i] in grp)) grp[pg[i]] = 1
                    }
                }
            } while (more)
            for (i = 1; i <= NR; i++) {
                if (!in_[i] || pid[i] == me) continue
                if (a == "") print pid[i]; else print pid[i] " " arg[i]
            }
        }'
}

# marked_pids MARK-OR-PREFIX [PREFIX]: with /proc, every process but this one whose environment carries
# HERDR_GRAPH_TEST_RUN=MARK (with PREFIX: any mark under it), as "pid args"; nothing without /proc
marked_pids() {
    local f p
    [ -d "$PROC" ] || return 0
    for f in "$PROC"/[0-9]*/environ; do
        p="${f#"$PROC"/}"; p="${p%/environ}"
        [ "$p" != "$$" ] || continue
        if [ -n "${2:-}" ]; then
            { tr '\0' '\n' <"$f"; } 2>/dev/null | grep -q "^HERDR_GRAPH_TEST_RUN=$1" || continue
        else
            grep -qzxF "HERDR_GRAPH_TEST_RUN=$1" "$f" 2>/dev/null || continue
        fi
        printf '%s %s\n' "$p" "$({ tr '\0' ' ' <"$PROC/$p/cmdline"; } 2>/dev/null)"
    done
    return 0
}

# kill_marked MARK [PGID]: stops every process of a section, but this one: each in its process group
# PGID, and (with /proc) each that carries its mark
kill_marked() {
    local p all
    # the list first: a pipeline that killed as it read would be in the group itself (--one) and could
    # stop itself before the end of the list
    all="$({ [ -z "${2:-}" ] || group_pids "$2"; marked_pids "$1" | cut -d' ' -f1; } | sort -u)"
    for p in $all; do kill "$p" 2>/dev/null; done
    return 0
}

# left_loops PREFIX [PGID]...: every engine.sh loop still running from a test, "pid args": in one of
# the sections' process groups, or (with /proc) carrying a mark under PREFIX; empty when none is left
left_loops() {
    local pre="$1" g
    shift
    { for g in "$@"; do group_pids "$g" args; done; marked_pids "$pre" prefix; } | grep 'engine\.sh loop' | sort -u
    return 0
}

# scratch_pids PREFIX...: every process but this one whose command line or working folder lies in
# one of the PREFIXes (folders a section made: its scratch, its mark), and every descendant of one,
# as "pid pgid args". A folder already removed matches too: its path stays in the arguments, and in
# /proc's working folder ("... (deleted)"). The F36 loops were in a group of their own, without a
# parent and with another test mark: only their paths named them. The working folders come from one
# ls of /proc (Linux); without /proc only the command lines count.
scratch_pids() {
    local cwds=""
    [ ! -d "$PROC" ] || cwds="$(ls -l "$PROC"/[0-9]*/cwd 2>/dev/null)"
    ps -A -o pid=,ppid=,pgid=,args= 2>/dev/null | SCRATCH="$(printf '%s\n' "$@")" CWDS="$cwds" awk -v me="$$" '
        BEGIN {
            n = split(ENVIRON["SCRATCH"], pre, "\n")
            m = split(ENVIRON["CWDS"], c, "\n")
            for (i = 1; i <= m; i++) {
                k = index(c[i], " -> "); if (!k) continue
                d = substr(c[i], k + 4) "/"; p = substr(c[i], 1, k - 1); sub(/\/cwd$/, "", p); sub(/.*\//, "", p)
                for (j = 1; j <= n; j++) if (pre[j] != "" && index(d, pre[j]) == 1) cw[p] = 1
            }
        }
        { pid[NR] = $1; pp[NR] = $2; pg[NR] = $3; line = $0; sub(/^ *[0-9]+ +[0-9]+ +[0-9]+ +/, "", line); arg[NR] = line
          if ($1 == me) next
          hit = ($1 in cw)
          for (j = 1; j <= n; j++) if (pre[j] != "" && index(line, pre[j])) hit = 1
          if (hit) got[$1] = 1 }
        END {
            do { more = 0; for (i = 1; i <= NR; i++) if (!(pid[i] in got) && (pp[i] in got) && pid[i] != me) { got[pid[i]] = 1; more = 1 } } while (more)
            for (i = 1; i <= NR; i++) if (pid[i] in got) print pid[i] " " pg[i] " " arg[i]
        }'
    return 0
}

# leftovers PREFIX...: what scratch_pids finds, once it is still there after 1 s (a process that
# was just stopped may still be ending), as "pid pgid args"
leftovers() {
    local l i=0
    l="$(scratch_pids "$@")"
    while [ -n "$l" ] && [ "$i" -lt 5 ]; do sleep 0.2; l="$(scratch_pids "$@")"; i=$((i + 1)); done
    printf '%s' "$l"
}

# stop_leftovers LIST: stops each "pid pgid args" line of LIST: the whole group when its leader is in
# the list too (a group a test made), else the process; KILL for one still alive after 1 s
stop_leftovers() {
    local p g a all="" groups=" " i=0 nl=$'\n'
    [ -n "$1" ] || return 0
    while read -r p g a; do
        all="$all $p"
        case "$nl$1" in *"$nl$g $g "*) case "$groups" in *" $g "*) ;; *) groups="$groups$g " ;; esac ;; esac
    done <<<"$1"
    for g in $groups; do kill -TERM -- "-$g" 2>/dev/null; done
    for p in $all; do kill "$p" 2>/dev/null; done
    while [ "$i" -lt 5 ]; do
        a=""
        for p in $all; do ! kill -0 "$p" 2>/dev/null || a="$a $p"; done
        [ -n "$a" ] || return 0
        sleep 0.2; i=$((i + 1))
    done
    for p in $a; do kill -9 "$p" 2>/dev/null; done
    return 0
}

# ms: the time in milliseconds (bash 5's EPOCHREALTIME, else whole seconds)
ms() {
    if [ -n "${EPOCHREALTIME:-}" ]; then local t="${EPOCHREALTIME/[.,]/}"; printf '%s\n' "${t:0:${#t}-3}"
    else printf '%s000\n' "$(date +%s)"; fi
}

# runner_load: the host's 1-minute load average: the first number of HERDR_GRAPH_TEST_LOADAVG (a
# test's file), else /proc/loadavg (Linux), else sysctl vm.loadavg ("{ 1.50 1.20 1.00 }", macOS),
# else uptime; nothing when none can be read
runner_load() {
    local f="${HERDR_GRAPH_TEST_LOADAVG:-/proc/loadavg}" l=""
    if [ -r "$f" ]; then l="$(awk '{ print $1; exit }' "$f" 2>/dev/null)"
    elif l="$(sysctl -n vm.loadavg 2>/dev/null)" && [ -n "$l" ]; then l="$(awk '{ gsub(/[{}]/, ""); print $1; exit }' <<<"$l")"
    else l="$(uptime 2>/dev/null | sed -n 's/.*load averages*: *\([0-9.]*\).*/\1/p')"; fi
    case "$l" in '' | *[!0123456789.]*) return 0 ;; esac
    printf '%s\n' "$l"
}
[ "${1:-}" != --load ] || { runner_load; exit 0; }

# spawn_ms: the host's time to start a process, in whole milliseconds (the mean of 40 starts of sh,
# timed by perl); 0 when it cannot be measured. A macOS host with an endpoint agent that checks each
# exec takes 15 ms and more, a Linux host 1 or 2: the suite starts tens of thousands of processes
spawn_ms() {
    perl -MTime::HiRes=time -e 'my $t = time; system("/bin/sh", "-c", ":") for 1 .. 40; printf "%d\n", (time - $t) * 1000 / 40' 2>/dev/null || echo 0
}
[ "${1:-}" != --spawn-ms ] || { spawn_ms; exit 0; }

# the user's real state folder, before the --one run below points HOME and XDG_STATE_HOME at a
# scratch folder: every script refuses it while the suite runs (src/testguard.sh, Item 5)
export HERDR_GRAPH_TEST_REAL_STATE="${HERDR_GRAPH_TEST_REAL_STATE:-${XDG_STATE_HOME:-$HOME/.local/state}/herdr-graph}"

# The engine the suite runs (the Rust move, scripts/src/bin.sh): HERDR_GRAPH_TEST_ENGINE=bash (the
# default) runs every bash body, whatever the caller's HERDR_GRAPH_ENGINE says; =rust runs the whole
# suite with HERDR_GRAPH_ENGINE=rust, so each ported script runs the Rust binary: HERDR_GRAPH_BIN,
# else engine/target/release/herdr-graph. The suite never builds it (scripts/engine-preflight.sh
# build does): with none, the run stops at once.
case "${HERDR_GRAPH_TEST_ENGINE:-bash}" in
    bash) unset HERDR_GRAPH_ENGINE HERDR_GRAPH_BIN HERDR_GRAPH_ENGINE_BASH HERDR_GRAPH_TEST_BIN ;;
    rust)
        if [ -z "${HERDR_GRAPH_TEST_BIN:-}" ]; then
            # shellcheck source=plugins/herdr-graph-engineering/scripts/src/bin.sh
            HERDR_GRAPH_TEST_BIN="$(. "$PLUGIN/scripts/src/bin.sh" && bin_path)" || {
                echo "FAIL HERDR_GRAPH_TEST_ENGINE=rust: no engine binary (set HERDR_GRAPH_BIN, or run scripts/engine-preflight.sh build)"
                exit 2
            }
        fi
        export HERDR_GRAPH_TEST_ENGINE HERDR_GRAPH_TEST_BIN HERDR_GRAPH_ENGINE=rust HERDR_GRAPH_BIN="$HERDR_GRAPH_TEST_BIN"
        unset HERDR_GRAPH_ENGINE_BASH
        ;;
    *) echo "FAIL HERDR_GRAPH_TEST_ENGINE=$HERDR_GRAPH_TEST_ENGINE: give bash or rust"; exit 2 ;;
esac

if [ "${1:-}" != --one ]; then
    jobs="${HERDR_GRAPH_TEST_JOBS:-}" limit="${HERDR_GRAPH_TEST_TIMEOUT:-900}" shard="" limit_given="${HERDR_GRAPH_TEST_TIMEOUT:+1}"
    want=()
    while [ $# -gt 0 ]; do
        case "$1" in
            --jobs) jobs="${2:?--jobs needs a number}"; shift 2 ;;
            --timeout) limit="${2:?--timeout needs seconds}" limit_given=1; shift 2 ;;
            --shard) shard="${2:?--shard needs I/N}"; shift 2 ;;
            -h | --help) sed -n '2,34p' "${BASH_SOURCE[0]}"; exit 0 ;;
            *) want+=("$1"); shift ;;
        esac
    done
    sections=()
    if [ "${#want[@]}" -eq 0 ]; then
        # the largest first: the long sections start at once, the short ones fill the gaps
        while IFS= read -r s; do sections+=("$s"); done < <(wc -c "$HERE"/section-*.sh | awk '$2 != "total" {print $1 "\t" $2}' | sort -rn | cut -f2-)
    else
        for w in "${want[@]}"; do
            case "$w" in */*) s="$w" ;; section-*) s="$HERE/${w%.sh}.sh" ;; *) s="$HERE/section-${w%.sh}.sh" ;; esac
            [ -f "$s" ] || { echo "FAIL $w: no such section ($s)"; exit 2; }
            sections+=("$s")
        done
    fi
    # --shard I/N: every Nth section of that order from the Ith, so N machines share the suite
    if [ -n "$shard" ]; then
        si="${shard%/*}" sn="${shard#*/}"
        case "$si/$sn" in *[!0-9/]* | /* | */) echo "FAIL --shard $shard: give I/N, 1 <= I <= N"; exit 2 ;; esac
        { [ "$si" -ge 1 ] && [ "$si" -le "$sn" ]; } || { echo "FAIL --shard $shard: give I/N, 1 <= I <= N"; exit 2; }
        picked=() k=0
        for s in ${sections[@]+"${sections[@]}"}; do
            [ $((k % sn)) -ne $((si - 1)) ] || picked+=("$s")
            k=$((k + 1))
        done
        sections=(${picked[@]+"${picked[@]}"})
    fi
    # a section marked "# run-tests: alone" (a timing bench) runs after the others, by itself, so the
    # load of the parallel sections never moves its numbers
    shared=() alone=()
    for s in ${sections[@]+"${sections[@]}"}; do
        if grep -q '^# run-tests: alone' "$s"; then alone+=("$s"); else shared+=("$s"); fi
    done
    sections=(${shared[@]+"${shared[@]}"} ${alone[@]+"${alone[@]}"})
    first_alone="${#shared[@]}"
    # the job count: N (--jobs, HERDR_GRAPH_TEST_JOBS, else max(2, CPUs / 2)), a pool for the whole
    # host: every run-tests.sh run takes a token before it starts a section and gives it back when the
    # section ends (also on a timeout, and on INT/TERM through the EXIT trap). A token is a symlink
    # slot.K -> PID in the pool folder (ln -s is atomic), K from 1 to the run's N, so the runs together
    # never hold more than N. A token whose pid is dead or no longer a run-tests.sh (a killed run, a
    # reused pid) is stale: a run removes it before it waits.
    cpus="$(getconf _NPROCESSORS_ONLN 2>/dev/null || nproc 2>/dev/null || sysctl -n hw.ncpu 2>/dev/null || echo 4)"
    case "$cpus" in '' | *[!0-9]*) cpus=4 ;; esac
    if [ -z "$jobs" ]; then
        jobs=$((cpus / 2)); [ "$jobs" -ge 2 ] || jobs=2
    fi
    # the load bound L: a section starts only while the 1-minute load average is under L (one always
    # runs); the default is the CPU count, 0 is off
    max_load="${HERDR_GRAPH_TEST_MAX_LOAD:-$cpus}"
    case "$max_load" in '' | *[!0-9.]* | *.*.*) echo "FAIL HERDR_GRAPH_TEST_MAX_LOAD=$max_load: give a number (0 is off)"; exit 2 ;; esac
    [ "$(awk -v m="$max_load" 'BEGIN { print (m + 0 > 0) ? "on" : "off" }')" = on ] || max_load=0
    case "$jobs" in '' | *[!0-9]* | 0) echo "FAIL --jobs $jobs: give a number of 1 or more"; exit 2 ;; esac
    POOL="${HERDR_GRAPH_TEST_POOL:-${XDG_CACHE_HOME:-$HOME/.cache}/herdr-graph/test-pool}"
    mkdir -p "$POOL" 2>/dev/null || POOL=""
    slot=0
    # pool_take: a free token into $slot (0 without a pool folder); fails when all N are held
    pool_take() {
        local k=1
        slot=0
        [ -n "$POOL" ] || return 0
        while [ "$k" -le "$jobs" ]; do
            # a test first (a builtin), so a run that waits forks no ln for the held tokens
            if [ ! -L "$POOL/slot.$k" ] && ln -s "$$" "$POOL/slot.$k" 2>/dev/null; then slot=$k; return 0; fi
            k=$((k + 1))
        done
        return 1
    }
    # pool_give K: gives token K back, only when this run holds it
    pool_give() {
        [ -n "$POOL" ] && [ "${1:-0}" -gt 0 ] || return 0
        [ "$(readlink "$POOL/slot.$1" 2>/dev/null)" != "$$" ] || rm -f "$POOL/slot.$1"
        return 0
    }
    # pool_sweep [own]: removes the stale tokens (with "own", this run's too: it holds none yet, so
    # they are left by a dead run with the same pid); prints how many tokens other runs hold
    pool_sweep() {
        local f o held=0 gone
        [ -n "$POOL" ] || { echo 0; return 0; }
        for f in "$POOL"/slot.*; do
            [ -L "$f" ] || continue
            o="$(readlink "$f" 2>/dev/null)" || continue
            if [ "$o" = "$$" ]; then
                [ "${1:-}" = own ] || continue
            elif kill -0 "$o" 2>/dev/null && ps -p "$o" -o args= 2>/dev/null | grep -q 'run-tests\.sh'; then
                held=$((held + 1)); continue
            fi
            # rename first, so only one run removes it; a token taken again since the readlink goes back
            gone="$POOL/stale.$$.${f##*/}"
            mv "$f" "$gone" 2>/dev/null || continue
            if [ "$(readlink "$gone" 2>/dev/null)" = "$o" ]; then rm -f "$gone"; else mv "$gone" "$f" 2>/dev/null || rm -f "$gone"; fi
        done
        echo "$held"
    }
    # the time limit: as given (--timeout, HERDR_GRAPH_TEST_TIMEOUT), else 900 s for each 5 ms the host
    # takes to start a process (spawn_ms), at least once and at most 4 times: the sections start
    # processes by the thousand, and a slow start is no slow section
    limit_why=""
    if [ -z "$limit_given" ]; then
        sms="${HERDR_GRAPH_TEST_SPAWN_MS:-$(spawn_ms)}"
        case "$sms" in '' | *[!0-9]*) sms=0 ;; esac
        lf=$(( (sms + 4) / 5 )); [ "$lf" -ge 1 ] || lf=1; [ "$lf" -le 4 ] || lf=4
        [ "$lf" -eq 1 ] || { limit=$((900 * lf)); limit_why="900 s x $lf: this host starts a process in $sms ms"; }
    fi
    others="$(pool_sweep own)" swept="$(ms)"
    echo "run-tests: ${#sections[@]} sections, up to $jobs at a time (host pool of $jobs, $others held by other runs)"
    [ "$max_load" = 0 ] || echo "run-tests: a section starts only while the load average is under $max_load (HERDR_GRAPH_TEST_MAX_LOAD); it is $(runner_load) now"
    [ -z "$limit_why" ] || echo "run-tests: a section may take $limit s ($limit_why; --timeout or HERDR_GRAPH_TEST_TIMEOUT sets it)"
    [ -z "${HERDR_GRAPH_TEST_BIN:-}" ] || echo "run-tests: engine rust (HERDR_GRAPH_TEST_ENGINE): the ported scripts run $HERDR_GRAPH_TEST_BIN"
    load_at=0 load_low=1
    # load_ok: the load is under L (always, with L 0 or no load to read); read at most once a second
    load_ok() {
        local now l
        [ "$max_load" != 0 ] || return 0
        now="$(ms)"
        if [ $((now - load_at)) -ge 1000 ]; then
            load_at=$now load_low=1
            l="$(runner_load)"
            [ -z "$l" ] || awk -v l="$l" -v m="$max_load" 'BEGIN { exit !(l + 0 < m + 0) }' || load_low=0
        fi
        [ "$load_low" = 1 ]
    }
    RUN="$(mktemp -d)"
    pids=() names=() starts=() marks=() groups=() slots=()
    # shellcheck disable=SC2329  # the EXIT trap calls it
    runner_exit() {
        local i
        for i in "${!pids[@]}"; do
            [ -n "${pids[$i]}" ] || continue
            kill "${pids[$i]}" 2>/dev/null; kill_marked "${marks[$i]}" "${pids[$i]}"
        done
        rm -rf "${RUN:?}"
        # every token this run still holds goes back to the pool
        for i in "${!slots[@]}"; do pool_give "${slots[$i]}"; done
    }
    trap runner_exit EXIT
    trap 'exit 130' INT
    trap 'exit 143' TERM
    trap 'exit 129' HUP
    t0="$(ms)" next=0 running=0 total="${#sections[@]}"
    : >"$RUN/times"
    # the real state folder must hold nothing of this run at its end: files changed after this stamp are read
    : >"$RUN/start"
    finish() { # index rc [timed-out]
        local i="$1" rc="$2" n="${names[$1]}" d nf ns sc="" left lp la
        d=$(( $(ms) - starts[i] ))
        cat "$RUN/$n.log"
        nf="$(grep -c '^FAIL' "$RUN/$n.log")"
        ns="$(grep -c '^SKIP' "$RUN/$n.log")"
        if [ -n "${3:-}" ]; then
            echo "FAIL $n: timed out after ${limit} s (HERDR_GRAPH_TEST_TIMEOUT); its processes were stopped"
            nf=$((nf + 1))
        elif [ "$rc" -ne 0 ] && [ "$nf" -eq 0 ]; then
            echo "FAIL $n: exited $rc with no FAIL line"
            nf=1
        elif [ "$nf" -eq 0 ] && [ "$(tail -1 "$RUN/$n.log")" != "ALL PASS" ]; then
            # the section's process is gone without the runner's end (exec, an EXIT trap of its own)
            echo "FAIL $n: ${sections[$i]##*/} exited $rc with no result"
            nf=1
        fi
        # a process whose command line or working folder lies in the section's folders (its mark, its
        # scratch: run-tests.sh --one writes it to .scratch), even one that left its group: LEFTOVER
        { read -r sc <"${marks[$i]}/.scratch"; } 2>/dev/null
        left="$(leftovers "${marks[$i]}/" ${sc:+"$sc/"})"
        if [ -n "$left" ]; then
            while read -r lp _ la; do echo "FAIL $n: LEFTOVER $lp $la"; nf=$((nf + 1)); done <<<"$left"
            stop_leftovers "$left"
        fi
        # whatever the section left behind (a timer loop, a detached gate) is stopped now
        kill_marked "${marks[$i]}" "${groups[$i]}"
        fails=$((fails + nf))
        pool_give "${slots[$i]}"; slots[i]=0
        printf 'SECTION %s %d.%01ds %s%s\n' "$n" $((d / 1000)) $((d % 1000 / 100)) "$([ "$nf" -eq 0 ] && echo ok || echo "$nf FAIL")" "$([ "$ns" -eq 0 ] || echo ", $ns SKIP")"
        printf '%d\t%s\n' "$d" "$n" >>"$RUN/times"
        pids[i]="" running=$((running - 1))
    }
    while [ "$next" -lt "$total" ] || [ "$running" -gt 0 ]; do
        while [ "$running" -lt "$jobs" ] && [ "$next" -lt "$total" ]; do
            [ "$next" -lt "$first_alone" ] || [ "$running" -eq 0 ] || break
            # the host's load at or past L: no new section while one runs
            [ "$running" -eq 0 ] || load_ok || break
            # a token of the host pool first: none free, then stale ones are swept (at most every 2 s) and
            # the run waits for one
            if ! pool_take; then
                [ $(( $(ms) - swept )) -ge 2000 ] || break
                pool_sweep >/dev/null; swept="$(ms)"
                pool_take || break
            fi
            s="${sections[$next]}" n="${sections[$next]##*/}"; n="${n%.sh}"; n="${n#section-}"
            mark="$RUN/$n"
            mkdir -p "$mark"
            # its own process group (job control on for this one start): its pid is the group's id;
            # stdin is /dev/null, as it is for any background job without job control
            set -m
            HERDR_GRAPH_TEST_RUN="$mark" bash "$HERE/run-tests.sh" --one "$s" </dev/null >"$RUN/$n.log" 2>&1 &
            pids[next]=$! groups[next]=$!
            set +m
            names[next]="$n" starts[next]="$(ms)" marks[next]="$mark" slots[next]="$slot"
            next=$((next + 1)) running=$((running + 1))
        done
        now="$(ms)"
        for i in "${!pids[@]}"; do
            p="${pids[$i]}"
            [ -n "$p" ] || continue
            if ! kill -0 "$p" 2>/dev/null; then
                wait "$p"; finish "$i" $?
            elif [ $(( now - starts[i] )) -gt $(( limit * 1000 )) ]; then
                kill_marked "${marks[$i]}" "${groups[$i]}"; kill "$p" 2>/dev/null; sleep 0.2; kill -9 "$p" 2>/dev/null
                wait "$p" 2>/dev/null; kill_marked "${marks[$i]}" "${groups[$i]}"
                finish "$i" 124 timeout
            fi
        done
        sleep 0.1
    done
    wall=$(( $(ms) - t0 ))
    # no engine loop of the test tree outlives the suite (each was stopped with its section above)
    left="$(left_loops "$RUN/" ${groups[@]+"${groups[@]}"})"
    if [ -n "$left" ]; then
        while IFS= read -r l; do echo "FAIL suite: an engine.sh loop of a test still runs after its section: $l"; kill -9 "${l%% *}" 2>/dev/null; done <<<"$left"
        fails=$((fails + $(wc -l <<<"$left")))
    else
        echo "ok   suite: no engine.sh loop of a test is left running"
    fi
    # nor any other process of a section's folders (the F36 loops were in no section's group)
    scratch=("$RUN/")
    for m in ${marks[@]+"${marks[@]}"}; do sc=""; { read -r sc <"$m/.scratch"; } 2>/dev/null; [ -z "$sc" ] || scratch+=("$sc/"); done
    left="$(leftovers "${scratch[@]}")"
    if [ -n "$left" ]; then
        while read -r lp _ la; do echo "FAIL suite: LEFTOVER $lp $la"; fails=$((fails + 1)); done <<<"$left"
        stop_leftovers "$left"
    else
        echo "ok   suite: no process of a section's folders is left running"
    fi
    # no test wrote into the real state folder: no file there changed during the run names its scratch
    real_hits=""
    if [ -d "$HERDR_GRAPH_TEST_REAL_STATE" ]; then
        pats=()
        for sc in "${scratch[@]}"; do pats+=(-e "$sc"); done
        real_hits="$(find "$HERDR_GRAPH_TEST_REAL_STATE" -type f -newer "$RUN/start" -exec grep -lF "${pats[@]}" {} + 2>/dev/null)"
    fi
    if [ -n "$real_hits" ]; then
        while IFS= read -r l; do echo "FAIL suite: a test wrote into the real state folder: $l"; fails=$((fails + 1)); done <<<"$real_hits"
    else
        echo "ok   suite: the real state folder holds nothing of this run"
    fi
    echo "---"
    echo "slowest sections:"
    sort -rn "$RUN/times" | head -10 | while IFS=$'\t' read -r d n; do printf '  %6d.%01ds  %s\n' $((d / 1000)) $((d % 1000 / 100)) "$n"; done
    printf '%d sections in %d.%01ds wall, %s at a time\n' "$total" $((wall / 1000)) $((wall % 1000 / 100)) "$jobs"
    if [ "$fails" -eq 0 ]; then echo "ALL PASS"; exit 0; fi
    echo "$fails FAILURE(S)"
    exit 1
fi

# --one SECTION-FILE: one section, in this process
section="${2:?--one needs a section file}"
# a relative path is read from the folder it was given in (the section runs in its scratch folder)
case "$section" in /*) ;; *) section="$(cd "$(dirname "$section")" 2>/dev/null && pwd)/${section##*/}" ;; esac
[ -f "$section" ] || { echo "FAIL --one $2: no such section file"; exit 2; }
SECTION_FILE="${section##*/}"
# source only prints a syntax error and goes on: the rest of the file would be skipped without a FAIL
if ! err="$("$BASH" -n "$section" 2>&1)"; then
    echo "FAIL $SECTION_FILE: syntax error: $(head -1 <<<"$err")"; exit 1
fi
# Nothing of the user's is read or changed: a scratch HOME and every XDG folder, removed on exit
# (the user's patterns, roles, lane registry, sessions and plugin state stay out of reach).
TEST_STATE="$(mktemp -d)" && TEST_STATE="$(cd "$TEST_STATE" && pwd -P)"
# every process the section starts carries this mark; at exit the ones still alive (a timer loop, a
# detached gate) are stopped, so none of them outlives the scratch it was given. A parallel run
# gives the mark (its own folder per section), so it can stop them too when the section times out.
export HERDR_GRAPH_TEST_RUN="${HERDR_GRAPH_TEST_RUN:-$TEST_STATE}"
# every mktemp of the section lies in its scratch too (beside its HOME, both under TMPDIR, as the
# scripts' in_temp guards expect), so a process of one names the scratch in its arguments; the runner
# reads the scratch from the mark (.scratch) and stops what is left in it
export TMPDIR="$TEST_STATE"
[ "$HERDR_GRAPH_TEST_RUN" = "$TEST_STATE" ] || [ ! -d "$HERDR_GRAPH_TEST_RUN" ] || printf '%s\n' "$TEST_STATE" >"$HERDR_GRAPH_TEST_RUN/.scratch"
# the runner starts this process as its group's leader: its group is then this section's alone
SUITE_GROUP=""
[ "$(ps -o pgid= -p $$ 2>/dev/null | tr -d ' ')" != "$$" ] || SUITE_GROUP=$$
# shellcheck disable=SC2329  # the EXIT trap calls it
suite_exit() {
    local rc=$?
    [ "$SECTION_AT" != running ] || echo "FAIL $SECTION_FILE: it stopped the run before its last line (exit $rc)"
    kill_marked "$HERDR_GRAPH_TEST_RUN" "$SUITE_GROUP"
    rm -rf "${TEST_STATE:?}"
    [ "$SECTION_AT" != running ] || exit 1
}
# where the section is: running from its start, end once its last line ran; a signal clears it
SECTION_AT=""
trap suite_exit EXIT
# a signal (Ctrl-C, timeout's TERM, a closed terminal) exits through the EXIT trap too, so no loop
# of this run outlives it; engine.sh loop also ends once this run's scratch folder is gone
trap 'SECTION_AT=""; exit 130' INT
trap 'SECTION_AT=""; exit 143' TERM
trap 'SECTION_AT=""; exit 129' HUP
mkdir -p "$TEST_STATE/home" "$TEST_STATE/config" "$TEST_STATE/data" "$TEST_STATE/cache" "$TEST_STATE/runtime"; chmod 700 "$TEST_STATE/runtime"
export HOME="$TEST_STATE/home" XDG_CONFIG_HOME="$TEST_STATE/config" XDG_DATA_HOME="$TEST_STATE/data" \
    XDG_CACHE_HOME="$TEST_STATE/cache" XDG_RUNTIME_DIR="$TEST_STATE/runtime" XDG_STATE_HOME="$TEST_STATE"
# no herdr of the user's is reachable, even when a stub folder is gone: each PATH folder that holds
# a herdr is replaced by a scratch folder with the same tools but no herdr
# The agent CLIs a lane may start (kind.sh): the real ones are hidden like herdr, and fakes of
# claude, codex and opencode stand in, so every machine (a CI runner has none) sees the same kinds.
# A section that needs other kinds builds its own PATH.
AGENT_CLIS=" claude codex opencode gemini pi agy "
SUITE_PATH="" n=0
while IFS= read -r dir; do
    [ -n "$dir" ] || continue
    hide=0
    if [ "$dir" != "$FIX/stub-herdr" ] && [ -e "$dir/herdr" ]; then hide=1; fi
    for k in $AGENT_CLIS; do [ ! -e "$dir/$k" ] || hide=1; done
    if [ "$hide" -eq 1 ]; then
        n=$((n + 1)); mkdir -p "$TEST_STATE/path-$n"
        for t in "$dir"/*; do
            case "$AGENT_CLIS herdr " in *" ${t##*/} "*) continue ;; esac
            ln -s "$t" "$TEST_STATE/path-$n/${t##*/}"
        done
        dir="$TEST_STATE/path-$n"
    fi
    SUITE_PATH="$SUITE_PATH${SUITE_PATH:+:}$dir"
done < <(printf '%s\n' "$PATH" | tr ':' '\n')
# close-on-merge is on by default; the sections written before it expect a merged lane to wait for
# its release and close: off here, on again in section-closeonmerge.sh; section-finishagree.sh sets it
# on each call (its matrix compares the engine with finish_owner)
export HERDR_GRAPH_CLOSE_ON_MERGE=off
# prune is on by default too; only section-prune.sh tests it
export HERDR_GRAPH_PRUNE=off
# auto-ask is on by default too; the sections written before it expect a question to only wait: off
# here, on again in section-autoask.sh
export HERDR_GRAPH_AUTO_ASK=off
# the Herdr event chain waits HERDR_GRAPH_SIGNAL_GAP (5 s) between passes: off here, so the sections
# that send events one after another do not wait; section-coalesce.sh tests it
export HERDR_GRAPH_SIGNAL_GAP=0
# a tick starts the timer loop when none runs (engine.sh loop_ensure_for_facts): a loop of its own
# would tick the sections' lanes behind their backs; section-ticklock.sh tests it
export HERDR_GRAPH_NO_LOOP_ENSURE=1
# a lane's tick step may take 45 s and a tick run 60 s (engine.sh): under a full parallel suite a
# step can pass that by load alone, and its "DO look" event is then noise in a section that tests
# something else; section-handoff.sh and section-autorecord.sh set their own budgets to test them
export HERDR_GRAPH_LANE_BUDGET="${HERDR_GRAPH_LANE_BUDGET:-300}" HERDR_GRAPH_TICK_BUDGET="${HERDR_GRAPH_TICK_BUDGET:-300}"
# a tick waits up to HERDR_GRAPH_LAND_WAIT seconds (1) for its land job (engine.sh land), else the next
# tick prints its lines: the sections expect them in the same tick, so a long wait here; section-land.sh
# sets 0 to test the job outside the tick lock
export HERDR_GRAPH_LAND_WAIT="${HERDR_GRAPH_LAND_WAIT:-300}"

# no call, from any section, may reach a real herdr: the stub is first on PATH
mkdir -p "$TEST_STATE/agents"
for k in claude codex opencode; do printf '#!/bin/sh\nexit 0\n' >"$TEST_STATE/agents/$k"; chmod +x "$TEST_STATE/agents/$k"; done
SUITE_PATH="$SUITE_PATH:$TEST_STATE/agents"
# macOS has no timeout and no setsid: the stand-ins of fixtures/stub-compat, only for a tool the system lacks
for t in timeout setsid; do
    command -v "$t" >/dev/null 2>&1 && continue
    mkdir -p "$TEST_STATE/compat" && ln -s "$FIX/stub-compat/$t" "$TEST_STATE/compat/$t"
done
[ ! -d "$TEST_STATE/compat" ] || SUITE_PATH="$SUITE_PATH:$TEST_STATE/compat"
# macOS's mktemp gives /var/folders/..., a link into /private/var, whatever TMPDIR says: there the
# stand-in, first on PATH, prints the resolved path the scripts print (pwd -P, git rev-parse)
mt="$(mktemp -d)" && {
    if [ "$(cd "$mt" && pwd -P)" != "$mt" ]; then
        mkdir -p "$TEST_STATE/compat-first" && ln -s "$FIX/stub-compat/mktemp" "$TEST_STATE/compat-first/mktemp"
        HERDR_GRAPH_TEST_MKTEMP="$(command -v mktemp)"; export HERDR_GRAPH_TEST_MKTEMP
        SUITE_PATH="$TEST_STATE/compat-first:$SUITE_PATH"
    fi
    rmdir "$mt"
}
export PATH="$FIX/stub-open:$FIX/stub-herdr:$SUITE_PATH" HERDR_STUB_DIR="$TEST_STATE/herdr-stub"
# no test opens anything for real: every opener of fixtures/stub-open is a stub that records the call here (a
# FAIL at the section's end), and the scripts' opener (open_in_browser, src/common.sh) refuses the real
# one while HERDR_GRAPH_TEST_RUN is set; a test that opens sets HERDR_GRAPH_OPEN_CMD to
# fixtures/stub-open/record-open and reads HERDR_GRAPH_OPEN_LOG
export HERDR_GRAPH_REAL_OPENER_LOG="$TEST_STATE/real-opener.log"
unset HERDR_ENV HERDR_WORKSPACE_ID HERDR_GRAPH_OPEN_CMD HERDR_GRAPH_OPEN_LOG BROWSER GRAPH_BROWSER HERDR_GRAPH_BROWSER
mkdir -p "$HERDR_STUB_DIR"
unset HERDR_SOCKET_PATH
# nor a herdr found off PATH (herdr_bin in src/herdr.sh): the binary Herdr passes to its panes, an
# explicit HERDR_BIN or a Windows install folder. HOME is the scratch one, so ~/.local/bin holds none.
unset HERDR_BIN HERDR_BIN_PATH LOCALAPPDATA USERPROFILE
# nor the real gh: the engine reads pull requests through GRAPH_GH; a section that wants gh
# answers points it (or PATH) at the stub with its own GH_STUB_DIR
export GRAPH_GH="$FIX/stub-gh/gh" GH_STUB_DIR="$TEST_STATE/gh-stub"
mkdir -p "$GH_STUB_DIR"
# nor the Herdr config of the user (the panel footer names the shortcut it binds)
export HERDR_CONFIG_PATH="$TEST_STATE/herdr-config.toml"
# start.sh runs preflight.sh: no real install from the suite, and socat counts as present
# (section-preflight.sh sets its own stubs)
export GRAPH_SOCAT=true GRAPH_BREW=/nonexistent/brew GRAPH_APT_GET=/nonexistent/apt-get GRAPH_SUDO=/nonexistent/sudo
# nor the lanes of the checkout it is started in: status.sh and others also read the current
# folder's repository
cd "$TEST_STATE" || exit 1

# shellcheck source=plugins/herdr-graph-engineering/tests/_lib.sh
source "$HERE/_lib.sh"
# shellcheck source=plugins/herdr-graph-engineering/tests/_ghcache.sh
source "$HERE/_ghcache.sh"
# the suite runs on a computer whose data rules are set (answer none): before setup no ingest lane and
# no outside read runs. section-datarules*.sh use their own config folders.
data_rules_none "$XDG_CONFIG_HOME"

# the section gets its own state folder: lane.sh keeps a registry of repositories there
name="${section##*/}"
export XDG_STATE_HOME="$TEST_STATE/${name%.sh}"
if [ "$XDG_STATE_HOME/herdr-graph" = "$HERDR_GRAPH_TEST_REAL_STATE" ]; then
    echo "FAIL $name: its state folder is the real one ($HERDR_GRAPH_TEST_REAL_STATE)"; exit 1
fi
if [ "$(command -v herdr)" != "$FIX/stub-herdr/herdr" ]; then
    echo "FAIL $name: herdr is not the stub ($(command -v herdr))"; exit 1
fi
# a copy with one more line, which only a section that runs to its end reaches
mkdir -p "$TEST_STATE/section"
{ cat "$section"; printf '\nSECTION_AT=end\n'; } >"$TEST_STATE/section/$SECTION_FILE"
SECTION_AT=running CHECKS_RUN=0
# shellcheck source=/dev/null
source "$TEST_STATE/section/$SECTION_FILE"
if [ "$SECTION_AT" != end ]; then
    echo "FAIL $SECTION_FILE: it ended before its last line (a return, or a here-document with no end)"; fails=$((fails + 1))
elif [ "$CHECKS_RUN" -eq 0 ]; then
    echo "FAIL $SECTION_FILE: it ran no check"; fails=$((fails + 1))
fi
SECTION_AT=end

# every process the section started has ended: one whose command line or working folder lies in its
# scratch or its mark is a LEFTOVER, stopped here (by its group when it made one) and a FAIL
cd / || :
left="$(leftovers "$TEST_STATE/" "$HERDR_GRAPH_TEST_RUN/")"
if [ -n "$left" ]; then
    while read -r lp _ la; do echo "FAIL $name: LEFTOVER $lp $la"; fails=$((fails + 1)); done <<<"$left"
    stop_leftovers "$left"
fi
# no test reached a real browser opener (the stubs above, or open_in_browser's refusal)
if [ -s "$HERDR_GRAPH_REAL_OPENER_LOG" ]; then
    while IFS= read -r l; do echo "FAIL $name: $l (set HERDR_GRAPH_OPEN_CMD to the record-open stub)"; fails=$((fails + 1)); done <"$HERDR_GRAPH_REAL_OPENER_LOG"
fi

echo "---"
if [[ "$fails" -eq 0 ]]; then
    echo "ALL PASS"
    exit 0
else
    echo "$fails FAILURE(S)"
    exit 1
fi
