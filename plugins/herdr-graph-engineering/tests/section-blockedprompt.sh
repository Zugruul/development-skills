#!/usr/bin/env bash
# section-blockedprompt.sh -- sourced by run-tests.sh; do not run standalone.
# An open permission prompt and another open dialog are NEEDS YOU items that only the user answers: the
# engine presses nothing. And the refused action of a monitor lane, with a result, and with work in the background.
# shellcheck disable=SC2016  # single quotes: jq programs and literal instruction text
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }
# shellcheck source=plugins/herdr-graph-engineering/tests/_blockeditem.sh
. "$HERE/_blockeditem.sh"

echo "== blockedprompt: a refusal, then a result: no item =="
blane r2
bhook denied "$B_DENY" >/dev/null
bhook stop '{"last_assistant_message":"NODE impl RESULT: fail /tmp/x.md","background_tasks":[]}' >/dev/null
bagent "$B_AG" idle
bview
check_eq "the result wins" "0" "$(bv r2 '(.blocks // []) | length')"

echo "== blockedprompt: work in the background shows no item yet =="
blane r5
bhook denied "$B_DENY" >/dev/null
bagent "$B_AG" idle "$(grep -v "RESULT:" "$FIX/screen-claude-background.txt")"
bview; bview
check_eq "not judged yet: no item" "0" "$(bv r5 '(.blocks // []) | length')"
bagent "$B_AG" idle "I stop here."
bview; bview
check_eq "the work ended: the item shows" "refused" "$(bv r5 '.blocks[0].kind')"

echo "== blockedprompt: a monitor lane =="
blane mon monitor monitor targets=x
bhook denied "$B_DENY" >/dev/null
bhook stop "$B_STOP" >/dev/null
bagent "$B_AG" "done"
bview
check_eq "a check that ended with a refusal and no step: an item" "refused" "$(bv mon '.blocks[0].kind')"
bhook prompt '{"prompt":"check now"}' >/dev/null
bhook denied "$B_DENY" >/dev/null
bhook stop '{"last_assistant_message":"NODE monitor STEP: check1 pass r.md","background_tasks":[]}' >/dev/null
bagent "$B_AG" "done"
bview
check_eq "a check that reported its step: none" "0" "$(bv mon '(.blocks // []) | length')"

echo "== blockedprompt: an open permission prompt, and another dialog =="
blane p1
bhook permission '{"tool_name":"Bash","tool_input":{"command":"npm publish --dry-run"}}' >/dev/null
bagent "$B_AG" blocked "Do you want to proceed?"
: >"$B_TMP/calls.log"
bview
check_eq "a permission item with its action" "permission Run a command: npm publish --dry-run" "$(bv p1 '.blocks[] | "\(.kind) \(.action)"')"
check "resume.sh: only the user answers it" "waits for a permission: only the user answers it, in its pane" "$(bs resume --repo "$B_REPO" 2>&1)"
B_OUT="$(bs drift --repo "$B_REPO" 2>&1 | grep 'p1/impl')"
check "drift.sh says the same" "only the user answers it, in its pane" "$B_OUT"
check_absent "drift.sh never asks to relay it" "lane.sh ask" "$B_OUT"
check "lane.sh item: not stale" "OPEN: p1 waits for the user" "$(bs lane item --repo "$B_REPO" --lane p1 2>&1)"
bs engine tick --repo "$B_REPO" --lane p1 --wait >/dev/null 2>&1
B_PF="$B_TMP/brief.txt"; echo hello >"$B_PF"
B_P="$(jq -r --arg a "$B_AG" '.agents[$a].pane_id' "$B_TMP/state.json")"
check "brief.sh refuses" "is blocked on a dialog" "$(HERDR_GRAPH_BRIEF_WAIT=1 bs brief send --agent "$B_AG" --pane "$B_P" --file "$B_PF" 2>&1)"
check "model-switch.sh refuses" "it is blocked" "$(bs model-switch --agent "$B_AG" --pane "$B_P" --model opus 2>&1)"
bs engine start --repo "$B_REPO" --lane p1 --node impl >/dev/null 2>&1
check_absent "the tick, brief.sh, model-switch.sh and a start press nothing in it" "send-keys" "$(cat "$B_TMP/calls.log")"
check_absent "and send no text" "agent prompt $B_AG" "$(cat "$B_TMP/calls.log")"
check_absent "nor type any" "send-text" "$(cat "$B_TMP/calls.log")"
rm -f "$B_DIR/claims/p1/impl.json"
bview
check_eq "blocked with no hook: another dialog" "dialog" "$(bv p1 '.blocks[] | "\(.kind)\(.action)"')"
bagent "$B_AG" working
bview
check_eq "answered: the item goes" "0" "$(bv p1 '.blocks | length')"

echo "== blockedprompt: [dismiss] on the card hides one item, never the next =="
blane p2
bagent "$B_AG" blocked "Pick one: 1. yes 2. no"
bview
bdismiss() { bs ui-asks dismiss-block --repo "$(bv p2 .root)" --lane p2 --node impl --agent "$B_AG" --gen "$1" 2>&1; }
bsee() { bv p2 '"\(.section) \([.blocks[].kind] | join(",")) \([.attention[] | select(test("is blocked"))] | length)"'; }
check_eq "a dialog item under NEEDS YOU" "needs dialog 1" "$(bsee)"
bdismiss "dialog:other:1" >/dev/null
bview
check_eq "another generation hides nothing" "needs dialog 1" "$(bsee)"
B_GEN="$(bv p2 '.blocks[0].gen')"
check "dismiss-block says so" "DISMISSED p2 impl pane item" "$(bdismiss "$B_GEN")"
bview; bview
check_eq "it leaves blocks, attention and NEEDS YOU, and stays gone" "working  0" "$(bsee)"
check_eq "its node and the live state do not change" "blocked blocked" "$(bv p2 '.nodes[] | select(.node == "impl") | "\(.drift.kind) \(.live)"')"
bagent "$B_AG" working
bagent "$B_AG" blocked "Pick another: 1. yes 2. no"
bview
check_eq "the next dialog of the same agent shows" "needs dialog 1" "$(bsee)"
bdismiss "$(bv p2 '.blocks[0].gen')" >/dev/null
bhook permission '{"tool_name":"Bash","tool_input":{"command":"npm publish"}}' >/dev/null
bview
check_eq "a permission prompt after it shows too" "needs permission 1" "$(bsee)"
bdismiss "$(bv p2 '.blocks[0].gen')" >/dev/null
bview
check_eq "and is dismissed by its own generation" "working  0" "$(bsee)"
check "dismiss-block without a generation is refused" "usage" "$(bs ui-asks dismiss-block --repo /r --lane p2 --node impl --agent x 2>&1)"

echo "== blockedprompt: the contract =="
B_SCH="$PLUGIN/references/view.schema.json"
check_eq "blocks is optional in a lane entry" "array false" "$(jq -r '."$defs".lane | "\(.properties.blocks.type) \(.required | index("blocks") != null)"' "$B_SCH")"
check_eq "the kinds" "refused,permission,dialog" "$(jq -r '."$defs".block.properties.kind.enum | join(",")' "$B_SCH")"
check_eq "each field of an item is in the schema" "[]" "$(jq -c --slurpfile s "$B_SCH" '[.[].blocks[]? | keys[]] | unique - ($s[0]."$defs".block.properties | keys)' "$B_DIR/view.json")"
check "the contract names it" '`blocks`' "$(cat "$PLUGIN"/references/view-contract/*.md)"

bdone
