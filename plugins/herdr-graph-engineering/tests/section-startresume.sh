#!/usr/bin/env bash
# section-startresume.sh -- sourced by run-tests.sh; do not run standalone.
# A start stopped at any point between "agent created" and "node running" goes on from its last finished
# step (engine.sh start_node, .nodes[N].start): the same agent, one complete brief, sent once.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }
# shellcheck source=plugins/herdr-graph-engineering/tests/_startresume.sh
. "$HERE/_startresume.sh"

echo "== startresume: a start stopped at each point goes on, with one agent and one brief =="
i=0
while IFS='|' read -r stop what; do
    i=$((i + 1)) l="p$i"
    llane "$l"
    lst '{"unique_names": true}'; rm -f "$L_TMP/stopped"
    L_STOP="$stop" L_FILE="$L_DIR/$l.yaml" ls_ engine start --repo "$L_REPO" --lane "$l" --node impl >/dev/null 2>&1
    check "$what: the start was stopped" "yes" "$([ -e "$L_TMP/stopped" ] && echo yes || echo no)"
    case "$stop" in *"brief send" | *"--status running")
        [ "$stop" = "before brief send" ] || check_eq "$what: the agent had its brief" "1" "$(lcount "agent prompt claude-$l-impl")" ;;
    *) check_eq "$what: not running before its brief was sent" "starting" "$(ll "$l" .nodes.impl.status)" ;;
    esac
    # Herdr gives the folder of the agent's tab; the stub gives /w
    C="$L_REPO" jq -c '.agents[]?.cwd = env.C' "$L_TMP/state.json" >"$L_TMP/s.json" && mv "$L_TMP/s.json" "$L_TMP/state.json"
    ltick "$l" >/dev/null; ltick "$l" >/dev/null
    check_eq "$what: one agent start" "1" "$(lcount "agent start claude-$l-impl")"
    check_eq "$what: the brief is sent once" "1" "$(lcount "agent prompt claude-$l-impl")"
    check_eq "$what: that agent is never closed" "0" "$(lcount "pane close")"
    check_eq "$what: the node runs with it" "running claude-$l-impl" "$(ll "$l" '.nodes.impl | "\(.status) \(.agent)"')"
    b="$(jq -r --arg a "claude-$l-impl" '.agents[$a].last_prompt // ""' "$L_TMP/state.json")"
    check "$what: the brief has the lane's own text" "## Brief"$'\n'"build the $l thing" "$b"
    check "$what: and the run id of the node" "Run id: $(ll "$l" .nodes.impl.run)" "$b"
    check_eq "$what: it is the file at the node's output" "$b" "$(cat "$(ll "$l" '.nodes.impl.output | sub("\.md$"; ".brief.md")')" 2>/dev/null)"
    check_eq "$what: no start record is left" "null" "$(ll "$l" .nodes.impl.start)"
done <<'POINTS'
before --kind agent --entry|agent made, not recorded
after --kind agent --entry|agent recorded
after {output_path}|in the middle of the brief file
before brief send|brief written
after brief send|brief sent, not recorded
before --status running|before running is recorded
after --status running|after running is recorded
POINTS

stop_loops
rm -rf "${L_TMP:?}"
