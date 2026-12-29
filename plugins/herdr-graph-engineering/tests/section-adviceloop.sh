#!/usr/bin/env bash
# section-adviceloop.sh -- sourced by run-tests.sh; do not run standalone.
# The retry clock writes one advice note for a real retry, however many ticks follow, and its notes are no
# review rounds: the next changes verdict goes back to the implementer.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

# shellcheck source=plugins/herdr-graph-engineering/tests/_adviceloop.sh
. "$HERE/_adviceloop.sh"

echo "== advice: one real retry, 10 ticks: one note =="
nelane one rev
alround one 1 >/dev/null
check_eq "the first verdict is a real retry" 1 "$(alrounds one)"
alagain one; alold one
netick one >/dev/null
check_eq "the first tick writes the note" "advice: retried 1 times" "$(alnotes one)"
size="$(alsize one)" lines="$(nel one '.history | length')"
alticks one 9
check_eq "10 ticks: still one note" "advice: retried 1 times" "$(alnotes one)"
check_eq "the history does not grow" "$lines" "$(nel one '.history | length')"
check_eq "nor does the lane file" "$size" "$(alsize one)"

echo "== advice: its notes are no review rounds =="
out="$(alround one 2)"
check_eq "the second verdict sends the lane back" 2 "$(alrounds one)"
check_eq "to its implementer" 2 "$(nel one .nodes.impl.retries)"
check_absent "no pass is recorded" "review done pass" "$(nel one '.history[]')"
check_absent "and no round limit" "round limit" "$out$(nel one '.history[]')"

echo "== advice: two real retries: two notes, with 1 and 2 =="
alagain one
alticks one 10
check_eq "one note for each retry" "advice: retried 1 times, advice: retried 2 times" "$(alnotes one)"
check_eq "no note holds the text of another" 0 "$(nel one '[.notes[] | select(.text | test("advice:.*advice:"))] | length')"
check "the third verdict is the round limit" "review round limit 3 reached" "$(alround one 3)$(nel one '.history[]')"

al_end
