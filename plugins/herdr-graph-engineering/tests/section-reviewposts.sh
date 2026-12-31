#!/usr/bin/env bash
# section-reviewposts.sh -- sourced by run-tests.sh; do not run standalone.
# Review rounds post on GitHub (references/reviews.md, "Review rounds of a lane"): a poster node
# that needs a reviewer node is that review's post step. It runs after each round of a code review
# whose lane has an open pull request, before the retry; a plan review and a lane without a pull
# request do not post; post-check.sh verifies the post through the API (stub gh) and records its
# URLs on the node; under AFK a lane's own round posts at once, with no question (recorded).
# Part 1 (tests/_reviewposts.sh): the post step, post-check.sh, post-copy.sh, post-reply.sh and the briefs of the
# next round.
# the jq programs passed to rpapi name jq variables ($h, $new, $pr): single quotes on purpose
# shellcheck disable=SC2016
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }
# shellcheck source=plugins/herdr-graph-engineering/tests/_reviewposts.sh
. "$HERE/_reviewposts.sh"

echo "== reviewposts: every code review of a pattern has a post step, a plan review none =="
for p in pair atomic improve preview; do
    check "pattern $p is valid" "PATTERN OK" "$(rp check-pattern --name "$p")"
done
check "pair: review-post posts the review" "reviewer poster [review]" "$(rpp pair '"\(.nodes.review.agent) \(.nodes["review-post"].agent) \(.nodes["review-post"].needs | tojson)"' | tr -d '"')"
check "atomic: review-post posts the review" "poster [review]" "$(rpp atomic '"\(.nodes["review-post"].agent) \(.nodes["review-post"].needs | tojson)"' | tr -d '"')"
check "improve: review-post posts the review" "poster [review]" "$(rpp improve '"\(.nodes["review-post"].agent) \(.nodes["review-post"].needs | tojson)"' | tr -d '"')"
check "preview: impl-review-post posts the code review" "poster [impl-review]" "$(rpp preview '"\(.nodes["impl-review-post"].agent) \(.nodes["impl-review-post"].needs | tojson)"' | tr -d '"')"
check "preview: the plan review has no post step" "0" "$(rpp preview '[.nodes[] | select(.agent == "poster" and ((.needs // []) | index("review")))] | length')"

echo "== reviewposts: a round that asks for changes posts before the retry =="
rplane pc pair "$RP_PR"
rpround pc changes
out="$(rpready pc)"
check "the post step is ready" "READY review-post agent poster" "$out"
check_absent "the changes do not block it" "failed, not retried" "$out"
out="$(rp engine tick --repo "$RP_REPO" --no-gh)"
check_absent "the tick holds the retry while the round is not posted" "DO pc retry review" "$out"
check "the tick starts the post step" "start review-post poster" "$out"
out="$(rp lane retry --repo "$RP_REPO" --lane pc --node review)"; rc=$?
check_rc "lane.sh retry is refused before the post" 6 "$rc"
check "and says why" "POST FIRST: review-post" "$out"
out="$(rp lane node --repo "$RP_REPO" --lane pc --node review-post --status "done" --result pass --ref "$RP_PR#pullrequestreview-99")"; rc=$?
check_rc "the post step is not done without its recorded post" 6 "$rc"
check "and says what to record" "NOT POSTED: review-post" "$out"

echo "== reviewposts: post-check.sh verifies the posting file through the API and records the URLs =="
rpn --lane pc --node review-post --status running --agent claude-pc-review-post
# Addition 4: the poster's RESULT pass (report.sh) left the node running with no word of
# post-check.sh: the tick names the command, filled in from the poster's report and the round
mkdir -p "$RP_DIR/reports"
printf 'Review id 99: %s#pullrequestreview-99\nInline: %s#discussion_r11\n' "$RP_PR" "$RP_PR" >"$RP_DIR/reports/pc-post.md"
printf '%s' "$(cat "$RP_TMP/summary.md")" >"$RP_DIR/reports/pc-post.md.summary.md"
rp report --repo "$RP_REPO" --lane pc --node review-post --run "$(rpl pc '.nodes["review-post"].run')" --result pass --ref "$RP_DIR/reports/pc-post.md" >/dev/null
out="$(rp engine tick --repo "$RP_REPO" --lane pc --no-gh)"
check "a poster's pass names post-check.sh, filled in (Addition 4)" "DO pc record review-post pass $RP_DIR/reports/pc-post.md; verify the post first: post-check.sh --repo $RP_REPO --lane pc --node review-post --review 99 --summary $RP_DIR/reports/pc-post.md.summary.md --posting $RP_TMP/posting.md" "$out"
check "the node waits for that check" "running" "$(rpl pc '.nodes["review-post"].status')"
rm -f "$RP_DIR/claims/pc/review-post.json"
# the round's posting file (references/review-brief.md, draft format): two findings and one reply
cat >"$RP_TMP/posting2.md" <<EOF
# Draft: claude-pc-review - $RP_PR

Reviewed at $RP_HEAD. Tests: not run: none needed.

## Replies
### $RP_PR#discussion_r3
Verdict: already fixed
The fix holds: a.sh:4 quotes the path now.

## Findings
### Unquoted path breaks the copy
- Pull request that should change: $RP_PR
- Where: \`a.sh\`, lines 3-4 (in the pull request's diff: yes)
- Severity: major - Category: bug
- Verified by: ran it with a space in the path
**🟠 Major: Unquoted path breaks the copy.** A path with a space splits.

Fix: quote "\$src" in a.sh:3-4 and add a test with a space.

### No test for the empty list
- Pull request that should change: $RP_PR
- Where: \`t.sh\`, line 9 (in the pull request's diff: yes)
- Severity: minor - Category: test gap
- Verified by: read the tests
**🟡 Minor: No test for the empty list.** Nothing runs it.

Fix: add a test for the empty list in t.sh.

## Unconfirmed
none

## Leads not real
none

## Proposed follow-ups for merged pull requests
none

## Checked and found correct
- a.sh: the exit codes
EOF
OLD="2000-01-01T00:00:00Z" NEW="2999-01-01T00:00:00Z"
B1='**🟠 Major: Unquoted path breaks the copy.** A path with a space splits.

Fix: quote "$src" in a.sh:3-4 and add a test with a space.'
B2='**🟡 Minor: No test for the empty list.** Nothing runs it.

Fix: add a test for the empty list in t.sh.'
R1='The fix holds: a.sh:4 quotes the path now.'
# rpapi STATE COMMIT BODY [CJQ [RJQ]]: the review 99, every page of the review comments (gh-api.json)
# and of the reviews (reviews-5.json); CJQ edits the comment list and RJQ the review list before they
# are cut in two pages
rpapi() {
    local all
    all="$(jq -n --arg s "$1" --arg cm "$2" --arg b "$3" --arg pr "$RP_PR" --arg h "$RP_HEAD" --arg old "$OLD" --arg new "$NEW" \
        --arg b1 "$B1" --arg b2 "$B2" --arg r1 "$R1" '
        def me: {login: "me"};
        ([{id: 3, user: {login: "bot"}, path: "a.sh", line: 4, body: "quote it", created_at: $old, pull_request_review_id: 1, html_url: ($pr + "#discussion_r3")},
          {id: 11, user: me, path: "a.sh", start_line: 3, line: 4, body: $b1, created_at: $new, pull_request_review_id: 99, html_url: ($pr + "#discussion_r11")},
          {id: 12, user: me, path: "t.sh", start_line: null, line: 9, body: $b2, created_at: $new, pull_request_review_id: 99, html_url: ($pr + "#discussion_r12")},
          {id: 7, user: me, path: "a.sh", line: 4, body: $r1, in_reply_to_id: 3, created_at: $new, pull_request_review_id: 100, html_url: ($pr + "#discussion_r7")}]
         | '"${4:-.}"') as $comments
        | ([{id: 1, user: {login: "bot"}, state: "COMMENTED", commit_id: "abc", submitted_at: $old},
            {id: 99, user: me, state: $s, commit_id: $cm, submitted_at: $new},
            {id: 100, user: me, state: "COMMENTED", commit_id: $h, submitted_at: $new}]
         | '"${5:-.}"') as $reviews
        | {api: {"repos/o/r/pulls/5/reviews/99": {id: 99, state: $s, commit_id: $cm, body: $b, user: me, html_url: ($pr + "#pullrequestreview-99")},
                 "repos/o/r/pulls/5/comments": {pages: [$comments[0:2], $comments[2:]]}},
           reviews: {pages: [$reviews[0:1], $reviews[1:]]}}')"
    jq '.api' <<<"$all" >"$RP_TMP/gh-api.json"
    jq '.reviews' <<<"$all" >"$RP_TMP/reviews-5.json"
}
rpcheck() { rp post-check --repo "$RP_REPO" --lane pc --node review-post --review 99 --summary "$RP_TMP/summary.md" --posting "$RP_TMP/posting2.md" "$@"; }
summary="$(cat "$RP_TMP/summary.md")"
rpapi APPROVED "$RP_HEAD" "$summary"
out="$(rpcheck --reply 7)"; rc=$?
check_rc "an approval is refused" 6 "$rc"
check "and named" "POST BAD: review 99 is APPROVED, not COMMENTED" "$out"
rpapi COMMENTED 0000000 "$summary"
check "a review at another commit is refused" "POST BAD: review 99 is at 0000000, not the reviewed head $RP_HEAD" "$(rpcheck --reply 7)"
rpapi COMMENTED "$RP_HEAD" "Review summary to follow."
check "a body that is not the summary is refused" "POST BAD: the body of review 99 is not the summary" "$(rpcheck --reply 7)"
rpapi COMMENTED "$RP_HEAD" "$summary" . '. + [{id: 98, user: {login: "me"}, state: "CHANGES_REQUESTED", commit_id: $h, submitted_at: $new}]'
check "this post's change request at the head is refused" "POST BAD: review 98 by me at the reviewed head is CHANGES_REQUESTED" "$(rpcheck --reply 7)"
rpapi COMMENTED "$RP_HEAD" "$summary" . '. + [{id: 97, user: {login: "me"}, state: "COMMENTED", commit_id: $h, submitted_at: $new}]'
check "a second review by this post is refused" "POST BAD: review 97 by me is a second review of this post" "$(rpcheck --reply 7)"
rpapi COMMENTED "$RP_HEAD" "$summary" '[.[] | select(.id != 12)]'
check "a finding not posted is refused" 'POST BAD: finding "No test for the empty list" (t.sh:9) is not posted' "$(rpcheck --reply 7)"
rpapi COMMENTED "$RP_HEAD" "$summary" '. + [{id: 13, user: {login: "me"}, path: "x.sh", line: 1, body: "extra", created_at: $new, pull_request_review_id: 99, html_url: ($pr + "#discussion_r13")}]'
check "an inline comment not in the posting file is refused" "POST BAD: inline comment 13 (x.sh:1) is not in the posting file" "$(rpcheck --reply 7)"
rpapi COMMENTED "$RP_HEAD" "$summary" 'map(if .id == 11 then .line = 5 else . end)'
check "a finding on another range is refused" 'POST BAD: finding "Unquoted path breaks the copy" is at a.sh:3-5, not a.sh:3-4' "$(rpcheck --reply 7)"
rpapi COMMENTED "$RP_HEAD" "$summary" 'map(if .id == 12 then .body = "reworded" else . end)'
check "a finding with another body is refused" 'POST BAD: the body of inline comment 12 (t.sh:9) is not the one of finding "No test for the empty list"' "$(rpcheck --reply 7)"
rpapi COMMENTED "$RP_HEAD" "$summary" '[.[] | select(.id != 7)]'
check "a reply of the posting file not posted is refused" "POST BAD: the reply to $RP_PR#discussion_r3 is not posted" "$(rpcheck)"
# a --reply list that leaves out a reply of this post: that reply is named
rpapi COMMENTED "$RP_HEAD" "$summary" '. + [{id: 14, user: {login: "me"}, path: "a.sh", line: 4, body: $r1, in_reply_to_id: 3, created_at: $new, pull_request_review_id: 101, html_url: ($pr + "#discussion_r14")}]'
check "and the unreported reply is named" "POST BAD: reply 7 by me was posted but is not reported (--reply)" "$(rpcheck --reply 14)"
rpapi COMMENTED "$RP_HEAD" "$summary" 'map(if .id == 7 then .in_reply_to_id = 11 else . end)'
check "a reply in another thread is refused" "POST BAD: reply 7 is in the thread of comment 11, not of $RP_PR#discussion_r3" "$(rpcheck --reply 7)"
rpapi COMMENTED "$RP_HEAD" "$summary" 'map(if .id == 7 then .body = "other" else . end)'
check "a reply with another body is refused" "POST BAD: the body of reply 7 is not the posting file's reply to $RP_PR#discussion_r3" "$(rpcheck --reply 7)"
rpapi COMMENTED "$RP_HEAD" "$summary" '. + [{id: 14, user: {login: "me"}, path: "a.sh", line: 4, body: "more", in_reply_to_id: 3, created_at: $new, pull_request_review_id: 101, html_url: ($pr + "#discussion_r14")}]'
check "a reply not in the posting file is refused" "POST BAD: reply 14 is not in the posting file" "$(rpcheck --reply 7 --reply 14)"
# a malformed or incomplete posting file is refused before any comparison (round 2, class 1)
# BSD sed (macOS) wants a ; before a closing } and 'a\' with a new line: each script here works in both
rpvar() { sed "$1" "$RP_TMP/posting2.md" >"$RP_TMP/posting3.md" || { echo "FAIL rpvar: sed refused the script: $1"; fails=$((fails + 1)); }; }
rpcheck3() { rp post-check --repo "$RP_REPO" --lane pc --node review-post --review 99 --summary "$RP_TMP/summary.md" --posting "$RP_TMP/posting3.md" "$@"; }
rpapi COMMENTED "$RP_HEAD" "$summary"
rpvar '/^## Findings$/,/^## Unconfirmed$/{/^## Unconfirmed$/!d;}'
check "a posting file without its Findings section is refused" "POST BAD: the posting file has no ## Findings section" "$(rpcheck3 --reply 7)"
rpvar '/^## Replies$/,/^## Findings$/{/^## Findings$/!d;}'
check "a posting file without its Replies section is refused" "POST BAD: the posting file has no ## Replies section" "$(rpcheck3 --reply 7)"
rpapi COMMENTED "$RP_HEAD" "$summary" '[.[] | select(.id != 11)]'
rpvar 's/^- Where: `a.sh`, lines 3-4.*/- Where: a.sh:3-4/'
check "a malformed Where line is refused, though no comment was posted for it" 'POST BAD: finding "Unquoted path breaks the copy" has no Where line with a file and lines' "$(rpcheck3 --reply 7)"
rpvar '/^- Where: `a.sh`/d'
check "a missing Where line is refused" 'POST BAD: finding "Unquoted path breaks the copy" has no Where line with a file and lines' "$(rpcheck3 --reply 7)"
rpapi COMMENTED "$RP_HEAD" "$summary"
rpvar 's/^\*\*🟡 Minor.*//; s/^Fix: add a test for the empty list in t.sh.$//'
check "a finding without a comment body is refused" 'POST BAD: finding "No test for the empty list" has no comment body' "$(rpcheck3 --reply 7)"
rpvar '/^## Findings$/a\
stray text'
check "text outside a finding is refused" "POST BAD: the ## Findings section holds text outside a ### item" "$(rpcheck3 --reply 7)"
# "none (<a short reason>)" is an empty section, like "none" alone (references/review-brief.md)
rpvar '/discussion_r3$/,/^The fix holds/d
/^## Replies$/a\
none (the pull request has no earlier review comments).'
out="$(rpcheck3)"
check "a posting file of none (a reason) replies: the file has it" "none (the pull request has no earlier review comments)." "$(cat "$RP_TMP/posting3.md")"
check_absent "none with a reason is an empty Replies section" "holds text outside a ### item" "$out"
# a Verified by bullet with a nested list and an indented continuation line: the body starts after
# them, so it is the comment that was posted. The review is an approval: nothing is recorded.
rpapi APPROVED "$RP_HEAD" "$summary"
rpvar '/^- Verified by: ran it with a space in the path$/a\
  - `a.sh:3`: the copy splits the path\
  - `t.sh:2`: no test has a space\
    in its path
'
out="$(rpcheck3 --reply 7)"
check "a finding with a nested Verified by list: the file has it" "  - \`t.sh:2\`: no test has a space" "$(cat "$RP_TMP/posting3.md")"
check_absent "its body is the posted comment" "the body of inline comment 11" "$out"
check_absent "and it is posted" "Unquoted path breaks the copy\" (a.sh:3-4) is not posted" "$out"
rpapi COMMENTED "$RP_HEAD" "$summary"
rpvar "s|^### $RP_PR#discussion_r3\$|### the earlier thread|"
check "a reply without a comment URL is refused" 'POST BAD: reply "the earlier thread" names no review comment URL' "$(rpcheck3 --reply 7)"
rpvar '/^Verdict: /{n;d;}'
check "a reply without its text is refused" "POST BAD: the reply to $RP_PR#discussion_r3 has no text" "$(rpcheck3 --reply 7)"
# the verdict and the reply text on one line ("Verdict: <text>", Addition 7): the text after the
# verdict word is the reply. The review is an approval here, so nothing is recorded: only the reply
# lines are checked.
awk '/^Verdict: / {v = 1; next} v {print "Verdict: " $0; v = 0; next} {print}' "$RP_TMP/posting2.md" >"$RP_TMP/posting3.md"
rpapi APPROVED "$RP_HEAD" "$summary"
out="$(rpcheck3 --reply 7)"
check "a one-line verdict: the posting file has it" "Verdict: The fix holds: a.sh:4 quotes the path now." "$(cat "$RP_TMP/posting3.md")"
check "a one-line verdict: the check runs on" "POST BAD: review 99 is APPROVED, not COMMENTED" "$out"
check_absent "a one-line verdict is the reply's text" "has no text" "$out"
check_absent "the reply posted from it is in the posting file" "is not in the posting file" "$out"
check_absent "and its body matches" "the body of reply 7" "$out"
rpapi COMMENTED "$RP_HEAD" "$summary"
rpvar 's/^Reviewed at .*//'
check "a posting file without its reviewed head is refused" 'POST BAD: the posting file has no "Reviewed at <commit>" line' "$(rpcheck3 --reply 7)"
rpvar "s/^Reviewed at $RP_HEAD/Reviewed at 1234567/"
check "a posting file of another head is refused" "POST BAD: the posting file was reviewed at 1234567, not the reviewed head $RP_HEAD" "$(rpcheck3 --reply 7)"
# the poster's copy in the documented format (roles/poster.md, Output 5): it dropped the first
# finding and numbered the rest; only that finding and the reply were posted. The review is an
# approval, so nothing is recorded: it is the only refusal.
check "poster.md: the posting copy keeps the draft format" "The posting copy (\`{output_path}.posting.md\`) has the draft format" "$(cat "$PLUGIN/roles/poster.md")"
check "poster.md: no item for a dropped finding" "no item for a dropped finding" "$(cat "$PLUGIN/roles/poster.md")"
rpapi APPROVED "$RP_HEAD" "$summary" '[.[] | select(.id != 11)]'
rpvar '/^### Unquoted path breaks the copy$/,/^### No test for the empty list$/{/^### No test/!d;}
s/^### No test for the empty list$/### 1. No test for the empty list/'
out="$(rpcheck3 --reply 7)"
check "a copy without the dropped finding: the file has it" "### 1. No test for the empty list" "$(cat "$RP_TMP/posting3.md")"
check_absent "a copy without the dropped finding: it is gone" "Unquoted path" "$(cat "$RP_TMP/posting3.md")"
check "a copy without the dropped finding: the check runs on" "POST BAD: review 99 is APPROVED, not COMMENTED" "$out"
check_rc "a copy without the dropped finding passes every other check" 0 "$(grep '^POST BAD' <<<"$out" | grep -vc 'is APPROVED')"
check "the reviewer's draft does not match that post" 'POST BAD: finding "Unquoted path breaks the copy" (a.sh:3-4) is not posted' "$(rpcheck --reply 7)"
grep -v 'Prompt for AI Agents' "$RP_TMP/summary.md" >"$RP_TMP/summary3.md"
rpapi COMMENTED "$RP_HEAD" "$(cat "$RP_TMP/summary3.md")"
check "a summary without its fix prompt is refused" 'POST BAD: the summary has no "Prompt for AI Agents" block' "$(rp post-check --repo "$RP_REPO" --lane pc --node review-post --review 99 --summary "$RP_TMP/summary3.md" --posting "$RP_TMP/posting2.md" --reply 7)"
# a round of no findings: "**0 findings.**" alone, with no Prompt block (references/review-summary.md)
printf '## Review: x\n\n**0 findings.**\n' >"$RP_TMP/summary0.md"
# an approval, so the check runs on but records nothing
rpapi APPROVED "$RP_HEAD" "$(cat "$RP_TMP/summary0.md")"
out="$(rp post-check --repo "$RP_REPO" --lane pc --node review-post --review 99 --summary "$RP_TMP/summary0.md" --posting "$RP_TMP/posting2.md" --reply 7)"
check "a summary of 0 findings: the check runs" "POST BAD: review 99 is APPROVED, not COMMENTED" "$out"
check_absent "a summary of 0 findings needs no fix prompt" 'Prompt for AI Agents' "$out"
# the pull request's head moved since the review: a new round (round 2, class 4)
rpapi COMMENTED "$RP_HEAD" "$summary"
printf '{"%s": {"url": "%s", "state": "OPEN", "isDraft": true, "headRefOid": "fffffff"}}' "$RP_PR" "$RP_PR" >"$RP_TMP/gh.json"
check "a pull request whose head moved is refused" "POST BAD: the pull request head is at fffffff, not the reviewed head $RP_HEAD: a new review round must run" "$(rpcheck --reply 7)"
printf '{"%s": {"url": "%s", "state": "OPEN", "isDraft": true}}' "$RP_PR" "$RP_PR" >"$RP_TMP/gh.json"
check "an unknown pull request head is refused" "POST BAD: the pull request head is unknown" "$(rpcheck --reply 7)"
printf '{"%s": {"url": "%s", "state": "OPEN", "isDraft": true, "headRefOid": "%s"}}' "$RP_PR" "$RP_PR" "$RP_HEAD" >"$RP_TMP/gh.json"
rpapi COMMENTED "$RP_HEAD" "$summary"
printf '{"%s": {"url": "%s", "state": "OPEN", "isDraft": false, "headRefOid": "%s"}}' "$RP_PR" "$RP_PR" "$RP_HEAD" >"$RP_TMP/gh.json"
rpq lane facts --repo "$RP_REPO" --lane pc --key pr --value "{\"url\": \"$RP_PR\", \"state\": \"OPEN\", \"isDraft\": true}" >/dev/null
check "a draft marked ready is refused" "POST BAD: the pull request's draft flag changed (was true)" "$(rpcheck --reply 7)"
printf '{"%s": {"url": "%s", "state": "OPEN", "isDraft": true, "headRefOid": "%s"}}' "$RP_PR" "$RP_PR" "$RP_HEAD" >"$RP_TMP/gh.json"
rpq lane facts --repo "$RP_REPO" --lane pc --key pr --value "{\"url\": \"$RP_PR\", \"state\": \"OPEN\", \"isDraft\": false}" >/dev/null
check "a ready pull request made draft is refused" "POST BAD: the pull request's draft flag changed (was false)" "$(rpcheck --reply 7)"
rpq lane facts --repo "$RP_REPO" --lane pc --key pr --value "{\"url\": \"$RP_PR\", \"state\": \"OPEN\", \"isDraft\": true}" >/dev/null
check_absent "nothing is recorded while it is bad" "pullrequestreview" "$(rpl pc '.nodes["review-post"].posted // "" | tostring')"
# a good post, with another reviewer's earlier approval at the same head;
# and many earlier review rounds: the comments are over 128 KiB, more than one argument may be on Linux
rpapi COMMENTED "$RP_HEAD" "$summary" '. + [range(300) | {id: (1000 + .), user: {login: "bot"}, path: "a.sh", line: 1, body: ("x" * 600), created_at: $old, pull_request_review_id: 1}]' '. + [{id: 96, user: {login: "bot"}, state: "APPROVED", commit_id: $h, submitted_at: $old}, {id: 95, user: {login: "me"}, state: "APPROVED", commit_id: $h, submitted_at: $old}]'
# gh adds a "hint: ... gh event listen" block after the JSON on stdout (no setting turns it off): post-check.sh still parses
printf '\nhint: if you need to wait for a review or a check, use gh event listen instead of polling\n  gh event listen --repo o/r\n' >"$RP_TMP/gh-hint"
: >"$RP_TMP/gh.log"
out="$(rpcheck --reply 7)"
rm -f "$RP_TMP/gh-hint"
check "the comments are over 128 KiB" "yes" "$([ "$(wc -c <"$RP_TMP/gh-api.json")" -gt 131072 ] && echo yes)"
check "a good post passes" "POST OK pc review-post $RP_PR#pullrequestreview-99 (2 inline, 1 replies)" "$out"
check_absent "the same account's approval from before the post is not this post's" "review 95" "$out"
check "another reviewer's approval at the head is named, not refused" "NOTE: review 96 by bot at the reviewed head is APPROVED (not this post)" "$out"
check "the reviews are read on every page" "1" "$(grep -c 'pulls/5/reviews --paginate' "$RP_TMP/gh.log")"
check "and the review comments" "1" "$(grep -c 'pulls/5/comments --paginate' "$RP_TMP/gh.log")"
check "the review URL is recorded on the node" "$RP_PR#pullrequestreview-99" "$(rpl pc '.nodes["review-post"].posted.review')"
check "with each inline comment and reply URL" "$RP_PR#discussion_r11 $RP_PR#discussion_r12 $RP_PR#discussion_r7" "$(rpl pc '.nodes["review-post"].posted.urls | join(" ")')"
check "the reviewed head" "$RP_HEAD" "$(rpl pc '.nodes["review-post"].posted.head')"
check "and the summary file" "$RP_TMP/summary.md" "$(rpl pc '.nodes["review-post"].posted.summary')"
check "post-check.sh posts nothing itself" "0" "$(grep -cE -- '-X (POST|PUT|PATCH|DELETE)|--method' "$RP_TMP/gh.log")"
rpn --lane pc --node review-post --status "done" --result pass --ref "$RP_PR#pullrequestreview-99"
# the write of the post step runs the tick (engine.sh, #698): the retry fires by itself, the orchestrator types nothing
check "the post step was done" "review-post done pass" "$(rpl pc '.history | join("\n")')"
check "then the tick retried by itself" "review asked for changes, retry impl" "$(rpl pc '.history | join("\n")')"
check_absent "no retry left for the orchestrator to type" "DO pc retry review" "$(rp engine tick --repo "$RP_REPO" --no-gh)"
check "the implementer runs again" "1" "$(rpl pc '.nodes.impl.retries')"
check "and resets the post step for the next round" "waiting" "$(rpl pc '.nodes["review-post"].status')"
check "the earlier round's post stays in its history" "1" "$(rpl pc '.nodes["review-post"].posts | length')"

echo "== reviewposts: the retry brings the posted review to the implementer =="
rpown pc
rp engine tick --repo "$RP_REPO" --no-gh >/dev/null
bf="$(rpbrief pc impl)"
check "the retried implementer gets a brief" "pc-impl" "$bf"
check "it names the posted round" "## Review round 1: posted" "$(cat "$bf" 2>/dev/null)"
check "the posted review" "Review: $RP_PR#pullrequestreview-99" "$(cat "$bf" 2>/dev/null)"
check "the summary file" "Summary: $RP_TMP/summary.md" "$(cat "$bf" 2>/dev/null)"
check "the summary's fix prompt" "You are fixing review findings on pull request #5." "$(cat "$bf" 2>/dev/null)"
check "each inline thread" "- $RP_PR#discussion_r11" "$(cat "$bf" 2>/dev/null)"
check "and the reply after the fix" "Reply to a finding" "$(cat "$bf" 2>/dev/null)"
rplane sk pair "$RP_PR"
rpround sk changes
rpn --lane sk --node review-post --status skipped
rp lane retry --repo "$RP_REPO" --lane sk --node review >/dev/null
rpown sk
rp engine tick --repo "$RP_REPO" --no-gh >/dev/null
bf="$(rpbrief sk impl)"
check "a round that was not posted says so" "## Review round 1: not posted" "$(cat "$bf" 2>/dev/null)"
check "and gives the posting file" "Posting file: $RP_TMP/posting.md" "$(cat "$bf" 2>/dev/null)"
check_absent "with no reply to make" "Reply to a finding" "$(cat "$bf" 2>/dev/null)"

echo "== reviewposts: the next round's brief names the pull request and the earlier posts =="
rpround pc pass
# the lane owns its workspace since the retry test, so the round's records already start the post step
check "a passing round posts too" "yes" "$(rpready pc | grep -qE 'READY review-post agent poster|running: review-post|posting first: review-post posts' && echo yes)"
yq -i '.owned = [{"n": 1, "kind": "workspace", "status": "owned", "workspace": "w2", "path": "'"$RP_REPO"'"}]' "$RP_DIR/pc.yaml"
rp engine tick --repo "$RP_REPO" --no-gh >/dev/null
bf="$(find "$RP_DIR/reports" -name 'pc-review-post-*.brief.md' | LC_ALL=C sort | tail -1)"
check "the poster gets a brief" "pc-review-post" "$bf"
check "with the pull request" "Pull request: $RP_PR" "$(cat "$bf" 2>/dev/null)"
check "the reviewed head" "Reviewed head: $RP_HEAD" "$(cat "$bf" 2>/dev/null)"
check "the round" "Round: 2" "$(cat "$bf" 2>/dev/null)"
check "and the earlier round's review, for the replies" "$RP_PR#pullrequestreview-99" "$(cat "$bf" 2>/dev/null)"
check "and the review's posting file" "review: $RP_TMP/posting.md" "$(cat "$bf" 2>/dev/null)"

echo "== reviewposts: post-reply.sh posts a round's reply once (Addition 10) =="
check "the poster posts each reply through post-reply.sh" "bash {scripts}/post-reply.sh --pr" "$(cat "$PLUGIN/roles/poster.md")"
check "review-brief.md says so too" "post-reply.sh" "$(cat "$PLUGIN/references/review-brief.md")"
RP_GD="$RP_TMP/replies" && mkdir -p "$RP_GD"
jq -n --arg pr "$RP_PR" '{user: {login: "me"}, "repos/o/r/pulls/5/comments": {pages: [[{id: 3, user: {login: "bot"}, path: "a.sh", line: 4, body: "quote it", pull_request_review_id: 1, html_url: ($pr + "#discussion_r3")}], []]}}' >"$RP_GD/gh-api.json"
printf 'The fix holds: a.sh:4 quotes the path now.\n' >"$RP_GD/reply.md"
rpreply() { (cd "$RP_REPO" && env HERDR_GRAPH_GH_PER_MIN=0 GH_STUB_DIR="$RP_GD" GRAPH_GH="$FIX/stub-gh/gh" bash "$PLUGIN/scripts/post-reply.sh" "$@" 2>&1); }
out="$(rpreply --pr "$RP_PR" --comment 3 --body-file "$RP_GD/reply.md")"; rc=$?
check_rc "the first run posts the reply" 0 "$rc"
check "and prints its id and URL" "REPLY POSTED 4 https://github.com/o/r/pull/x#discussion_r4" "$out"
check "one POST to the thread's replies" "1" "$(grep -c 'pulls/5/comments/3/replies --method POST' "$RP_GD/gh.log")"
out="$(rpreply --pr "$RP_PR" --comment 3 --body-file "$RP_GD/reply.md")"
check "a second run finds the poster's own reply and posts nothing" "REPLY EXISTS 4 https://github.com/o/r/pull/x#discussion_r4" "$out"
check "still one POST" "1" "$(grep -c 'pulls/5/comments/3/replies --method POST' "$RP_GD/gh.log")"
check "the comments are read on every page" "pulls/5/comments --paginate" "$(cat "$RP_GD/gh.log")"
# another account's reply with the same text, or the poster's own with another text, is no copy
jq '."repos/o/r/pulls/5/comments".pages[1] = [{id: 4, user: {login: "bot"}, body: "The fix holds: a.sh:4 quotes the path now.", in_reply_to_id: 3}, {id: 5, user: {login: "me"}, body: "other", in_reply_to_id: 3}]' "$RP_GD/gh-api.json" >"$RP_GD/x.json" && mv "$RP_GD/x.json" "$RP_GD/gh-api.json"
out="$(rpreply --pr "$RP_PR" --comment 3 --body-file "$RP_GD/reply.md")"
check "another account's reply or another text is no copy: it posts" "REPLY POSTED 6" "$out"
out="$(rpreply --pr "$RP_PR" --comment 9 --body-file "$RP_GD/reply.md")"; rc=$?
check_rc "a comment that is not on the pull request is refused" 6 "$rc"
check "and named" "NO COMMENT: 9" "$out"
# gh prints its hint block on stderr, also when the call succeeds
gh_hint >"$RP_GD/gh-hint-err"
printf 'With a hint.\n' >"$RP_GD/reply2.md"
out="$(rpreply --pr "$RP_PR" --comment 3 --body-file "$RP_GD/reply2.md")"; rc=$?
check_rc "gh's hint on stderr: the reply is posted" 0 "$rc"
check_eq "the hint on stderr: only the post is printed" "REPLY POSTED 7 https://github.com/o/r/pull/x#discussion_r7" "$out"
out="$(rpreply --pr "$RP_PR" --comment 3 --body-file "$RP_GD/reply2.md")"
check_eq "the hint on stderr: the account is read right, so a second run posts nothing" "REPLY EXISTS 7 https://github.com/o/r/pull/x#discussion_r7" "$out"
echo "gh: Not Found (HTTP 404)" >"$RP_GD/gh-fail"
out="$(rpreply --pr "$RP_PR" --comment 3 --body-file "$RP_GD/reply2.md")"; rc=$?
check_rc "the hint and a failing gh: exit 1" 1 "$rc"
check "the message is gh's error, not the hint" "gh: could not read the account: gh: Not Found (HTTP 404)" "$out"
rm -f "$RP_GD/gh-fail" "$RP_GD/gh-hint-err"

echo "== reviewposts: the documents say it =="
check "reviews.md: the section" "## Review rounds of a lane" "$(cat "$PLUGIN/references/reviews.md")"
check "reviews.md: post-check.sh" "post-check.sh\" --lane" "$(cat "$PLUGIN/references/reviews.md")"
check "running.md: the post step" "post step" "$(cat "$PLUGIN"/references/running/*.md)"
check "poster.md: the summary in the body" "review-summary.md" "$(cat "$PLUGIN/roles/poster.md")"
check "reviewer.md: the posting file" "review-brief.md" "$(cat "$PLUGIN/roles/reviewer.md")"
check "pr-reviewer.md: the threads file, not gh" "the threads file" "$(cat "$PLUGIN/roles/pr-reviewer.md")"
check "reviews.md: pr-threads.sh" "pr-threads.sh" "$(cat "$PLUGIN/references/reviews.md")"
check "pair.yaml: the comment" "Review rounds of a lane" "$(cat "$PLUGIN/patterns/pair.yaml")"

echo "== reviewposts: post-copy.sh writes the posting copy from GitHub, and post-check.sh passes it at once =="
rplane cy pair "$RP_PR"
rpround cy changes
with_live "$RP_TMP" claude-cy-review-post rpn --lane cy --node review-post --status running --agent claude-cy-review-post
printf '{"%s": {"url": "%s", "state": "OPEN", "isDraft": true, "headRefOid": "%s"}}' "$RP_PR" "$RP_PR" "$RP_HEAD" >"$RP_TMP/gh.json"
# a round of 5 inline comments and 2 replies by the poster; a bot's comment, the poster's reply of an
# earlier round and an outdated comment of the same review's thread are no part of this post
jq -n --arg pr "$RP_PR" --arg h "$RP_HEAD" --arg old "$OLD" --arg new "$NEW" --arg b1 "$B1" '
    def me: {login: "me"};
    def c($i; $p; $a; $b; $body): {id: $i, user: me, path: $p, start_line: $a, line: $b, body: $body, created_at: $new,
        pull_request_review_id: 99, html_url: ($pr + "#discussion_r\($i)")};
    [{id: 3, user: {login: "bot"}, path: "a.sh", line: 4, body: "quote it", created_at: $old, pull_request_review_id: 1, html_url: ($pr + "#discussion_r3")},
     {id: 4, user: {login: "bot"}, path: "b.sh", line: 2, body: "and here", created_at: $old, pull_request_review_id: 1, html_url: ($pr + "#discussion_r4")},
     {id: 5, user: me, path: "a.sh", line: 4, body: "an earlier round", in_reply_to_id: 3, created_at: $old, pull_request_review_id: 2, html_url: ($pr + "#discussion_r5")},
     c(21; "a.sh"; 3; 4; $b1), c(22; "t.sh"; null; 9; "**🟡 Minor: one line.** Add a test."),
     c(23; "b.sh"; 1; 8; "**🟠 Major: three paragraphs.**\n\nFirst.\n\nFix: quote it."),
     c(24; "c.sh"; 10; 12; "Plain prose with `code` and a trailing space. "), c(25; "d/e.sh"; 2; 2; "**🔴 Critical: same line.** Stop."),
     {id: 31, user: me, path: "a.sh", line: 4, body: "The fix holds: a.sh:4 quotes the path now.", in_reply_to_id: 3, created_at: $new, pull_request_review_id: 100, html_url: ($pr + "#discussion_r31")},
     {id: 32, user: me, path: "b.sh", line: 2, body: "Verdict: wrong\nb.sh:2 never runs with an empty list.", in_reply_to_id: 4, created_at: $new, pull_request_review_id: 101, html_url: ($pr + "#discussion_r32")}] as $c
    | [{id: 1, user: {login: "bot"}, state: "COMMENTED", commit_id: "abc", submitted_at: $old},
       {id: 99, user: me, state: "COMMENTED", commit_id: $h, submitted_at: $new},
       {id: 100, user: me, state: "COMMENTED", commit_id: $h, submitted_at: $new},
       {id: 101, user: me, state: "COMMENTED", commit_id: $h, submitted_at: $new}] as $r
    | {api: {"repos/o/r/pulls/5/reviews/99": {id: 99, state: "COMMENTED", commit_id: $h, body: "", user: me, html_url: ($pr + "#pullrequestreview-99")},
             "repos/o/r/pulls/5/comments": {pages: [$c[0:4], $c[4:]]}}, reviews: {pages: [$r[0:2], $r[2:]]}}' >"$RP_TMP/cy.json"
jq --arg s "$(cat "$RP_TMP/summary.md")" '.api | .["repos/o/r/pulls/5/reviews/99"].body = $s' "$RP_TMP/cy.json" >"$RP_TMP/gh-api.json"
jq '.reviews' "$RP_TMP/cy.json" >"$RP_TMP/reviews-5.json"
: >"$RP_TMP/gh.log"
out="$(rp post-copy --repo "$RP_REPO" --lane cy --node review-post --review 99 --out "$RP_TMP/cy.posting.md")"; rc=$?
check_rc "post-copy.sh writes the copy" 0 "$rc"
check "and says what it holds" "COPY OK $RP_TMP/cy.posting.md (5 inline, 2 replies)" "$out"
check "with each reply of this post" "REPLY 31 $RP_PR#discussion_r31|REPLY 32 $RP_PR#discussion_r32|" "$(grep '^REPLY ' <<<"$out" | tr '\n' '|')"
check "the copy names the reviewed head" "Reviewed at $RP_HEAD." "$(cat "$RP_TMP/cy.posting.md")"
check "each reply under the comment it answers" "### $RP_PR#discussion_r4|Verdict: wrong|" "$(tr '\n' '|' <"$RP_TMP/cy.posting.md")"
check "a thread item holds the posted body alone, no reference line" "|### $RP_PR#discussion_r3|The fix holds: a.sh:4 quotes the path now.||### " "$(tr '\n' '|' <"$RP_TMP/cy.posting.md")"
check_absent "the reply ids stay out of the copy" "discussion_r31" "$(cat "$RP_TMP/cy.posting.md")"
check "each inline comment with its line range" "- Where: \`b.sh\`, lines 1-8" "$(cat "$RP_TMP/cy.posting.md")"
check "a one-line comment" "- Where: \`t.sh\`, line 9" "$(cat "$RP_TMP/cy.posting.md")"
check_absent "no reply of an earlier round" "an earlier round" "$(cat "$RP_TMP/cy.posting.md")"
check "post-copy.sh posts nothing" "0" "$(grep -cE -- '-X (POST|PUT|PATCH|DELETE)|--method' "$RP_TMP/gh.log")"
out="$(rp post-check --repo "$RP_REPO" --lane cy --node review-post --review 99 --summary "$RP_TMP/summary.md" --posting "$RP_TMP/cy.posting.md")"
check "post-check.sh passes the copy at once, without a --reply list" "POST OK cy review-post $RP_PR#pullrequestreview-99 (5 inline, 2 replies)" "$out"
check "and records each comment and reply" "7" "$(rpl cy '.nodes["review-post"].posted.urls | length')"
jq '.["repos/o/r/pulls/5/comments"] = []' "$RP_TMP/gh-api.json" >"$RP_TMP/gh-api.tmp" && mv "$RP_TMP/gh-api.tmp" "$RP_TMP/gh-api.json"
rp post-copy --repo "$RP_REPO" --lane cy --node review-post --review 99 --out "$RP_TMP/cy.empty.md" >/dev/null
check "a round with nothing posted says none in each section" "## Replies|none||## Findings|none|" "$(tr '\n' '|' <"$RP_TMP/cy.empty.md")"
check "poster.md: the poster runs post-copy.sh last" "post-copy.sh --repo {repo} --lane {lane} --node {node}" "$(cat "$PLUGIN/roles/poster.md")"

rp_end
unset -f rpapi rpcheck rpvar rpcheck3 rpreply
