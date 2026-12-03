#!/usr/bin/env bash
# section-swipe.sh -- sourced by run-tests.sh; do not run standalone.
# The swipe page: one card at a time, Like / Dislike / Skip, built from a cards file by
# swipe.sh build, with its own a11y audit; swipe.sh scores turns the answer into trait scores.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/ui-design/tests/run-tests.sh" >&2; exit 2; }
echo "== swipe: the template =="

SW_TMP="$(mktemp -d)"
tpl="$(cat "$PLUGIN/templates/ui-swipe.html" 2>/dev/null)"
for ph in __DESIGN_ID__ __DESIGN_TITLE__ __CARDS_JSON__; do
    check "template: placeholder $ph" "$ph" "$tpl"
done
check "template: one card at a time" "card.active" "$tpl"
check "template: a Like button" 'id="like"' "$tpl"
check "template: a Dislike button" 'id="dislike"' "$tpl"
check "template: a Skip button" 'id="skip"' "$tpl"
check "template: the arrow keys" "ArrowRight" "$tpl"
check "template: buttons are 44 px or more (WCAG 2.5.8 asks 24)" "min-height: 44px" "$tpl"
check "template: both themes" 'data-theme="dark"' "$tpl"
check "template: the system theme" "prefers-color-scheme: dark" "$tpl"
check "template: theme via URL for headless checks" "?theme=light|dark" "$tpl"
check "template: the contrast audit" "_ratio(" "$tpl"
check "template: loads axe-core from the hub" "sc.src = '/vendor/axe.min.js'" "$tpl"
check "template: target size check" "[target-size]" "$tpl"
check "template: the failure banner" "a11y-report" "$tpl"
check "template: the audit result" "window.__a11yIssues" "$tpl"
check "template: posts the answer to the hub" "fetch('/api/answer'" "$tpl"
check "template: the answer heading" "### Swipe — __DESIGN_ID__" "$tpl"
check "template: a live region for the result of a swipe" 'aria-live="polite"' "$tpl"

echo "== swipe: build =="
cards="$SW_TMP/cards.json"
cat >"$cards" <<'EOF'
[
  {"id": "c1", "trait": "density", "value": "compact", "title": "Compact rows", "text": "Many rows on one screen.", "mock": "<div class=\"m\"><p>Row</p><p>Row</p></div>"},
  {"id": "c2", "trait": "nav", "value": "sidebar", "title": "Sidebar navigation", "text": "Sections on the left.", "link": "https://example.com/shot/1"},
  {"id": "c3", "trait": "palette", "value": "muted", "title": "Muted palette", "text": "Calm colors. </script><b>x</b>"}
]
EOF
out="$SW_TMP/page.html"
r="$(bash "$PLUGIN/scripts/swipe.sh" build --cards "$cards" --id billing-swipe --title "Billing taste" --out "$out" 2>&1)"; rc=$?
check_rc "build: exit 0" 0 "$rc"
check "build: says where" "BUILT $out (3 cards)" "$r"
page="$(cat "$out" 2>/dev/null)"
check_absent "build: no placeholder is left" "__DESIGN_ID__" "$page"
check_absent "build: no cards placeholder is left" "__CARDS_JSON__" "$page"
check "build: the title" "Billing taste" "$page"
check "build: the design id" "### Swipe — billing-swipe" "$page"
check "build: the design-meta block for the registry" '"designId":"billing-swipe"' "$page"
check "build: the cards are embedded" '"trait":"density"' "$page"
check_absent "build: a closing script tag in a card cannot end the block" "Calm colors. </script>" "$page"
json="$(awk 'BEGIN{RS="\001"} { if (match($0, /<script type="application\/json" id="swipe-cards">/)) { r = substr($0, RSTART + RLENGTH); print substr(r, 1, index(r, "</script>") - 1) } }' "$out")"
check "build: the embedded cards parse back" "3" "$(jq 'length' <<<"$json" 2>&1)"
echo '[{"id": "c1", "title": "x"}]' >"$SW_TMP/bad.json"
r="$(bash "$PLUGIN/scripts/swipe.sh" build --cards "$SW_TMP/bad.json" --id x --title x --out "$SW_TMP/x.html" 2>&1)"; rc=$?
check_rc "build: a card with no trait is refused" 1 "$rc"
check "build: and named" "BAD CARD: c1" "$r"
echo '[{"id": "c1", "trait": "a", "value": "b", "title": "x"}, {"id": "c1", "trait": "a", "value": "c", "title": "y"}]' >"$SW_TMP/dup.json"
r="$(bash "$PLUGIN/scripts/swipe.sh" build --cards "$SW_TMP/dup.json" --id x --title x --out "$SW_TMP/x.html" 2>&1)"; rc=$?
check_rc "build: two cards with one id are refused" 1 "$rc"
r="$(bash "$PLUGIN/scripts/swipe.sh" build --cards "$SW_TMP/nope.json" --id x --title x --out "$SW_TMP/x.html" 2>&1)"; rc=$?
check_rc "build: a missing cards file is an error" 2 "$rc"

echo "== swipe: scores =="
ans="$(printf '### Swipe — billing-swipe\nLike: c1 density=compact\nDislike: c2 nav=sidebar\nSkip: c3 palette=muted\nLike: c4 density=compact\nDislike: c5 density=roomy\nNotes: less blue\n')"
s="$(bash "$PLUGIN/scripts/swipe.sh" scores <<<"$ans" 2>&1)"
check "scores: likes add up per trait value" "2" "$(jq -r '.traits.density.compact' <<<"$s" 2>&1)"
check "scores: a dislike is minus one" "-1" "$(jq -r '.traits.nav.sidebar' <<<"$s" 2>&1)"
check "scores: a skip counts zero" "0" "$(jq -r '.traits.palette.muted' <<<"$s" 2>&1)"
check "scores: the disliked trait values" '["density=roomy","nav=sidebar"]' "$(jq -c '.disliked' <<<"$s" 2>&1)"
check "scores: the liked trait values" '["density=compact"]' "$(jq -c '.liked' <<<"$s" 2>&1)"
check "scores: the notes" "less blue" "$(jq -r '.notes' <<<"$s" 2>&1)"
hub="$(jq -cn --arg s "$ans" '{id: "billing-swipe-r1", selection: $s}')"
s2="$(bash "$PLUGIN/scripts/swipe.sh" scores <<<"$hub" 2>&1)"
check "scores: reads a hub answer line too" "2" "$(jq -r '.traits.density.compact' <<<"$s2" 2>&1)"
s3="$(bash "$PLUGIN/scripts/swipe.sh" scores <<<"no swipe here" 2>&1)"; rc=$?
check_rc "scores: an answer with no swipe line is refused" 1 "$rc"
check "scores: and says so" "NO SWIPE" "$s3"

echo "== swipe: the skill =="
uo="$(cat "$PLUGIN/skills/ui-options/SKILL.md")"
check "ui-options: names the swipe mode" "Swipe mode" "$uo"
check "ui-options: builds the page with the script" "swipe.sh\" build" "$uo"
check "ui-options: scores the answer with the script" "swipe.sh\" scores" "$uo"
check "ui-options: the swipe page passes the same gate" "a11y-report" "$uo"

rm -rf "${SW_TMP:?}"
