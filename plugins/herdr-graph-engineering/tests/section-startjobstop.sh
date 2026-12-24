#!/usr/bin/env bash
# section-startjobstop.sh -- sourced by run-tests.sh; do not run standalone.
# A start job (engine.sh start-job) whose lane is paused, closed or gone, or whose node is taken back, while
# it runs: no brief goes out and no agent is left behind. And the limit: HERDR_GRAPH_START_JOBS at one time.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }
# shellcheck source=plugins/herdr-graph-engineering/tests/_startresume.sh
. "$HERE/_startresume.sh"
# shellcheck source=plugins/herdr-graph-engineering/tests/_startjob.sh
. "$HERE/_startjob.sh"

echo "== startjobstop: a lane paused while its start runs =="
jlane h1; jst '{"start_delay": 5}'
ltick h1 >/dev/null; jmade h1
lw pause --lane h1 --value pause --text "hold it"
jwait h1 waiting; jidle
check_eq "the job stops before the brief and keeps its agent" "waiting 1 0 0" "$(ll h1 .nodes.impl.status) $(lcount "agent start claude-h1-impl") $(lcount "agent prompt claude-h1-impl") $(lcount "pane close")"
check "and says why" "the lane is paused" "$(ll h1 .nodes.impl.wait)"
ljq '.start_delay = 0'
lw pause --lane h1 --value resume; ltick h1 >/dev/null; jwait h1 running; jidle
check_eq "after the resume: the same agent gets one brief" "running 1 1" "$(ll h1 .nodes.impl.status) $(lcount "agent start claude-h1-impl") $(lcount "agent prompt claude-h1-impl")"
jlane h2; jst '{"start_delay": 30}'
ltick h2 >/dev/null; jmade h2
lw pause --lane h2 --value pause --text "hold it"
kill -9 "$(jpid h2)" 2>/dev/null; sleep 0.2
ltick h2 >/dev/null
check_eq "a paused lane whose job died shows no start" "waiting" "$(ll h2 .nodes.impl.status)"
jidle

echo "== startjobstop: a lane closed while its start runs =="
jlane c1; jst '{"start_delay": 5, "workspaces": []}'
yq -i '(.owned[] | select(.kind == "worktree")) |= (.kind = "workspace" | del(.path))' "$L_DIR/c1.yaml"
ltick c1 >/dev/null; jmade c1; pid="$(jpid c1)"
out="$(ls_ engine close --repo "$L_REPO" --lane c1 --force --yes --text "stop it" 2>&1)"
check "the close goes through" "CLOSED c1" "$out"
jidle
check_eq "the job is gone" "gone" "$(jalive "$pid")"
check_eq "no agent is left and none got a brief" "0 0" "$(jq '.agents // {} | length' "$L_TMP/state.json") $(lcount "agent prompt")"
check_eq "no owned entry of the closed lane is left open" "0" "$(yq -r '[.owned[] | select(.status == "owned" or .status == "creating" or .status == "transferred")] | length' "$L_DIR/closed/c1.yaml")"
# the lane file is gone at once: the job closes the agent that it made
jlane c2; jst '{"start_delay": 4}'
ltick c2 >/dev/null; jmade c2
mkdir -p "$L_DIR/closed"; mv "$L_DIR/c2.yaml" "$L_DIR/closed/c2.yaml"; yq -i '.state = "closed"' "$L_DIR/closed/c2.yaml"
jidle
check_eq "a lane that is gone: its new agent is closed, with no brief" "0 0" "$(jq '.agents // {} | length' "$L_TMP/state.json") $(lcount "agent prompt")"

echo "== startjobstop: a node taken back by the user while its start runs =="
jlane u1; jst '{"start_delay": 4}'
ltick u1 >/dev/null; jmade u1
lw node --lane u1 --node impl --status skipped --by user --text "not needed"
jidle
check_eq "the job sends no brief and leaves the node as the user set it" "skipped 0" "$(ll u1 .nodes.impl.status) $(lcount "agent prompt")"

echo "== startjobstop: at most 3 starts at one time =="
for l in h1 h2 u1; do rm -f "${L_DIR:?}/${l:?}.yaml"; done
for l in m1 m2 m3 m4 m5; do jlane "$l"; done; jst '{"start_delay": 3}'
mst() { local l; for l in m1 m2 m3 m4 m5; do ll "$l" '.nodes.impl.status // "waiting"'; done; }
out="$(ls_ engine tick --repo "$L_REPO" --no-gh --wait 2>&1)"
check_eq "one tick claims 3 of 5 ready lanes" "3" "$(grep -c '^DID m[1-5] start impl' <<<"$out")"
check_eq "and says that the others wait" "2" "$(grep -c '^WAIT m[1-5] impl: 3 agent starts run now' <<<"$out")"
w="$(mst | awk '/waiting/ {print "m" NR; exit}')"
check "why says it too" "impl waits: 3 agent starts run now" "$(ls_ engine why --repo "$L_REPO" --lane "$w" 2>&1)"
check "and the view" "3 agent starts run now" "$(jq -r --arg l "$w" '.[] | select(.lane == $l) | .why' "$L_DIR/view.json")"
check_eq "a waiting lane is not claimed" "2" "$(mst | grep -c waiting)"
J_MAX=0; n=0
while [ "$n" -lt 400 ]; do
    c="$(mst)"
    s="$(grep -c starting <<<"$c")"; [ "$s" -le "$J_MAX" ] || J_MAX="$s"
    [ "$(grep -c running <<<"$c")" -lt 5 ] || break
    sleep 0.2; n=$((n + 1))
done
jidle
check_eq "all 5 run in the end, with no tick from outside" "5" "$(mst | grep -c running)"
check_eq "never more than 3 at one time ($J_MAX)" "ok" "$([ "$J_MAX" -le 3 ] && echo ok || echo "$J_MAX")"
check_eq "one agent and one brief each" "5 5" "$(lcount "agent start claude") $(lcount "agent prompt")"

echo "== startjobstop: the agent cap counts the starts that run =="
for l in m1 m2 m3 m4 m5; do rm -f "${L_DIR:?}/${l:?}.yaml"; done
for l in g1 g2 g3; do jlane "$l"; done; jst '{"start_delay": 3}'
HERDR_GRAPH_CAP=1 ls_ engine tick --repo "$L_REPO" --no-gh --wait >/dev/null 2>&1
jidle
check_eq "a cap of 1 and 3 ready lanes: one agent" "1" "$(lcount "agent start claude")"

# an agent in the list whose brief is on its way is one agent, not an agent and a start
rm -f "${L_DIR:?}"/g[1-3].yaml
jlane k1; jlane k2; jst '{"prompt_delay": 10}'
export HERDR_GRAPH_CAP=2
ltick k1 >/dev/null
n=0; while [ "$(ll k1 '.nodes.impl.start.step // ""')" != sending ] && [ "$n" -lt 200 ]; do sleep 0.1; n=$((n + 1)); done
ltick k2 >/dev/null
n=0; while [ "$(lcount "agent start claude-k2-impl")" -lt 1 ] && [ "$(ll k2 '.nodes.impl.wait // ""')" = "" ] && [ "$n" -lt 80 ]; do sleep 0.1; n=$((n + 1)); done
check_eq "a cap of 2 with one agent that waits for its brief: the second starts" "1 " "$(lcount "agent start claude-k2-impl") $(ll k2 '.nodes.impl.wait // ""')"
jwait k1 running; jwait k2 running; jidle
unset HERDR_GRAPH_CAP

unset -f mst
jend
stop_loops
rm -rf "${L_TMP:?}"
