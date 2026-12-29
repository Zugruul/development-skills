#!/usr/bin/env bash
# section-noqueuetexts.sh -- sourced by run-tests.sh; do not run standalone.
# What the scripts say: afk on takes the old flags and does nothing with them, the hook and the resume block tell the
# orchestrator to decide in both modes, and a refused agent gets one message.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

# shellcheck source=plugins/herdr-graph-engineering/tests/_noqueue.sh
. "$HERE/_noqueue.sh"

echo "== noqueue: afk on and its old flags =="
ne session automerge off --repo "$NE_REPO" >/dev/null
nelane one look
out="$(ne session afk on --tiers 1 --lanes one --no-queued --cleanup)"
check "it is on" "AFK on, until you return" "$out"
check "the old flags do nothing, with a note" "NOTE: --tiers, --lanes, --no-queued, --cleanup" "$out"
check "it says that lanes work to their end" "Lanes work to their end without you." "$out"
check "it names where auto-merge is off" "auto-merge is off for: repo" "$out"
check_eq "the session keeps no tiers" "null null" "$(ne session show --json | jq -r '"\(.afk.tiers) \(.afk.lanes)"')"

echo "== noqueue: the resume block =="
ne session add --list needs --person access --title t --text "Sign in to the shop" >/dev/null
out="$(ne resume --repo "$NE_REPO")"
check "decide, with AFK on" "DECIDE: a question is a decision you make now." "$out"
check "the router decides the type" "LANE TYPE: the router table decides; hotfix" "$out"
check "AFK on: what waits for the user, and nobody is asked" "WAITING FOR THE USER (AFK is on: ask nobody" "$out"
check "with its item" "Sign in to the shop" "$out"
ne session afk off >/dev/null
out="$(ne resume --repo "$NE_REPO")"
check "decide, with AFK off" "DECIDE: a question is a decision you make now." "$out"
check "AFK off: what waits for the user" "WAITING FOR THE USER" "$out"

echo "== noqueue: the hook =="
mkdir -p "$XDG_STATE_HOME/herdr-graph/panes"
ne session set --key pane --value w1:p1 >/dev/null
ne session afk on >/dev/null
HK="$(cat "$PLUGIN/scripts/hook.sh")"
check "the AFK text: nobody is here" "AFK is on: nobody is here. Do what the message asks. Decide each question now" "$HK"
check "no dialog, and a decision is no item" "Open no dialog, and never make a decision an item." "$HK"
check "what the user must do goes under NEEDS YOU" "Only what the user must do (access, money, secret, final or limit: references/needs-person.md) goes under NEEDS YOU" "$HK"
check_absent "the rule that lost these items is gone" "add no NEEDS YOU item" "$HK"
check_eq "no text says that an item is a digest line under AFK" "" "$(grep -rlE "one digest line (in place|names it|names the drafts)|digest line in place of the item|DIGEST <n>|as one digest line \(" "$PLUGIN/references" "$PLUGIN/skills" "$PLUGIN/docs" "$PLUGIN/README.md")"
check_absent "the old text is gone" "a question waits under NEEDS YOU" "$HK"

echo "== noqueue: a refused agent gets one message =="
ne session afk off >/dev/null
nelane rf look
jq '.agents.rf = {name: "claude-rf", pane_id: "w2:p1", agent: "claude", agent_status: "idle", state_change_seq: 3, screen: "❯ "}' "$NE_TMP/state.json" >"$NE_TMP/s" && mv "$NE_TMP/s" "$NE_TMP/state.json"
nenode rf first --status running --agent claude-rf
mkdir -p "$NE_REPO/.git/herdr-graph/claims/rf"
jq -cn --arg r "$(nel rf .nodes.first.run)" '{kind: "refused", source: "denied-hook", run: $r, at: "2026-12-01T00:00:00Z", open: true, action: "push to the main branch", judged: true, reason: "", count: 1, total: 1, sums: []}' >"$NE_REPO/.git/herdr-graph/claims/rf/first.refused.json"
ne drift --repo "$NE_REPO" >/dev/null
check "the lane shows the refusal" "refused" "$(ne status --json --repo "$NE_REPO" --no-gh | jq -r '.[] | select(.lane == "rf") | .nodes[0].drift.kind')"
netick rf >/dev/null
check "the message" "Leave this action out. Do the rest, and name it as not done." "$(cat "$NE_REPO/.git/herdr-graph/reports/"rf-first-refused-*.txt 2>/dev/null)"
netick rf >/dev/null
check_eq "once for this refusal" 1 "$(nel rf '[.notes[] | select(.text | test("^refused first"))] | length')"

ne_end
