#!/usr/bin/env bash
# section-filters.sh -- sourced by run-tests.sh; do not run standalone.
# The panel's filters. Most checks run a copy of scripts/ whose status.sh prints a fixed
# view, so a check can name states, repositories and pull requests the lane files cannot.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

T_TMP="$(mktemp -d)"
cp -R "$PLUGIN/scripts" "$T_TMP/sc"
# shellcheck disable=SC2016  # $FAKE_VIEW belongs to the written script
printf '#!/usr/bin/env bash\ncat "$FAKE_VIEW"\n' >"$T_TMP/sc/status.sh"
T_STATE="$T_TMP/state" T_FILE="$T_TMP/state/herdr-graph/panel-filters.json"
mkdir -p "$T_STATE/herdr-graph"
ft() { (cd "$T_TMP" && env -u HERDR_PANE_ID -u HERDR_TAB_ID -u HERDR_WORKSPACE_ID -u HERDR_PLUGIN_ID PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$T_TMP" HERDR_ENV=1 NO_COLOR=1 XDG_CONFIG_HOME="$T_TMP/config" XDG_STATE_HOME="$T_STATE" FAKE_VIEW="$T_TMP/view.json" bash "$T_TMP/sc/panel.sh" "$@"); }
frame() { ft --frame --width 60 "$@"; }
# one lane: section name pattern root [prs JSON] [extra JSON]
tl() {
    jq -cn --arg s "$1" --arg n "$2" --arg p "$3" --arg r "$4" --argjson prs "${5:-[]}" --argjson x "${6:-null}" \
        '{lane: $n, section: $s, pattern: $p, pattern_name: $p, root: $r, repo: $r, question: "", attention: [], nodes: [],
          open_criteria: [], last: "", prs: $prs, closed: "", branch: "", owner: ""} + ($x // {})'
}
tview() { jq -cs '.' >"$T_TMP/view.json"; }
tpr() { # number state draft decision
    jq -cn --argjson n "$1" --arg s "$2" --argjson d "$3" --arg r "$4" '[{number: $n, url: "https://github.com/o/r/pull/\($n)", state: $s, isDraft: $d, reviewDecision: $r}]'
}
# saved filters: pr-view [sections] [prStates] [patterns] [repos], each a JSON array
tsave() {
    jq -cn --arg pr "$1" --argjson s "${2:-[]}" --argjson t "${3:-[]}" --argjson p "${4:-[]}" --argjson r "${5:-[]}" \
        '{version: 1, pr: $pr, hidden: {sections: $s, prStates: $t, patterns: $p, repos: $r}}' >"$T_FILE"
}
tnofile() { rm -f "$T_FILE"; }
# the lane names a frame shows, in order, space separated
tnames() { sed -n 's/^[ ›][▾▸] \([a-z0-9-]*\)  .*/\1/p' <<<"$1" | tr '\n' ' ' | sed 's/ $//'; }
theads() { grep -E '^ (‼ )?[A-Z][A-Z ,]+ \(' <<<"$1" | sed 's/ *\[.*//; s/^ //' | tr '\n' ';'; }

WEB="/work/web-app" BIL="/work/billing-api" INF="/work/infra"
sample() {
    {
        tl "done" d-one solo "$WEB"
        tl working w-one solo "$BIL" "$(tpr 1 OPEN true "")"
        tl merging m-one pair "$BIL" "$(tpr 2 OPEN false APPROVED)"
        tl needs n-one fast "$WEB" "$(tpr 3 OPEN false CHANGES_REQUESTED)"
        tl verifying v-one solo "$INF"
        tl planning p-one plan "$WEB"
        tl reviewing r-one "custom: spike" "$INF" "$(tpr 4 MERGED true "")"
        tl closed c-one review "$INF" "$(tpr 5 CLOSED false "")" '{"closed":"2026-01-07"}'
        tl closed c-two solo "$WEB" "[]" '{"closed":"2026-01-06"}'
        tl closed c-three solo "$WEB" "[]" '{"closed":"2026-01-05"}'
        tl closed c-four solo "$WEB" "[]" '{"closed":"2026-01-04"}'
        tl closed c-five solo "$WEB" "[]" '{"closed":"2026-01-03"}'
        tl closed c-six solo "$BIL" "[]" '{"closed":"2026-01-02"}'
        tl closed c-seven solo "$BIL" "[]" '{"closed":"2026-01-01"}'
    } | tview
}

echo "== filters: one section list =="
sample; tnofile
out="$(frame)"
check "the sections in order, an unknown state above DONE and CLOSED, titles in capitals" \
    "NEEDS YOU (1);PLANNING (1);WORKING (1);REVIEWING (1);MERGING (1);VERIFYING (1);DONE (1);CLOSED (7);" "$(theads "$out")"
check "with no filter no lane is missing" "n-one p-one w-one r-one m-one v-one d-one c-one c-two c-three c-four c-five" "$(tnames "$out")"
check "since last look names an unknown state" "v-one → verifying" "$(frame --seen '{"v-one":"working"}' | tr '\n' ' ' | tr -s ' ')"
row="$(grep -n ' ▾ v-one ' <<<"$out" | cut -d: -f1)"
click() { printf '\033[<0;%s;%sM\033[<0;%s;%sm' "$1" "$2" "$1" "$2"; }
check "a click on a lane of an unknown state selects it" " ▾ v-one  solo ◂" "$(click 9 "$row" | frame --feed)"

echo "== filters: the saved view hides lanes =="
sample; tsave any '[]' '[]' '[]' "[\"$WEB\"]"
out="$(frame)"
check "a hidden repository's lanes are gone" "w-one r-one m-one v-one c-one c-six c-seven" "$(tnames "$out")"
check "CLOSED says how many of all it shows" " CLOSED (3 of 7)" "$out"
check_absent "a hidden closed lane: no bulk buttons" "[clear all" "$out"
check_absent "the filter runs before the five-lane limit" "more" "$out"
sample; tsave any '["needs","done","verifying"]' '[]' '["solo"]'
check "sections and types combine with AND" "p-one r-one m-one" "$(tnames "$(frame)")"
sample; tsave any '[]' '[]' '["custom: spike"]'
check_absent "a custom type filters by the shown type" "r-one" "$(frame)"

echo "== filters: the four PR views =="
sample; tsave any '[]' '["open","draft","merged","closed"]'
check "any: the PR state ticks have no effect" "n-one p-one w-one r-one m-one v-one d-one c-one c-two c-three c-four c-five" "$(tnames "$(frame)")"
sample; tsave has '[]' '["open","draft","merged","closed"]'
check "has PRs: one pull request or more, in any state" "n-one w-one r-one m-one c-one" "$(tnames "$(frame)")"
sample; tsave none
check "has NO PRs: lanes with no pull request" "p-one v-one d-one c-two c-three c-four c-five c-six" "$(tnames "$(frame)")"
sample; tsave state '[]' '["draft","merged","closed"]'
check "filter by PR: approved and changes requested count as open" "n-one m-one" "$(tnames "$(frame)")"
sample; tsave state '[]' '["open","merged","closed"]'
check "filter by PR: draft" "w-one" "$(tnames "$(frame)")"
sample; tsave state '[]' '["open","draft","closed"]'
check "filter by PR: merged wins over the draft flag" "r-one" "$(tnames "$(frame)")"
sample; tsave state '[]' '["open","draft","merged","closed"]'
check "filter by PR with every state unticked matches nothing" "" "$(tnames "$(frame)")"
{ tl working two solo "$WEB" "$(jq -cs 'add' <(tpr 11 OPEN false "") <(tpr 12 MERGED false ""))"; } | tview
tsave state '[]' '["merged"]'
out="$(frame)"
check "one ticked state is enough" " ▾ two  solo" "$out"
check_absent "the unticked state's PR line is hidden" "● #12" "$out"
check "and the lane says so" "+1 PR hidden by the filter" "$out"

echo "== filters: nothing matches, no lanes =="
sample; tsave any '["needs","planning","working","reviewing","merging","verifying","done","closed"]'
out="$(frame)"
check "no matching lane says so" " No lanes match." "$out"
check "with a reset" " [reset filters]" "$out"
check_absent "it does not say there are no lanes" "No lanes yet" "$out"
: | tview
check "no lanes at all: the hint, also with a filter" " No lanes yet." "$(frame)"

echo "== filters: an orchestrator entry is never hidden =="
mkdir -p "$T_STATE/herdr-graph/sessions"
printf 'needs:\n  - id: 1\n    text: Log in\n    prompts: [go on]\n' >"$T_STATE/herdr-graph/sessions/graph.yaml"
sample; tsave any '["needs"]'
out="$(frame)"
check "with needs you unticked the entry stays, counted alone" "NEEDS YOU (1);PLANNING (1);" "$(theads "$out")"
check "and its prompt line" "▶ go on" "$out"
sample; tnofile
check "with the lane shown it counts both" "NEEDS YOU (2);PLANNING (1);" "$(theads "$(frame)")"
sample; tsave any '["needs","planning","working","reviewing","merging","verifying","done","closed"]'
out="$(frame)"
check "no matching lane: the entry, then the reset" "● orchestrator" "$out"
check "and no lanes match" " No lanes match." "$out"
rm -rf "$T_STATE/herdr-graph/sessions"

echo "== filters: the saved file =="
for bad in 'not json' '{"version":2,"pr":"any","hidden":{"sections":[],"prStates":[],"patterns":[],"repos":[]}}' \
    '{"version":1,"pr":"x","hidden":{"sections":[],"prStates":[],"patterns":[],"repos":[]}}' \
    '{"version":1,"pr":"has","hidden":[]}' \
    '{"version":1,"pr":"has","hidden":{"sections":"x","prStates":[],"patterns":[],"repos":[]}}' \
    '{"version":1,"pr":"has","hidden":{"sections":[],"prStates":[1],"patterns":[],"repos":[]}}' \
    '{"version":1,"pr":"has","hidden":{"sections":[],"prStates":[],"repos":[]}}' \
    '{"version":1,"pr":"has","hidden":{"sections":[],"prStates":[],"patterns":[],"repos":{}}}'; do
    sample; printf '%s' "$bad" >"$T_FILE"
    out="$(frame)"
    check "unreadable: every lane shows ($bad)" "n-one p-one w-one" "$(tnames "$out")"
    check "unreadable: the panel says so" "saved filters not readable; showing all" "$out"
    check "unreadable: the file is not replaced" "$bad" "$(cat "$T_FILE")"
done
sample; jq -cn '{version: 1, pr: "any", extra: true, hidden: {sections: [], prStates: [], patterns: ["gone"], repos: []}}' >"$T_FILE"
check_absent "other keys are ignored" "not readable" "$(frame)"

echo "== filters: since last look lists visible lanes only =="
sample; tsave any '[]' '[]' '[]' "[\"$INF\"]"
check_absent "a hidden lane that moved is not listed" "v-one →" "$(frame --seen '{"v-one":"working"}' | tr '\n' ' ')"

echo "== filters: selection and element ids =="
UP=$'\033[A' DN=$'\033[B' LT=$'\033[D'
ODD="/work/o d|d@x"
{ tl working same solo "$ODD" "[]" '{"last":"first"}'; tl working same solo "$WEB" "[]" '{"last":"second"}'; } | tview
tnofile
out="$(click 9 2 | frame --feed)"
check "a selected first line shows ◂, for a root with a space, | and @" " ▾ same  solo ◂" "$(sed -n 2p <<<"$out")"
check_absent "and no ›" "›" "$out"
out="$({ click 9 2; printf '%s' "$DN"; } | frame --feed)"
check "a child line shows ›" "›" "$(sed -n 3p <<<"$out")"
out="$({ click 9 2; printf '%s%s' "$DN" "$LT"; } | frame --feed)"
check "Left on the child folds the lane and selects its first line" " ▸ same  solo ◂" "$(sed -n 2p <<<"$out")"
check_absent "no › is left" "›" "$out"
head2="$(frame | grep -n ' ▾ same ' | sed -n 2p | cut -d: -f1)"
row="$(frame | grep -n 'last: second' | cut -d: -f1)"
out="$({ click 9 "$row"; printf '%s%s' "$UP" "$UP"; } | frame --feed)"
check_absent "two repositories with one lane name: Up reaches a first line" "›" "$out"
check "the first line of the second lane, not of the first" "$head2" "$(grep -n ' ◂' <<<"$out" | cut -d: -f1)"

echo "== filters: the footer =="
widest() { jq -Rn '[inputs | length] | max // 0' <<<"$1"; }
tcol() { jq -Rr --arg t "$1" 'split($t)[0] | length + 1' <<<"$2"; } # the column where a text starts
foot() { sed -n '/^ ─/,$p' <<<"$1"; }                                   # the footer: the divider and below
trow() { grep -nF -- "$1" <<<"$2" | head -1 | cut -d: -f1; }
sample; tnofile
out="$(frame)"
check "[filters] stands left of the interval button" "[filters] [◷ 5s] [↻]" "$(tail -1 <<<"$out")"
check_absent "no filter: no filtered row" "hidden" "$(foot "$out")"
tsave any '["done"]' '[]' '["solo"]'
cols_ok=1
for w in 28 30 40 48 56 120; do
    for iv in 5 30 60; do
        last="$(ft --frame --width "$w" --interval "$iv" | tail -1)"
        want="$(ft --buttons --width "$w" --interval "$iv" --active 2)"
        fl="${want##*FL }" ivc="${want#IV }"
        [ "$(tcol "[filters 2]" "$last")" = "${fl%-*}" ] && [ "$(tcol "[◷" "$last")" = "${ivc%%-*}" ] &&
            [ "$(widest "$last")" -le $((w - 1)) ] || { cols_ok=0; echo "     width $w interval $iv: '$last' / $want"; }
    done
done
check "the button columns agree with the drawn row at every width and interval" "1" "$cols_ok"
sample; tsave any '[]' '[]' '[]' "[\"$WEB\"]"
check "the filtered row counts the hidden lanes, with [reset]" "1" "$(frame | grep -cE '^ filtered: 7 of 14 lanes hidden +\[reset\]$')"
sample; tsave state
check "a wide pane names the PR view beside the count" "1" "$(ft --frame --width 120 | grep -cE '^ filtered: 9 of 14 lanes hidden · filter by PR +\[reset\]$')"
check "a narrower one uses the short count" "1" "$(ft --frame --width 40 | grep -cE '^ 9/14 hidden · filter by PR +\[reset\]$')"
out="$(ft --frame --width 28)"
check "the narrowest gives the view its own row: the count" "1" "$(grep -cE '^ 9/14 hidden +\[reset\]$' <<<"$out")"
check "and the view" " PRs: filter by PR" "$out"
for w in 28 30 40 48 56 120; do
    for v in has state none; do
        tsave "$v"
        check "the footer names the view $v at width $w" "$(case $v in has) echo "has PRs" ;; state) echo "filter by PR" ;; none) echo "has NO PRs" ;; esac)" "$(foot "$(ft --frame --width "$w")")"
    done
done
{ tl working a solo "$WEB"; } | tview
tsave has
check "a PR view with no PR data says so" "no lane has PR data (none, or not fetched yet)" "$(foot "$(frame)")"
tsave any '["done"]'
check_absent "any view with another filter does not" "no lane has PR data" "$(frame)"
sample; tsave any '["needs"]'
check "the red line says a lane that needs you is hidden" "1" "$(frame | grep -cE '^ ‼ 1 hidden lane needs you +\[show\]$')"
{ tl needs n-one fast "$WEB"; tl needs n-two fast "$BIL"; tl working w-one solo "$BIL"; } | tview
check "two of them" "‼ 2 hidden lanes need you" "$(frame)"
check "the short form in a narrow pane" "1" "$(ft --frame --width 28 | grep -cE '^ ‼ 2 need you +\[show\]$')"

echo "== filters: one click map for every screen row =="
sample; tsave state '[]' '["merged"]'
fits=1
for w in 28 30 48 120; do
    out="$(foot "$(ft --frame --width "$w")")"
    [ "$(widest "$out")" -le $((w - 1)) ] || { fits=0; echo "     width $w: $(widest "$out")"; }
done
check "every footer row fits the pane" "1" "$fits"
map="$(ft --frame --width 60 --rowmap --height 20)"
check "one entry per screen row" "20" "$(wc -l <<<"$map" | tr -d ' ')"
check "footer rows say F, with the buttons' columns" "1" "$(tail -1 <<<"$map" | grep -cE '^20 F@filters=[0-9]+-[0-9]+;interval=[0-9]+-[0-9]+;refresh=[0-9]+-[0-9]+$')"
check "the filtered row has its reset" "1" "$(grep -cE '^[0-9]+ F@reset=[0-9]+-[0-9]+$' <<<"$map")"
check "list rows never start with S or F, and stop above the footer" "ok" "$(awk '$2 ~ /^F/ { f = 1; next } f { bad = 1 } END { print bad ? "bad" : "ok" }' <<<"$map")"
sample; tsave any '["needs","planning","working","reviewing","merging","verifying","done","closed"]'
check "the reset of an empty list is on the map" "-1@reset=2-16" "$(ft --frame --width 60 --rowmap)"
out="$(frame)"
r="$(trow '[reset filters]' "$out")"
out="$(click 5 "$r" | frame --feed)"
check "a click on it shows every lane again" "n-one p-one w-one" "$(tnames "$out")"
check "and saves the default view" '"pr":"any","hidden":{"sections":[],"prStates":[],"patterns":[],"repos":[]}' "$(jq -c . "$T_FILE")"
sample; tsave has
out="$(frame)"
r="$(trow '[reset]' "$out")" c="$(tcol '[reset]' "$(grep -F '[reset]' <<<"$out")")"
check "a click on the footer's [reset] resets" "n-one p-one w-one" "$(tnames "$(click "$c" "$r" | frame --feed)")"
for w in 28 30; do
    sample; tsave any '["needs"]'
    out="$(ft --frame --width "$w")"
    r="$(trow 'need' "$out")"
    check "at width $w the whole red row shows the lanes" "NEED YOU (1)" "$(click 3 "$r" | ft --frame --width "$w" --feed)"
    sample; tsave has
    r="$(trow '[reset]' "$out")"
    tsave any '["needs"]'
    c="$(tcol '[reset]' "$(grep -F '[reset]' <<<"$out")")"
    check "at width $w the [reset] click lands" "n-one p-one" "$(tnames "$(click "$c" "$r" | ft --frame --width "$w" --feed)")"
done
printf 'x' >"$T_FILE"; sample
out="$(ft --frame --width 28)"
check "a long message wraps into footer rows" "1" "$([ "$(widest "$(foot "$out")")" -le 27 ] && grep -qF 'showing all' <<<"$out" && echo 1)"
r="$(trow '[◷' "$out")" c="$(tcol '[◷' "$(grep -F '[◷' <<<"$out")")"
check "and the buttons' clicks move with it" "every 10s" "$(click "$c" "$r" | ft --frame --width 28 --feed)"
tnofile
out="$(ft --frame --width 40 --height 2)"
check "a pane lower than the footer draws its last rows" "2" "$(wc -l <<<"$out" | tr -d ' ')"
check "with the buttons last" "[↻]" "$(tail -1 <<<"$out")"

echo "== filters: the hidden lanes that need you =="
{
    tl needs n-hidden fast "$INF" "[]" '{"question":"Which region?"}'
    tl needs n-shown fast "$WEB"
    tl working w-one solo "$BIL"
} | tview
tsave any '[]' '[]' '[]' "[\"$INF\"]"
saved="$(cat "$T_FILE")"
out="$(frame)"
red="$(trow '[show]' "$out")"
check_absent "hidden by its repository" "n-hidden" "$out"
out="$(click 3 "$red" | frame --feed)"
check "a click on the red row shows it in a marked group, then the rest" "‼ HIDDEN, NEED YOU (1);NEEDS YOU (1);WORKING (1);" "$(theads "$out")"
check "the group comes first" "n-hidden n-shown w-one" "$(tnames "$out")"
check "the row then offers [hide]" "[hide]" "$out"
check "the saved filters do not change" "$saved" "$(cat "$T_FILE")"
r="$(trow ' ▾ n-hidden' "$out")" c="$(tcol '[answer]' "$(grep -F ' ▾ n-hidden' <<<"$out")")"
printf '{}' >"$T_TMP/state.json"; : >"$T_TMP/calls.log"
{ click 3 "$red"; click "$c" "$r"; } | frame --feed >/dev/null
check "its [answer] opens the popup for that lane" "GRAPH_LANE=n-hidden" "$(cat "$T_TMP/calls.log")"
hide="$(trow '[hide]' "$out")"
out="$({ click 3 "$red"; click 3 "$hide"; } | frame --feed)"
check_absent "a second click hides the group" "n-hidden" "$out"
mkdir -p "$T_STATE/herdr-graph/sessions"
printf 'needs:\n  - id: 1\n    text: Log in\n    prompts: [go on]\n' >"$T_STATE/herdr-graph/sessions/graph.yaml"
red="$(trow '[show]' "$(frame)")"
out="$(click 3 "$red" | frame --feed)"
check "with an orchestrator entry: its own count, and the group's" "‼ HIDDEN, NEED YOU (1);NEEDS YOU (2);WORKING (1);" "$(theads "$out")"
check "the group is above the entry" "1" "$([ "$(trow 'n-hidden' "$out")" -lt "$(trow '● orchestrator' "$out")" ] && echo 1)"
rm -rf "$T_STATE/herdr-graph/sessions"

echo "== filters: since last look keeps what you did not see =="
{ tl "done" X solo "$INF"; tl working y solo "$WEB"; tl working z solo "$BIL"; } | tview
tsave any '[]' '[]' '[]' "[\"$INF\"]"
out="$(frame --seen '{"X":"working","y":"working","z":"working"}')"
blank=2
while [ -n "$(sed -n "${blank}p" <<<"$out")" ] && [ "$blank" -lt 40 ]; do blank=$((blank + 1)); done
r="$(trow '[reset]' "$out")" c="$(tcol '[reset]' "$(grep -F '[reset]' <<<"$out")")"
out="$({ click 2 "$blank"; click "$c" "$r"; } | frame --feed --seen '{"X":"working","y":"working","z":"working"}' | tr '\n' ' ' | tr -s ' ')"
check "a hidden lane that moved shows when it becomes visible" "Since last look: X → done" "$out"

rm -rf "$T_TMP"
