#!/usr/bin/env bash
# section-designreport.sh -- sourced by run-tests.sh; do not run standalone.
# The design-report lane type: research -> prefs -> options -> report -> a docs-only gate. Its
# roles, the docs-only gate, the design system detector and the "approved options only" check of
# the report.
# shellcheck disable=SC2016  # the backticks are text in the roles, the router and the docs
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

DR_TMP="$(mktemp -d)"
DR_PAT="$PLUGIN/patterns/design-report.yaml"

echo "== design-report: the pattern =="
check "the pattern is valid" "PATTERN OK" "$(XDG_CONFIG_HOME=/nonexistent bash "$PLUGIN/scripts/check-pattern.sh" "$DR_PAT" 2>&1)"
pj="$(yq -o=json '.' "$DR_PAT" 2>/dev/null)"
check_eq "the router's when line" "Explore and document UI options for a screen or feature with the user's picks; no code." "$(jq -r '.when' <<<"$pj")"
check_eq "the nodes, in order" "research prefs options report docs" "$(jq -r '.nodes | keys_unsorted | join(" ")' <<<"$pj")"
check_eq "the roles" "ui-researcher ui-taste ui-options-designer ui-reporter" "$(jq -r '[.nodes[] | .agent // empty] | join(" ")' <<<"$pj")"
check_eq "research reads, the others write" "read write write write" "$(jq -r '[.nodes[] | .access // empty] | join(" ")' <<<"$pj")"
check_eq "the chain" "prefs<-research options<-prefs report<-options docs<-report" \
    "$(jq -r '[.nodes | to_entries[] | select(.value.needs) | "\(.key)<-\(.value.needs | join(","))"] | join(" ")' <<<"$pj")"
check_eq "options loops on changes, at most 5 times" '{"to":"options","on":"changes","max":5}' "$(jq -c '.nodes.options.retry' <<<"$pj")"
check "the gate is the docs-only check" 'docs-only.sh' "$(jq -r '.nodes.docs.gate' <<<"$pj")"
check_eq "done: the docs gate and a draft pull request" '[{"gate":"docs"},"draft-pr"]' "$(jq -c '.done' <<<"$pj")"
check_eq "inputs" '["idea"]' "$(jq -c '.inputs' <<<"$pj")"
check_eq "optional inputs" '["screens","refs","design_system","swipe"]' "$(jq -c '.optional' <<<"$pj")"
rb="$(jq -r '.nodes.research.brief' <<<"$pj")"
check "research: default refs name Dribbble" "https://dribbble.com/tags/ui-ux-design" "$rb"
check "research: default refs name Mobbin" "https://mobbin.com/" "$rb"
check "research: the refs input" "{refs}" "$rb"
check "research: the design_system input" "{design_system}" "$rb"
check "options: the design_system input" "{design_system}" "$(jq -r '.nodes.options.brief' <<<"$pj")"
check "prefs: the swipe input" "{swipe}" "$(jq -r '.nodes.prefs.brief' <<<"$pj")"

echo "== design-report: lane types and docs =="
o="$(XDG_CONFIG_HOME=/nonexistent bash "$PLUGIN/scripts/lane-types.sh" --recommend design-report 2>&1)"
check "lane-types.sh lists it first when recommended" "design-report" "$(sed -n 1p <<<"$o" | cut -f1)"
check "with its reason" "Explore and document UI options" "$(sed -n 1p <<<"$o" | cut -f4)"
check "atomic is never offered with it" "0" "$(cut -f1 <<<"$o" | grep -cx atomic)"
o="$(XDG_CONFIG_HOME=/nonexistent bash "$PLUGIN/scripts/lane-types.sh" --recommend solo 2>&1)"
check "lane-types.sh lists it for another idea too" "$(printf 'design-report\tdesign-report\tplugin')" "$o"
check "the router names it" '`design-report`' "$(cat "$PLUGIN/references/router.md")"
rt="$(cat "$PLUGIN/references/router.md")"
check "the router asks nothing about the inputs" "set each one from the idea; ask nothing" "$rt"
check "the swipe step only when the user asks for it" "only when the user asks for a like/dislike step" "$rt"
check "Yes sets the input" "--input swipe=on" "$rt"
check "the router sets design_system there too" "--input design_system=" "$rt"
check "and refs" "--input refs=" "$rt"
check "the shipped patterns table names it" '| `design-report` |' "$(cat "$PLUGIN/docs/lane-types.md")"
check "the README names it" "design-report" "$(cat "$PLUGIN/README.md")"

echo "== design-report: roles =="
for r in ui-researcher ui-taste ui-options-designer ui-reporter; do
    t="$(cat "$PLUGIN/roles/$r.md" 2>/dev/null)"
    check "$r: has its NEED line" "NEED DECISION:" "$t"
    check "$r: has its RESULT line" "NODE {node} RESULT:" "$t"
    check "$r: follows the design system" "design system" "$t"
done
for r in ui-taste ui-options-designer; do
    t="$(cat "$PLUGIN/roles/$r.md" 2>/dev/null)"
    check "$r: uses the ui-options skill" "ui-design:ui-options" "$t"
    check "$r: names OpenCode's name for it" '`ui-options`' "$t"
    check "$r: waits on the hub" "ui-hub.sh wait" "$t"
    check "$r: in the background in Claude Code" "run_in_background" "$t"
    check "$r: no background command in Codex and OpenCode" 'Codex and OpenCode: no finished background command starts a new turn' "$t"
    check "$r: a task in agy" 'agy: run it, and let it go on as a task. Its end wakes you.' "$t"
done
rr="$(cat "$PLUGIN/roles/ui-researcher.md" 2>/dev/null)"
check "researcher: read access" "access: read" "$rr"
check "researcher: Dribbble" "https://dribbble.com/tags/ui-ux-design" "$rr"
check "researcher: Mobbin" "https://mobbin.com/" "$rr"
check "researcher: never asks for or stores credentials" "Never ask for or store credentials" "$rr"
check "researcher: says when a page needs a login" "needs a login" "$rr"
check "researcher: never copies images or designs" "Never copy images or designs into the repository" "$rr"
check "researcher: marks gallery shots apart from shipped products" "Gallery (concept)" "$rr"
check "researcher: shipped" "Shipped" "$rr"
check "researcher: decides when no design system is found" "When no project or design system can be inferred" "$rr"
check "researcher: with none it chooses and writes why" "Write it under \"Decisions\"" "$rr"
check "researcher: the precedence" 'the `design_system` input > the named service'"'"'s design system > the repository'"'"'s > a public system the repository already uses > choose' "$rr"
check "researcher: the service lookup" "brand guidelines" "$rr"
check "researcher: the detector" "design-system.sh" "$rr"
check "researcher: topic searches on Dribbble" "https://dribbble.com/search/<topic-words-joined-by-dashes>" "$rr"
check "researcher: with the example" "https://dribbble.com/search/ai-credit-billing" "$rr"
check "researcher: records the queries" "Record every query" "$rr"
check "researcher: recurring patterns feed Adapt" "recurring patterns" "$rr"
check "researcher: the Adapt part" "## Adapt" "$rr"
check "researcher: the New ideas part" "## New ideas" "$rr"
tt="$(cat "$PLUGIN/roles/ui-taste.md" 2>/dev/null)"
check "taste: the taste profile file" "docs/ui-options/{lane}-taste.md" "$tt"
check "taste: from the user's picks only" "only from the user's picks" "$tt"
check "taste: swipe off or none keeps the rounds" "swipe is off or none" "$tt"
check "taste: swipe on builds the swipe page" "swipe.sh\" build" "$tt"
check "taste: scores the answer" "swipe.sh\" scores" "$tt"
check "taste: each trait scored in the profile" "## Trait scores" "$tt"
check "taste: the swipe page passes the a11y gate" "a11y-report" "$tt"
ot="$(cat "$PLUGIN/roles/ui-options-designer.md" 2>/dev/null)"
check "options: records every approved option" "design-registry.sh pick" "$ot"
check "options: the first round draws from Adapt" "Adapt" "$ot"
check "options: and from New ideas" "New ideas" "$ot"
check "options: marks a deviation" "deviation" "$ot"
check "options: avoids disliked traits unless the user asks" "Avoid every disliked trait value unless the user asks for it" "$ot"
check "options: answers changes to loop" "changes" "$ot"
pt="$(cat "$PLUGIN/roles/ui-reporter.md" 2>/dev/null)"
check "reporter: only approved options" "ONLY options the user approved" "$pt"
check "reporter: refuses an option with no recorded approval" "Never include an option with no recorded approval" "$pt"
check "reporter: runs the check" "ui-report-check.sh" "$pt"
check "reporter: both themes" "both themes" "$pt"
check "reporter: the Design system section" "## Design system" "$pt"
check "reporter: the origin of each option" "origin" "$pt"
for f in design-report.html design-report.md; do
    t="$(cat "$PLUGIN/templates/$f" 2>/dev/null)"
    check "template $f: the option marker has the origin field" 'origin="' "$t"
    check "template $f: the Design system section" "Design system" "$t"
    check "template $f: the taste profile" "Taste profile" "$t"
    check "template $f: sources" "Sources" "$t"
done
ht="$(cat "$PLUGIN/templates/design-report.html" 2>/dev/null)"
check "html template: a dark theme" "prefers-color-scheme: dark" "$ht"
check "html template: a theme toggle" 'data-theme' "$ht"
check "html template: a skip link" 'class="skip"' "$ht"

echo "== design-report: the docs-only gate =="
G="$DR_TMP/g"
git init -q -b main "$G"
git -C "$G" config user.email t@example.invalid; git -C "$G" config user.name t
mkdir -p "$G/docs" "$G/src"; echo a >"$G/src/a.txt"; echo d >"$G/docs/d.md"
git -C "$G" add -A; git -C "$G" commit -qm base
git -C "$G" checkout -qb feat/x
dg() { (cd "$G" && bash "$PLUGIN/scripts/docs-only.sh" "$@" 2>&1); }
out="$(dg --base main)"; rc=$?
check_rc "no change at all fails" 1 "$rc"
check "and says so" "NO CHANGE" "$out"
mkdir -p "$G/docs/ui-options"; echo r >"$G/docs/ui-options/r.md"; echo e >>"$G/docs/d.md"
git -C "$G" add -A; git -C "$G" commit -qm docs
out="$(dg --base main)"; rc=$?
check_rc "a docs-only change passes" 0 "$rc"
check "and says so" "DOCS ONLY: 2 files" "$out"
echo b >>"$G/src/a.txt"
out="$(dg --base main)"; rc=$?
check_rc "an uncommitted code change fails" 1 "$rc"
check "and names the file" "OUTSIDE DOCS: src/a.txt" "$out"
git -C "$G" commit -qam code
out="$(dg --base main)"; rc=$?
check_rc "a committed code change fails" 1 "$rc"
check "and names the file" "OUTSIDE DOCS: src/a.txt" "$out"
git -C "$G" reset -q --hard HEAD~1
echo n >"$G/new.txt"
out="$(dg --base main)"; rc=$?
check_rc "an untracked file outside docs fails" 1 "$rc"
check "and names it" "OUTSIDE DOCS: new.txt" "$out"
rm -f "$G/new.txt"
echo x >"$G/docs.txt"
out="$(dg --base main)"; rc=$?
check_rc "a file named like docs but outside the folder fails" 1 "$rc"
rm -f "$G/docs.txt"
out="$(dg --base nope)"; rc=$?
check_rc "an unknown base is an error" 2 "$rc"
out="$(dg)"; rc=$?
check_rc "with no base, main is the base" 0 "$rc"

echo "== design-report: the design system detector =="
DS="$DR_TMP/ds"
mkdir -p "$DS/src/theme" "$DS/.storybook" "$DS/node_modules/x"
printf '{"color":{"primary":{"value":"#0050b3"}}}\n' >"$DS/src/theme/tokens.json"
printf '{"dependencies":{"@mui/material":"^6.0.0","react":"^19"}}\n' >"$DS/package.json"
echo '{}' >"$DS/node_modules/x/tokens.json"
out="$(bash "$PLUGIN/scripts/design-system.sh" --repo "$DS" 2>&1)"; rc=$?
check_rc "a repository with tokens: found" 0 "$rc"
check "the tokens file" "$(printf 'FOUND\ttokens\tsrc/theme/tokens.json')" "$out"
check "the storybook" "$(printf 'FOUND\tstorybook\t.storybook')" "$out"
check "a public system from package.json" "$(printf 'FOUND\tpublic\tMaterial UI (@mui/material)')" "$out"
check_absent "node_modules is skipped" "node_modules" "$out"
E="$DR_TMP/empty"; mkdir -p "$E/src"; echo 'x' >"$E/src/main.c"
out="$(bash "$PLUGIN/scripts/design-system.sh" --repo "$E" 2>&1)"; rc=$?
check_rc "none found: exit 3" 3 "$rc"
check "none found: the role must ask" "NONE: ask the user" "$out"

echo "== design-report: only approved options in the report =="
R="$DR_TMP/r"
mkdir -p "$R/docs/ui-options" "$R/docs/ui-reports"
git init -q -b main "$R"
page() { # file design-id round finalizedOption-json
    printf '<!doctype html><html><head><title>t</title>\n<script type="application/json" id="design-meta">{"designId": "%s", "round": %s, "tags": ["x"], "createdDate": "2026-12-03", "finalizedOption": %s, "pickDate": null}</script>\n</head><body></body></html>\n' "$2" "$3" "$4" >"$R/docs/ui-options/$1"
}
page checkout.html checkout 1 null
page checkout-r2.html checkout 2 '"Option B"'
page checkout-alt.html checkout-alt 1 '"Option A"'
page cart.html cart 1 null
mk() { # file, marker lines
    local f="$R/docs/ui-reports/$1"; shift
    printf '# Report\n' >"$f"
    for m in "$@"; do printf '%s\n' "$m" >>"$f"; done
}
P='<!-- ui-option design="checkout" option="Option B" screen="checkout" role="primary" origin="adapted from https://example.com/a" -->'
A='<!-- ui-option design="checkout-alt" option="Option A" screen="checkout" role="alternative" origin="derived from checkout Option B" -->'
rc_() { (cd "$R" && bash "$PLUGIN/scripts/ui-report-check.sh" "$@" 2>&1); }
mk ok.md "$P" "$A"; mk ok.html "$P" "$A"
out="$(rc_ --report docs/ui-reports/ok.md --report docs/ui-reports/ok.html)"; rc=$?
check_rc "approved options only: passes" 0 "$rc"
check "and counts them" "REPORT OK 2 options, 1 screens" "$out"
mk bad.md "$P" "$A" '<!-- ui-option design="cart" option="Option A" screen="cart" role="primary" origin="new idea" -->'
out="$(rc_ --report docs/ui-reports/bad.md)"; rc=$?
check_rc "an option with no finalizedOption: refused" 1 "$rc"
check "and named" 'NOT APPROVED: design=cart option=Option A' "$out"
mk other.md "$P" '<!-- ui-option design="checkout" option="Option C" screen="checkout" role="alternative" origin="new idea" -->'
out="$(rc_ --report docs/ui-reports/other.md)"; rc=$?
check_rc "an option the user did not pick: refused" 1 "$rc"
check "and named" 'NOT APPROVED: design=checkout option=Option C' "$out"
mk ghost.md "$P" '<!-- ui-option design="ghost" option="Option A" screen="checkout" role="alternative" origin="new idea" -->'
out="$(rc_ --report docs/ui-reports/ghost.md)"; rc=$?
check_rc "an option with no page: refused" 1 "$rc"
check "and named" 'NOT APPROVED: design=ghost option=Option A' "$out"
mk lone.md "$P"
out="$(rc_ --report docs/ui-reports/lone.md)"; rc=$?
check_rc "a UI with no alternative: refused" 1 "$rc"
check "and named" 'NO ALTERNATIVE: screen=checkout' "$out"
mk noorigin.md '<!-- ui-option design="checkout" option="Option B" screen="checkout" role="primary" -->' "$A"
out="$(rc_ --report docs/ui-reports/noorigin.md)"; rc=$?
check_rc "an option with no origin: refused" 1 "$rc"
check "and named" 'NO ORIGIN: design=checkout option=Option B' "$out"
mk badorigin.md '<!-- ui-option design="checkout" option="Option B" screen="checkout" role="primary" origin="because" -->' "$A"
out="$(rc_ --report docs/ui-reports/badorigin.md)"; rc=$?
check_rc "an origin of no known form: refused" 1 "$rc"
mk empty.md
out="$(rc_ --report docs/ui-reports/empty.md)"; rc=$?
check_rc "a report with no option: refused" 1 "$rc"
check "and said" "NO OPTIONS" "$out"
mk twin.md "$P" "$A"; mk twin.html "$P"
out="$(rc_ --report docs/ui-reports/twin.md --report docs/ui-reports/twin.html)"; rc=$?
check_rc "the HTML and its Markdown twin differ: refused" 1 "$rc"
check "and said" "TWIN MISMATCH" "$out"
for f in design-report.html design-report.md; do
    t="$(sed -n '/ui-option design=/p' "$PLUGIN/templates/$f" 2>/dev/null | head -1)"
    check "template $f: its marker is the form the check reads" 'role="primary" origin="' "$t"
done

rm -rf "${DR_TMP:?}"
