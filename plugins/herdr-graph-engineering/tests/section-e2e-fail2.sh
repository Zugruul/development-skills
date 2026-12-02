#!/usr/bin/env bash
# section-e2e-fail2.sh -- sourced by run-tests.sh; do not run standalone.
# End to end, more failure paths, through the real engine tick (tests/_e2e.sh), each lane then
# taken on to closed: the user's "changes" on a human node back to the plan (preview); an agent that
# stops with no RESULT line (nudged once, then it ends).
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }
# shellcheck source=plugins/herdr-graph-engineering/tests/_e2e.sh
. "$HERE/_e2e.sh"
e2e_init
e2e session automerge on >/dev/null; e2e session autodone on >/dev/null; e2e session autoclose on >/dev/null
echo "== e2e fail: the user's changes on a human node go back to the plan =="
e2e_lane x-hum preview >/dev/null
e2e_tick x-hum >/dev/null
e2e_finish x-hum plan pass >/dev/null
out="$(e2e_finish x-hum review pass)"
check "human: the approval is asked" "DO x-hum ask approve" "$out"
e2e lane node --repo "$E_REPO" --lane x-hum --node approve --status "done" --result changes >/dev/null 2>&1
out="$(e2e_tick x-hum)"
check "human: changes take the retry edge to the plan" "DO x-hum retry approve: lane.sh retry --lane x-hum --node approve (reruns plan)" "$out"
e2e lane retry --repo "$E_REPO" --lane x-hum --node approve >/dev/null 2>&1
check "human: the planner runs again" "running" "$(e2e_l x-hum .nodes.plan.status)"
t="$(e2e_drive x-hum)"
e2e_happy x-hum "$t" squash

echo "== e2e fail: an agent that stops with no RESULT line is nudged, then ends =="
e2e_lane x-stop solo >/dev/null
e2e_tick x-stop >/dev/null
e2e_stop x-stop impl
check "stopped: drift sees it" "DRIFT x-stop/impl stopped" "$(e2e drift --repo "$E_REPO" 2>&1)"
e2e_tick x-stop >/dev/null
check "stopped: the engine nudges it once" "nudged impl run" "$(e2e_l x-stop '.notes[].text')"
check "stopped: with what to do" "Your turn ended without the RESULT line of node impl" "$(jq -r '.agents["claude-x-stop-impl"].last_prompt // ""' "$E_TMP/state.json")"
t="$(e2e_drive x-stop)"
e2e_happy x-stop "$t" squash

e2e_done
unset t out
