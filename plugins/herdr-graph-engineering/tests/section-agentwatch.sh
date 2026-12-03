#!/usr/bin/env bash
# section-agentwatch.sh -- sourced by run-tests.sh; do not run standalone.
# A working agent that cannot be reached (item 20): a steer its client shows queued and the agent
# has not read for HERDR_GRAPH_STEER_UNREAD seconds (600), and one tool call that runs for
# HERDR_GRAPH_LONG_CALL seconds (1200), each raise one DO line (an event: notify.sh do). A steer
# the agent read (it is no longer working) is forgotten; a call that changed starts its clock again.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

A_TMP="$(mktemp -d)"
A_REPO="$A_TMP/repo"
git init -q -b main "$A_REPO" && git -C "$A_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
A_SKEW=0
aw() { local s="$1"; shift; (cd "$A_REPO" && env -u HERDR_PANE_ID -u HERDR_GRAPH_IN_TICK XDG_CONFIG_HOME="$A_TMP/config" PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$A_TMP" GRAPH_GH=/nonexistent NO_COLOR=1 HERDR_GRAPH_TEST_SKEW="$([ "$s" = engine ] && echo "$A_SKEW" || echo 0)" bash "$PLUGIN/scripts/$s.sh" "$@" 2>&1); }
aagent() { # status screen
    jq -cn --arg st "$1" --arg sc "$2" '{agents: {a: {name: "claude-aw-impl", pane_id: "w1:p2", agent: "claude", agent_status: $st, state_change_seq: 4, cwd: "/w", screen: $sc}}}' >"$A_TMP/state.json"
}
A_STEERS="$XDG_STATE_HOME/herdr-graph/steers"
CALL=$'⏺ I run the full suite now.\n\n⏺ Bash(bash tests/run-tests.sh)\n  ⎿  Running…\n\n✻ Working… (esc to interrupt)'
aagent working "$CALL"
aw lane new --repo "$A_REPO" --lane aw --pattern solo --idea x --gate true >/dev/null
aw lane node --repo "$A_REPO" --lane aw --node impl --status running --agent claude-aw-impl >/dev/null

echo "== agentwatch: a steer unread for 10 minutes is an event =="
mkdir -p "$A_STEERS"
jq -cn --argjson t "$(date +%s)" '{agent: "claude-aw-impl", at: $t, file: "steer.md"}' >"$A_STEERS/claude-aw-impl.json"
check_absent "a steer queued just now: nothing" "steer-unread" "$(aw engine tick --repo "$A_REPO" --lane aw)"
A_SKEW=601
aagent working "$CALL"$'\n  Press up to edit queued messages'
out="$(aw engine tick --repo "$A_REPO" --lane aw)"
check "unread for 10 minutes: one DO line" "DO aw steer-unread: claude-aw-impl (impl) has not read the steer queued 10 min ago" "$out"
aagent working "$CALL"
out="$(aw engine tick --repo "$A_REPO" --lane aw)"
check_absent "Addition 13: a working agent whose screen no longer shows it queued took it: no DO line" "steer-unread" "$out"
check "and the steer is forgotten while it works on" "gone" "$([ -f "$A_STEERS/claude-aw-impl.json" ] && echo kept || echo gone)"
jq -cn --argjson t "$(date +%s)" '{agent: "claude-aw-impl", at: $t, file: "steer.md"}' >"$A_STEERS/claude-aw-impl.json"
aagent idle "$CALL"
A_SKEW=0
aw engine tick --repo "$A_REPO" --lane aw >/dev/null
check "an agent that is no longer working read it: the steer is forgotten" "gone" "$([ -f "$A_STEERS/claude-aw-impl.json" ] && echo kept || echo gone)"

echo "== agentwatch: one tool call of 20 minutes is an event =="
aagent working "$CALL"
A_SKEW=0
: >"$A_TMP/calls.log"
check_absent "an agent that just started working: nothing" "long-call" "$(aw engine tick --repo "$A_REPO" --lane aw)"
check_absent "and its screen is not read" "agent read claude-aw-impl" "$(cat "$A_TMP/calls.log")"
A_SKEW=301
check_absent "5 minutes with no state change: the screen is read, the call's clock starts" "long-call" "$(aw engine tick --repo "$A_REPO" --lane aw)"
check "it read the screen" "agent read claude-aw-impl" "$(cat "$A_TMP/calls.log")"
A_SKEW=1502
out="$(aw engine tick --repo "$A_REPO" --lane aw)"
check "the same call 20 minutes later: one DO line" "DO aw long-call: claude-aw-impl (impl) runs one tool call for 20 min: Bash(bash tests/run-tests.sh)" "$out"
aagent working $'⏺ Bash(bash tests/run-tests.sh)\n  ⎿  ok\n\n⏺ Read(README.md)\n  ⎿  Running…'
A_SKEW=1600
check_absent "another call: its clock starts again" "long-call" "$(aw engine tick --repo "$A_REPO" --lane aw)"
aagent working $'⏺ All done, I write the report now.\n\n✻ Working…'
A_SKEW=4000
check_absent "no call runs (prose last): nothing" "long-call" "$(aw engine tick --repo "$A_REPO" --lane aw)"

echo "== agentwatch: the roles and the docs say it =="
check "the orchestrate skill names the events" "steer-unread" "$(cat "$PLUGIN/skills/orchestrate/SKILL.md" "$PLUGIN"/references/*.md)"

rm -rf "${A_TMP:?}" "${A_STEERS:?}"
unset -f aw aagent
unset A_SKEW CALL
