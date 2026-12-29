#!/usr/bin/env bash
# section-afkitemslife.sh -- sourced by run-tests.sh; do not run standalone.
# The life of an item that waits under AFK: the same one twice is one, AFK off asks it once, and it goes when it is
# answered or when its lane closes. What a lane leaves for the user (--stays) and an item of another repository stay.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

# shellcheck source=plugins/herdr-graph-engineering/tests/_noqueue.sh
. "$HERE/_noqueue.sh"
unset HERDR_GRAPH_AUTO_ASK # on, as the user has it
ne session afk on >/dev/null
export HERDR_GRAPH_IN_TICK=1
nelane pair look; nelane gone look
need() { ne session add --list needs --person access --title "$1" --text "$2" --lane "$3" --repo "$NE_REPO"; }

echo "== afk items: the same item twice is one item =="
a="$(need Same "The same step" pair)"
check_eq "a need keeps its number" "$a" "$(need Same "The same step" pair)"
check_eq "and is there once" 1 "$(ai_needs)"
need Same "Another step" pair >/dev/null
check_eq "another text is another item" 2 "$(ai_needs)"
check "a question has a number" "QUESTION 1" "$(ai_ask pair --person final --text "Do the step" --option yes)"
check "the same question keeps it" "QUESTION 1 (already raised)" "$(ai_ask pair --person final --text "Do the step" --option yes)"
check_eq "and is there once" 1 "$(neopen pair)"
ai_ask pair --person final --text "Do another step" >/dev/null
check_eq "another question is another item" 2 "$(neopen pair)"
ne lane mark --repo "$NE_REPO" --lane gone --tags phi --from test >/dev/null
ai_ask gone --person access --text "Open the record" >/dev/null; ai_ask gone --person access --text "Open the record" >/dev/null
check_eq "a marked lane: the same question is there once" 1 "$(neopen gone)"
ai_ask gone --person access --text "Open the other record" >/dev/null
check_eq "a marked lane: another question is another item" 2 "$(neopen gone)"
ai_ask gone --node first --person access --text "Open it here" >/dev/null; nenode gone first --status running
ai_ask gone --node first --person access --text "Open it here" >/dev/null
check_eq "a marked lane: a node that ran again waits again, with one item" "blocked 3" "$(nel gone .nodes.first.status) $(neopen gone)"
unset HERDR_GRAPH_IN_TICK

echo "== afk items: AFK goes off, and each open item is asked once =="
check_absent "AFK on: nothing asks" "ask-" "$(ai_events)"
check "AFK off says where the items are" "NEEDS YOU" "$(ne session afk off)"
ev="$(ai_events)"
id="$(ai_need Same)"
check_eq "the question is one event" 1 "$(grep -o 'pair/- ask-user q1\b' <<<"$ev" | grep -c .)"
check_eq "the need is one event" 1 "$(grep -o "ask-need n$id\b" <<<"$ev" | grep -c .)"
check_absent "the digest names no second copy" "Same" "$(ne decide digest)"
ne lane asked --repo "$NE_REPO" --lane pair --id 1 >/dev/null
check_absent "asked: not asked again" "pair/- ask-user q1" "$(ai_events)"
ne session afk on >/dev/null; ne session afk off >/dev/null
check_absent "AFK on and off again: still not asked again" "pair/- ask-user q1" "$(ai_events)"

echo "== afk items: an item goes with its lane =="
ne session afk on >/dev/null
need "Of the lane" x gone >/dev/null
ne session add --list needs --person access --title "Of no lane" --text x >/dev/null
ne session add --list needs --person access --stays --title "Left by the lane" --text x --lane gone --repo "$NE_REPO" >/dev/null
ne session add --list needs --person access --title "Same name elsewhere" --text x --lane gone --repo "$NE_TMP/other" >/dev/null
check "the lane says that it waits for the user" "waits for you: Of the lane" "$(ai_view gone | jq -r '.attention | join(" | ")')"
check "the user closes the lane" "CLOSED gone" "$(ne engine close --repo "$NE_REPO" --lane gone --abandon --yes --text "not needed" --no-gh)"
t="$(ne session show --json | jq -r '[.needs[].title] | join(" | ")')"
check_absent "its item is gone" "Of the lane" "$t"
check "an item of no lane stays" "Of no lane" "$t"
check "what the lane left for the user stays" "Left by the lane" "$t"
check "an item of a lane with that name in another repository stays" "Same name elsewhere" "$t"
check_eq "its questions are not open any more" 0 "$(yq -r '[.questions[] | select(.answer == null)] | length' "$NE_REPO/.git/herdr-graph/closed/gone.yaml")"

unset -f need
ne_end
