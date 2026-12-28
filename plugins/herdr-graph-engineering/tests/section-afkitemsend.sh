#!/usr/bin/env bash
# section-afkitemsend.sh -- sourced by run-tests.sh; do not run standalone.
# The whole way with AFK on: a lane asks for what only the user can do, the item and its buttons are in view.json, the
# user answers it, the lane goes on, the item is gone and the digest has no second copy. The same for what the engine
# asks: a reserved node, a post for another person, a reserved plan, and a step of the user, whose window opens only
# when the user is back.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

# shellcheck source=plugins/herdr-graph-engineering/tests/_noqueue.sh
. "$HERE/_noqueue.sh"
unset HERDR_GRAPH_AUTO_ASK
answer() { ne lane answer --repo "$NE_REPO" --lane "$1" --id "$(nel "$1" '[.questions[] | select(.answer == null) | .id][0]')" --by user --text "$2"; }
AE_OPENED="$NE_TMP/opened"; : >"$AE_OPENED"
# shellcheck disable=SC2016  # the opener expands it
printf '#!/bin/sh\nprintf "%%s\\n" "$1" >>"%s"\n' "$AE_OPENED" >"$NE_TMP/opener" && chmod +x "$NE_TMP/opener"
export HERDR_GRAPH_OPENER="$NE_TMP/opener"
printf '%s\n' 'when: "x"' 'nodes:' '  accept: {run: user, open: "https://example.org/accept", ask: "Accept the licence in the page."}' '  last: {agent: implementer, access: write, brief: "{idea}", needs: [accept]}' 'done: [draft-pr]' >"$NE_TMP/step.yaml"

export HERDR_GRAPH_IN_TICK=1 # the lanes first, then one tick for all of them
ne session afk on >/dev/null
nelane agent look; nenode agent first --status running
ne session add --list standing --text "only I pick the list" --limit human-node --lane held >/dev/null
nelane held look; nenode held first --status "done" --result pass
ne lane new --repo "$NE_REPO" --lane post --pattern review --idea x --input pr=https://github.com/o/r/pull/7 --owner graph >/dev/null; nenode post review --status "done" --result pass --ref r.md
printf '# Plan\n\n## TL;DR\n- one step\n' >"$NE_TMP/p-plan-r1.md"
ne session add --list standing --text "I approve the plan myself" --limit plan-approval --lane plan >/dev/null
ne lane new --repo "$NE_REPO" --lane plan --pattern preview --idea x --gate true --owner graph >/dev/null
for n in plan review; do nenode plan "$n" --status "done" --result pass --ref "$NE_TMP/p-plan-r1.md"; done
nelane step step
ai_ask agent --node first --person access --text "Sign in to the shop" --option "I did it" --option "not now" >/dev/null
unset HERDR_GRAPH_IN_TICK
out="$(netick)"; out2="$(netick)"

echo "== afk items, the whole way: an agent of a lane asks =="
v="$(ai_view agent)"
check_eq "the item has its number, its reason and its buttons, and the lane waits for the user" 'needs 1 access ["I did it","not now"] true' "$(jq -r '.section + " " + (.questions[0] | "\(.id) \(.person) \(.options | tojson) \(.waits)")' <<<"$v")"
check "the user answers it" "I did it" "$(answer agent "I did it" >/dev/null; nel agent '.questions[0].answer')"
v="$(ai_view agent)"
check_eq "the item is gone, and the lane does not wait for the user" "working 0" "$(jq -r '"\(.section) \(.questions | length)"' <<<"$v")"
check "the lane goes on" "READY first" "$(ne ready --repo "$NE_REPO" --lane agent)"
check_absent "the digest has no second copy" "Sign in to the shop" "$(ne decide digest)"

echo "== afk items, the whole way: what the engine asks =="
for l in held:look:limit post:approve:final plan:approve:limit step:accept:access; do
    IFS=: read -r n node p <<<"$l"
    v="$(ai_view "$n")"
    check_eq "$n: one item, and the lane waits for the user" "needs 1 $p true" "$(jq -r '"\(.section) \(.questions | length) \(.questions[0].person) \(.questions[0].waits)"' <<<"$v")"
    check "$n: the orchestrator works around it" "DO $n around $node: " "$out"
    check_eq "$n: the same line at each tick, so one event" "$(grep "^DO $n around" <<<"$out")" "$(grep "^DO $n around" <<<"$out2")"
    check_absent "$n: no line asks the user" "DO $n ask" "$out$out2"
    check_eq "$n: no second copy in the digest" "" "$(nedig "$n")"
done
check_eq "the plan has its buttons" '["approve","decline","steer","fix"]' "$(ai_view plan | jq -c '.questions[0].options')"
check_eq "the step has its buttons" '["done","not done"]' "$(ai_view step | jq -c '.questions[0].options')"
check "the step names what to open" "https://example.org/accept" "$(nel step '.questions[0].text')"
check_eq "no window opens under AFK" "" "$(cat "$AE_OPENED")"
ev="$(ai_events)"; check_absent "no event asks the user" "ask-" "$ev"; check_absent "no line of the engine asks" "do-ask" "$ev"
check_absent "a lane that waits for the user is not stuck" "decide stuck" "$(yq -i '.state_since = "2019-01-01T00:00:00Z" | .history = ["2019-01-01T00:00:00Z created", "2020-01-01T00:00:00Z note: stuck: recovery (ping)"]' "$NE_REPO/.git/herdr-graph/held.yaml"; netick held)"

echo "== afk items, the whole way: the user is back =="
ne session afk off >/dev/null
netick >/dev/null; netick >/dev/null
bash "$PLUGIN/scripts/wait.sh" --timeout 10 --file "$AE_OPENED" --contains accept >/dev/null 2>&1
check_eq "the window of the step opens once" 1 "$(grep -c accept "$AE_OPENED")"
check_eq "its item is the same one" "1 1" "$(nel step '([.questions[] | select(.answer == null)] | length | tostring) + " " + (.questions[0].id | tostring)')"
ev="$(ai_events)"
for l in held post plan step; do check_eq "$l is asked once" 1 "$(grep -c "^$l/.* \(do-\)\?ask" <<<"$ev")"; done
answer step "done" >/dev/null; netick step >/dev/null
check_eq "the answer ends the step" "done pass" "$(nel step '.nodes.accept.status + " " + .nodes.accept.result')"
check "and the lane goes on" "READY last" "$(ne ready --repo "$NE_REPO" --lane step)"

unset HERDR_GRAPH_OPENER
unset -f answer
ne_end
