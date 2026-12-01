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
        tl landable m-one pair "$BIL" "$(tpr 2 OPEN false APPROVED)"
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
    "NEEDS YOU (1);PLANNING (1);WORKING (1);REVIEWING (1);LANDABLE (1);VERIFYING (1);DONE (1);CLOSED (7);" "$(theads "$out")"
check "with no filter no lane is missing" "n-one p-one w-one r-one m-one v-one d-one c-one c-two c-three c-four c-five" "$(tnames "$out")"
check "since last look names an unknown state" "v-one → verifying" "$(frame --seen '{"v-one":"working"}' | tr '\n' ' ' | tr -s ' ')"
row="$(grep -n ' ▾ v-one ' <<<"$out" | cut -d: -f1)"
click() { printf '\033[<0;%s;%sM\033[<0;%s;%sm' "$1" "$2" "$1" "$2"; }
check "a click on a lane of an unknown state selects it" " ▾ v-one  solo ◂" "$(click 9 "$row" | frame --feed)"

{ tl landable m-one pair /work/a; tl paused q-one pair /work/a; tl "done" d-one solo /work/a; } | tview
out="$(frame)"
check "a paused lane has its own section, after LANDABLE" "LANDABLE (1);PAUSED (1);DONE (1);" "$(theads "$out")"
check "its chip has the letter A" "A ✓ landable 1" "$(printf F | ft --frame --width 60 --feed)"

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
sample; tsave any '["needs","planning","working","reviewing","landable","paused","merged","verifying","done","closed"]'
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
sample; tsave any '["needs","planning","working","reviewing","landable","paused","merged","verifying","done","closed"]'
out="$(frame)"
check "no matching lane: the entry (its title), then the reset" "● Log in" "$out"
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
sample; tsave any '["needs","planning","working","reviewing","landable","paused","merged","verifying","done","closed"]'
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
check "the group is above the entry" "1" "$([ "$(trow 'n-hidden' "$out")" -lt "$(trow '● Log in' "$out")" ] && echo 1)"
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

echo "== filters: the closed sheet takes only Shift+F =="
E=$'\033'
keys() { printf '%s' "$1" | frame --feed; }
# the saved view after the keys, from no saved file ("none": nothing was written)
after() {
    tnofile
    printf '%s' "$1" | frame --feed >/dev/null
    if [ -e "$T_FILE" ]; then jq -c '[.pr, .hidden.sections, .hidden.prStates, .hidden.patterns, .hidden.repos]' "$T_FILE"; else echo none; fi
}
isopen() { grep -qE '^ (── )?Filters' <<<"$1" && echo open || echo closed; }
sample; tnofile
check "no key but Shift+F acts while the sheet is closed" "none" "$(after 'snptrgxq f123  ')"
check "a small f does not open it" "closed" "$(isopen "$(keys 'f')")"
check "Shift+F opens it" "open" "$(isopen "$(keys 'F')")"
check "End (ESC [ F) does not" "closed" "$(isopen "$(keys "${E}[F")")"
check "nor ESC O F" "closed" "$(isopen "$(keys "${E}OF")")"
for k in 'FF' 'Ff' $'F\n' "F${E}" 'FSF' 'FTTF'; do
    check "closes: $(printf '%q' "$k")" "closed" "$(isopen "$(keys "$k")")"
done
check "Esc first cancels a pending letter" "open" "$(isopen "$(keys "FS${E}")")"
check "and a second Esc closes" "closed" "$(isopen "$(keys "FS${E}${E}")")"
check "Esc first ends a bound T" "open" "$(isopen "$(keys "FTT${E}")")"
base="$(frame)"
fl="$(tail -1 <<<"$base")" flc="$(tcol '[filters]' "$(tail -1 <<<"$base")")" flr="$(wc -l <<<"$base" | tr -d ' ')"
out="$(click "$flc" "$flr" | frame --feed)"
check "a click on [filters] opens it" "open" "$(isopen "$out")"
r="$(trow '[close]' "$out")" c="$(tcol '[close]' "$(grep -F '[close]' <<<"$out")")"
check "a click on [close] closes it" "closed" "$(isopen "$({ click "$flc" "$flr"; click "$c" "$r"; } | frame --feed)")"
x="$(trow ' ▾ d-one ' "$out")" xc="$(tcol '[x]' "$(grep -F ' ▾ d-one ' <<<"$out")")"
out="$({ printf 'F'; click "$xc" "$x"; } | frame --feed)"
check "a click on the list only closes the sheet" "closed" "$(isopen "$out")"
check_absent "it presses nothing" "[confirm]" "$out"
check "(the same click arms [x] with the sheet closed)" "[confirm]" "$(click "$xc" "$x" | frame --feed)"
check_absent "opening the sheet removes [confirm]" "[confirm]" "$({ click "$xc" "$x"; printf 'F'; } | frame --feed)"

echo "== filters: the sheet =="
sample; tnofile
out="$(keys 'F')"
check "the title counts the lanes shown" "14 of 14 lanes [close]" "$out"
check "a state chip: letter, mark, name, count" "N ✓ needs you 1" "$out"
check "an unknown state has a chip with no letter" "  ✓ verifying 1" "$out"
check "the PR view chip" "R · any" "$out"
check_absent "no PR state chips outside filter by PR" "O ✓ open" "$out"
check "type chips are numbered, a custom type by its shown name" "1 ✓ custom: spike 1" "$out"
check "repo chips use the folder name" "1 ✓ billing-api 4" "$out"
check "the hint" "S P T G, then a key · T all on/off · R reset" "$out"
check "the sheet is above the footer" "1" "$([ "$(trow ' G repo' "$out")" -lt "$(trow '[↻]' "$out")" ] && echo 1)"
{ tl working a solo /x/one/app; tl working b solo /x/two/app; } | tview
out="$(keys 'F')"
check "two repositories with one folder name show the parent too" "one/app 1" "$out"
check "both" "two/app 1" "$out"

echo "== filters: chords =="
sample
for pair in n:needs p:planning w:working v:reviewing a:landable u:paused d:done c:closed; do
    check "S ${pair%:*} unticks ${pair#*:}" "[\"any\",[\"${pair#*:}\"],[],[],[]]" "$(after "FS${pair%:*}")"
done
check "capitals work too" '["any",["needs"],[],[],[]]' "$(after 'FSN')"
check "a second time ticks it again" '["any",[],[],[],[]]' "$(after 'FSNSN')"
check "space does nothing and keeps the letter" '["any",["needs"],[],[],[]]' "$(after 'FS N')"
check "a wrong second key cancels, and does not run as a first key" "none" "$(after 'FSXN')"
check "and says so" "S X: no such chord" "$(keys 'FSX')"
for g in S P G; do check "$g $g cancels" "none" "$(after "F$g${g}N")"; done
check "A does nothing" "none" "$(after 'FAN')"
check "T 1 unticks the first type" '["any",[],[],["custom: spike"],[]]' "$(after 'FT1')"
check "G 1 unticks the first repository" '["any",[],[],[],["/work/billing-api"]]' "$(after 'FG1')"
check "S T unticks every state" '["any",["needs","planning","working","reviewing","landable","queued","paused","merged","verifying","done","closed"],[],[],[]]' "$(after 'FST')"
check "T again ticks them all" '["any",[],[],[],[]]' "$(after 'FSTT')"
check "from a mixed group, S T ticks all" '["any",[],[],[],[]]' "$(after 'FSNST')"
check "T T unticks every type" '["any",[],[],["custom: spike","fast","pair","plan","review","solo"],[]]' "$(after 'FTT')"
check "G T every repository" '["any",[],[],[],["/work/billing-api","/work/infra","/work/web-app"]]' "$(after 'FGT')"
check "a bound T toggles the same group again" '["any",[],[],[],[]]' "$(after 'FGTT')"
check "after Esc, T opens the type group again" '["any",[],[],["custom: spike","fast","pair","plan","review"],[]]' "$(after "FTT${E}T6")"
check "another key ends the binding and acts" '["any",["needs"],[],["custom: spike","fast","pair","plan","review","solo"],[]]' "$(after 'FTTSN')"
check "space and the arrows keep the binding" '["any",[],[],[],[]]' "$(after "FGT ${E}[A${E}[BT")"
check "P R: has PRs" '["has",[],[],[],[]]' "$(after 'FPR')"
check "twice: filter by PR" '["state",[],[],[],[]]' "$(after 'FPRPR')"
check "three times: has NO PRs" '["none",[],[],[],[]]' "$(after 'FPRPRPR')"
check "four times: any" '["any",[],[],[],[]]' "$(after 'FPRPRPRPR')"
check "P R to filter by PR binds T to the PR states" '["state",[],["open","draft","merged","closed"],[],[]]' "$(after 'FPRPRT')"
check "and again" '["state",[],[],[],[]]' "$(after 'FPRPRTT')"
check "P M in filter by PR" '["state",[],["merged"],[],[]]' "$(after 'FPRPRPM')"
for k in O:open D:draft C:closed; do check "P ${k%:*}" "[\"state\",[],[\"${k#*:}\"],[],[]]" "$(after "FPRPRP${k%:*}")"; done
check "P T there toggles the PR states" '["state",[],["open","draft","merged","closed"],[],[]]' "$(after 'FPRPRSSPT')"
check "outside filter by PR, P M changes nothing" "none" "$(after 'FPM')"
check "and says what to do first" "first choose filter by PR: P R" "$(keys 'FPM')"
check "P T too" "none" "$(after 'FPT')"
check "R resets" '["any",[],[],[],[]]' "$(after 'FSNPRR')"
out="$(keys 'FS')"
check "a pending letter shows in the hint" "S … then N P W V M A E D C · T all on/off" "$out"
check "a bound T too" "T: all types on/off · other keys as usual" "$(keys 'FTT')"
check "P pending outside filter by PR names the next view" "P … then R next: has PRs" "$(keys 'FP')"
tnofile
out="$(keys 'FPRPR')"
check "filter by PR shows the PR state chips" "O ✓ open 2" "$out"
check "and the view" "R ✓ filter by PR" "$out"
{ tl working a solo "$WEB"; } | tview
check "no PR data shows under the PRs group" "no lane has PR data" "$(sed -n '/Filters/,/ G repo/p' <<<"$(keys 'F')")"

echo "== filters: chips are clicked =="
sample; tnofile
out="$(keys 'F')"
chipclick() { # the text in the sheet to click, keys before the click
    tnofile
    local o line
    o="$(keys "F${2:-}")"
    line="$(grep -F -- "$1" <<<"$o" | head -1)"
    { printf 'F%s' "${2:-}"; click "$(tcol "$1" "$line")" "$(trow "$1" "$o")"; } | frame --feed >/dev/null
    if [ -e "$T_FILE" ]; then jq -c '[.pr, .hidden.sections, .hidden.prStates, .hidden.patterns, .hidden.repos]' "$T_FILE"; else echo none; fi
}
check "a state chip" '["any",["needs"],[],[],[]]' "$(chipclick 'needs you 1')"
check "an unknown state's chip" '["any",["verifying"],[],[],[]]' "$(chipclick 'verifying 1')"
check "the PR view chip goes to the next view" '["has",[],[],[],[]]' "$(chipclick 'R · any')"
check "a type chip" '["any",[],[],["fast"],[]]' "$(chipclick 'fast 1')"
check "a repo chip" '["any",[],[],[],["/work/infra"]]' "$(chipclick 'infra 3')"
map="$(printf 'F' | ft --frame --width 60 --feed --rowmap)"
check "sheet rows say S, chip ids hold no name or path" "1" "$(grep -cE '^[0-9]+ S@chip\.G\.1=[0-9]+-[0-9]+;chip\.G\.2=' <<<"$map")"
check "the [close] row" "S@close=" "$map"
mkdir -p "$T_STATE/herdr-graph/sessions"
printf 'needs:\n  - id: 1\n    text: Log in\n    prompts: [go on]\n' >"$T_STATE/herdr-graph/sessions/graph.yaml"
out="$(keys 'F')"
: >"$T_TMP/calls.log"
{ printf 'F'; click 8 "$(trow '▶ go on' "$out")"; } | frame --feed >/dev/null
check_absent "with the sheet open, a prompt click types nothing" "send-" "$(cat "$T_TMP/calls.log")"
rm -rf "$T_STATE/herdr-graph/sessions"

echo "== filters: the sheet fits the pane =="
# no long pull request line: a wrapped line is two pane rows but one line of --frame text
sample; jq 'map(.prs = [])' "$T_TMP/view.json" >"$T_TMP/v2" && mv "$T_TMP/v2" "$T_TMP/view.json"; tnofile
sheetfits=1
for w in 28 40 48; do
    B="$(foot "$(ft --frame --width "$w")" | wc -l | tr -d ' ')"
    for h in $((B + 5)) 12 14 24; do
        out="$(printf 'F' | ft --frame --width "$w" --height "$h" --feed)"
        [ "$(wc -l <<<"$out" | tr -d ' ')" = "$h" ] && [ "$(isopen "$out")" = open ] &&
            [ "$(widest "$(sed -n '/Filters/,$p' <<<"$out")")" -le $((w - 1)) ] || { sheetfits=0; echo "     $w x $h"; echo "$out"; }
    done
    out="$(printf 'F' | ft --frame --width "$w" --height $((B + 4)) --feed)"
    check "below the minimum at width $w: one row, no sheet" "too short" "$out"
    check "still the pane's height" "$((B + 4))" "$(wc -l <<<"$out" | tr -d ' ')"
done
check "the sheet fits at each width and height" "1" "$sheetfits"
tsave has
printf 'FRSNTT' | ft --frame --width 48 --height 7 --feed >/dev/null
check "below the minimum no key changes a filter" '"pr":"has","hidden":{"sections":[],' "$(jq -c . "$T_FILE")"
check "and Esc closes" "closed" "$(isopen "$(printf 'F%s' "$E" | ft --frame --width 48 --height 7 --feed)")"
tnofile
out="$(printf 'F' | ft --frame --width 48 --height 14 --feed)"
check "a scrolled sheet shows ↕" "Filters ↕" "$out"
check_absent "the last group is not in sight yet" " G repo" "$out"
for g in "P: P PRs" "T: T type" "G: G repo"; do
    check "after ${g%%:*}, its group is in sight" "${g#*: }" "$(printf 'F%s' "${g%%:*}" | ft --frame --width 48 --height 14 --feed)"
done
check "Down scrolls the sheet" "1" "$([ "$out" != "$(printf 'F%s[B%s[B' "$E" "$E" | ft --frame --width 48 --height 14 --feed)" ] && echo 1)"
check "Up scrolls it back" "N ✓ needs you" "$(printf 'F%s[B%s[A' "$E" "$E" | ft --frame --width 48 --height 14 --feed)"
wheel() { printf '\033[<%s;5;%sM' "$1" "$2"; }
r="$(trow 'Filters' "$out")"
got="$({ printf 'F'; wheel 65 $((r + 1)); } | ft --frame --width 48 --height 14 --feed)"
check "the wheel over the sheet scrolls the sheet" "1" "$([ "$(sed -n "$((r + 1)),\$p" <<<"$out")" != "$(sed -n "$((r + 1)),\$p" <<<"$got")" ] && echo 1)"
check "and not the list" "$(sed -n 1p <<<"$out")" "$(sed -n 1p <<<"$got")"
got="$({ printf 'F'; wheel 65 1; } | ft --frame --width 48 --height 14 --feed)"
check "the wheel over the list scrolls the list" "1" "$([ "$(sed -n 1p <<<"$out")" != "$(sed -n 1p <<<"$got")" ] && echo 1)"

echo "== filters: chips in a narrow pane =="
sample; tnofile
for w in 28 30 40 48 56; do
    out="$(printf 'F' | ft --frame --width "$w" --feed)"
    sheet="$(sed -n '/Filters/,/┄/p' <<<"$out")"
    check "at $w columns the sheet fits" "1" "$([ "$(widest "$sheet")" -le $((w - 1)) ] && echo 1)"
    check "each chip keeps its count" "20" "$(grep -oE '[✓·] [^✓·]*[^ ] [0-9]+( |$)' <<<"$(grep -v 'R [✓·]' <<<"$sheet" | sed '1d;$d')" | wc -l | tr -d ' ')"
done
check "at 28 columns a name that does not fit is cut, its count stays" "custom: sp… 1" "$(printf 'F' | ft --frame --width 28 --feed)"
check "only the name that does not fit is cut (\"landable\" fits)" "1" "$(printf 'F' | ft --frame --width 28 --feed | sed -n '/Filters/,/┄/p' | grep -c '…')"
check "at 40 columns nothing is cut" "0" "$(printf 'F' | ft --frame --width 40 --feed | sed -n '/Filters/,/┄/p' | grep -c '…')"

echo "== filters: escape sequences =="
sample
check "ESC then a key: Esc, then the key" '["any",[],[],[],[]]' "$(after "FSNS${E}r")"
check "the key after Esc is not lost" "open" "$(isopen "$(keys "FS${E}sn")")"
check "a modified arrow is read to its end and ignored" '["any",[],[],["custom: spike","fast","pair","plan","review","solo"],[]]' "$(after "FT${E}[1;5AT")"
check "with a bound T too" '["any",[],[],[],[]]' "$(after "FTT${E}[1;5AT")"
check "a sequence cut short does nothing" "open" "$(isopen "$(keys "F${E}[1;")")"
printf '{}' >"$T_TMP/state.json"
tnofile
base="$(frame)"
x="$(trow ' ▾ d-one ' "$base")" xc="$(tcol '[x]' "$(grep -F ' ▾ d-one ' <<<"$base")")"
out="$({ printf 'F%s' "$E"; click "$xc" "$x"; } | frame --feed)"
check "Esc closed the sheet with the click waiting" "closed" "$(isopen "$out")"
check_absent "so that click is dropped: it was aimed at the sheet" "[confirm]" "$out"
check "the click after it acts" "[confirm]" "$({ printf 'F%s' "$E"; click "$xc" "$x"; click "$xc" "$x"; } | frame --feed)"
out="$(keys 'FS')"
chip="$(grep -F 'needs you 1' <<<"$out" | head -1)"
{ printf 'FS%s' "$E"; click "$(tcol 'needs you' "$chip")" "$(trow 'needs you 1' "$out")"; } | frame --feed >/dev/null
check "an Esc that only cancelled a letter keeps the click" '["needs"]' "$(jq -c .hidden.sections "$T_FILE")"

echo "== filters: refresh and the saved view =="
sample; tnofile
printf 'FSD' | frame --feed >/dev/null
check_absent "a second run reads the saved view" "d-one" "$(frame)"
check_absent "no temporary file is left" "panel-filters.json." "$(cd "$T_STATE/herdr-graph" && echo ./*)"
tnofile
chmod 500 "$T_STATE/herdr-graph"
out="$(keys 'FSD')"
chmod 700 "$T_STATE/herdr-graph"
if [ "$(id -u)" -ne 0 ]; then
    check "a failed write says so" "could not save the filters" "$out"
    check_absent "and the filter still holds" " ▾ d-one" "$out"
fi
sample; tnofile
out="$(keys "FSD${E}[99~")"
check "the refresh sequence acts with the sheet open" "open" "$(isopen "$out")"
tsave any '[]' '[]' '["gone"]'
check "a saved unticked value with no lane keeps its chip, with count 0" "· gone 0" "$(keys 'F')"
{ tl working a solo "$WEB"; tl working b spike "$WEB"; } | tview
tsave any '[]' '[]' '["solo"]'
check "a new type shows by default" "b" "$(tnames "$(frame)")"

echo "== filters: chords do not mark the lanes as seen, Shift+F does =="
{ tl "done" X solo "$INF"; tl working y solo "$WEB"; } | tview
old='{"X":"working","y":"done"}'
tsave any '[]' '[]' '[]' "[\"$INF\"]"
out="$(printf 'FR' | frame --feed --seen "$old" | tr '\n' ' ' | tr -s ' ')"
check "Shift+F marked the visible lanes only; the chord marked nothing" "Since last look: X → done" "$out"
check_absent "y was seen at Shift+F" "y →" "$out"
tsave any '[]' '[]' '[]' "[\"$INF\"]"
check_absent "the next Shift+F marks it" "Since last look" "$(printf 'FRFF' | frame --feed --seen "$old")"

echo "== filters: a click on [reset] says so in an open sheet =="
sample; tsave has
out="$(keys 'F')"
r="$(trow '[reset]' "$out")" c="$(tcol '[reset]' "$(grep -F '[reset]' <<<"$out")")"
tsave has
check "the sheet's hint" "reset: every lane shows" "$({ printf 'F'; click "$c" "$r"; } | frame --feed)"

echo "== filters: a filter change reads nothing again =="
sample; tnofile
# shellcheck disable=SC2016  # $FAKE_VIEW belongs to the written script
printf '#!/usr/bin/env bash\necho read >>"%s/reads"\ncat "$FAKE_VIEW"\n' "$T_TMP" >"$T_TMP/sc/status.sh"
printf 'FSWSDPRG1R' | frame --feed >/dev/null
check "the lanes are read once, at the start" "1" "$(wc -l <"$T_TMP/reads" | tr -d ' ')"

echo "== filters: colour =="
ftc() { (cd "$T_TMP" && env -u HERDR_PANE_ID -u NO_COLOR PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$T_TMP" XDG_CONFIG_HOME="$T_TMP/config" XDG_STATE_HOME="$T_STATE" FAKE_VIEW="$T_TMP/view.json" bash "$T_TMP/sc/panel.sh" --frame --width 60 "$@"); }
sample; tnofile
AMB="${E}[38;2;210;153;34m"
check "[filters] is bold while the sheet is open" "${E}[1m[filters]" "$(printf 'F' | ftc --feed | tail -1)"
check "the sheet has its own background" "${E}[48;2;28;33;40m" "$(printf 'F' | ftc --feed)"
check "a pending letter's keys turn amber" "${E}[1m${AMB}N" "$(printf 'FS' | ftc --feed)"
tsave any '["needs"]'
check "[filters N] is amber with a filter" "${AMB}[filters 1]" "$(ftc | tail -1)"

rm -rf "$T_TMP"
