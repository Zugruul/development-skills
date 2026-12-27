#!/usr/bin/env bash
# section-planview.sh -- sourced by run-tests.sh; do not run standalone.
# R-APPROVE (plan G.8; tests 32-37) and the required items 1 and 2: plan-view.sh renders the plan's
# Markdown (with mermaid blocks) to HTML and never edits it; each plan revision is its own file and
# the newest is used; the approval question quotes "changed since the version you saw"; a view
# answer re-asks and records nothing; "S4 b" is a decision, other free text is a change request;
# the question is TL;DR first: SUMMARY, RISKS, RISK HINT, CHANGED, PREVIEW Approve and OPTION lines;
# without a question tool the options are lettered A-D with both paths; the planning advice
# question is withdrawn when the plan is approved.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

V_TMP="$(mktemp -d)"
V_REPO="$V_TMP/repo"
git init -q -b main "$V_REPO" && git -C "$V_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
pv() { (cd "$V_REPO" && env -u HERDR_ENV -u HERDR_PANE_ID -u HERDR_GRAPH_PLAN_FORMAT XDG_CONFIG_HOME="$V_TMP/config" PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$V_TMP" GRAPH_GH=/nonexistent NO_COLOR=1 bash "$PLUGIN/scripts/$1.sh" "${@:2}"); }
printf '{}' >"$V_TMP/state.json"
D="$V_TMP/reports"; mkdir -p "$D"
cat >"$D/lp-plan-r1.md" <<'MD'
# Plan
Split the panel into two panes.
Keep the old keys.
Measure the render time.

```mermaid
graph TD; A-->B
```

## Decisions
- S4 Store: a (recommended) file | b database
MD
cat >"$D/lp-plan-r2.md" <<'MD'
# Plan
Split the panel into two panes, with a shared header.
Keep the old keys.

```mermaid
graph TD; A-->B; B-->C
```

## Decisions
- S4 Store: a (recommended) file | b database

## Changes since revision 1
- the header is shared
- C added after B
MD

echo "== plan view: test_plan_view_render (32) and revisions kept (required item 2) =="
sum="$(cksum <"$D/lp-plan-r2.md")"
out="$(pv plan-view render --lane lp --dir "$D")"
check "it takes the newest revision" "lp-plan-r2.html" "$out"
check "the HTML keeps the diagram source" "B--&gt;C" "$(cat "$D/lp-plan-r2.html")"
check "and draws it as an SVG at build time" "<desc id=\"g1-d\">A to B; B to C</desc>" "$(cat "$D/lp-plan-r2.html")"
check_absent "no script: the page works offline" "<script" "$(cat "$D/lp-plan-r2.html")"
check "the source is byte for byte unchanged" "$sum" "$(cksum <"$D/lp-plan-r2.md")"
check "the earlier revision is kept" "1" "$([ -f "$D/lp-plan-r1.md" ] && echo 1)"
check "newest names the newest file" "$D/lp-plan-r2.md" "$(pv plan-view newest --lane lp --dir "$D")"

echo "== plan view: the default template (own sections in order, diagrams, charts, coherence) =="
cat >"$D/tp-plan-r3.md" <<'MD'
# Plan: faster checkout
## TL;DR
- Cache the bundle, so that a checkout takes less than 2 s.
## Goal
A checkout takes 9 s today.
## What changes for you
- Checkouts are fast.
## Decisions
- S1 Cache: a on disk | b (recommended) in memory
## Steps
1. Add the cache.
2. Measure it.
## Risks
- A stale bundle; S9 handles it.
## Architecture
```mermaid
flowchart LR
  A[Client] --> B{Cache} -->|hit| C[(Bundle)]
```
## Breakdown
| Step | Work | Depends on |
| --- | --- | --- |
| cache | add it | none |
| measure | time it | cache, build |
```chart
title: Effort per step
cache: 3 h
measure: 1 h
```
## Tests
- `bash tests/run-tests.sh`
MD
h="$(pv plan-view render --lane tp --dir "$D" >/dev/null; cat "$D/tp-plan-r3.html")"
check "the header has the title" "<h1>Plan: faster checkout</h1>" "$h"
check "the lane and the revision" "lane tp &middot; revision 3" "$h"
check "and a one-line TL;DR" "<strong>TL;DR</strong> Cache the bundle, so that a checkout takes less than 2 s.</p>" "$h"
check "each section has its own heading" '<h2 id="s-2-h">Goal</h2>' "$h"
check "in the plan's own order" "Goal What changes for you Decisions Steps Risks Architecture Breakdown Tests" "$(grep -oE '<h2 id="s-[0-9]+-h">[^<]*' <<<"$h" | sed 's/.*>//' | paste -sd ' ' - | sed 's/  */ /g')"
check "the TL;DR is the box, not a section too" "0" "$(grep -c '<h2 id="s-1-h">' <<<"$h")"
check "the recommended option first" '<li class="rec"><span class="tag">Recommended</span> <b>b</b> in memory</li><li><b>a</b> on disk</li>' "$h"
check "the steps are a timeline" '<ol class="timeline"><li>Add the cache.</li>' "$h"
check "a Mermaid flowchart is an SVG" "<desc id=\"g1-d\">Client to Cache; Cache to Bundle</desc>" "$h"
check "a table is a table" '<th scope="col">Depends on</th>' "$h"
check "its Depends on column is a dependency diagram" "<title id=\"g3-t\">Dependencies between the steps</title><desc id=\"g3-d\">cache to measure</desc>" "$h"
check "numbers are a bar chart" "<desc id=\"g2-d\">cache: 3 h; measure: 1 h</desc>" "$h"
check_absent "a missing section is left out" "Data model" "$h"
check_absent "and no placeholder stands in for it" 'class="missing"' "$h"
check_absent "a later revision without its changes adds no empty callout" 'id="changes"' "$h"
check "coherence: a decision the Decisions section lacks" "decision <strong>S9</strong>" "$h"
check "coherence: a dependency no row names" "<strong>build</strong> as a dependency of measure" "$h"
check_absent "nothing loads from the network" "http" "$(grep -oE '(src|href)="[^"]*"' <<<"$h")"
check "the theme follows the lane, the layout stays" "1" "$(pv plan-view render --lane tq --dir "$D" >/dev/null 2>&1; cp "$D/tp-plan-r3.md" "$D/tq-plan-r1.md"; pv plan-view render --lane tq --dir "$D" >/dev/null
    a="$(grep -o -- '--accent:#[0-9a-f]*' "$D/tp-plan-r3.html" | head -1)"; b="$(grep -o -- '--accent:#[0-9a-f]*' "$D/tq-plan-r1.html" | head -1)"
    [ "$a" != "$b" ] && [ "$(grep -c '<h2' "$D/tp-plan-r3.html")" = "$(grep -c '<h2' "$D/tq-plan-r1.html")" ] && echo 1)"

# the repository's own a11y check: lang, title, one h1, no skipped heading level, every SVG an image
# with a title, table headers with scope, and WCAG AA text contrast in the light and the dark scheme
a11y() { # html file -> "ok" or the failures
    local f="$1" fails="" lv prev=1
    grep -q '<html lang="' "$f" || fails="$fails no-lang"
    grep -q '<title>[^<]' "$f" || fails="$fails no-title"
    [ "$(grep -o '<h1' "$f" | wc -l | tr -d ' ')" = 1 ] || fails="$fails h1-count"
    for lv in $(grep -o '<h[1-6]' "$f" | tr -d '<h'); do [ "$lv" -le $((prev + 1)) ] || fails="$fails heading-skip-$prev-$lv"; prev="$lv"; done
    [ "$(grep -o '<svg' "$f" | wc -l)" = "$(grep -o '<svg[^>]*role="img"[^>]*><title id=' "$f" | wc -l)" ] || fails="$fails svg-unlabelled"
    ! grep -q '<th>' "$f" || fails="$fails th-without-scope"
    fails="$fails$(awk '
        function lin(c) { c = c / 255; return c <= 0.03928 ? c / 12.92 : ((c + 0.055) / 1.055) ^ 2.4 }
        function hx(h, i) { return index("0123456789abcdef", substr(h, i, 1)) - 1 }
        function lum(h) { h = tolower(substr(h, 2)); return 0.2126 * lin(hx(h, 1) * 16 + hx(h, 2)) + 0.7152 * lin(hx(h, 3) * 16 + hx(h, 4)) + 0.0722 * lin(hx(h, 5) * 16 + hx(h, 6)) }
        function ratio(a, b,   x, y) { x = lum(a); y = lum(b); return x > y ? (x + 0.05) / (y + 0.05) : (y + 0.05) / (x + 0.05) }
        function vars(s, V,   n, P, i, kv) { n = split(s, P, ";"); for (i = 1; i <= n; i++) if (match(P[i], /--[a-z]+:#[0-9a-fA-F]{6}/)) { kv = substr(P[i], RSTART + 2, RLENGTH - 2); V[substr(kv, 1, index(kv, ":") - 1)] = substr(kv, index(kv, ":") + 1) } }
        function check(name, V,   p, n, P, A) { n = split("fg/bg muted/bg fg/surface muted/surface accent/bg accent/surface bg/accent fg/soft", P, " ")
            for (p = 1; p <= n; p++) { split(P[p], A, "/"); if (!(A[1] in V) || !(A[2] in V) || ratio(V[A[1]], V[A[2]]) < 4.5) printf " contrast-%s-%s", name, P[p] } }
        /^:root\{/ && !light { vars($0, L); light = 1 }
        /^@media \(prefers-color-scheme: dark\)/ { vars($0, Dk); dark = 1 }
        END { if (!light || !dark) printf " no-schemes"; for (k in L) if (!(k in Dk)) Dk[k] = L[k]; check("light", L); check("dark", Dk) }' "$f")"
    printf '%s\n' "${fails:-ok}"
}
check "the plan view passes the a11y check in both schemes" "ok" "$(a11y "$D/tp-plan-r3.html")"

echo "== plan view: only the sections the plan has, with visuals (answer, evidence, unknowns, action items) =="
printf 'iVBORw0KGgo=' >"$D/shot.png"
cat >"$D/an-plan-r1.md" <<'MD'
# Plan: the shelf screen
## Answer
The work fits one change. It adds a shelf screen.

1. **Decide the look first.** Two options each.
2. **Build the model.** Pure functions, tests first.
## Evidence
| Screen | Load time |
| --- | --- |
| list | 120 ms |
| shelf | 1,450 ms |
| detail | 80 ms |

![Current shelf](shot.png) and ![inline](data:image/png;base64,iVBORw0KGgo=) but not ![remote](https://example.com/x.png).
## Unknowns
- The page size on small phones.
## Action items
- [ ] [user] Pick the look.
- [x] [agent] Write the model tests.
MD
h="$(pv plan-view render --lane an --dir "$D" >/dev/null; cat "$D/an-plan-r1.html")"
check_absent "no Not given placeholder" "Not given" "$h"
check_absent "no None given placeholder" "None given" "$h"
check_absent "no Nothing to decide placeholder" "Nothing to decide" "$h"
check_absent "no fixed heading the plan does not have" "Open questions" "$h"
check "the plan's own sections, in its order" "Answer Evidence Unknowns Action items" "$(grep -oE '<h2 id="s-[0-9]+-h">[^<]*' <<<"$h" | sed 's/.*>//' | paste -sd ' ' -)"
check "each section's content is present, in order" "1" "$(awk '/adds a shelf screen/ { a = NR } /Load time/ { b = NR } /small phones/ { c = NR } /Pick the look/ { d = NR } END { print (a && a <= b && b <= c && c <= d) }' <<<"$h")"
check "no TL;DR section: the first paragraph is the box" '<strong>TL;DR</strong> The work fits one change. It adds a shelf screen.</p>' "$h"
check "numbered items under an unknown heading stay a plain list" '<ol><li><strong>Decide the look first.</strong>' "$h"
check "a table is a styled table" '<th scope="col">Load time</th>' "$h"
check "a table of numbers is also a bar chart" '<desc id="g1-d">list: 120 ms; shelf: 1450 ms; detail: 80 ms</desc>' "$h"
check "an action item list is a checklist" '<ul class="checklist"><li class="open"><span class="box" role="img" aria-label="Open"></span> <span class="role">user</span> Pick the look.</li><li class="done"><span class="box" role="img" aria-label="Done">&#10003;</span> <span class="role">agent</span> Write the model tests.</li></ul>' "$h"
check "an image by relative path is embedded" '<img class="img" src="shot.png" alt="Current shelf">' "$h"
check "an image as a data URI is embedded" '<img class="img" src="data:image/png;base64,iVBORw0KGgo=" alt="inline">' "$h"
check "a remote image is only a link: the page loads nothing" '<a href="https://example.com/x.png">remote</a>' "$h"
check "this plan passes the a11y check too" "ok" "$(a11y "$D/an-plan-r1.html")"
cat >"$D/st-plan-r1.md" <<'MD'
# Plan
## Next steps
1. Ship it.
2. Watch it.
## Action items
1. Tell the team.
MD
h="$(pv plan-view render --lane st --dir "$D" >/dev/null; cat "$D/st-plan-r1.html")"
check "numbered next steps are a step timeline" '<ol class="timeline"><li>Ship it.</li><li>Watch it.</li></ol>' "$h"
check "numbered action items too" '<ol class="timeline"><li>Tell the team.</li></ol>' "$h"
check_absent "no text before a section: no TL;DR box" 'class="tldr"' "$h"
check "so does a plan with no sections" "ok" "$(a11y "$D/lp-plan-r2.html")"
pal="$(sed -n 's/^PLAN_ACCENTS="\(.*\)"$/\1/p' "$PLUGIN/scripts/plan-view.sh")"
bad=""
for p in $pal; do
    sed -E "s/--accent:#[0-9a-f]{6};--soft:#[0-9a-f]{6};color-scheme/--accent:${p%%,*};--soft:$(cut -d, -f3 <<<"$p");color-scheme/; s/--accent:#[0-9a-f]{6};--soft:#[0-9a-f]{6}\}\}/--accent:$(cut -d, -f2 <<<"$p");--soft:${p##*,}}}/" "$D/tp-plan-r3.html" >"$V_TMP/pal.html"
    r="$(a11y "$V_TMP/pal.html")"; [ "$r" = ok ] || bad="$bad $p:$r"
done
check "every accent of the palette passes in both schemes (8 of them)" "8 ok" "$(wc -w <<<"$pal" | tr -d ' ') ${bad:-ok}"

echo "== plan view: a preferred presentation (plan-format) comes first =="
# shellcheck disable=SC2016  # the $1 is for the written script
printf '#!/usr/bin/env bash\nprintf "<html>custom %%s</html>\\n" "$(basename "$1")"\n' >"$V_TMP/fmt.sh"
check "the user's command renders the view" "custom tp-plan-r3.md" "$(pv plan-view render --lane tp --dir "$D" >/dev/null; HERDR_GRAPH_PLAN_FORMAT="command:bash $V_TMP/fmt.sh" bash -c 'cd "$1" && bash "$2/scripts/plan-view.sh" render --lane tp --dir "$3" >/dev/null' _ "$V_REPO" "$PLUGIN" "$D"; cat "$D/tp-plan-r3.html")"
mkdir -p "$V_REPO/.herdr-graph"; printf 'plan-format: "command:bash %s"\n' "$V_TMP/fmt.sh" >"$V_REPO/.herdr-graph/settings.yaml"
h="$(pv plan-view render --lane tp --dir "$D" >/dev/null; cat "$D/tp-plan-r3.html")"
check "a command from the repository file never runs" "a command runs only from your own HERDR_GRAPH_PLAN_FORMAT" "$h"
check_absent "so the default view stands" "custom tp-plan" "$h"
printf 'plan-format: "skill:my-docs"\n' >"$V_REPO/.herdr-graph/settings.yaml"
h="$(pv plan-view render --lane tp --dir "$D"; cat "$D/tp-plan-r3.html")"
check "a skill that wrote no view: the default, and it says so" "The preferred presentation (skill:my-docs) wrote no view" "$h"
printf '<html>planner view</html>\n' >"$D/tp-plan-r3.html"
check "a view the planner wrote with the skill is kept" "planner view" "$(pv plan-view render --lane tp --dir "$D" >/dev/null; cat "$D/tp-plan-r3.html")"
check "and render still prints only its path" "[$D/tp-plan-r3.html]" "[$(pv plan-view render --lane tp --dir "$D" 2>&1)]"
rm -rf "${V_REPO:?}/.herdr-graph"

echo "== plan view: the question (35, 37), TL;DR first =="
q="$(pv plan-view question --lane lp --dir "$D")"
check "the summary first" "SUMMARY Split the panel into two panes, with a shared header." "$q"
check "a plan without a TL;DR section: the summary is a fallback" "SUMMARY FALLBACK" "$q"
check_absent "never the heading as the summary" "SUMMARY # Plan" "$q"
check "changed since the version you saw, quoted from the plan" "CHANGED the header is shared; C added after B" "$q"
check "the decisions go in the Approve preview" "PREVIEW Approve: S4 Store: a (recommended)" "$q"
check "no risk section: the orchestrator must read the plan for risks" "RISKS NOT LISTED" "$q"
check "four options, Approve first" "Approve | See visual plan (HTML) | See Markdown plan | Request changes" "$q"
check "each option has one sentence" "OPTION Approve: the implementer starts with the recommended decisions." "$q"
check "a view option asks again" "OPTION See Markdown plan: opens it, then asks again." "$q"
check "an approve node with no retry edge: no Request changes" "Approve | See visual plan (HTML) | See Markdown plan" "$(pv plan-view question --lane lp --dir "$D" --no-retry | grep -v 'Request changes' | grep 'Approve |')"
plain="$(pv plan-view question --lane lp --dir "$D" --plain)"
check "without a question tool: lettered A-D" "D. Request changes" "$plain"
check "with both absolute paths" "$D/lp-plan-r2.html" "$plain"
check "the Markdown path too" "$D/lp-plan-r2.md" "$plain"
check "the detail is the Markdown plan" "Detail: $D/lp-plan-r2.md" "$plain"
check "the plain question has the same summary" "SUMMARY Split the panel" "$plain"

echo "== plan view: the plan-file contract (TL;DR, Risks) and its fallbacks =="
cat >"$D/tl-plan-r1.md" <<'MD'
# Plan: rate limit
## TL;DR
- Add a token bucket to the API gateway.
- One new setting, off by default.
## Decisions
- S1 Limit: a (recommended) 100/min | b 1000/min
## Risks
- force-pushes main
MD
q="$(pv plan-view question --lane tl --dir "$D")"
check "the TL;DR section is the summary" "SUMMARY Add a token bucket to the API gateway." "$q"
check "up to 3 lines of it" "SUMMARY One new setting, off by default." "$q"
check_absent "a TL;DR is no fallback" "SUMMARY FALLBACK" "$q"
check "the risk section, line by line" "RISKS force-pushes main" "$q"
check_absent "a listed risk is not NOT LISTED" "RISKS NOT LISTED" "$q"
cat >"$D/fp-plan-r1.md" <<'MD'
# Plan
Tidy the lane history.
## Steps
1. Squash the fixups.
2. Rebase, then force-push the lane branch.
MD
q="$(pv plan-view question --lane fp --dir "$D")"
check "a force push outside a risk section: still NOT LISTED" "RISKS NOT LISTED" "$q"
check "and a risk hint names the line" "RISK HINT 2. Rebase, then force-push the lane branch." "$q"
cat >"$D/dr-plan-r1.md" <<'MD'
## TL;DR
Move the reports to the new table.
## Steps
- drop the old table
## Risks
- none
MD
q="$(pv plan-view question --lane dr --dir "$D")"
check "a risk section that says none" "RISKS none" "$q"
check "a risky step it leaves out is a hint" "RISK HINT - drop the old table" "$q"
check "no decisions: the preview says so" "PREVIEW Approve: (no open decisions)" "$q"
cat >"$D/hd-plan-r1.md" <<'MD'
# Plan
## Decisions
```text
nothing
```
MD
check "only headings and fences: the summary is missing" "SUMMARY MISSING" "$(pv plan-view question --lane hd --dir "$D")"

echo "== plan view: a view answer re-asks and records nothing (34) =="
out="$(pv plan-view open md --lane lp --dir "$D")"
check "without Herdr both absolute paths are printed" "$D/lp-plan-r2.md" "$out"
check "the HTML path too" "$D/lp-plan-r2.html" "$out"
check "and it says to ask the same question again" "ASK AGAIN" "$out"

echo "== plan view: free text (36) =="
check "\"S4 b\" is a decision, the others stay recommended" "DECISIONS S4=b" "$(pv plan-view answer --lane lp --dir "$D" --text "S4 b")"
check "other free text is a change request" "REQUEST CHANGES" "$(pv plan-view answer --lane lp --dir "$D" --text "make the header smaller")"
check "with no retry edge it is the user's answer" "ANSWER" "$(pv plan-view answer --lane lp --dir "$D" --text "make the header smaller" --no-retry)"

echo "== plan view: the planning advice is withdrawn when the plan is approved (required item 1) =="
pv lane new --repo "$V_REPO" --lane ap --pattern preview --idea x --gate true >/dev/null
for n in plan review; do pv lane node --repo "$V_REPO" --lane ap --node "$n" --status "done" --result pass >/dev/null 2>&1; done
pv lane ask --person access --repo "$V_REPO" --lane ap --kind advice --text "retried 2 times in 2 h (planning): review asks for changes" >/dev/null
pv lane node --repo "$V_REPO" --lane ap --node approve --status "done" --result pass >/dev/null 2>&1
pv engine tick --repo "$V_REPO" --no-gh >/dev/null 2>&1
check "approved: the planning advice question is withdrawn" "0" "$(yq -r '[.questions[] | select(.kind == "advice" and .answer == null)] | length' "$V_REPO/.git/herdr-graph/ap.yaml")"

rm -rf "$V_TMP"
unset -f pv
