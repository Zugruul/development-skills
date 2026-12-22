#!/usr/bin/env bash
# shellcheck disable=SC2016  # single quotes: literal block text with backticks
# section-reviewtable.sh -- sourced by run-tests.sh; do not run standalone.
# review-table.sh: a reviewer's <report>.summary.json becomes the exact block the orchestrator
# prints; without it, the block comes from the report's "### " and "Severity:" lines and says so.
# The view gives each lane its newest review summary as "review" (the panel's "Last review").
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

RT_TMP="$(mktemp -d)"
RT_REPO="$RT_TMP/repo"
git init -q -b main "$RT_REPO" && git -C "$RT_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
RT_DIR="$RT_REPO/.git/herdr-graph"
rt() { local s="$1"; shift; (cd "$RT_REPO" && env -u HERDR_PANE_ID -u HERDR_TAB_ID -u HERDR_WORKSPACE_ID -u HERDR_GRAPH_IN_TICK XDG_CONFIG_HOME="$RT_TMP/config" PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$RT_TMP" GRAPH_GH=/nonexistent NO_COLOR=1 bash "$PLUGIN/scripts/$s.sh" "$@"); }
printf '{"agents": {}}' >"$RT_TMP/state.json"
rt lane new --repo "$RT_REPO" --lane rv --pattern solo --idea "the rv thing" --gate true --branch feat/rv --owner graph >/dev/null 2>&1
RT_REPORT="$RT_TMP/rv-review.md"
# the reviewer node of the lane, recorded with changes, and the engine's retry line after it
yq -i '.graph.review = {"agent": "reviewer", "access": "read", "needs": ["impl"], "retry": {"to": "impl", "on": "changes", "max": 2}}
    | .nodes.review = {"status": "done", "result": "changes", "runs": 2, "head": "0a46eaeed2847699", "output": "'"$RT_REPORT"'", "ref": "'"$RT_REPORT"'"}
    | .history += ["2026-12-03T03:56:53Z review done changes '"$RT_REPORT"'", "2026-12-03T03:56:53Z review asked for changes, retry impl 1/2", "2026-12-03T03:57:00Z impl running"]' "$RT_DIR/rv.yaml"

cat >"$RT_REPORT" <<'EOF'
# Review: changes required

## Findings

### 1. Endpoint identity can select the wrong server

- Severity: critical.

### 2. A pipe | in a title stays one cell

- **Severity:** 🟠 Major

## Replies

### https://example.invalid/pull/1#discussion_r1

Verdict: already fixed. The severity: critical of this thread is no finding.

## Checked and found correct

- severity: minor words here are not a finding
EOF

echo "== review-table: the fallback parses the report's ### and Severity: lines =="
out="$(rt review-table --repo "$RT_REPO" --lane rv 2>&1)"; rc=$?
check_rc "the fallback block prints" 0 "$rc"
check_eq "the fallback block, exactly" 'Review finished: repository `repo` · lane `rv` · node `review`, round 2
Reviewed: file `'"$RT_REPORT"'` at `0a46eaee`
Verdict: changes · 1 critical, 1 major, 0 minor
Next: review asked for changes, retry impl 1/2

| # | Severity | Finding |
| --- | --- | --- |
| 1 | critical | Endpoint identity can select the wrong server |
| 2 | major | A pipe \| in a title stays one cell |

(fell back: no summary file; the table is parsed from the report'"'"'s "### " and "Severity:" lines)' "$out"

echo "== review-table: the reviewer's summary file is printed as the block =="
cat >"$RT_REPORT.summary.json" <<'EOF'
{"repo": "development-skills", "lane": "rv", "node": "review", "round": 2,
 "target": {"pr": "https://example.invalid/pull/7", "file": "", "head": "abcdef1234567890"},
 "verdict": "changes", "counts": {"critical": 1, "major": 0, "minor": 1},
 "findings": [{"n": 1, "severity": "critical", "title": "Endpoint identity can select the wrong server"},
              {"n": 2, "severity": "minor", "title": "A stale comment"}],
 "earlier": [{"n": 1, "title": "Lock file kept", "verdict": "fixed"}, {"n": 2, "title": "Retry count off", "verdict": "partly fixed"}]}
EOF
out="$(rt review-table --repo "$RT_REPO" --lane rv --node review 2>&1)"; rc=$?
check_rc "the summary block prints" 0 "$rc"
check_eq "the summary block, exactly" 'Review finished: repository `development-skills` · lane `rv` · node `review`, round 2
Reviewed: pull request https://example.invalid/pull/7 at `abcdef12`
Verdict: changes · 1 critical, 0 major, 1 minor
Next: review asked for changes, retry impl 1/2

| # | Severity | Finding |
| --- | --- | --- |
| 1 | critical | Endpoint identity can select the wrong server |
| 2 | minor | A stale comment |

Earlier rounds:

| # | Finding | Verdict |
| --- | --- | --- |
| 1 | Lock file kept | fixed |
| 2 | Retry count off | partly fixed |' "$out"

echo '{"lane": "rv", "node": "review", "round": 1, "verdict": "pass", "findings": []}' >"$RT_REPORT.summary.json"
out="$(rt review-table --repo "$RT_REPO" --lane rv 2>&1)"
check "a clean round says no findings" "No findings." "$out"
check "with zero counts" "Verdict: pass · 0 critical, 0 major, 0 minor" "$out"
check_absent "and no table" "| # |" "$out"

echo "== review-table: a converging round: blocking counts, convergence, conceded and disputed =="
cat >"$RT_REPORT.summary.json" <<'EOF'
{"lane": "rv", "node": "review", "round": 3, "verdict": "pass", "target": {"pr": "https://example.invalid/pull/7", "head": "abcdef1234567890"},
 "counts": {"critical": 0, "major": 0, "minor": 1}, "blocking": 0, "non_blocking": 1, "convergence": "clean",
 "findings": [{"n": 1, "severity": "minor", "title": "A stale comment"}],
 "earlier": [{"n": 1, "title": "Lock file kept", "verdict": "fixed"}, {"n": 2, "title": "Name the helper", "verdict": "conceded"},
             {"n": 3, "title": "Retry the read", "verdict": "disputed", "implementer": "one read is the contract (brief, item 2)", "reviewer": "a 502 drops the post"}]}
EOF
out="$(rt review-table --repo "$RT_REPO" --lane rv --node review 2>&1)"; rc=$?
check_rc "the converging block prints" 0 "$rc"
check_eq "the converging block, exactly" 'Review finished: repository `repo` · lane `rv` · node `review`, round 3
Reviewed: pull request https://example.invalid/pull/7 at `abcdef12`
Verdict: pass · 0 critical, 0 major, 1 minor · 0 blocking, 1 non-blocking
Convergence: clean
Next: review asked for changes, retry impl 1/2

| # | Severity | Finding |
| --- | --- | --- |
| 1 | minor | A stale comment |

Earlier rounds:

| # | Finding | Verdict |
| --- | --- | --- |
| 1 | Lock file kept | fixed |
| 2 | Name the helper | conceded |
| 3 | Retry the read | disputed |

Disputed, for a human decision:
- 3. Retry the read: implementer: one read is the contract (brief, item 2); reviewer: a 502 drops the post' "$out"
# counts alone, no blocking fields: the split comes from the severities only when the file has it
cat >"$RT_REPORT.summary.json" <<'EOF'
{"lane": "rv", "node": "review", "round": 2, "verdict": "changes", "counts": {"critical": 1, "major": 1, "minor": 2}, "convergence": "converging", "findings": []}
EOF
out="$(rt review-table --repo "$RT_REPO" --lane rv --node review 2>&1)"
check "the split from the severities" "Verdict: changes · 1 critical, 1 major, 2 minor · 2 blocking, 2 non-blocking" "$out"
check "and the status" "Convergence: converging" "$out"
check_absent "no disputed list without a disputed item" "Disputed, for a human decision" "$out"

echo "== review-table: errors =="
rt review-table --repo "$RT_REPO" >/dev/null 2>&1; rc=$?
check_rc "no lane: usage" 2 "$rc"
rt lane new --repo "$RT_REPO" --lane bare --pattern solo --idea "bare" --gate true --branch feat/bare --owner graph >/dev/null 2>&1
rt review-table --repo "$RT_REPO" --lane bare >/dev/null 2>&1; rc=$?
check_rc "a lane with no review report: exit 1" 1 "$rc"

echo "== review-table: the view carries the lane's newest review =="
cp "$RT_REPORT" "$RT_TMP/old.md"
echo '{"lane": "rv", "node": "old", "round": 1, "verdict": "fail", "findings": []}' >"$RT_TMP/old.md.summary.json"
touch -t 202001010000 "$RT_TMP/old.md.summary.json"
yq -i '.nodes.old = {"status": "done", "result": "fail", "output": "'"$RT_TMP/old.md"'"}' "$RT_DIR/rv.yaml"
cat >"$RT_REPORT.summary.json" <<'EOF'
{"lane": "rv", "node": "review", "round": 2, "verdict": "changes", "target": {"pr": "https://example.invalid/pull/7", "head": "abcdef12"},
 "findings": [{"n": 1, "severity": "critical", "title": "Endpoint identity can select the wrong server"}],
 "earlier": [{"n": 1, "title": "Lock file kept", "verdict": "fixed"}]}
EOF
rt engine tick --repo "$RT_REPO" --no-gh --wait >/dev/null 2>&1
check "the newest summary is the lane's review" '{"node":"review","round":2,"verdict":"changes","pr":"https://example.invalid/pull/7","file":"","head":"abcdef12","counts":{"critical":1,"major":0,"minor":0},"findings":[{"n":1,"severity":"critical","title":"Endpoint identity can select the wrong server"}],"earlier":[{"n":1,"title":"Lock file kept","verdict":"fixed"}]}' \
    "$(jq -c '.[] | select(.lane == "rv") | .review' "$RT_DIR/view.json" 2>&1)"
check "a lane with no summary has none" "null" "$(jq -c '.[] | select(.lane == "bare") | .review' "$RT_DIR/view.json" 2>&1)"

echo "== review-table: a retry keeps the finished review until the new summary exists =="
# the retry starts: the node runs again with a new output (no report yet); its ref is the finished one
rt lane node --repo "$RT_REPO" --lane rv --node review --status running --output "$RT_TMP/rv-review-2.md" >/dev/null 2>&1
check "the retry has a new output and keeps its ref" "running $RT_TMP/rv-review-2.md $RT_REPORT" \
    "$(yq -r '.nodes.review | "\(.status) \(.output) \(.ref)"' "$RT_DIR/rv.yaml")"
out="$(rt review-table --repo "$RT_REPO" --lane rv 2>&1)"; rc=$?
check_rc "review-table prints during the retry" 0 "$rc"
check "it prints the finished review" "Verdict: changes · 1 critical, 0 major, 0 minor" "$out"
check "with its finished round" 'node `review`, round 2' "$out"
rm -f "$RT_REPORT.summary.json"
out="$(rt review-table --repo "$RT_REPO" --lane rv --node review 2>&1)"
check "without a summary file it falls back to the finished report" "| 2 | major | A pipe \| in a title stays one cell |" "$out"
check "with the finished round" 'node `review`, round 2' "$out"
cat >"$RT_REPORT.summary.json" <<'J'
{"lane": "rv", "node": "review", "round": 2, "verdict": "changes", "findings": [{"n": 1, "severity": "critical", "title": "Endpoint identity can select the wrong server"}]}
J
rt engine tick --repo "$RT_REPO" --no-gh --wait >/dev/null 2>&1
check "the view keeps the finished review during the retry" "review 2 changes 1" \
    "$(jq -r '.[] | select(.lane == "rv") | .review | "\(.node) \(.round) \(.verdict) \(.findings | length)"' "$RT_DIR/view.json" 2>&1)"

echo "== review-table: a retry's new summary waits until its result is recorded =="
# the reviewer writes its summary before the node records: the retry still runs
echo '{"lane": "rv", "node": "review", "round": 3, "verdict": "pass", "findings": []}' >"$RT_TMP/rv-review-2.md.summary.json"
touch -t 202101010000 "$RT_REPORT.summary.json"  # older than the new summary, newer than the old node's
out="$(rt review-table --repo "$RT_REPO" --lane rv 2>&1)"
check "review-table keeps the finished review while the retry runs" 'node `review`, round 2' "$out"
check "with its finished verdict" "Verdict: changes" "$out"
out="$(rt review-table --repo "$RT_REPO" --lane rv --node review 2>&1)"
check "also with --node" 'node `review`, round 2' "$out"
rt engine tick --repo "$RT_REPO" --no-gh --wait >/dev/null 2>&1
check "the view keeps the finished review while the retry runs" "review 2 changes" \
    "$(jq -r '.[] | select(.lane == "rv") | .review | "\(.node) \(.round) \(.verdict)"' "$RT_DIR/view.json" 2>&1)"
# the result is recorded: the new summary is the last review
rt lane node --repo "$RT_REPO" --lane rv --node review --status "done" --result pass --ref "$RT_TMP/rv-review-2.md" >/dev/null 2>&1
check "the retry is done" "done $RT_TMP/rv-review-2.md" "$(yq -r '.nodes.review | "\(.status) \(.ref)"' "$RT_DIR/rv.yaml")"
out="$(rt review-table --repo "$RT_REPO" --lane rv 2>&1)"
check "review-table shows the new review once it is recorded" 'node `review`, round 3' "$out"
check "with its verdict" "Verdict: pass" "$out"
rt engine tick --repo "$RT_REPO" --no-gh --wait >/dev/null 2>&1
check "the view shows the new review once it is recorded" "review 3 pass" \
    "$(jq -r '.[] | select(.lane == "rv") | .review | "\(.node) \(.round) \(.verdict)"' "$RT_DIR/view.json" 2>&1)"

echo "== review-table: more than 50 findings: the view keeps every row and the full counts =="
jq -n '{lane: "rv", node: "review", round: 3, verdict: "changes",
    findings: ([range(1; 51) | {n: ., severity: "minor", title: "Minor \(.)"}] + [{n: 51, severity: "critical", title: "The critical one after row 50"}]),
    earlier: [range(1; 53) | {n: ., title: "Earlier \(.)", verdict: "fixed"}]}' >"$RT_TMP/rv-review-2.md.summary.json"
rt engine tick --repo "$RT_REPO" --no-gh --wait >/dev/null 2>&1
check "every finding, the full counts and every earlier row" '51 {"critical":1,"major":0,"minor":50} The critical one after row 50 52' \
    "$(jq -r '.[] | select(.lane == "rv") | .review | "\(.findings | length) \(.counts | tojson) \(.findings[50].title) \(.earlier | length)"' "$RT_DIR/view.json" 2>&1)"
out="$(rt review-table --repo "$RT_REPO" --lane rv 2>&1)"
check "review-table prints the new summary's row 51" "| 51 | critical | The critical one after row 50 |" "$out"
check "with its counts" "1 critical, 0 major, 50 minor" "$out"


echo "== review-table: what the roles and the orchestrator say =="
check "the reviewer ends with the summary table" '`## Summary table`' "$(cat "$PLUGIN/roles/reviewer.md")"
check "the reviewer writes the summary file" '{output_path}.summary.json' "$(cat "$PLUGIN/roles/reviewer.md")"
check "the pr-reviewer writes the summary file" '{output_path}.summary.json' "$(cat "$PLUGIN/roles/pr-reviewer.md")"
check "the review brief holds the format" '## Summary table' "$(cat "$PLUGIN/references/review-brief.md")"
check "the report prints the block as it is" 'do not rebuild, reorder or shorten it' "$(cat "$PLUGIN/references/report.md")"
check "the orchestrate skill points at it" 'A finished review: print `review-table.sh` as is.' "$(cat "$PLUGIN/skills/orchestrate/SKILL.md")"

echo "-- a marked lane (data rules, phase 6): no finding title, the block through the placeholders"
RT_CUR="$(yq -r '.nodes.review.ref' "$RT_DIR/rv.yaml")"
cat >"$RT_CUR" <<'EOF'
# Review: changes required

## Findings

### 1. The intake keeps jane.roewen@example.org in the buffer

- Severity: critical.
EOF
rm -f "$RT_CUR.summary.json"
yq -i '.data = {"tags": ["phi"], "from": ["test"]}' "$RT_DIR/rv.yaml"
out="$(rt review-table --repo "$RT_REPO" --lane rv --node review 2>&1)"
check "marked: each finding is a protected finding with its severity" "| 1 | critical | protected finding (phi) |" "$out"
check_absent "marked: no finding title" "jane.roewen" "$out"
check_absent "marked: no part of it" "intake keeps" "$out"

rm -rf "${RT_TMP:?}"
