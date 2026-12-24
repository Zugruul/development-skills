#!/usr/bin/env bash
# section-startjobdies.sh -- sourced by run-tests.sh; do not run standalone.
# A start job (engine.sh start-job) that dies at each point of the start: the next tick goes on from its last
# finished step, with the same agent and one brief, and the slot of the dead job is free again.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }
# shellcheck source=plugins/herdr-graph-engineering/tests/_startresume.sh
. "$HERE/_startresume.sh"
# shellcheck source=plugins/herdr-graph-engineering/tests/_startjob.sh
. "$HERE/_startjob.sh"

echo "== startjobdies: a job that dies at each point goes on, with one agent and one brief =="
i=0
while IFS='|' read -r stop what; do
    i=$((i + 1)) l="p$i"
    jlane "$l"; jst '{}'; rm -f "${L_TMP:?}/stopped"
    L_STOP="$stop" L_FILE="$L_DIR/$l.yaml" ltick "$l" >/dev/null
    n=0; while [ ! -e "$L_TMP/stopped" ] && [ "$n" -lt 200 ]; do sleep 0.1; n=$((n + 1)); done
    check_eq "$what: the job was stopped" "yes" "$([ -e "$L_TMP/stopped" ] && echo yes || echo no)"
    jgone "$(jpid "$l")"
    ltick "$l" >/dev/null; jwait "$l" running; jidle
    check_eq "$what: one agent, one brief, no agent closed" "1 1 0" "$(lcount "agent start claude-$l-impl") $(lcount "agent prompt claude-$l-impl") $(lcount "pane close")"
    check_eq "$what: the node runs with it, and no start record is left" "running claude-$l-impl none" "$(ll "$l" '.nodes.impl | .status + " " + .agent + " " + (.start.step // "none")')"
    check "$what: the brief has the lane's own text" "build the $l thing" "$(jq -r --arg a "claude-$l-impl" '.agents[$a].last_prompt // ""' "$L_TMP/state.json")"
done <<'POINTS'
after claim --repo|claimed, nothing done yet
before --kind tab --intent|before the tab
after --kind agent --intent|before the agent
before --kind agent --entry|agent made, not recorded
after --kind agent --entry|agent recorded
after {output_path}|in the middle of the brief file
before brief send|brief written
after brief send|brief sent, not recorded
before --status running|before running is recorded
after --status running|after running is recorded
POINTS

echo "== startjobdies: the slot of a dead job is free again =="
jlane k1; jst '{}'
mkdir -p "$J_STARTS/slot.1"; printf '999999\n' >"$J_STARTS/slot.1/pid"; : >"$J_STARTS/slot.1/claim"
HERDR_GRAPH_START_JOBS=1 ltick k1 >/dev/null; jwait k1 running 200; jidle
check_eq "with one slot in all, the node starts" "running" "$(ll k1 .nodes.impl.status)"

jend
stop_loops
rm -rf "${L_TMP:?}"
