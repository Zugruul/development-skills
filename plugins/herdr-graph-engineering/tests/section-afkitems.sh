#!/usr/bin/env bash
# section-afkitems.sh -- sourced by run-tests.sh; do not run standalone.
# The table of NEEDS YOU: AFK on or off, a simple decision or something only the user can do, a lane question or a
# session need. What only the user can do is a real item in both modes, and with AFK on it waits with no event that
# asks. A simple decision is never an item.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

# shellcheck source=plugins/herdr-graph-engineering/tests/_noqueue.sh
. "$HERE/_noqueue.sh"
unset HERDR_GRAPH_AUTO_ASK # on, as the user has it
export HERDR_GRAPH_IN_TICK=1 # no tick after each write; the views and scans below run their own
for afk in off on; do nelane "simple-$afk" look; nelane "q-$afk" look; done

for afk in off on; do
    ne session afk "$afk" >/dev/null
    echo "== afk items, AFK $afk: a simple decision is never an item =="
    n0="$(ai_needs)"
    for i in 1 2 3 4 5 6 7 8 9 10; do
        out="$(ai_ask "simple-$afk" --text "Which name, $i?")"; rc=$?
        check_rc "question $i is refused" 6 "$rc"
        out="$(ne session add --list needs --title "Which name, $i?" --text "Pick one")"; rc=$?
        check_rc "need $i is refused" 6 "$rc"
    done
    check "it says to decide" "DECIDE IT" "$out"
    check_eq "10 simple questions: 0 lane questions" 0 "$(neopen "simple-$afk")"
    check_eq "and 0 session needs" "$n0" "$(ai_needs)"
    check_eq "and no digest line for the user" "" "$(nedig "simple-$afk")"

    echo "== afk items, AFK $afk: what only the user can do is an item =="
    i=0
    for p in access money secret final limit; do
        i=$((i + 1))
        check "a lane question ($p) has its number" "QUESTION $i" "$(ai_ask "q-$afk" --person "$p" --text "Do the $p step" --option yes --option no)"
        check "a session need ($p) has its number" "ADDED needs" "$(ne session add --list needs --person "$p" --title "Do $p $afk" --text "The $p step")"
    done
    unset HERDR_GRAPH_IN_TICK
    v="$(ai_view "q-$afk")"
    check_eq "the lane waits for the user" "needs" "$(jq -r .section <<<"$v")"
    check_eq "each question has its reason and its buttons" "access money secret final limit" "$(jq -r '[.questions[] | select(.waits and .options == ["yes", "no"]) | .person] | join(" ")' <<<"$v")"
    check_absent "the lane with simple questions does not wait for the user" '"needs"' "$(ai_view "simple-$afk" | jq -c .section)"
    check_eq "each need is in the list that the panel reads" "access money secret final limit" "$(ne session show --json | jq -r --arg a " $afk" '[.needs[] | select(.title | endswith($a)) | .person] | join(" ")')"
    check_eq "no second copy in the digest" "" "$(nedig "q-$afk")$(nedig session)"
    ev="$(ai_events)"
    if [ "$afk" = off ]; then
        check "AFK off: the question is asked" "q-off/- ask-user q1" "$ev"
        check "AFK off: the need is asked" "ask-need n$(ai_need "Do access off")" "$ev"
    else
        check_absent "AFK on: no event asks the user" "ask-" "$ev"
        check_absent "AFK on: no reminder of a question that waits" "awaiting-user" "$ev"
        check "AFK on: resume.sh names what waits" "Do money on: The money step" "$(ne resume --session graph)"
    fi
    export HERDR_GRAPH_IN_TICK=1
done
unset HERDR_GRAPH_IN_TICK

ne_end
