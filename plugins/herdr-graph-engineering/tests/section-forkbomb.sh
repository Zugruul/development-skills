#!/usr/bin/env bash
# section-forkbomb.sh -- sourced by run-tests.sh; do not run standalone.
# The timer never multiplies (a macOS user report: thousands of engine.sh loop and tick processes
# until the per-user process limit). One loop per user by an exclusive lock folder, never by a pid
# file read; no loop when the check itself fails; a timer tick never waits for the tick lock; a
# left-over reaper guard (.tick.reap) never blocks the stale rule; engine.sh loop --stop; a child
# that could not start makes the loop back off; the fetchers stay single-instance.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

FB_TMP="$(cd "$(mktemp -d)" && pwd -P)"
FB_REPO="$FB_TMP/repo"
git init -q -b main "$FB_REPO" && git -C "$FB_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
printf '{}' >"$FB_TMP/state.json"
# fbe RUN STATE SCRIPTS ARGS...: an engine command with its own test-run mark folder RUN (each loop
# leaves .engine-loop.<pid> in it) and state folder STATE
fbe() {
    local run="$1" st="$2" sc="$3"
    shift 3
    (cd "$FB_REPO" && env -u HERDR_GRAPH_PANEL -u HERDR_GRAPH_EVENT -u HERDR_GRAPH_IN_TICK PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$FB_TMP" \
        HERDR_GRAPH_TEST_RUN="$run" XDG_STATE_HOME="$st" HERDR_GRAPH_TICK_EVERY=1 GRAPH_GH=/nonexistent bash "$sc/engine.sh" "$@" </dev/null 2>&1)
}
fblive() { # run: the count of live loops (their marks)
    local f n=0
    for f in "$1"/.engine-loop.*; do
        [ -e "$f" ] || continue
        ! kill -0 "${f##*.}" 2>/dev/null || n=$((n + 1))
    done
    echo "$n"
}
fbwait() { # seconds command...: until the command succeeds (bounded)
    local end=$((SECONDS + $1))
    shift
    while [ "$SECONDS" -lt "$end" ]; do "$@" && return 0; sleep 0.2; done
    return 1
}
fbkill() { # run: end its loops
    local f
    for f in "$1"/.engine-loop.*; do [ -e "$f" ] && kill "${f##*.}" 2>/dev/null; done
    rm -rf "${1:?}"
}

echo "== forkbomb: many concurrent loop --ensure calls start exactly one loop =="
R1="$FB_TMP/run1" S1="$FB_TMP/st1"
mkdir -p "$R1" "$S1"
for _ in $(seq 1 20); do fbe "$R1" "$S1" "$PLUGIN/scripts" loop --ensure >/dev/null & done
wait
fbwait 30 test -s "$S1/herdr-graph/loop.pid"
sleep 3
check "20 concurrent --ensure: one live loop" "1" "$(fblive "$R1")"
check_eq "the loop, and so each of its ticks, runs at low priority" "yes" "$([ "$(ps -o ni= -p "$(cat "$S1/herdr-graph/loop.pid" 2>/dev/null)" 2>/dev/null | tr -d ' ')" -ge 10 ] && echo yes || echo no)"
check "the loop holds the loop lock with its pid" "$(cat "$S1/herdr-graph/loop.pid" 2>/dev/null)" "$(cat "$S1/herdr-graph/loop.lock/pid" 2>/dev/null)"
check "a later --ensure: running" "LOOP RUNNING" "$(fbe "$R1" "$S1" "$PLUGIN/scripts" loop --ensure)"

echo "== forkbomb: loop --stop stops the loop, and --ensure starts none until loop --start =="
check "loop --stop" "LOOP STOP" "$(fbe "$R1" "$S1" "$PLUGIN/scripts" loop --stop)"
fbwait 30 test "$(fblive "$R1")" = 0
check "the loop has ended" "0" "$(fblive "$R1")"
check "and released its lock" "free" "$([ -d "$S1/herdr-graph/loop.lock" ] && echo held || echo free)"
check "--ensure while stopped starts nothing" "LOOP STOPPED" "$(fbe "$R1" "$S1" "$PLUGIN/scripts" loop --ensure)"
sleep 2
check "no loop after that --ensure" "0" "$(fblive "$R1")"
check "loop --start starts it again" "LOOP STARTED" "$(fbe "$R1" "$S1" "$PLUGIN/scripts" loop --start)"
fbwait 30 test "$(fblive "$R1")" = 1
check "one loop after --start" "1" "$(fblive "$R1")"
check "the stop file is gone" "absent" "$([ -e "$S1/herdr-graph/loop.stop" ] && echo present || echo absent)"
check "--stop forks nothing before it writes the stop file (handled before the sourced files)" "loop --stop" "$(sed -n '/^set -uo pipefail/,/^HERE=/p' "$PLUGIN/scripts/engine.sh")"
fbkill "$R1"
# the storage epoch fence (src/epoch.sh): an unknown epoch refuses --stop too, with no write
R6="$FB_TMP/run6" S6="$FB_TMP/st6"
mkdir -p "$R6" "$S6/herdr-graph" && echo 2 >"$S6/herdr-graph/epoch"
out="$(fbe "$R6" "$S6" "$PLUGIN/scripts" loop --stop)"; rc=$?
check_rc "epoch 2: loop --stop refuses" 9 "$rc"
check "and says why" "PLUGIN TOO OLD" "$out"
check "and writes no stop file" "absent" "$([ -e "$S6/herdr-graph/loop.stop" ] && echo present || echo absent)"
rm -rf "${R6:?}" "${S6:?}"

echo "== forkbomb: --ensure when the owner read fails starts no loop =="
R2="$FB_TMP/run2" S2="$FB_TMP/st2"
mkdir -p "$R2" "$S2/herdr-graph/loop.lock/pid" "$S2/herdr-graph/loop.pid"
check "an unreadable owner: no new loop" "LOOP RUNNING" "$(fbe "$R2" "$S2" "$PLUGIN/scripts" loop --ensure)"
sleep 3
check "no loop runs" "0" "$(fblive "$R2")"
fbkill "$R2"
# a lock whose owner is dead is taken over
R3="$FB_TMP/run3" S3="$FB_TMP/st3"
mkdir -p "$R3" "$S3/herdr-graph/loop.lock" && echo 999999 >"$S3/herdr-graph/loop.lock/pid"
check "a dead owner: --ensure starts the loop" "LOOP STARTED" "$(fbe "$R3" "$S3" "$PLUGIN/scripts" loop --ensure)"
fbwait 30 test "$(fblive "$R3")" = 1
check "one loop" "1" "$(fblive "$R3")"
fbkill "$R3"

echo "== forkbomb: a timer tick never waits for a held tick lock =="
fbe "$FB_TMP/run4" "$FB_TMP/st4" "$PLUGIN/scripts" tick >/dev/null
T_DIR="$FB_REPO/.git/herdr-graph"
sleep 60 & holder=$!
mkdir -p "$T_DIR/.tick" && echo "$holder" >"$T_DIR/.tick/pid"
rm -f "$T_DIR/.tick-again"
t0=$SECONDS
HERDR_GRAPH_NO_LOOP_ENSURE=1 fbe "$FB_TMP/run4" "$FB_TMP/st4" "$PLUGIN/scripts" tick --act >/dev/null
check "the tick exits at once" "yes" "$([ $((SECONDS - t0)) -lt 10 ] && echo yes || echo "no: $((SECONDS - t0))s")"
check "and leaves the again flag for the holder" "present" "$([ -e "$T_DIR/.tick-again" ] && echo present || echo absent)"
kill "$holder" 2>/dev/null; wait "$holder" 2>/dev/null
rm -rf "${T_DIR:?}/.tick"

echo "== forkbomb: a left-over reaper guard never blocks the stale rule =="
# shellcheck source=/dev/null
fkl() { (. "$PLUGIN/scripts/src/common.sh"; . "$PLUGIN/scripts/src/ticklock.sh"; "$@"); }
D="$FB_TMP/d1"
mkdir -p "$D/.tick" "$D/.tick.reap" && echo 999999 >"$D/.tick/pid" && echo 999998 >"$D/.tick.reap/pid"
check "a dead lock and a guard of a dead reaper: the request takes the lock" "0" "$(fkl tick_request "$D"; echo $?)"
check "the guard is gone" "absent" "$([ -e "$D/.tick.reap" ] && echo present || echo absent)"
fkl tick_run "$D"; fkl tick_finish "$D" >/dev/null
mkdir -p "$D/.tick" "$D/.tick.reap" && echo 999999 >"$D/.tick/pid"
touch -t "$(date -d '-1 min' +%Y%m%d%H%M.%S 2>/dev/null || date -v-1M +%Y%m%d%H%M.%S)" "$D/.tick.reap"
check "a guard with no pid, 1 min old (its reaper was killed): the request takes the lock" "0" "$(fkl tick_request "$D"; echo $?)"
fkl tick_run "$D"; fkl tick_finish "$D" >/dev/null
sleep 30 & live=$!
mkdir -p "$D/.tick" "$D/.tick.reap" && echo 999999 >"$D/.tick/pid" && echo "$live" >"$D/.tick.reap/pid"
check "a guard of a live reaper is left alone" "1" "$(fkl tick_request "$D"; echo $?)"
check "and stays" "present" "$([ -d "$D/.tick.reap" ] && echo present || echo absent)"
kill "$live" 2>/dev/null; wait "$live" 2>/dev/null
rm -rf "${D:?}/.tick.reap"
mkdir -p "$D/.tick.reap"
check "a fresh guard with no pid is left alone" "1" "$(fkl tick_request "$D"; echo $?)"
rm -rf "${D:?}"

echo "== forkbomb: a child that cannot start makes the loop back off =="
# a copy of the scripts whose fetcher exits 126 (what bash gives when a command cannot start)
FB_COPY="$FB_TMP/copy"
mkdir -p "$FB_COPY" && cp -R "$PLUGIN/scripts" "$FB_COPY/"
printf '#!/usr/bin/env bash\nexit 126\n' >"$FB_COPY/scripts/ghfacts.sh"
R5="$FB_TMP/run5" S5="$FB_TMP/st5"
mkdir -p "$R5" "$S5"
fbe "$R5" "$S5" "$FB_COPY/scripts" loop --ensure >/dev/null
fbwait 30 grep -qs "back off" "$S5/herdr-graph/loop.log"
sleep 3
check "the loop logs the back-off" "could not start a child" "$(cat "$S5/herdr-graph/loop.log" 2>/dev/null)"
check "once per back-off, not once per cycle" "1" "$(grep -c "could not start a child" "$S5/herdr-graph/loop.log" 2>/dev/null)"
check "the loop stays (it backs off, it does not end)" "1" "$(fblive "$R5")"
fbkill "$R5"

echo "== forkbomb: the fetchers stay single-instance =="
G_ST="$FB_TMP/gst"
sleep 60 & holder=$!
mkdir -p "$G_ST/herdr-graph/gh/fetch.lock" "$G_ST/herdr-graph/costs.lock"
echo "$holder" >"$G_ST/herdr-graph/gh/fetch.lock/pid"
echo "$holder" >"$G_ST/herdr-graph/costs.lock/pid"
check "ghfacts.sh fetch with a live holder: BUSY" "BUSY" "$(cd "$FB_REPO" && XDG_STATE_HOME="$G_ST" GRAPH_GH=/nonexistent bash "$PLUGIN/scripts/ghfacts.sh" fetch 2>&1)"
[ ! -f "$PLUGIN/scripts/costs.sh" ] || check "costs.sh fetch with a live holder: BUSY" "BUSY" "$(cd "$FB_REPO" && XDG_STATE_HOME="$G_ST" HERDR_GRAPH_COSTS_EVERY=60 bash "$PLUGIN/scripts/costs.sh" fetch 2>&1)"
kill "$holder" 2>/dev/null; wait "$holder" 2>/dev/null

stop_loops
rm -rf "${FB_TMP:?}"
unset -f fbe fblive fbwait fbkill fkl
