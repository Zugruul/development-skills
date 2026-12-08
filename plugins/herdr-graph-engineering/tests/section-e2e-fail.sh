#!/usr/bin/env bash
# section-e2e-fail.sh -- sourced by run-tests.sh; do not run standalone.
# End to end, the common failure paths, through the real engine tick (tests/_e2e.sh), each lane
# then taken on to closed: a gate fail and its retry edge (solo); review changes back to the kept
# worker after the post step (pair). At no step is a lane open with nothing running and nothing asked.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }
# shellcheck source=plugins/herdr-graph-engineering/tests/_e2e.sh
. "$HERE/_e2e.sh"
e2e_init
e2e session automerge on >/dev/null; e2e session autodone on >/dev/null; e2e session autoclose on >/dev/null

echo "== e2e fail: a gate fail goes back to the implementer through its retry edge =="
e2e_lane x-gate solo >/dev/null
e2e_tick x-gate >/dev/null
touch "$E_TMP/gate-fail-x-gate"
e2e_finish x-gate impl pass >/dev/null
e2e_gate_wait x-gate tests
check "gate fail: recorded by the gate itself" "failed fail" "$(e2e_l x-gate '.nodes.tests.status + " " + .nodes.tests.result')"
out="$(e2e_tick x-gate)"
check_absent "gate fail: no DO retry line for the orchestrator" "DO x-gate retry tests" "$out"
check "gate fail: the engine reran impl itself" "1" "$(e2e_l x-gate .nodes.impl.retries)"
check "gate fail: impl runs again" "running" "$(e2e_l x-gate .nodes.impl.status)"
check "gate fail: the same agent gets the gate's log" "This run is a retry: gate tests failed. Read its log" "$(jq -r '.agents["claude-x-gate-impl"].last_prompt // ""' "$E_TMP/state.json")"
rm -f "$E_TMP/gate-fail-x-gate"
t="$(e2e_drive x-gate)"
check "gate fail: the second gate run passes and the lane lands" "step 1: impl ends pass" "$t"
e2e_happy x-gate "$t" squash

echo "== e2e fail: review changes go back to the worker, after the post step =="
e2e_lane x-rev pair >/dev/null
e2e_tick x-rev >/dev/null
e2e_finish x-rev impl pass >/dev/null
e2e_gate_wait x-rev tests
e2e_tick x-rev >/dev/null
out="$(e2e_finish x-rev review changes)"
check "changes: recorded by the engine" "DID x-rev recorded review changes" "$out"
check "changes: the post step posts the round first" "STARTED x-rev review-post" "$out"
check "changes: no retry before the post" "done" "$(e2e_l x-rev .nodes.impl.status)"
out="$(e2e_finish x-rev review-post pass)"
check_absent "changes: after the post no retry is left for the orchestrator" "DO x-rev retry review" "$out"
check "changes: the tick retries by itself" "review asked for changes, retry impl" "$(e2e_l x-rev '.history | join("\n")')"
check "changes: the worker runs again" "running" "$(e2e_l x-rev .nodes.impl.status)"
check "changes: the same agent, with the findings" "## Findings" "$(jq -r '.agents["claude-x-rev-impl"].last_prompt // ""' "$E_TMP/state.json")"
t="$(e2e_drive x-rev)"
check "changes: the second round passes and posts" "review-post ends pass" "$t"
e2e_happy x-rev "$t" squash

e2e_done
unset t out
