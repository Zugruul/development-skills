#!/usr/bin/env bash
# section-lanestart.sh -- sourced by run-tests.sh; do not run standalone.
# The worktree of a queued lane is made by a job outside the tick's lane budget: however long it takes, the tick
# ends, the other lanes go on, and the lane gets one worktree, one workspace and one agent, all its own.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }
# shellcheck source=plugins/herdr-graph-engineering/tests/_startresume.sh
. "$HERE/_startresume.sh"
# shellcheck source=plugins/herdr-graph-engineering/tests/_startjob.sh
. "$HERE/_startjob.sh"
# shellcheck source=plugins/herdr-graph-engineering/tests/_lanestart.sh
. "$HERE/_lanestart.sh"

echo "== lanestart: a worktree that takes longer than the lane budget =="
# the create gives no answer until jgo: a tick that waited for it would be stopped at its budget
qlane a1; jlane other
qst '{"create_delay": "hold"}'
out="$(HERDR_GRAPH_LANE_BUDGET=25 ls_ engine tick --repo "$L_REPO" --no-gh --wait 2>&1)"
check_absent "the tick step is not stopped" "ran past the lane budget" "$out"
check "the tick says that a job makes the worktree" "DID a1 start: its worktree is made by a job" "$out"
check "another lane starts its agent in the same tick" "DID other start impl" "$out"
check_eq "the lane has left queued, under the claim of the job" "working alive" "$(ll a1 .state) $(jalive "$(qpid a1)")"
out="$(ltick a1)"
check "a tick meanwhile leaves the job alone" "WAIT a1 starts already" "$out"
jgo; qrun a1
check_eq "then its agent runs" "running claude-a1-impl" "$(ll a1 '.nodes.impl | .status + " " + .agent')"
check_eq "one create, one workspace" "1 1" "$(qmade a1)"
check_eq "the lane owns it" "worktree w-new1" "$(qowned a1)"
check_eq "with its path, and no claim is left" "$L_TMP/wt-a1 null" "$(ll a1 '.owned[] | select(.kind == "worktree") | .path') $(ll a1 .queue.claim)"

echo "== lanestart: a git worktree add that takes longer than the lane budget =="
qlane a2; qst '{}'; : >"$L_TMP/git-hold"
out="$(HERDR_GRAPH_LANE_BUDGET=25 ltick a2)"
check_absent "the tick step is not stopped" "ran past the lane budget" "$out"
check_eq "no agent yet" "waiting" "$(ll a2 '.nodes.impl.status // "waiting"')"
rm -f "${L_TMP:?}/git-hold"; qrun a2
check_eq "one worktree, and its agent runs" "1 1 running" "$(qmade a2) $(ll a2 .nodes.impl.status)"

echo "== lanestart: two ticks at once =="
qlane a3; qst '{"create_delay": "hold"}'
ltick a3 >/dev/null & t1=$!
ltick a3 >/dev/null & t2=$!
wait "$t1" "$t2"
jgo; qrun a3
check_eq "one create, one workspace, one agent" "1 1 1" "$(qmade a3) $(lcount "agent start claude-a3-impl")"

echo "== lanestart: a workspace that is not of this lane =="
qlane a4
qst '{"workspaces": [{"workspace_id": "w-foreign", "label": "a4", "worktree": {"repo_root": "/elsewhere", "checkout_path": "/elsewhere/a4"}}]}'
ltick a4 >/dev/null; qrun a4
check_eq "one with the same label is not taken" "worktree w-new1" "$(qowned a4)"
# the same, for a start that goes on after a stop
qlane a5
qst '{"workspaces": [{"workspace_id": "w-foreign", "label": "a5", "worktree": {"repo_root": "/elsewhere", "checkout_path": "/elsewhere/a5"}}]}'
L_CLAIM=.queue.claim.pid L_STOP="after --kind worktree --intent" L_FILE="$L_DIR/a5.yaml" ltick a5 >/dev/null
qstopped; ltick a5 >/dev/null; qrun a5
check_eq "nor by a start that goes on" "worktree w-new1" "$(qowned a5)"
# a workspace somebody opened on the branch's checkout before the lane started
qlane a6
git -C "$L_REPO" worktree add -q "$L_TMP/wt-a6" feat/a6
qst "$(jq -cn --arg c "$L_TMP/wt-a6" '{workspaces: [{workspace_id: "w-user", label: "mine", worktree: {repo_root: "/r", checkout_path: $c}}]}')"
ltick a6 >/dev/null; jidle
out="$(ltick a6)"
check "one on its own checkout: the start says so" "DO a6 start-queued; why: workspace w-user is open on $L_TMP/wt-a6 and is not of this lane" "$out"
check_eq "none is taken, none is made, and the lane is back in queued" " 0 1 queued" "$(qowned a6) $(qmade a6) $(ll a6 .state)"

echo "== lanestart: an answer that is an error, with the worktree there =="
qlane a7; qst '{"create_error": true}'
ltick a7 >/dev/null; qrun a7
check_eq "it is taken, and no second one is made" "worktree w-new1 1 1 running" "$(qowned a7) $(qmade a7) $(ll a7 .nodes.impl.status)"

echo "== lanestart: a lane that is closed while its worktree is made =="
qlane a8; qst '{"create_delay": "hold"}'
ltick a8 >/dev/null
(i=0; while [ "$i" -lt 600 ] && [ "$(ll a8 .queue.claim.ends 2>/dev/null)" != true ]; do sleep 0.1; i=$((i + 1)); done; jgo) & g=$!
out="$(ls_ engine close --repo "$L_REPO" --lane a8 --abandon --yes --text "not needed" 2>&1)"
wait "$g"; jidle
check "it closes" "CLOSED a8" "$out"
check_eq "its workspace is gone, and no agent was made" "0 0" "$(jq '[(.workspaces // [])[] | select(.label == "a8")] | length' "$L_TMP/state.json") $(lcount "agent start claude-a8")"

qend
stop_loops
rm -rf "${L_TMP:?}"
