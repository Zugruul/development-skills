#!/usr/bin/env bash
# section-lanestartdies.sh -- sourced by run-tests.sh; do not run standalone.
# The job that makes a lane's worktree dies at each point of the start: the next tick takes what it made and goes
# on, with one worktree, one workspace and one agent.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }
# shellcheck source=plugins/herdr-graph-engineering/tests/_startresume.sh
. "$HERE/_startresume.sh"
# shellcheck source=plugins/herdr-graph-engineering/tests/_startjob.sh
. "$HERE/_startjob.sh"
# shellcheck source=plugins/herdr-graph-engineering/tests/_lanestart.sh
. "$HERE/_lanestart.sh"

echo "== lanestartdies: a start that is stopped at each point goes on =="
i=0
while IFS='|' read -r stop what; do
    i=$((i + 1)) l="q$i"
    qlane "$l"; qst '{}'
    L_CLAIM=.queue.claim.pid L_STOP="$stop" L_FILE="$L_DIR/$l.yaml" ltick "$l" >/dev/null
    n=0; while [ ! -e "$L_TMP/stopped" ] && [ "$n" -lt 300 ]; do sleep 0.1; n=$((n + 1)); done
    check_eq "$what: the start was stopped" "yes" "$([ -e "$L_TMP/stopped" ] && echo yes || echo no)"
    qstopped
    ltick "$l" >/dev/null; qrun "$l"
    check_eq "$what: one create, one workspace, one agent" "1 1 1" "$(qmade "$l") $(lcount "agent start claude-$l-impl")"
    check_eq "$what: the lane owns it, and the node runs" "worktree w-new1 running" "$(qowned "$l") $(ll "$l" .nodes.impl.status)"
    check_eq "$what: nothing is left half-made" "null 0" "$(ll "$l" .queue.claim) $(ll "$l" '[.owned[] | select(.status == "creating")] | length')"
done <<'POINTS'
after --to working|the lane has left queued
before --kind worktree --intent|before the intent
after --kind worktree --intent|intent recorded, nothing made
before --kind worktree --entry|worktree made, not recorded
after --kind worktree --entry|worktree recorded
before --key workspace|before the workspace is set
POINTS

qend
stop_loops
rm -rf "${L_TMP:?}"
