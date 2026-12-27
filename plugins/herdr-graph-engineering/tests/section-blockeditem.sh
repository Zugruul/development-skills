#!/usr/bin/env bash
# section-blockeditem.sh -- sourced by run-tests.sh; do not run standalone.
# An agent whose turn ended after a refused action is a block in view.json, never a NEEDS YOU item: the engine
# tells it once to leave the action out. No nudge, no "prompt it to finish", one event for each refusal, gone at the next turn; a plain stop is as before.
# shellcheck disable=SC2016  # single quotes: jq programs and literal instruction text
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }
# shellcheck source=plugins/herdr-graph-engineering/tests/_blockeditem.sh
. "$HERE/_blockeditem.sh"

echo "== blockeditem: the turn ended after a refusal: an item, no nudge =="
blane r1
B_F="$B_DIR/claims/r1/impl.refused.json"
bhook denied "$B_DENY" >/dev/null
bview
check_eq "no item while the agent works on" "0" "$(bv r1 '(.blocks // []) | length')"
bhook stop "$B_STOP" >/dev/null
bagent "$B_AG" idle
: >"$B_TMP/calls.log"
bview
check_eq "one item: node, kind, action, count" "impl refused Run a command: git push origin HEAD 1 true" "$(bv r1 '.blocks[] | "\(.node) \(.kind) \(.action) \(.count) \(.judged)"')"
check_eq "it names the agent and the time" "$B_AG true" "$(bv r1 '.blocks[0] | "\(.agent) \(.at | test("^[0-9-]+T"))"')"
check_eq "the lane stays in its section: the engine tells the agent to leave it out" "working" "$(bv r1 .section)"
check_eq "the drift is refused, not stopped" "refused" "$(bv r1 '.nodes[] | select(.node == "impl") | .drift.kind')"
check "the attention line says it" "an action was refused (Run a command: git push origin HEAD); the engine tells it to leave that out" "$(bv r1 '.attention[]')"
check_absent "no note of a nudge" "nudged impl" "$(bl r1 '.notes // [] | .[].text')"

echo "== blockeditem: every reader of the item =="
B_OUT="$(bs drift --repo "$B_REPO" 2>&1)"
check "drift.sh: its own line" "DRIFT r1/impl refused: " "$B_OUT"
check_absent "drift.sh: never prompt it to finish" "prompt it to finish" "$(grep 'r1/impl' <<<"$B_OUT")"
check "lane.sh item: nothing for the user" "STALE: r1 has no open question" "$(bs lane item --repo "$B_REPO" --lane r1 2>&1)"

echo "== blockeditem: one event for each refusal, at once =="
# shellcheck source=/dev/null
bconds() { ( . "$PLUGIN/scripts/src/common.sh" 2>/dev/null; . "$PLUGIN/scripts/src/events.sh" 2>/dev/null; jq -c --argjson ask false --argjson afk false "$CONDITIONS_JQ" "$B_DIR/view.json" ); }
# shellcheck source=/dev/null
bpend() { ( . "$PLUGIN/scripts/src/common.sh" 2>/dev/null; . "$PLUGIN/scripts/src/events.sh" 2>/dev/null; jq -cn --arg r "$1" --argjson now 100 --argjson hold 30 '{open: {a: {reason: $r, deliver: true, delivered_at: null, first_seen: 99}}} | '"$PENDING_JQ"' | length' ); }
B_REF1="$(bconds | jq -r '.[] | select(.lane == "r1" and .node == "impl") | "\(.reason) \(.ref)"')"
check "the event reason is refused" "refused " "$B_REF1"
check_eq "one event" "1" "$(bconds | jq '[.[] | select(.lane == "r1" and .node == "impl")] | length')"
check_eq "it does not wait the 30 s of a stopped" "1 0" "$(bpend refused) $(bpend stopped)"

echo "== blockeditem: the engine tells the agent once to leave the action out =="
btick r1
# (a reader above can run a tick of its own, so the message may be there already)
check "the lane notes the message" "refused impl run" "$(bl r1 '.notes[].text')"
check_eq "one message" "1" "$(bprompts)"
check "never in another way" "Do not try it again, also not in another way." "$(cat "$B_DIR"/reports/r1-impl-refused-*.txt)"
bagent "$B_AG" idle
btick r1
check_eq "no second message for the same refusal" "1" "$(bprompts)"
check "it stopped again: a fresh agent does the rest" "DO r1 decide impl: $B_AG stopped after a refused action" "$B_OUT"
B_OUT="$(bs resume --repo "$B_REPO" 2>&1)"
check "resume.sh: the engine tells it, never another way" "an action was refused: the engine tells it once to leave that out and do the rest; never try the action in another way" "$B_OUT"
check_absent "and no stopped line" "DO r1 stopped" "$B_OUT"
check "next-needs-me: it needs nobody" "NOTHING NEEDS YOU" "$(bs panel-action next-needs-me 2>&1)"

echo "== blockeditem: a new turn ends the item, the hash stays =="
: >"$B_TMP/calls.log"
bhook prompt '{"prompt":"go on"}' >/dev/null
btick r1
check_eq "the user answered, Herdr still says idle: no nudge on top of it" "0 0" "$(bprompts) $(bv r1 '.blocks | length')"
bagent "$B_AG" working
bview
check_eq "no item" "0 working" "$(bv r1 '"\(.blocks | length) \(.section)"')"
check_eq "the hash is kept" "1" "$(jq '.sums | length' "$B_F")"
bhook stop "$B_STOP" >/dev/null
bagent "$B_AG" idle
: >"$B_TMP/calls.log"
btick r1
check_eq "a later stop with no refusal is a stop again" "0" "$(bv r1 '.blocks | length')"
check "and gets its one nudge" "DID r1 nudged impl" "$B_OUT"
bhook prompt '{"prompt":"go on"}' >/dev/null
for t in "git push origin a" "git push origin b" "git push --force origin c"; do
    bhook denied "$(jq -cn --arg c "$t" '{tool_name: "Bash", tool_input: {command: $c}, reason: "[Git Destructive]"}')" >/dev/null
done
bhook stop "$B_STOP" >/dev/null
bagent "$B_AG" idle
bview
check_eq "three refusals in a turn: the last one, and the count" "Run a command: git push --force origin c 3" "$(bv r1 '.blocks[0] | "\(.action) \(.count)"')"
B_REF2="$(bconds | jq -r '.[] | select(.lane == "r1" and .node == "impl") | "\(.reason) \(.ref)"')"
check "the next refusal is an event too" "refused " "$B_REF2"
check_absent "of its own" "$B_REF1" "$B_REF2"

bdone
