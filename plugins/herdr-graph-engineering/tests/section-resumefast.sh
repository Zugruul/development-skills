#!/usr/bin/env bash
# run-tests: alone
# section-resumefast.sh -- sourced by run-tests.sh; do not run standalone.
# resume.sh with many lanes (6 repositories, 15 open lanes, 60 closed ones): while the engine loop
# runs and each view.json is newer than its open lane files and live.json, resume reads the view as
# it is: it runs no tick, ends within a time limit and prints the same block as a run that ticks.
# A lane file or a live.json newer than the view, or no live loop, makes it tick as before.
# It runs alone (a timing bench).
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

RF_TMP="$(cd "$(mktemp -d)" && pwd -P)"
RF_LIMIT="${HERDR_GRAPH_TEST_RESUME_LIMIT:-5}"
RF_ST="$RF_TMP/state/herdr-graph"
rf() { local s="$1"; shift; (cd "$RF_TMP" && env -u HERDR_GRAPH_EVENT -u HERDR_GRAPH_IN_TICK PATH="$FIX/stub-herdr:$FIX/stub-gh:$PATH" HERDR_STUB_DIR="$RF_TMP" GH_STUB_DIR="$RF_TMP" \
    HERDR_PANE_ID=w1:p1 XDG_STATE_HOME="$RF_TMP/state" HERDR_GRAPH_NO_SIGNAL=1 HERDR_GRAPH_NO_LOOP_ENSURE=1 bash "$PLUGIN/scripts/$s.sh" "$@"); }
rf session set --key pane --value w1:p1 >/dev/null
rf session set --key orchestrator --value graph >/dev/null
rf session set --key scratch --value "$RF_TMP/scratch" >/dev/null
for i in 1 2 3 4 5 6; do
    git init -q -b main "$RF_TMP/repo$i" && git -C "$RF_TMP/repo$i" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
done
# each repository is open in Herdr, so resume reads all six
jq -cn --arg t "$RF_TMP" '{agents: {o: {name: "graph", pane_id: "w1:p1", agent: "claude", agent_status: "idle", state_change_seq: 3, screen: "x"}},
    workspaces: [range(1; 7) as $i | {workspace_id: "w\($i)", worktree: {repo_root: "\($t)/repo\($i)"}}]}' >"$RF_TMP/state.json"
rf lane new --repo "$RF_TMP/repo1" --lane l1a --pattern solo --idea "idea 1a" --owner graph --gate true --branch feat/l1a >/dev/null 2>&1
rf lane note --repo "$RF_TMP/repo1" --lane l1a --text "a note" >/dev/null
RF_SRC="$RF_TMP/repo1/.git/herdr-graph/l1a.yaml"
# the other lanes are copies of it: 15 open (3 in repositories 1 to 3, 2 in 4 to 6), 10 closed per repository
for i in 1 2 3 4 5 6; do
    d="$RF_TMP/repo$i/.git/herdr-graph"
    mkdir -p "$d/closed"
    for j in a b c; do
        [ "$i" -le 3 ] || [ "$j" != c ] || continue
        [ "$i$j" = 1a ] || sed -e "s/l1a/l$i$j/g" -e "s#/repo1\$#/repo$i#" -e "s/idea 1a/idea $i$j/" "$RF_SRC" >"$d/l$i$j.yaml"
    done
    for k in 0 1 2 3 4 5 6 7 8 9; do
        sed -e "s/l1a/c$i$k/g" -e "s#/repo1\$#/repo$i#" -e 's/^state: working$/state: closed/' "$RF_SRC" >"$d/closed/c$i$k.yaml"
    done
done
check "the fixture has 15 open lanes" "15" "$(find "$RF_TMP"/repo*/.git/herdr-graph -maxdepth 1 -name '*.yaml' | wc -l | tr -d ' ')"
check "and 60 closed ones" "60" "$(find "$RF_TMP"/repo*/.git/herdr-graph/closed -name '*.yaml' | wc -l | tr -d ' ')"
# ticks so far: each tick run of a lane folder adds one line to its ticktime.jsonl
rfticks() { cat "$RF_TMP"/repo*/.git/herdr-graph/ticktime.jsonl 2>/dev/null | wc -l | tr -d ' '; }
# the block without its first line (the RESUME line holds the time)
rfblock() { rf resume --session graph 2>/dev/null | sed 1d; }
# the live loop of this section: a process that only waits
sleep 600 &
RF_LOOP=$!
rfalive() { printf '%s\n' "$RF_LOOP" >"$RF_ST/loop.pid"; }

echo "== resumefast: without a live loop, resume ticks =="
rm -f "$RF_ST/loop.pid"
want="$(rfblock)"
check "the block shows the 15 open lanes" "LANES (15 open" "$want"
check_absent "and no closed lane" "lane c11 " "$want"
n0="$(rfticks)"
rfblock >/dev/null
check "a resume without a live loop ticks" "ticked" "$([ "$(rfticks)" -gt "$n0" ] && echo ticked || echo "no tick")"

echo "== resumefast: with a live loop and a current view, no tick, the same block, within $RF_LIMIT s =="
rfalive
n0="$(rfticks)"
t0="$(date +%s)"
got="$(rfblock)"
secs=$(($(date +%s) - t0))
check "no tick ran" "$n0" "$(rfticks)"
check_eq "the block is the same as the one a tick gives" "$want" "$got"
check "resume with 15 open and 60 closed lanes ends within $RF_LIMIT s (${secs}s)" "fast" "$([ "$secs" -lt "$RF_LIMIT" ] && echo fast || echo "${secs}s")"

echo "== resumefast: a lane file or live.json newer than the view makes it tick =="
sleep 1
touch "$RF_TMP/repo4/.git/herdr-graph/l4a.yaml"
n0="$(rfticks)"
got="$(rfblock)"
check "a lane file newer than its view.json: resume ticks" "ticked" "$([ "$(rfticks)" -gt "$n0" ] && echo ticked || echo "no tick")"
check_eq "with the same block" "$want" "$got"
n0="$(rfticks)"
rfblock >/dev/null
check "after that tick the view is current again: no tick" "$n0" "$(rfticks)"
sleep 1
printf '{"fetched": 1, "agents": {}}\n' >"$RF_TMP/repo2/.git/herdr-graph/live.json"
n0="$(rfticks)"
rfblock >/dev/null
check "a live.json newer than its view.json: resume ticks" "ticked" "$([ "$(rfticks)" -gt "$n0" ] && echo ticked || echo "no tick")"
n0="$(rfticks)"
rf resume --session graph --fetch >/dev/null 2>&1
check "--fetch always ticks" "ticked" "$([ "$(rfticks)" -gt "$n0" ] && echo ticked || echo "no tick")"

kill "$RF_LOOP" 2>/dev/null
wait "$RF_LOOP" 2>/dev/null
rm -rf "${RF_TMP:?}"
