#!/usr/bin/env bash
# section-lanetrust.sh -- sourced by run-tests.sh; do not run standalone.
# The folder trust dialog of a new repository, however it comes up: the node keeps its agent, nothing is typed into
# the dialog, the user gets one item, and after the answer the next tick sends the brief once.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }
# shellcheck source=plugins/herdr-graph-engineering/tests/_startresume.sh
. "$HERE/_startresume.sh"
# shellcheck source=plugins/herdr-graph-engineering/tests/_startjob.sh
. "$HERE/_startjob.sh"
# shellcheck source=plugins/herdr-graph-engineering/tests/_lanestart.sh
. "$HERE/_lanestart.sh"

# tprompts LANE: how many times the brief went to its agent; tyes LANE: the user answers the dialog
tprompts() { lcount "agent prompt claude-$1-impl"; }
tyes() { ljq "(.start, .prompt) = \"ok\" | .agents[\"claude-$1-impl\"] += {agent_status: \"idle\", screen: \"\", state_change_seq: 9}"; }
titems() { lneeds | tr '|' '\n' | grep -c "claude-$1-impl"; }
ls_ session set --session graph --key orchestrator --value graph >/dev/null
while IFS='|' read -r l state sent what; do
    echo "== lanetrust: $what =="
    jlane "$l"; lw set --lane "$l" --key owner --value graph; jst "$state"
    ltick "$l" >/dev/null; jidle
    check_eq "$what: the node waits, tied to its agent" "waiting claude-$l-impl claude-$l-impl" "$(ll "$l" '.nodes.impl | .status + " " + (.trust.agent // "none") + " " + (.start.agent // "none")')"
    check_eq "$what: one item for the user" "1" "$(titems "$l")"
    out="$(L_SKEW=400 ltick "$l")"; jidle
    check_absent "$what: the brief is not late, the dialog is open" "brief-late" "$out"
    check_eq "$what: no brief is sent while it is open, and still one agent and one item" "$sent 1 1" "$(tprompts "$l") $(lcount "agent start claude-$l-impl") $(titems "$l")"
    tyes "$l"
    ltick "$l" >/dev/null; qrun "$l"
    check_eq "$what: after the answer the next tick sends it once" "$((sent + 1)) running" "$(tprompts "$l") $(ll "$l" .nodes.impl.status)"
    check "$what: with the lane's own text" "build the $l thing" "$(jq -r --arg a "claude-$l-impl" '.agents[$a].last_prompt // ""' "$L_TMP/state.json")"
    ltick "$l" >/dev/null; jidle
    check_eq "$what: never again, and the item is gone" "$((sent + 1)) 0" "$(tprompts "$l") $(titems "$l")"
done <<'CASES'
t1|{"start": "not_ready"}|0|Herdr says that the agent is not ready
t2|{"start": "dialog"}|0|Herdr says that the agent started
t3|{"prompt": "dialog"}|1|the dialog comes up as the brief is sent
CASES

echo "== lanetrust: a send that was stopped while the dialog was open =="
jlane t4; jst '{}'
L_STOP="before brief send" L_FILE="$L_DIR/t4.yaml" ltick t4 >/dev/null; qstopped
ljq '.agents["claude-t4-impl"] += {agent_status: "blocked", screen: "Quick safety check: one you trust?\n ❯ 1. Yes, I trust this folder\n   2. No, exit", state_change_seq: 5}'
ltick t4 >/dev/null; jidle
check_eq "it does not count as sent" "waiting claude-t4-impl 0" "$(ll t4 '.nodes.impl | .status + " " + (.trust.agent // "none")') $(tprompts t4)"
tyes t4; ltick t4 >/dev/null; qrun t4
check_eq "after the answer it is sent once" "1 running" "$(tprompts t4) $(ll t4 .nodes.impl.status)"

echo "== lanetrust: an agent start whose answer is an error, with the agent there =="
jlane t5; jst '{"start": "late_error"}'
ltick t5 >/dev/null; qrun t5
check_eq "the agent is taken: one agent, one brief" "1 1 running" "$(lcount "agent start claude-t5-impl") $(tprompts t5) $(ll t5 .nodes.impl.status)"
unset -f tprompts tyes titems

qend
stop_loops
rm -rf "${L_TMP:?}"
