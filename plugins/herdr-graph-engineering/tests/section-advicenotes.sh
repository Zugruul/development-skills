#!/usr/bin/env bash
# section-advicenotes.sh -- sourced by run-tests.sh; do not run standalone.
# A note is never an event: one that holds the words of a retry line is no retry, no review round, no question,
# no failure and no close. A lane that holds the advice notes of an older release counts right at its next tick.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

# shellcheck source=plugins/herdr-graph-engineering/tests/_adviceloop.sh
. "$HERE/_adviceloop.sh"

echo "== advice: a lane with the notes of an older release =="
nelane old rev
alround old 1 >/dev/null
alagain old; alold old
AL_T="$(jq -rn 'now | floor | todate')"
yq -o=json "$NF_D/old.yaml" | jq --arg at "$AL_T" --arg w "$AL_SAYS 1" '
    reduce range(1; 22) as $i ({l: ., w: $w}; "advice: retried \($i) times in 183 min: \(.w)" as $t
        | .l.notes += [{at: $at, text: $t}] | .l.history += ["\($at) note: \($t)"] | .w = "note: \($t)") | .l' >"$NE_TMP/old.json"
yq -p=json -o=yaml '.' "$NE_TMP/old.json" >"$NF_D/old.yaml"
netick old >/dev/null
size="$(alsize old)"
alticks old 2
check_eq "no new note, and nothing is deleted" 21 "$(nel old '.notes | length')"
check_eq "the lane file does not change" "$size" "$(alsize old)"
al="$(ne status --json --repo "$NE_REPO" --no-gh | jq -c '.[] | select(.lane == "old")')"
check_eq "the panel shows these notes as one line" 1 "$(jq '[.audit[] | select(contains("advice: retried"))] | length' <<<"$al")"
check_eq "also in the last lines" 1 "$(jq '[.recent[] | select(contains("advice: retried"))] | length' <<<"$al")"
check_absent "the last event is no repeated note" "note: advice: retried 21" "$(jq -r .last <<<"$al")"
check_eq "resume.sh shows one line too" 1 "$(ne resume --repo "$NE_REPO" 2>/dev/null | grep -c 'note: .*advice: retried .*retry impl 1')"
check_eq "the total still counts each line" "$(nel old '.history | length')" "$(jq .history <<<"$al")"
alround old 2 >/dev/null
check_eq "the second verdict sends it back" 2 "$(alrounds old)"
check_absent "no pass is recorded" "review done pass" "$(nel old '.history[]')"
alagain old
alticks old 3
check_eq "the new retry gets one note, with the true number" "advice: retried 2 times" "$(nel old '.notes[21:][] | .text | sub(" in .*"; "")')"

echo "== advice: a note of a person or an agent is no event =="
nelane man rev
alpass man
alagain man; alold man
alnote() { HERDR_GRAPH_IN_TICK=1 ne lane note --repo "$NE_REPO" --lane man --text "$1" >/dev/null; }
alnote "the $AL_SAYS 1"
alnote "x tests failed, retry impl 2"
alnote "settled: the PR merged"
alnote "$(printf 'two lines\nimpl running - run 77\nreview asked for changes, retry impl 9')"
alnote "a question: did it move from state done -> closed: or state done -> done: ?"
alnote "status = done"
alnote "failed twice, the lane closed"
netick man >/dev/null
check_eq "the word retry in a note is no retry" "" "$(alnotes man)"
for i in 1 2 3; do alnote "the $AL_SAYS $i"; done
alround man 1 >/dev/null
check_eq "nor a review round" 1 "$(alrounds man)"
check_absent "so the first verdict is no round limit" "round limit" "$(nel man '.history[]')"
al="$(ne status --json --repo "$NE_REPO" --no-gh | jq -c '.[] | select(.lane == "man")')"
check_absent "the panel names no note as a cause" "last cause: note" "$(jq -r .stuck <<<"$al")"
al="$(ne measure --repo "$NE_REPO" --json | jq -c '.[] | select(.lane == "man")')"
check_eq "the statistics count no question and no failure in a note" "0 0" "$(jq -r '"\(.questions) \(.failed)"' <<<"$al")"
# shellcheck source=plugins/herdr-graph-engineering/scripts/src/common.sh
al="$(yq -o=json "$NF_D/man.yaml" | jq -r "$(. "$PLUGIN/scripts/src/common.sh" >/dev/null 2>&1; printf '%s' "$CLOSED_AT_JQ") closed_at")"
check_eq "a note that ends with lane closed is no close" "" "$al"

unset -f alnote
al_end
