#!/usr/bin/env bash
# section-startjobstop.sh -- sourced by run-tests.sh; do not run standalone.
# A start job (engine.sh start-job) whose lane is paused, closed or gone, or whose node is taken back, while
# it runs: no brief goes out and no agent is left behind.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }
# shellcheck source=plugins/herdr-graph-engineering/tests/_startresume.sh
. "$HERE/_startresume.sh"
# shellcheck source=plugins/herdr-graph-engineering/tests/_startjob.sh
. "$HERE/_startjob.sh"

echo "== startjobstop: a lane paused while its start runs =="
jlane h1; jst '{"start_delay": "hold"}'
ltick h1 >/dev/null; jmade h1
lw pause --lane h1 --value pause --text "hold it"
jgo; jwait h1 waiting; jidle
check_eq "the job stops before the brief and keeps its agent" "waiting 1 0 0" "$(ll h1 .nodes.impl.status) $(lcount "agent start claude-h1-impl") $(lcount "agent prompt claude-h1-impl") $(lcount "pane close")"
check "and says why" "the lane is paused" "$(ll h1 .nodes.impl.wait)"
ljq '.start_delay = 0'
lw pause --lane h1 --value resume; ltick h1 >/dev/null; jwait h1 running; jidle
check_eq "after the resume: the same agent gets one brief" "running 1 1" "$(ll h1 .nodes.impl.status) $(lcount "agent start claude-h1-impl") $(lcount "agent prompt claude-h1-impl")"
jlane h2; jst '{"start_delay": "hold"}'
ltick h2 >/dev/null; jmade h2
lw pause --lane h2 --value pause --text "hold it"
pid="$(jpid h2)"; kill -9 "$pid" 2>/dev/null; jgone "$pid"
ltick h2 >/dev/null
check_eq "a paused lane whose job died shows no start" "waiting" "$(ll h2 .nodes.impl.status)"
jgo; jidle

echo "== startjobstop: a lane closed while its start runs =="
jlane c1; jst '{"start_delay": "hold", "workspaces": []}'
yq -i '(.owned[] | select(.kind == "worktree")) |= (.kind = "workspace" | del(.path))' "$L_DIR/c1.yaml"
ltick c1 >/dev/null; jmade c1; pid="$(jpid c1)"; jgo_ends c1 1
out="$(ls_ engine close --repo "$L_REPO" --lane c1 --force --yes --text "stop it" 2>&1)"
wait "$J_GO"
check "the close goes through" "CLOSED c1" "$out"
jidle
check_eq "the job is gone" "gone" "$(jalive "$pid")"
check_eq "no agent is left and none got a brief" "0 0" "$(jq '.agents // {} | length' "$L_TMP/state.json") $(lcount "agent prompt")"
check_eq "no owned entry of the closed lane is left open" "0" "$(yq -r '[.owned[] | select(.status == "owned" or .status == "creating" or .status == "transferred")] | length' "$L_DIR/closed/c1.yaml")"
# the lane file is gone at once: the job closes the agent that it made
jlane c2; jst '{"start_delay": "hold"}'
ltick c2 >/dev/null; jmade c2
mkdir -p "$L_DIR/closed"; mv "$L_DIR/c2.yaml" "$L_DIR/closed/c2.yaml"; yq -i '.state = "closed"' "$L_DIR/closed/c2.yaml"
jgo; jidle
check_eq "a lane that is gone: its new agent is closed, with no brief" "0 0" "$(jq '.agents // {} | length' "$L_TMP/state.json") $(lcount "agent prompt")"

echo "== startjobstop: a node taken back by the user while its start runs =="
jlane u1; jst '{"start_delay": "hold"}'
ltick u1 >/dev/null; jmade u1
lw node --lane u1 --node impl --status skipped --by user --text "not needed"
jgo; jidle
check_eq "the job sends no brief and leaves the node as the user set it" "skipped 0" "$(ll u1 .nodes.impl.status) $(lcount "agent prompt")"

jend
stop_loops
rm -rf "${L_TMP:?}"
