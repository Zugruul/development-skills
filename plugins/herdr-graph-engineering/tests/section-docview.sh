#!/usr/bin/env bash
# section-docview.sh -- sourced by run-tests.sh; do not run standalone.
# The HTML view of any lane document (report, guide, investigation, plan): plan-view.sh render-file
# renders a document that is not a plan with src/doc-html.awk on the shared Markdown blocks of
# src/md-html.awk. Each block kind has a fixture (headings, tables, lists with wrapped and nested
# items, code blocks, inline code, bold, links, block quotes); a long report leaves no raw Markdown
# marker in the page text, and its summary and "What you must still do" come first.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

DV_TMP="$(mktemp -d)"
dv() { (cd "$DV_TMP" && env -u HERDR_ENV -u HERDR_GRAPH_PLAN_FORMAT XDG_CONFIG_HOME="$DV_TMP/config" NO_COLOR=1 \
    HERDR_GRAPH_OPEN_CMD="$FIX/stub-open/record-open" HERDR_GRAPH_OPEN_LOG="$DV_TMP/opened.log" bash "$PLUGIN/scripts/plan-view.sh" "$@" 2>&1); }
# the page text a reader sees, without code: <pre> and <code> blocks out, then every tag out
dv_text() { awk '{ s = s $0 "\n" } END { gsub(/<code[^>]*>[^<]*<\/code>/, "", s); gsub(/<pre[^>]*><\/pre>/, "", s); gsub(/<style>[^<]*<\/style>/, "", s); gsub(/<[^>]*>/, "\n", s); print s }' "$1"; }
dv_count() { grep -o -- "$1" "$2" | wc -l | tr -d ' '; }

echo "== doc view: each Markdown block of a lane document renders as HTML =="
cat >"$DV_TMP/blocks-guide.md" <<'MD'
# Blocks

## TL;DR
The guide in one line, with **bold**, `code` and [a link](https://example.com/x?a=1&b=2).

## Parts

### A sub heading

#### A small heading

| Name | Value |
|---|---|
| one | `1` |

- a bullet that wraps
  onto a second line
- a parent
  - a child
  - another child
    that wraps
- last

1. first
2. second
   - a bullet in a numbered item

3. third, after a blank line

> a quote
> on two lines

```sh
echo "<tag>" | grep -c x
```

A paragraph after the code, with a [file link](notes.md) and no [bad link](javascript:alert(1)).
MD
out="$(dv render-file --file "$DV_TMP/blocks-guide.md")"
check "a guide's view is beside it" "$DV_TMP/blocks-guide.html" "$out"
h="$(cat "$DV_TMP/blocks-guide.html")"
check "it is the document view, not the plan template" 'name="generator" content="herdr-graph doc-view"' "$h"
check_absent "no plan parts in a guide" "Not given in this plan" "$h"
check "a ## heading is a card" '<section class="card" id="s-2" aria-labelledby="s-2-h"><h2 id="s-2-h">Parts</h2>' "$h"
check "a ### heading is h3" '<h3>A sub heading</h3>' "$h"
check "a #### heading is h4" '<h4>A small heading</h4>' "$h"
check "a table has its header row" '<th scope="col">Name</th>' "$h"
check "and scrolls on its own" '<div class="scroll"><table>' "$h"
check "a wrapped bullet is one item" '<li>a bullet that wraps onto a second line</li>' "$h"
check "a nested list is inside its item" '<li>a parent<ul><li>a child</li><li>another child that wraps</li></ul></li>' "$h"
check "a numbered list is an ol with its items" '<li>first</li><li>second<ul><li>a bullet in a numbered item</li></ul></li>' "$h"
check "a blank line does not split a numbered list" '<li>third, after a blank line</li></ol>' "$h"
check_eq "one numbered list" "1" "$(dv_count '<ol' "$DV_TMP/blocks-guide.html")"
check "a block quote" '<blockquote><p>a quote on two lines</p>' "$h"
check "a code block is escaped" '<pre><code class="language-sh">echo &quot;&lt;tag&gt;&quot; | grep -c x</code></pre>' "$h"
check "inline code" '<code>code</code>' "$h"
check "bold" '<strong>bold</strong>' "$h"
check "a link" '<a href="https://example.com/x?a=1&amp;b=2">a link</a>' "$h"
check "a relative link" '<a href="notes.md">file link</a>' "$h"
check_absent "never a javascript link" 'href="javascript' "$h"
check_absent "no script: the page works offline" "<script" "$h"
check "light and dark themes" "prefers-color-scheme: dark" "$h"
check "a readable width" "max-width:920px" "$h"
check "16 px body text" "font:16px/1.6" "$h"

echo "== doc view: a long report leaves no raw Markdown and starts with its summary =="
cp "$FIX/doc-view/long-report.md" "$DV_TMP/task-report.md"
sum="$(cksum <"$DV_TMP/task-report.md")"
dv render-file --file "$DV_TMP/task-report.md" >/dev/null
R="$DV_TMP/task-report.html"
check "the source is unchanged" "$sum" "$(cksum <"$DV_TMP/task-report.md")"
txt="$(dv_text "$R")"
check_absent "no table rule left in the text" "|---" "$txt"
check_absent "no table pipe row left" "| --- |" "$txt"
check_absent "no bold marker left" "**" "$txt"
check_absent "no backtick left" '`' "$txt"
check_absent "no raw link left" "](" "$txt"
check_eq "no line starts as a raw bullet or number" "" "$(grep -E '^[[:space:]]*([-*+]|[0-9]+[.)])[[:space:]]' <<<"$txt")"
check_eq "every Markdown table is a table" "$(grep -cE '^\|[ :|-]+\|$' "$DV_TMP/task-report.md")" "$(dv_count '<table>' "$R")"
mdi="$(awk '/^```/ { f = !f; next } !f && /^[ \t]*([-*+]|[0-9]+[.)])[ \t]+/ { n++ } END { print n }' "$DV_TMP/task-report.md")"
check_eq "every list item is an li" "$mdi" "$(dv_count '<li>' "$R")"
check "the bullets are a ul" "<ul><li>The cache folder moved to the data disk, so the system disk keeps 20 GB free.</li>" "$(cat "$R")"
check "the steps are an ol" "<ol><li>A clean build ran once and filled the cache.</li>" "$(cat "$R")"
order="$(grep -oE 'id="(summary|todo|part2|s-[0-9]+)"' "$R" | head -3 | paste -sd ' ' -)"
check_eq "the summary first, then what you must still do, then the technical part" 'id="summary" id="todo" id="part2"' "$order"
check "the summary holds the outcome" "a repeat build takes <strong>48 s</strong>" "$(sed -n '/id="summary"/,/<\/section>/p' "$R")"
check "the to-do card holds the user's steps" "Approve the disk quota for the data disk: only an account owner can raise it." "$(sed -n '/id="todo"/,/<\/section>/p' "$R")"
check "a step only a person can do has a role tag" '<span class="role">USER</span>' "$(cat "$R")"
check "a pill navigation names each card" '<nav class="pills"' "$(cat "$R")"
check "a long paste block is collapsible" '<details class="code"><summary>toml, 15 lines</summary>' "$(cat "$R")"
check "a short code block stays open" '<pre><code class="language-bash">sudo apt-get remove cache-daemon' "$(cat "$R")"

echo "== doc view: only the sections the document has, with visuals =="
cat >"$DV_TMP/nv-impl-report.md" <<'MD'
# A question for you
## Evidence
| Run | Time |
| --- | --- |
| before | 9 s |
| after | 2 s |

![The flow](flow.png)
## Next steps
1. Merge the change.
2. Watch the build.
## Action items
- [ ] [USER] Approve the quota.
MD
dv render-file --file "$DV_TMP/nv-impl-report.md" >/dev/null
h="$(cat "$DV_TMP/nv-impl-report.html")"
check_absent "no summary placeholder" "gives no summary" "$h"
check_absent "no to-do placeholder" "lists nothing" "$h"
check_absent "no empty summary card" 'id="summary"' "$h"
check "the sections in the document's order" "Evidence Next steps Action items" "$(grep -oE '<h2 id="s-[0-9]+-h">[^<]*' <<<"$h" | sed 's/.*>//' | paste -sd ' ' -)"
check "a table of numbers is also a bar chart" '<desc id="g1-d">before: 9 s; after: 2 s</desc>' "$h"
check "an image by relative path is embedded" '<img class="img" src="flow.png" alt="The flow">' "$h"
check "numbered next steps are a step timeline" '<ol class="timeline"><li>Merge the change.</li>' "$h"
check "action items are a checklist with an owner chip" '<ul class="checklist"><li class="open"><span class="box" role="img" aria-label="Open"></span> <span class="role">USER</span> Approve the quota.</li></ul>' "$h"
check "the checklist has its style" ".checklist{" "$h"

echo "== doc view: a plan still gets the plan template; --kind chooses; the shared blocks serve both =="
cat >"$DV_TMP/x-plan-r1.md" <<'MD'
# Plan
Make the cache faster.

## Steps
- measure the build
  on the shared runner
- add the cache
MD
dv render-file --file "$DV_TMP/x-plan-r1.md" >/dev/null
check "a plan file gets the plan template" 'name="generator" content="herdr-graph plan-view"' "$(cat "$DV_TMP/x-plan-r1.html")"
check "a wrapped plan step is one item" "<li>measure the build on the shared runner</li>" "$(cat "$DV_TMP/x-plan-r1.html")"
cp "$DV_TMP/x-plan-r1.md" "$DV_TMP/notes.md"
dv render-file --file "$DV_TMP/notes.md" --kind plan >/dev/null
check "--kind plan renders any file as a plan" 'content="herdr-graph plan-view"' "$(cat "$DV_TMP/notes.html")"
dv render-file --file "$DV_TMP/x-plan-r1.md" --kind doc >/dev/null
check "--kind doc renders a plan file as a document" 'content="herdr-graph doc-view"' "$(cat "$DV_TMP/x-plan-r1.html")"
cp "$DV_TMP/blocks-guide.md" "$DV_TMP/plan-format-impl-report.md"
dv render-file --file "$DV_TMP/plan-format-impl-report.md" >/dev/null
check "a report of a lane named plan-... is still a document" 'content="herdr-graph doc-view"' "$(cat "$DV_TMP/plan-format-impl-report.html")"
out="$(dv render-file --file "$DV_TMP/notes.md" --kind slides)"; rc=$?
check_rc "an unknown kind is a usage error" 2 "$rc"

echo "== doc view: open-file renders and opens the view in the browser =="
out="$(dv open-file --file "$DV_TMP/task-report.md")"
check "it names the view" "VIEW $DV_TMP/task-report.html" "$out"
check "it opened the HTML" "task-report.html" "$(cat "$DV_TMP/opened.log" 2>/dev/null)"

echo "== doc view: the roles that write a report for the user and the orchestrator name the one view =="
for f in roles/task-reporter.md roles/investigator.md; do
    check "$f renders its report with render-file" "plan-view.sh render-file --file {output_path}" "$(cat "$PLUGIN/$f")"
    check "$f follows Document views" '"Document views"' "$(cat "$PLUGIN/$f")"
done
check "the planner names Document views for its other documents" '"Document views"' "$(cat "$PLUGIN/roles/planner.md")"
check "the orchestrator opens a report with open-file" "plan-view.sh open-file --file" "$(cat "$PLUGIN/skills/orchestrate/SKILL.md")"
check "the reference says how the view is opened" "opens the page in the user's preferred browser" "$(cat "$PLUGIN/references/brief-format.md")"

rm -rf "${DV_TMP:?}"
