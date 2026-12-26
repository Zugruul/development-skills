#!/usr/bin/env bash
# section-lanestartlate.sh -- sourced by run-tests.sh; do not run standalone.
# A start that does not end in 3 minutes: the lane shows under NEEDS YOU with the reason and one command, never as
# working, and the engine says it once per reason (an event).
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }
# shellcheck source=plugins/herdr-graph-engineering/tests/_startresume.sh
. "$HERE/_startresume.sh"
# shellcheck source=plugins/herdr-graph-engineering/tests/_startjob.sh
. "$HERE/_startjob.sh"
# shellcheck source=plugins/herdr-graph-engineering/tests/_lanestart.sh
. "$HERE/_lanestart.sh"

echo "== lanestartlate: the worktree is not there after 3 minutes =="
ls_ session set --session graph --key orchestrator --value graph >/dev/null
ls_ session set --session graph --key pane --value w1:p1 >/dev/null
qlane l1; lw set --lane l1 --key owner --value graph
qst '{"create_delay": "hold"}'
ltick l1 >/dev/null
out="$(L_SKEW=100 ltick l1)"
check_absent "not late yet" "start-late" "$out"
check_eq "and shown as working" "working" "$(qview l1 .section)"
out="$(L_SKEW=200 ltick l1)"
check "after 3 minutes: an event line with the reason and one command" "DO l1 start-late -: its worktree is not ready; run: engine.sh start --lane l1" "$out"
check_eq "it is not shown as working" "needs" "$(qview l1 .section)"
check "the panel says why and what to do" "The start of this lane did not end in 3 min: its worktree is not ready. Run: engine.sh start --lane l1" "$(qview l1 .question)"
check_eq "it is the lane's own reason, not a question of an agent" "false 0" "$(qview l1 .question_live) $(qview l1 '.questions | length')"
check "engine.sh why says it" "its start is late: its worktree is not ready" "$(ls_ engine why --repo "$L_REPO" --lane l1)"
check "resume names the command" "run: engine.sh start --lane l1" "$(L_SKEW=200 ls_ resume --session graph --repo "$L_REPO" 2>&1)"
out="$(L_SKEW=260 ltick l1)"
check "the next tick says the same, so it is one event" "DO l1 start-late -: its worktree is not ready; run: engine.sh start --lane l1" "$out"
check_eq "one event" "1" "$(ls_ notify list --session graph 2>/dev/null | grep -c 'do-start-late')"
jgo; qrun l1
check_eq "once its agent runs, it shows as working again" "working  null" "$(qview l1 .section) $(qview l1 .question) $(ll l1 .lane_start)"
check_absent "and nothing is said" "start-late" "$(L_SKEW=500 ltick l1)"

echo "== lanestartlate: its first agent does not start =="
qlane l2; qst '{"start": "fail"}'
ltick l2 >/dev/null; qwait '.nodes.impl.start_error != null' l2 600; jidle
out="$(L_SKEW=200 ltick l2)"
check "the reason is the one of the node" "DO l2 start-late impl: herdr agent start claude-l2-impl:" "$out"
check_eq "it is not shown as working" "needs" "$(qview l2 .section)"
ljq '.start = "ok"'
out="$(ls_ engine start --repo "$L_REPO" --lane l2 2>&1)"; jidle
check "the command repairs it" "STARTED l2 impl claude-l2-impl" "$out"
check_eq "the node runs" "running" "$(ll l2 .nodes.impl.status)"

echo "== lanestartlate: the command, for a worktree that hangs =="
qlane l3; qst '{"create_delay": "hold"}'
ltick l3 >/dev/null; p="$(qpid l3)"; L_SKEW=200 ltick l3 >/dev/null
ljq '.create_delay = 0'
out="$(ls_ engine start --repo "$L_REPO" --lane l3 2>&1)"
check "it starts again" "DID l3 start: its worktree is made by a job" "$out"
check_eq "the job that hung is gone" "gone" "$(jalive "$p")"
qrun l3
check_eq "the lane runs, with one workspace" "running 1" "$(ll l3 .nodes.impl.status) $(jq '.workspaces | length' "$L_TMP/state.json")"

echo "== lanestartlate: lanes it does not name =="
qlane l4 user; qst '{}'
check_absent "a lane that waits for the user" "start-late" "$(L_SKEW=900 ltick l4)"
out="$(ls_ engine start --repo "$L_REPO" --lane l4 2>&1)"; rc=$?
check_rc "nor does the command start it" 6 "$rc"
check "it says how" "lane.sh set --lane l4 --key after --value now" "$out"
qlane l5; qst '{"create_delay": "hold"}'
ltick l5 >/dev/null
ls_ engine pause --repo "$L_REPO" --lane l5 --text "not now" >/dev/null 2>&1
check_absent "a paused lane" "start-late" "$(L_SKEW=200 ltick l5)"
check_eq "it shows as paused" "paused" "$(qview l5 .section)"
jgo

qend
stop_loops
rm -rf "${L_TMP:?}"
