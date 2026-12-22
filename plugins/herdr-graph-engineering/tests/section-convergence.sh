#!/usr/bin/env bash
# section-convergence.sh -- sourced by run-tests.sh; do not run standalone.
# Review rounds converge (references/reviews.md, "Review rounds of a lane"; roles/reviewer.md): the
# engine's briefs give the reviewer its round of the limit, the agent pair, the blocking bar and, from
# round 2, the previous reviewed head with an incremental scope; the retried implementer fixes the
# blocking findings or declines them with evidence, and never churns on a non-blocking one; the poster
# gets the round limit, the pair and the earlier rounds' heads and summaries for the summary's
# convergence section. No GitHub call: the threads read fails on purpose (stub gh).
# shellcheck disable=SC2016  # single quotes: literal brief text with backticks
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

CV_TMP="$(mktemp -d)"
CV_REPO="$CV_TMP/repo"
git init -q -b main "$CV_REPO" && git -C "$CV_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
git -C "$CV_REPO" branch feat/cv
CV_HEAD="$(git -C "$CV_REPO" rev-parse feat/cv)"
CV_DIR="$CV_REPO/.git/herdr-graph"
CV_STATE_OLD="$XDG_STATE_HOME"; export XDG_STATE_HOME="$CV_TMP/state" XDG_CONFIG_HOME="$CV_TMP/config"
CV_PR="https://github.com/o/r/pull/5"
cv() { local s="$1"; shift; (cd "$CV_REPO" && env -u HERDR_GRAPH_IN_TICK HERDR_GRAPH_GH_PER_MIN=0 PATH="$FIX/stub-herdr:$FIX/stub-gh:$PATH" HERDR_STUB_DIR="$CV_TMP" GH_STUB_DIR="$CV_TMP" GRAPH_GH="$FIX/stub-gh/gh" HERDR_ENV=1 HERDR_PANE_ID=w1:p1 NO_COLOR=1 bash "$PLUGIN/scripts/$s.sh" "$@" 2>&1); }
cvl() { yq -o=json "$CV_DIR/$1.yaml" | jq -r "$2"; }
cvn() { cv lane node --repo "$CV_REPO" "$@" >/dev/null; }
cvown() { yq -i '.owned = [{"n": 1, "kind": "workspace", "status": "owned", "workspace": "w2", "path": "'"$CV_REPO"'"}]' "$CV_DIR/$1.yaml"; }
cvbrief() { find "$CV_DIR/reports" -name "$1-$2-[0-9]*T[0-9]*.brief.md" | LC_ALL=C sort | tail -1; }
cvtick() { jq -c '.agents |= map_values(.agent_status = "idle")' "$CV_TMP/state.json" >"$CV_TMP/state.tmp" && mv "$CV_TMP/state.tmp" "$CV_TMP/state.json"; touch "$CV_TMP/gh-fail"; cv engine tick --repo "$CV_REPO" --no-gh >/dev/null; rm -f "$CV_TMP/gh-fail"; }
printf '%s' '{"tabs":{}}' >"$CV_TMP/state.json"
printf '{"%s": {"url": "%s", "state": "OPEN", "isDraft": true, "headRefOid": "%s"}}' "$CV_PR" "$CV_PR" "$CV_HEAD" >"$CV_TMP/gh.json"
echo "# Draft" >"$CV_TMP/posting.md"
printf '## Review: x\n\n**1 finding (1 blocking, 0 non-blocking):** 0 critical, 1 major (blocking); 0 minor (non-blocking).\n' >"$CV_TMP/summary.md"
cv session set --key pane --value w1:p1 >/dev/null

cv lane new --repo "$CV_REPO" --lane cv --pattern pair --idea x --gate true --branch feat/cv >/dev/null
cv lane set --repo "$CV_REPO" --lane cv --key pr --value "$CV_PR" >/dev/null
cv lane set --repo "$CV_REPO" --lane cv --key model.impl --value m-impl >/dev/null
cv lane set --repo "$CV_REPO" --lane cv --key model.review --value m-rev >/dev/null

echo "== convergence: round 1 reviewer brief: the round of the limit, the pair, the blocking bar, the full diff =="
cvn --lane cv --node impl --status running --kind claude
cvn --lane cv --node impl --status "done" --result pass
cvn --lane cv --node tests --status "done" --result pass
cvown cv
cvtick
bf="$(cvbrief cv review)"
rk="$(cvl cv '.nodes.review.kind // ""')"
check "the reviewer starts" "cv-review" "$bf"
check "its brief names the round of the limit" "Round: 1 of 3" "$(cat "$bf" 2>/dev/null)"
check "and the agent pair, without personal data" "Agents: implementer claude (m-impl) · reviewer $rk (m-rev)" "$(cat "$bf" 2>/dev/null)"
check "the blocking bar" "Only a blocking finding (critical or major) makes the result \`changes\`" "$(cat "$bf" 2>/dev/null)"
check "a non-blocking finding alone passes" "Non-blocking findings (minor) alone: the result is \`pass\`" "$(cat "$bf" 2>/dev/null)"
check "the shared contract" "the shared contract" "$(cat "$bf" 2>/dev/null)"
check "round 1 reviews the whole change" "Scope: round 1, the whole change" "$(cat "$bf" 2>/dev/null)"
check "round 1 has no previous head" "0" "$(grep -c "^Previous reviewed head:" "$bf" 2>/dev/null)"

echo "== convergence: the post step of round 1 gets the round limit, the pair and the scope =="
cvn --lane cv --node review --status "done" --result changes --ref "$CV_TMP/posting.md"
cvtick
bf="$(cvbrief cv review-post)"
check "the poster starts" "cv-review-post" "$bf"
check "its brief names the round limit" "Max rounds: 3" "$(cat "$bf" 2>/dev/null)"
check "the agent pair" "Agents: implementer claude (m-impl) · reviewer $rk (m-rev)" "$(cat "$bf" 2>/dev/null)"
check "and the scope of the round" "Scope: full diff (round 1)" "$(cat "$bf" 2>/dev/null)"
check "and points to the convergence section" "convergence section" "$(cat "$bf" 2>/dev/null)"

echo "== convergence: the retried implementer fixes the blocking findings, declines with evidence, never churns =="
cv lane posted --repo "$CV_REPO" --lane cv --node review-post --review "$CV_PR#pullrequestreview-99" --url "$CV_PR#discussion_r11" --head "$CV_HEAD" --path "$CV_TMP/summary.md" >/dev/null
cvn --lane cv --node review-post --status "done" --result pass --ref "$CV_PR#pullrequestreview-99"
check "the round was retried" "1" "$(cvl cv '.nodes.impl.retries')"
cvtick
bf="$(cvbrief cv impl)"
check "the implementer gets the posted round" "## Review round 1: posted" "$(cat "$bf" 2>/dev/null)"
check "it fixes every blocking finding" "Fix every blocking finding (critical or major)" "$(cat "$bf" 2>/dev/null)"
check "or declines it with evidence" "Declined: <evidence: file:line, the brief, a repository rule or a test output>." "$(cat "$bf" 2>/dev/null)"
check "a non-blocking finding is optional" "A non-blocking finding (minor) is optional" "$(cat "$bf" 2>/dev/null)"
check "no flip-flop on a kept design point" "never flip back a design point" "$(cat "$bf" 2>/dev/null)"
check_absent "no blind compliance" "Fix each finding." "$(cat "$bf" 2>/dev/null)"

# the round limit 2 for both round 2 nodes: each node write runs a tick of its own
export HERDR_GRAPH_REVIEW_ROUNDS=2
echo "== convergence: round 2 reviewer brief: the previous head, the incremental diff, concede or dispute =="
cvn --lane cv --node impl --status "done" --result pass
cvn --lane cv --node tests --status "done" --result pass
cvtick
bf="$(cvbrief cv review)"
check "the reviewer runs round 2" "Round: 2 of 2" "$(cat "$bf" 2>/dev/null)"
check "the previous reviewed head" "Previous reviewed head: $CV_HEAD" "$(cat "$bf" 2>/dev/null)"
check "the incremental diff" "git diff $CV_HEAD..HEAD" "$(cat "$bf" 2>/dev/null)"
check "threads and replies first" "Read every earlier thread and the implementer's replies first" "$(cat "$bf" 2>/dev/null)"
check "the verdicts of earlier findings" "fixed, partly fixed, not fixed, conceded or disputed" "$(cat "$bf" 2>/dev/null)"
check "no new style findings on untouched lines" "No new non-blocking or style finding on lines the fix commits did not touch" "$(cat "$bf" 2>/dev/null)"
check "the final round is blocking only" "Final round: a blocking-only verdict" "$(cat "$bf" 2>/dev/null)"
check_absent "round 2 is no full review" "Scope: round 1, the whole change" "$(cat "$bf" 2>/dev/null)"

echo "== convergence: the round 2 post step gets the earlier heads and summaries =="
cvn --lane cv --node review --status "done" --result changes --ref "$CV_TMP/posting.md"
cvtick
bf="$(cvbrief cv review-post)"
check "the poster names the round limit" "Max rounds: 2" "$(cat "$bf" 2>/dev/null)"
check "the incremental scope" "Scope: incremental since ${CV_HEAD:0:7} (round 2)" "$(cat "$bf" 2>/dev/null)"
check "and the earlier round's head and summary" "- $CV_PR#pullrequestreview-99 (head ${CV_HEAD:0:7}, summary $CV_TMP/summary.md)" "$(cat "$bf" 2>/dev/null)"

unset HERDR_GRAPH_REVIEW_ROUNDS
echo "== convergence: a round that was not posted gets the same guidance =="
cv lane new --repo "$CV_REPO" --lane sk --pattern pair --idea x --gate true --branch feat/cv >/dev/null
cv lane set --repo "$CV_REPO" --lane sk --key pr --value "$CV_PR" >/dev/null
cvn --lane sk --node impl --status "done" --result pass
cvn --lane sk --node tests --status "done" --result pass
cvn --lane sk --node review --status "done" --result changes --ref "$CV_TMP/posting.md"
cvn --lane sk --node review-post --status skipped
cv lane retry --repo "$CV_REPO" --lane sk --node review >/dev/null
cvown sk
cvtick
bf="$(cvbrief sk impl)"
check "the round was not posted" "## Review round 1: not posted" "$(cat "$bf" 2>/dev/null)"
check "it fixes every blocking finding" "Fix every blocking finding (critical or major)" "$(cat "$bf" 2>/dev/null)"
check_absent "no blind compliance" "Fix each finding it lists." "$(cat "$bf" 2>/dev/null)"

echo "== convergence: gate retries and re-runs are no review rounds: the first review is round 1 =="
cv lane new --repo "$CV_REPO" --lane gr --pattern pair --idea x --gate true --branch feat/cv >/dev/null
cv lane set --repo "$CV_REPO" --lane gr --key pr --value "$CV_PR" >/dev/null
cvn --lane gr --node impl --status "done" --result pass
cvn --lane gr --node tests --status "done" --result pass
# the tests gate sent impl back 7 times, and the review re-ran 5 times after a moved head, with no post
yq -i '.nodes.impl.retries = 7 | .nodes.review.runs = 5' "$CV_DIR/gr.yaml"
cvown gr
cvtick
bf="$(cvbrief gr review)"
check "the reviewer starts" "gr-review" "$bf"
check "its first review is round 1" "Round: 1 of 3" "$(cat "$bf" 2>/dev/null)"
check "the post step label agrees" "(round 1)." "$(cat "$bf" 2>/dev/null)"
check "it reviews the whole change" "Scope: round 1, the whole change" "$(cat "$bf" 2>/dev/null)"
check_absent "no incremental scope" "incremental" "$(cat "$bf" 2>/dev/null)"
check_absent "no final round rule" "Final round" "$(cat "$bf" 2>/dev/null)"
cvn --lane gr --node review --status "done" --result changes --ref "$CV_TMP/posting.md"
cvtick
bf="$(cvbrief gr review-post)"
check "the poster gets round 1" "Round: 1" "$(cat "$bf" 2>/dev/null)"
check "and the full diff scope" "Scope: full diff (round 1)" "$(cat "$bf" 2>/dev/null)"
cv lane posted --repo "$CV_REPO" --lane gr --node review-post --review "$CV_PR#pullrequestreview-98" --url "$CV_PR#discussion_r12" --head "$CV_HEAD" --path "$CV_TMP/summary.md" >/dev/null
cvn --lane gr --node review-post --status "done" --result pass --ref "$CV_PR#pullrequestreview-98"
cvtick
bf="$(cvbrief gr impl)"
check "the retried implementer gets review round 1" "## Review round 1: posted" "$(cat "$bf" 2>/dev/null)"

echo "== convergence: the documents say it =="
check "reviewer.md: the blocking bar" "Only a blocking finding (critical or major) justifies \`changes\`" "$(cat "$PLUGIN/roles/reviewer.md")"
check "reviewer.md: concede" "Verdict: conceded" "$(cat "$PLUGIN/roles/reviewer.md")"
check "reviewer.md: deadlock" "disputed in 2 rounds in a row" "$(cat "$PLUGIN/roles/reviewer.md")"
check "implementer.md: no blind rewrite" "do not rewrite working code" "$(cat "$PLUGIN/roles/implementer.md")"
check "review-summary.md: the split count line" "(<B> blocking, <M> non-blocking)" "$(cat "$PLUGIN/references/review-summary.md")"
check "review-summary.md: the convergence section" "**Convergence:**" "$(cat "$PLUGIN/references/review-summary.md")"
check "review-brief.md: the new verdicts" "conceded | disputed" "$(cat "$PLUGIN/references/review-brief.md")"
check "poster.md: the convergence section" "convergence" "$(cat "$PLUGIN/roles/poster.md")"
check_absent "no AI attribution in the summary format" "Co-Authored-By" "$(cat "$PLUGIN/references/review-summary.md")"

stop_loops
export XDG_STATE_HOME="$CV_STATE_OLD"
rm -rf "${CV_TMP:?}"
unset -f cv cvl cvn cvown cvbrief cvtick
