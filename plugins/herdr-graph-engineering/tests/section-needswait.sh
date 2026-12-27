#!/usr/bin/env bash
# section-needswait.sh -- sourced by run-tests.sh; do not run standalone.
# A session need linked to a lane (session.sh add --list needs --lane L --repo R) waits while the lane
# is not settled: view.json's waiting_needs names it and status.sh --text says "waiting for the lane:
# <title>" under the lane; once no agent works and no node runs it is gone from there, with no new
# write. An unlinked need is never held. brief.sh send to an agent of the lane prints a NOTE line.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

W_TMP="$(mktemp -d)"
W_REPO="$W_TMP/repo"
git init -q -b main "$W_REPO" && git -C "$W_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
wx() { local s="$1"; shift; (cd "$W_REPO" && env -u HERDR_PANE_ID -u HERDR_PLUGIN_ID PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$W_TMP" HERDR_ENV=1 NO_COLOR=1 \
    HERDR_GRAPH_INTERVAL=0 HERDR_CTL_INTERVAL=0 HERDR_GRAPH_BRIEF_WAIT=1 XDG_CONFIG_HOME="$W_TMP/config" bash "$PLUGIN/scripts/$s.sh" "$@" 2>&1); }
w_agents() { # status of the lane's agent
    jq -cn --arg s "$1" '{agents: {graph: {name: "graph", pane_id: "w1:p1", agent: "claude", agent_status: "idle"},
        "claude-fix": {name: "claude-fix", pane_id: "w2:p1", agent: "claude", agent_status: $s, state_change_seq: 3, screen: "x"}}}' >"$W_TMP/state.json"
    : >"$W_TMP/calls.log"
}
w_view() { wx status --json --repo "$W_REPO" --no-gh | jq -c '[.[] | select(.lane == "fix")][0]'; }

echo "== needs wait: a linked need waits while its lane works =="
w_agents working
wx session set --key pane --value w1:p1 >/dev/null
wx lane new --repo "$W_REPO" --lane fix --pattern investigate --idea "a fix" --owner graph >/dev/null
wx lane node --repo "$W_REPO" --lane fix --node investigate --status running --agent claude-fix >/dev/null
check "a linked need is added" "ADDED needs 1" "$(wx session add --list needs --person access --title "Merge the fix" --text "Review the preview and merge it" --lane fix --repo "$W_REPO")"
wx session add --list needs --person access --title "Reload the plugins" --text "Type /reload-plugins" >/dev/null
W_V="$(w_view)"
check "the lane names the linked need while its agent works" '[{"session":"graph","id":1,"title":"Merge the fix"}]' "$(jq -c '.waiting_needs' <<<"$W_V")"
check "the unlinked need is never held" "1" "$(jq -c '.waiting_needs | length' <<<"$W_V")"
W_T="$(wx status --text --repo "$W_REPO" --no-gh)"
check "status.sh --text says it under the lane" "waiting for the lane: Merge the fix" "$W_T"
check_absent "status.sh --text: no line for the unlinked need" "waiting for the lane: Reload" "$W_T"

echo "== needs wait: brief.sh send to an agent of the lane names the held need =="
w_agents idle
printf 'Two more asks\n' >"$W_TMP/follow.md"
W_B="$(wx brief send --agent claude-fix --file "$W_TMP/follow.md")"
check "the follow-up is sent" "SENT " "$W_B"
check "and a NOTE names the held need" 'NOTE: needs #1 "Merge the fix" now waits for this lane' "$W_B"
check "one NOTE: the unlinked need is not named" "1" "$(grep -c '^NOTE:' <<<"$W_B")"

echo "== needs wait: the settled lane gives the need back, with no new write =="
w_agents "done"
wx lane node --repo "$W_REPO" --lane fix --node investigate --status "done" --result pass --agent claude-fix >/dev/null
W_V="$(w_view)"
check "no node runs and no agent works: nothing waits" "[]" "$(jq -c '.waiting_needs' <<<"$W_V")"
check_absent "status.sh --text: the waiting line is gone" "waiting for the lane:" "$(wx status --text --repo "$W_REPO" --no-gh)"
check "the need itself was never touched" "1 Merge the fix" "$(wx session show --json | jq -r '.needs[0] | "\(.id) \(.title)"')"
w_agents idle
W_B="$(wx brief send --agent graph --file "$W_TMP/follow.md")"
check_absent "a send to an agent of no linked lane prints no NOTE" "NOTE:" "$W_B"

stop_loops "$W_TMP" 2>/dev/null || true
rm -rf "${W_TMP:?}"
