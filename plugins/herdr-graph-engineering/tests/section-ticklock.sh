#!/usr/bin/env bash
# section-ticklock.sh -- sourced by run-tests.sh; do not run standalone.
# One tick at a time and no event lost (src/ticklock.sh, plan E.9): test_event_at_finish,
# test_tick_lock_stale, and the timer's single process (engine.sh loop --ensure).
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

K_TMP="$(mktemp -d)"
# the functions in a subshell of their own, as engine.sh uses them
# shellcheck source=/dev/null
kl() { (. "$PLUGIN/scripts/src/common.sh"; . "$PLUGIN/scripts/src/ticklock.sh"; "$@"); }

echo "== tick lock: test_event_at_finish =="
D="$K_TMP/d1"
check "the first request takes the lock" "0" "$(kl tick_request "$D"; echo $?)"
kl tick_run "$D"
# a caller's request while the holder runs: the flag stays, the lock is not taken
check "a request during the run does not take the lock" "1" "$(kl tick_request "$D"; echo $?)"
check "finish sees the flag: the holder runs once more" "0" "$(kl tick_finish "$D"; echo $?)"
kl tick_run "$D"
check "with no new request, finish ends" "1" "$(kl tick_finish "$D"; echo $?)"
check "the lock is free" "no" "$([ -d "$D/.tick" ] && echo yes || echo no)"
# a request between the release and the flag check: the request takes the lock itself
kl tick_request "$D" >/dev/null; kl tick_run "$D"
rm -f "$D/.tick/ident" "$D/.tick/pid"; kl lock_rmdir "$D/.tick"
check "a request after the release takes the lock itself" "0" "$(kl tick_request "$D"; echo $?)"
kl tick_run "$D"; kl tick_finish "$D" >/dev/null
# 200 detached requests during ticks: the last request is followed by a tick
D2="$K_TMP/d2"
mkdir -p "$D2"
ticker() { # one engine-like caller: request, then ticks while the flag asks
    # shellcheck source=/dev/null
    (. "$PLUGIN/scripts/src/common.sh"; . "$PLUGIN/scripts/src/ticklock.sh"
     tick_request "$D2" || exit 0
     while :; do tick_run "$D2"; date +%s%N >>"$D2/ticks"; sleep 0.01; tick_finish "$D2" || break; done)
}
for i in $(seq 1 200); do ticker & done
last_req="$(date +%s%N)"
wait
check "the last request is followed by a tick start" "yes" "$([ "$(tail -1 "$D2/ticks")" -ge "$last_req" ] 2>/dev/null && echo yes || echo no)"
check "bursts coalesce: far fewer ticks than requests" "yes" "$([ "$(wc -l <"$D2/ticks")" -lt 200 ] && echo yes || echo no)"

echo "== tick lock: test_tick_lock_stale =="
D3="$K_TMP/d3"
mkdir -p "$D3/.tick"; echo 999999 >"$D3/.tick/pid"
check "a lock with a dead pid is taken over" "0" "$(kl tick_request "$D3"; echo $?)"
kl tick_run "$D3"; kl tick_finish "$D3" >/dev/null
sleep 30 & live=$!
mkdir -p "$D3/.tick"; echo "$live" >"$D3/.tick/pid"
check "a live holder: the request returns" "1" "$(kl tick_request "$D3"; echo $?)"
check "and the loop log says who holds it" "tick lock held by $live" "$(cat "$D3/loop.log")"
kill "$live" 2>/dev/null; wait "$live" 2>/dev/null
rm -rf "$D3/.tick"; mkdir -p "$D3/.tick"; touch -t "$(date -d '-3 min' +%Y%m%d%H%M.%S 2>/dev/null || date -v-3M +%Y%m%d%H%M.%S)" "$D3/.tick"
check "a lock with no pid file, 3 min old, is taken over" "0" "$(kl tick_request "$D3"; echo $?)"
kl tick_run "$D3"; kl tick_finish "$D3" >/dev/null
mkdir -p "$D3/.tick"; touch -t "$(date -d '-10 sec' +%Y%m%d%H%M.%S 2>/dev/null || date -v-10S +%Y%m%d%H%M.%S)" "$D3/.tick"
check "a lock with no pid file, 10 s old, is left alone" "1" "$(kl tick_request "$D3"; echo $?)"
rm -rf "$D3/.tick"
check "lock_in and the tick lock share lock_reap (written once)" "2" "$(grep -c 'lock_reap' "$PLUGIN/scripts/src/common.sh" "$PLUGIN/scripts/src/ticklock.sh" | awk -F: '{s += ($2 > 0)} END {print s}')"

echo "== tick lock: the timer is one process =="
L_STATE="$K_TMP/state"
lp() { (env XDG_STATE_HOME="$L_STATE" HERDR_GRAPH_TICK_EVERY=1 PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$K_TMP" bash "$PLUGIN/scripts/engine.sh" loop --ensure); }
printf '{}' >"$K_TMP/state.json"
check "--ensure starts the loop" "LOOP STARTED" "$(lp)"
i=0; while [ "$i" -lt 50 ] && [ ! -s "$L_STATE/herdr-graph/loop.pid" ]; do sleep 0.1; i=$((i + 1)); done
check "a second --ensure starts no second process" "LOOP RUNNING" "$(lp)"
printf '{"fail": true}' >"$K_TMP/state.json"
kill "$(cat "$L_STATE/herdr-graph/loop.pid" 2>/dev/null)" 2>/dev/null
check "Herdr starts the timer at its startup" 'command = ["bash", "scripts/engine.sh", "loop", "--ensure"]' "$(cat "$PLUGIN/herdr-plugin.toml")"
L2_STATE="$K_TMP/state2"
printf '{}' >"$K_TMP/state.json"
(env XDG_STATE_HOME="$L2_STATE" HERDR_GRAPH_TICK_EVERY=1 PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$K_TMP" HERDR_PANE_ID=w1:p1 bash "$PLUGIN/scripts/resume.sh" --hook session-start </dev/null >/dev/null 2>&1)
i=0; while [ "$i" -lt 50 ] && [ ! -s "$L2_STATE/herdr-graph/loop.pid" ]; do sleep 0.1; i=$((i + 1)); done
check "a client's session-start hook starts it too" "started" "$([ -s "$L2_STATE/herdr-graph/loop.pid" ] && echo started)"
printf '{"fail": true}' >"$K_TMP/state.json"
kill "$(cat "$L2_STATE/herdr-graph/loop.pid" 2>/dev/null)" 2>/dev/null
check "the waiter's full sweep is gone (the tick replaces it)" "0" "$(grep -c -e sweep_due -e "reconcile \"\$session\" 1" "$PLUGIN/scripts/await.sh")"

echo "== tick lock: a tick starts the timer when a lane waits for GitHub facts and none runs =="
E_REPO="$K_TMP/erepo" E_STATE="$K_TMP/estate"
git init -q -b main "$E_REPO" && git -C "$E_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
et() { (cd "$E_REPO" && env -u HERDR_GRAPH_IN_TICK -u HERDR_GRAPH_NO_LOOP_ENSURE XDG_STATE_HOME="$E_STATE" HERDR_GRAPH_TICK_EVERY=600 GRAPH_GH=/nonexistent \
    PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$K_TMP" "$@"); }
printf '{}' >"$K_TMP/state.json"
et bash "$PLUGIN/scripts/lane.sh" new --repo "$E_REPO" --lane ro --pattern investigate --idea x >/dev/null 2>&1
et bash "$PLUGIN/scripts/engine.sh" tick --repo "$E_REPO" >/dev/null 2>&1
check "no lane with a pull request or branch: the tick starts no timer" "none" "$([ -s "$E_STATE/herdr-graph/loop.pid" ] && echo started || echo none)"
et bash "$PLUGIN/scripts/lane.sh" new --repo "$E_REPO" --lane br --pattern solo --idea x --gate true --branch feat/br >/dev/null 2>&1
mkdir -p "$E_STATE/herdr-graph"
# a dead timer: the loop that lane.sh new's tick started is killed (its loop.lock stays, with a dead
# pid); a live one holds loop.lock and no second loop starts
# the loop that tick started lives, so a later write's tick runs detached: it ends first, else it starts
# the killed timer again
i=0
# shellcheck disable=SC2009  # pgrep -f finds this shell too
while [ "$i" -lt 100 ] && ps -A -o args= | grep -F "tick --lane br --repo $E_REPO" | grep -qv grep; do sleep 0.1; i=$((i + 1)); done
e_live="$(cat "$E_STATE/herdr-graph/loop.lock/pid" 2>/dev/null)"
[ -z "$e_live" ] || { kill9_tree "$e_live"; i=0; while [ "$i" -lt 50 ] && kill -0 "$e_live"; do sleep 0.1; i=$((i + 1)); done; } 2>/dev/null
echo 999999 >"$E_STATE/herdr-graph/loop.pid"
et env HERDR_GRAPH_NO_LOOP_ENSURE=1 bash "$PLUGIN/scripts/engine.sh" tick --repo "$E_REPO" >/dev/null 2>&1
check "HERDR_GRAPH_NO_LOOP_ENSURE=1 (the test runs): no timer" "999999" "$(cat "$E_STATE/herdr-graph/loop.pid")"
et bash "$PLUGIN/scripts/engine.sh" tick --repo "$E_REPO" >/dev/null 2>&1
i=0; while [ "$i" -lt 50 ] && [ "$(cat "$E_STATE/herdr-graph/loop.pid" 2>/dev/null)" = 999999 ]; do sleep 0.1; i=$((i + 1)); done
e_pid="$(cat "$E_STATE/herdr-graph/loop.pid" 2>/dev/null)"
check "a lane with a branch and a dead timer: the tick starts it" "live" "$([ -n "$e_pid" ] && [ "$e_pid" != 999999 ] && kill -0 "$e_pid" 2>/dev/null && echo live || echo "dead ($e_pid)")"
et bash "$PLUGIN/scripts/engine.sh" tick --repo "$E_REPO" >/dev/null 2>&1
check "a second tick keeps the one timer" "$e_pid" "$(cat "$E_STATE/herdr-graph/loop.pid" 2>/dev/null)"
kill "$e_pid" 2>/dev/null
unset -f et

echo "== tick lock: a reader waits for a busy tick =="
W_REPO="$K_TMP/repo"
git init -q -b main "$W_REPO" && git -C "$W_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
wr() { (cd "$W_REPO" && env -u HERDR_GRAPH_IN_TICK XDG_STATE_HOME="$K_TMP/wstate" PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$K_TMP" bash "$PLUGIN/scripts/$1.sh" "${@:2}"); }
printf '{}' >"$K_TMP/state.json"
wr lane new --repo "$W_REPO" --lane w --pattern investigate --idea x >/dev/null 2>&1
W_DIR="$W_REPO/.git/herdr-graph"
# another tick holds the lock: a write's own tick is refused, so view.json is behind
sleep 2 & holder=$!
mkdir -p "$W_DIR/.tick"; echo "$holder" >"$W_DIR/.tick/pid"
wr lane ask --person access --repo "$W_REPO" --lane w --text "which one?" >/dev/null 2>&1
check "while the lock is held the write's tick is refused" "0" "$(jq '[.[] | select(.lane == "w") | .questions[]] | length' "$W_DIR/view.json")"
check "status.sh --wait waits for the busy tick and reads the new question" "1" "$(wr status --json --no-gh --wait | jq '[.[] | select(.lane == "w") | .questions[]] | length')"
wait "$holder" 2>/dev/null

echo "== tick lock: ticks do not pile up behind a held lock =="
# a test session of its own: the state folder and the session name are this section's
wp() { (cd "$W_REPO" && env -u HERDR_GRAPH_IN_TICK -u HERDR_GRAPH_EVENT XDG_STATE_HOME="$K_TMP/pstate" HERDR_SESSION=ticklock-test HERDR_GRAPH_SESSION=ticklock-test HERDR_GRAPH_NO_LOOP_ENSURE=1 HERDR_GRAPH_TICK_WAIT=20 PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$K_TMP" bash "$PLUGIN/scripts/$1.sh" "${@:2}"); }
sleep 30 & holder=$!
mkdir -p "$W_DIR/.tick"; echo "$holder" >"$W_DIR/.tick/pid"
rm -f "$W_DIR/.tick-again"
t0=$SECONDS
wp status --json --no-gh >/dev/null 2>&1
check "status.sh --json --no-gh returns at once while the lock is held" "yes" "$([ $((SECONDS - t0)) -lt 5 ] && echo yes || echo "no: $((SECONDS - t0))s")"
check "and starts no waiting tick: no waiter slot or mark" "0" "$(find "$W_DIR" -maxdepth 1 \( -name '.tick-wait' -o -name '.tick-waiter.*' \) | wc -l | tr -d ' ')"
check "its request is left for the holder (again flag)" "yes" "$([ -e "$W_DIR/.tick-again" ] && echo yes || echo no)"
pids="" npids=""
for i in 1 2 3 4; do wp engine tick --repo "$W_REPO" --no-gh >/dev/null 2>&1 & npids="$npids $!"; done
for i in 1 2 3 4; do wp engine tick --repo "$W_REPO" --no-gh --wait >/dev/null 2>&1 & pids="$pids $!"; done
sleep 3
left=0; for p in $npids; do kill -0 "$p" 2>/dev/null && left=$((left + 1)); done
check "8 concurrent ticks for one repo: the 4 that do not wait exited" "0" "$left"
# the other --wait readers take no lock and run no tick: they wait for the waiter's run (src/ticklock.sh tick_wait)
check "one waiter slot, one waiter mark" "1 1" "$(find "$W_DIR" -maxdepth 1 -name '.tick-wait' | wc -l | tr -d ' ') $(find "$W_DIR" -maxdepth 1 -name '.tick-waiter.*' | wc -l | tr -d ' ')"
sleep 1.1; : >"$K_TMP/released"
kill "$holder" 2>/dev/null; wait "$holder" 2>/dev/null
for p in $npids; do wait "$p" 2>/dev/null; done
for p in $pids; do wait "$p" 2>/dev/null; done
i=0; while [ "$i" -lt 100 ] && { [ -d "$W_DIR/.tick" ] || [ -e "$W_DIR/.tick-again" ]; }; do sleep 0.1; i=$((i + 1)); done
check "the tick asked for during the held lock ran after it (view.json is newer)" "yes" "$([ "$W_DIR/view.json" -nt "$K_TMP/released" ] && echo yes || echo no)"
check "and left no slot, mark or lock" "0" "$(find "$W_DIR" -maxdepth 1 \( -name '.tick-wait' -o -name '.tick-waiter.*' -o -name '.tick' \) | wc -l | tr -d ' ')"
unset -f wp

echo "== tick lock: only a reader that finds another reader waiting folds into a run =="
# kreader DIR OTHER: a reader asks while a live holder has the lock (with OTHER=yes, while another reader
# waits too); before it reaches its wait, that run ends and a later one starts and ends. Prints tick_wait's
# result: 0 it holds the lock and runs itself, 2 it folds into the later run
# shellcheck disable=SC2317,SC2329  # kl calls it
kreader() {
    local d="$1"
    mkdir -p "$d/.tick"; echo "$$" >"$d/.tick/pid"
    printf '5\n' >"$d/.tick-gen"; printf '4\n' >"$d/.tick-done"
    [ "$2" = no ] || { mkdir "$d/.tick-wait"; echo "$$" >"$d/.tick-wait/pid"; }
    tick_request "$d" && { echo "took the lock"; return; }
    rm -rf "${d:?}/.tick" "${d:?}/.tick-wait"
    printf '6\n' >"$d/.tick-gen"; printf '6\n' >"$d/.tick-done"
    tick_wait "$d" 5 "" "${TICK_REQ_GEN:-}"; echo "$?"
}
check_eq "a lone reader runs itself, also when a run started just after its request" "0" "$(kl kreader "$K_TMP/r1" no)"
check_eq "a second reader folds into that run, however slow it is" "2" "$(kl kreader "$K_TMP/r2" yes)"
unset -f kreader

echo "== tick lock: a reader runs once, also under a steady stream of requests =="
D4="$K_TMP/d4"
kl tick_request "$D4" >/dev/null; kl tick_run "$D4"; : >"$D4/.tick-again"
check "tick_release with the flag left: 0, so the caller hands it on" "0" "$(kl tick_release "$D4"; echo $?)"
check "and the lock is free, not taken again" "no" "$([ -d "$D4/.tick" ] && echo yes || echo no)"
rm -f "$D4/.tick-again"; kl tick_request "$D4" >/dev/null; kl tick_run "$D4"
check "tick_release with no flag: 1" "1" "$(kl tick_release "$D4"; echo $?)"
# requests keep coming (an engine loop, events, gates): before, the reader took the lock again
# after each run and a session-start hook never ended
( end=$((SECONDS + 20)); while [ "$SECONDS" -lt "$end" ] && [ ! -e "$K_TMP/stop" ]; do : >"$W_DIR/.tick-again"; sleep 0.05; done ) &
streamer=$!
t0=$SECONDS
wr status --json --no-gh --wait >/dev/null 2>&1
took=$((SECONDS - t0))
touch "$K_TMP/stop"; wait "$streamer" 2>/dev/null
check "status.sh ends while requests keep coming (one run, not one per request)" "yes" "$([ "$took" -lt 15 ] && echo yes || echo "no: ${took}s")"
i=0; while [ "$i" -lt 100 ] && [ -e "$W_DIR/.tick-again" ]; do sleep 0.1; i=$((i + 1)); done
check "the request left after it is run by a detached tick (no event lost)" "gone" "$([ -e "$W_DIR/.tick-again" ] && echo left || echo gone)"
i=0; while [ "$i" -lt 50 ] && [ -d "$W_DIR/.tick" ]; do sleep 0.1; i=$((i + 1)); done

echo "== tick lock: no tick holds the lock past its budget =="
# a lane whose every herdr call for its workspace hangs (120 s, its own output closed); a tick
# budget of 2 s; a test session and state folder of its own
B_TMP="$K_TMP/budget" B_REPO="$K_TMP/budget/repo"
mkdir -p "$B_TMP/hang" "$B_TMP/co"
git init -q -b main "$B_REPO" && git -C "$B_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
printf '{"agents": {"graph": {"name": "graph", "pane_id": "w1:p1", "agent": "claude", "agent_status": "working", "cwd": "/o"}}}' >"$B_TMP/state.json"
printf '#!/usr/bin/env bash\ncase " $* " in *w-sl*) exec sleep 120 </dev/null >/dev/null 2>&1 ;; esac\nexec %q "$@"\n' "$FIX/stub-herdr/herdr" >"$B_TMP/hang/herdr" && chmod +x "$B_TMP/hang/herdr"
wb() { (cd "$B_REPO" && env -u HERDR_GRAPH_IN_TICK -u HERDR_GRAPH_EVENT -u HERDR_PANE_ID ${B_SET:+HERDR_GRAPH_IN_TICK=1} XDG_STATE_HOME="$B_TMP/state" XDG_CONFIG_HOME="$B_TMP/config" HERDR_SESSION=ticklock-test HERDR_GRAPH_SESSION=ticklock-test HERDR_GRAPH_NO_LOOP_ENSURE=1 HERDR_GRAPH_TICK_BUDGET=2 GRAPH_GH=/nonexistent PATH="${B_HANG-$B_TMP/hang:}$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$B_TMP" bash "$PLUGIN/scripts/$1.sh" "${@:2}"); }
# the setup runs no tick (HERDR_GRAPH_IN_TICK=1) and no hang, so the first tick below runs the step
B_SET=1 B_HANG='' wb lane new --repo "$B_REPO" --lane sl --pattern solo --idea x --gate true --branch feat/sl --owner graph >/dev/null 2>&1
B_SET=1 B_HANG='' wb lane own --lane sl --kind worktree --id x --workspace w-sl --path "$B_TMP/co" --repo "$B_REPO" >/dev/null 2>&1
B_DIR="$B_REPO/.git/herdr-graph"
t0=$SECONDS
B_OUT="$(wb engine tick --repo "$B_REPO" --no-gh 2>&1)"
took=$((SECONDS - t0))
check "a slow lane step is stopped at the tick budget (at least 5 s), not the lane budget of 45 s" "ran past the lane budget of 5s" "$B_OUT"
check "the tick ends near its budget" "yes" "$([ "$took" -lt 15 ] && echo yes || echo "no: ${took}s")"
check "and releases the lock" "free" "$([ -d "$B_DIR/.tick" ] && echo held || echo free)"
# drift.sh and the hooks ask for a tick every few seconds: before, the status.sh tick ran again
# for each request and held the lock until they stopped
rm -f "$K_TMP/stop"
( end=$((SECONDS + 30)); while [ "$SECONDS" -lt "$end" ] && [ ! -e "$K_TMP/stop" ]; do : >"$B_DIR/.tick-again"; sleep 0.2; done ) &
streamer=$!
t0=$SECONDS
wb status --json --no-gh --repo "$B_REPO" >/dev/null 2>&1
took=$((SECONDS - t0))
touch "$K_TMP/stop"; wait "$streamer" 2>/dev/null
check "status.sh --json --no-gh under a stream of requests ends near the budget, not when they stop" "yes" "$([ "$took" -lt 15 ] && echo yes || echo "no: ${took}s")"
i=0; while [ "$i" -lt 300 ] && { [ -d "$B_DIR/.tick" ] || [ -e "$B_DIR/.tick-again" ]; }; do sleep 0.1; i=$((i + 1)); done
check "the requests it left are run by a detached tick (no event lost)" "gone" "$([ -e "$B_DIR/.tick-again" ] && echo left || echo gone)"
check "and the lock is free at the end" "free" "$([ -d "$B_DIR/.tick" ] && echo held || echo free)"

echo "== tick lock: the budget covers a tick of four repositories =="
# status.sh --json --no-gh ticks every repository in one run: before, each repository (and each run
# again) had a budget of its own, so the run, and a lock, went on for several budgets
M_ARGS=(--repo "$B_REPO") M_LAST=""
for i in 2 3 4; do
    M_LAST="$B_TMP/repo$i"
    git init -q -b main "$M_LAST" && git -C "$M_LAST" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
    B_SET=1 B_HANG='' wb lane new --repo "$M_LAST" --lane sl --pattern solo --idea x --gate true --branch feat/sl --owner graph >/dev/null 2>&1
    B_SET=1 B_HANG='' wb lane own --lane sl --kind worktree --id x --workspace w-sl --path "$B_TMP/co" --repo "$M_LAST" >/dev/null 2>&1
    M_ARGS+=(--repo "$M_LAST")
done
i=0; while [ "$i" -lt 300 ] && [ -d "$B_DIR/.tick" ]; do sleep 0.1; i=$((i + 1)); done
: >"$B_TMP/m-start"
t0=$SECONDS
wb engine tick --no-gh "${M_ARGS[@]}" >/dev/null 2>&1
took=$((SECONDS - t0))
check "a tick of 4 repositories, each with a slow lane step, ends near its budget and one step (not 4 steps)" "yes" "$([ "$took" -lt 12 ] && echo yes || echo "no: ${took}s")"
M_LD="$M_LAST/.git/herdr-graph"
i=0; while [ "$i" -lt 600 ] && { [ ! "$M_LD/view.json" -nt "$B_TMP/m-start" ] || [ -d "$M_LD/.tick" ]; }; do sleep 0.1; i=$((i + 1)); done
check "the repositories it did not start are ticked by a detached tick" "ticked" "$([ "$M_LD/view.json" -nt "$B_TMP/m-start" ] && echo ticked || echo "not ticked")"
check "and that tick frees the last lock" "free" "$([ -d "$M_LD/.tick" ] && echo held || echo free)"
unset -f wb

echo "== tick lock: the scope of a request (a lane-scoped holder serves a full request) =="
# before, the again flag had no scope: a lane-scoped holder took the loop's full request, ran
# only its own lane again, handed off with its --lane and deleted .tick-next, so the loop's full
# tick never ran while lane writes kept coming
D5="$K_TMP/d5"
check "a lane-scoped request takes the lock" "0" "$(kl tick_request "$D5" a; echo $?)"
check "and writes no full request" "absent" "$([ -e "$D5/.tick-again-all" ] && echo present || echo absent)"
kl tick_run "$D5" a
check "a full request while it is held does not take the lock" "1" "$(kl tick_request "$D5"; echo $?)"
check "and writes the full request" "present" "$([ -e "$D5/.tick-again-all" ] && echo present || echo absent)"
kl tick_run "$D5" a
check "a lane-scoped run keeps the full request" "present" "$([ -e "$D5/.tick-again-all" ] && echo present || echo absent)"
rm -f "$D5/.tick-again"
check "finish with only the full request: the holder runs once more" "0" "$(kl tick_finish "$D5"; echo $?)"
kl tick_run "$D5"
check "a full run removes the full request" "absent" "$([ -e "$D5/.tick-again-all" ] && echo present || echo absent)"
check "and then finish ends" "1" "$(kl tick_finish "$D5"; echo $?)"
kl tick_request "$D5" a >/dev/null; kl tick_run "$D5" a; : >"$D5/.tick-again-all"
check "tick_release with only the full request: 0, so the reader hands it on" "0" "$(kl tick_release "$D5"; echo $?)"
rm -f "$D5/.tick-again-all"
# a lane act deferred past the budget (lane_tick): a full run's defer is a full request, a
# lane-scoped run's defer is its own lane's
rm -f "$D5/.tick-again"; kl tick_defer "$D5" a
check "a lane-scoped run defers its own lane: no full request" "absent" "$([ -e "$D5/.tick-again-all" ] && echo present || echo absent)"
check "but the again flag" "present" "$([ -e "$D5/.tick-again" ] && echo present || echo absent)"
kl tick_defer "$D5"
check "a full run defers a lane as a full request" "present" "$([ -e "$D5/.tick-again-all" ] && echo present || echo absent)"
# shellcheck disable=SC2016  # a literal $r in the pattern
check "the engine defers a lane act only through tick_defer (no unscoped again flag)" "0" "$(grep -c 'lane_dir "$r")/.tick-again"' "$PLUGIN/scripts/engine.sh")"
rm -f "$D5/.tick-again" "$D5/.tick-again-all"

S_REPO="$K_TMP/srepo" S_STATE="$K_TMP/sstate"
git init -q -b main "$S_REPO" && git -C "$S_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
# the engine names lane files by the real path (on macOS the temp folder /var/... is /private/var/...):
# .tick-next below must hold the same names, so the repository path is the real one
S_REPO="$(cd "$S_REPO" && pwd -P)"
st() { (cd "$S_REPO" && env -u HERDR_GRAPH_IN_TICK -u HERDR_GRAPH_EVENT XDG_STATE_HOME="$S_STATE" HERDR_SESSION=ticklock-test HERDR_GRAPH_SESSION=ticklock-test HERDR_GRAPH_NO_LOOP_ENSURE=1 GRAPH_GH=/nonexistent PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$K_TMP" bash "$PLUGIN/scripts/$1.sh" "${@:2}"); }
printf '{}' >"$K_TMP/state.json"
st lane new --repo "$S_REPO" --lane a --pattern investigate --idea x >/dev/null 2>&1
st lane new --repo "$S_REPO" --lane b --pattern investigate --idea y >/dev/null 2>&1
S_DIR="$S_REPO/.git/herdr-graph"
S_OUT="$(st engine tick --repo "$S_REPO" --lane a --no-gh 2>&1)"
check "with no full request a lane-scoped tick runs only its lane" "absent" "$(grep -q '^OK b' <<<"$S_OUT" && echo present || echo absent)"
printf '%s\n' "$S_DIR/b.yaml" >"$S_DIR/.tick-next"
st engine tick --repo "$S_REPO" --lane a --no-gh >/dev/null 2>&1
check "a lane-scoped run never deletes .tick-next" "$S_DIR/b.yaml" "$(cat "$S_DIR/.tick-next" 2>/dev/null)"
: >"$S_DIR/.tick-again-all"
S_OUT="$(st engine tick --repo "$S_REPO" --lane a --no-gh 2>&1)"
check "a lane-scoped holder that sees the full request runs it without --lane (the lanes left)" "present" "$(grep -q "^OK b" <<<"$S_OUT" && echo present || echo absent)"
check "and still runs its own lane, also when .tick-next names only other lanes" "present" "$(grep -q "^OK a" <<<"$S_OUT" && echo present || echo absent)"
check "and the full run removes the full request" "absent" "$([ -e "$S_DIR/.tick-again-all" ] && echo present || echo absent)"
check "and takes .tick-next" "absent" "$([ -e "$S_DIR/.tick-next" ] && echo present || echo absent)"
: >"$S_DIR/.tick-again-all"
S_OUT="$(st engine tick --repo "$S_REPO" --lane a --no-gh --wait 2>&1)"
check "a reader runs only its own lane, once" "absent" "$(grep -q '^OK b' <<<"$S_OUT" && echo present || echo absent)"
i=0; while [ "$i" -lt 600 ] && { [ -d "$S_DIR/.tick" ] || [ -e "$S_DIR/.tick-again-all" ]; }; do sleep 0.1; i=$((i + 1)); done
check "and hands the full request to a detached tick without --lane" "absent" "$([ -e "$S_DIR/.tick-again-all" ] && echo present || echo absent)"
i=0; while [ "$i" -lt 600 ] && [ -d "$S_DIR/.tick" ]; do sleep 0.1; i=$((i + 1)); done
check "and that detached tick frees the lock" "free" "$([ -d "$S_DIR/.tick" ] && echo held || echo free)"
unset -f st

# every loop this section started, by its path, until none is left (run-tests.sh: LEFTOVER)
stop_loops
rm -rf "$K_TMP"
unset -f kl ticker lp wr
