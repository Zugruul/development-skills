#!/usr/bin/env bash
# section-reviewposts.sh -- sourced by run-tests.sh; do not run standalone.
# Review rounds post on GitHub (references/reviews.md, "Review rounds of a lane"): a poster node
# that needs a reviewer node is that review's post step. It runs after each round of a code review
# whose lane has an open pull request, before the retry; a plan review and a lane without a pull
# request do not post; post-check.sh verifies the post through the API (stub gh) and records its
# URLs on the node; AFK and auto-merge keep their rules.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

RP_TMP="$(mktemp -d)"
RP_REPO="$RP_TMP/repo"
git init -q -b main "$RP_REPO" && git -C "$RP_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
git -C "$RP_REPO" branch feat/rp
RP_HEAD="$(git -C "$RP_REPO" rev-parse feat/rp)"
RP_DIR="$RP_REPO/.git/herdr-graph"
RP_STATE_OLD="$XDG_STATE_HOME"; export XDG_STATE_HOME="$RP_TMP/state" XDG_CONFIG_HOME="$RP_TMP/config"
RP_PR="https://github.com/o/r/pull/5"
rp() { local s="$1"; shift; (cd "$RP_REPO" && env -u HERDR_GRAPH_IN_TICK HERDR_GRAPH_GH_PER_MIN=0 PATH="$FIX/stub-herdr:$FIX/stub-gh:$PATH" HERDR_STUB_DIR="$RP_TMP" GH_STUB_DIR="$RP_TMP" GRAPH_GH="$FIX/stub-gh/gh" HERDR_ENV=1 HERDR_PANE_ID=w1:p1 NO_COLOR=1 bash "$PLUGIN/scripts/$s.sh" "$@" 2>&1); }
rpl() { yq -o=json "$RP_DIR/$1.yaml" | jq -r "$2"; }
rpp() { yq -o=json "$PLUGIN/patterns/$1.yaml" | jq -r "$2"; }
rpn() { rp lane node --repo "$RP_REPO" "$@" >/dev/null; }
rpready() { rp ready --repo "$RP_REPO" --lane "$1"; }
printf '%s' '{"tabs":{}}' >"$RP_TMP/state.json"
printf '{"%s": {"url": "%s", "state": "OPEN", "isDraft": true}}' "$RP_PR" "$RP_PR" >"$RP_TMP/gh.json"
echo "# Draft" >"$RP_TMP/posting.md"
printf '## Review: x\n\n**1 finding:** 0 critical, 1 major, 0 minor.\n' >"$RP_TMP/summary.md"
rp session set --key pane --value w1:p1 >/dev/null

# a pair lane at its first review round: the implementer opened the draft pull request
rpround() { # lane result
    rpn --lane "$1" --node impl --status "done" --result pass
    rpn --lane "$1" --node tests --status "done" --result pass
    rpn --lane "$1" --node review --status "done" --result "$2" --ref "$RP_TMP/posting.md"
}
rplane() { # lane pattern [pr]
    rp lane new --repo "$RP_REPO" --lane "$1" --pattern "$2" --idea x --gate true --branch feat/rp >/dev/null
    [ -z "${3:-}" ] || rp lane set --repo "$RP_REPO" --lane "$1" --key pr --value "$3" >/dev/null
}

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

echo "== reviewposts: post-check.sh verifies through the API and records the URLs =="
rpn --lane pc --node review-post --status running --agent claude-pc-review-post
rpapi() { # state commit body
    jq -n --arg s "$1" --arg c "$2" --arg b "$3" --arg pr "$RP_PR" '{
        "repos/o/r/pulls/5/reviews/99": {id: 99, state: $s, commit_id: $c, body: $b, user: {login: "me"}, html_url: ($pr + "#pullrequestreview-99")},
        "repos/o/r/pulls/5/reviews/99/comments": [{id: 11, html_url: ($pr + "#discussion_r11")}, {id: 12, html_url: ($pr + "#discussion_r12")}],
        "repos/o/r/pulls/comments/7": {id: 7, in_reply_to_id: 3, html_url: ($pr + "#discussion_r7")}}' >"$RP_TMP/gh-api.json"
}
rpcheck() { rp post-check --repo "$RP_REPO" --lane pc --node review-post --review 99 --summary "$RP_TMP/summary.md" "$@"; }
summary="$(cat "$RP_TMP/summary.md")"
echo '[]' >"$RP_TMP/reviews-5.json"
rpapi APPROVED "$RP_HEAD" "$summary"
out="$(rpcheck)"; rc=$?
check_rc "an approval is refused" 6 "$rc"
check "and named" "POST BAD: review 99 is APPROVED, not COMMENTED" "$out"
rpapi COMMENTED 0000000 "$summary"
check "a review at another commit is refused" "POST BAD: review 99 is at 0000000, not the reviewed head $RP_HEAD" "$(rpcheck)"
rpapi COMMENTED "$RP_HEAD" "Review summary to follow."
check "a body that is not the summary is refused" "POST BAD: the body of review 99 is not the summary" "$(rpcheck)"
rpapi COMMENTED "$RP_HEAD" "$summary"
printf '[{"id": 98, "state": "CHANGES_REQUESTED", "commit_id": "%s", "user": {"login": "me"}}]' "$RP_HEAD" >"$RP_TMP/reviews-5.json"
check "a change request at the head is refused" "POST BAD: review 98 at the reviewed head is CHANGES_REQUESTED" "$(rpcheck)"
echo '[]' >"$RP_TMP/reviews-5.json"
printf '{"%s": {"url": "%s", "state": "OPEN", "isDraft": false}}' "$RP_PR" "$RP_PR" >"$RP_TMP/gh.json"
rp lane facts --repo "$RP_REPO" --lane pc --key pr --value "{\"url\": \"$RP_PR\", \"state\": \"OPEN\", \"isDraft\": true}" >/dev/null
check "a draft marked ready is refused" "POST BAD: the pull request's draft flag changed" "$(rpcheck)"
printf '{"%s": {"url": "%s", "state": "OPEN", "isDraft": true}}' "$RP_PR" "$RP_PR" >"$RP_TMP/gh.json"
check_absent "nothing is recorded while it is bad" "pullrequestreview" "$(rpl pc '.nodes["review-post"].posted // "" | tostring')"
out="$(rpcheck --reply 7)"
check "a good post passes" "POST OK pc review-post $RP_PR#pullrequestreview-99 (2 inline, 1 replies)" "$out"
check "the review URL is recorded on the node" "$RP_PR#pullrequestreview-99" "$(rpl pc '.nodes["review-post"].posted.review')"
check "with each inline comment and reply URL" "$RP_PR#discussion_r11 $RP_PR#discussion_r12 $RP_PR#discussion_r7" "$(rpl pc '.nodes["review-post"].posted.urls | join(" ")')"
check "and the reviewed head" "$RP_HEAD" "$(rpl pc '.nodes["review-post"].posted.head')"
check "post-check.sh posts nothing itself" "0" "$(grep -cE -- '-X (POST|PUT|PATCH|DELETE)|--method' "$RP_TMP/gh.log")"
rpn --lane pc --node review-post --status "done" --result pass --ref "$RP_PR#pullrequestreview-99"
check "then the post step is done" "done pass" "$(rpl pc '"\(.nodes["review-post"].status) \(.nodes["review-post"].result)"')"
check "the tick now routes the retry" "DO pc retry review" "$(rp engine tick --repo "$RP_REPO" --no-gh)"
check "lane.sh retry reruns the implementer" "RETRY pc impl 1" "$(rp lane retry --repo "$RP_REPO" --lane pc --node review)"
check "and resets the post step for the next round" "waiting" "$(rpl pc '.nodes["review-post"].status')"
check "the earlier round's post stays in its history" "1" "$(rpl pc '.nodes["review-post"].posts | length')"

echo "== reviewposts: the next round's brief names the pull request and the earlier posts =="
rpround pc pass
out="$(rpready pc)"
check "a passing round posts too" "READY review-post agent poster" "$out"
yq -i '.owned = [{"n": 1, "kind": "workspace", "status": "owned", "workspace": "w2", "path": "'"$RP_REPO"'"}]' "$RP_DIR/pc.yaml"
rp engine tick --repo "$RP_REPO" --no-gh >/dev/null
bf="$(find "$RP_DIR/reports" -name 'pc-review-post-*.brief.md' | LC_ALL=C sort | tail -1)"
check "the poster gets a brief" "pc-review-post" "$bf"
check "with the pull request" "Pull request: $RP_PR" "$(cat "$bf" 2>/dev/null)"
check "the reviewed head" "Reviewed head: $RP_HEAD" "$(cat "$bf" 2>/dev/null)"
check "the round" "Round: 2" "$(cat "$bf" 2>/dev/null)"
check "and the earlier round's review, for the replies" "$RP_PR#pullrequestreview-99" "$(cat "$bf" 2>/dev/null)"
check "and the review's posting file" "review: $RP_TMP/posting.md" "$(cat "$bf" 2>/dev/null)"

echo "== reviewposts: no open pull request, no post =="
rplane np pair
rpround np pass
check "a lane without a pull request skips the post step" "SKIP review-post (no open pull request)" "$(rpready np)"
rplane mp pair "$RP_PR"
rp lane facts --repo "$RP_REPO" --lane mp --key pr --value "{\"url\": \"$RP_PR\", \"state\": \"MERGED\"}" >/dev/null
rpround mp pass
check_absent "a merged pull request is not posted to" "READY review-post" "$(rpready mp)"

echo "== reviewposts: a plan review does not post =="
cat >"$RP_TMP/planpost.yaml" <<'EOF'
when: "test: a poster after a plan review"
inputs: [idea]
nodes:
  plan:
    agent: investigator
    access: read
    brief: "{idea}"
  review:
    agent: reviewer
    access: read
    needs: [plan]
    brief: "review the plan"
  review-post:
    agent: poster
    needs: [review]
    brief: "post"
done:
  - report
EOF
rp lane new --repo "$RP_REPO" --lane pp --pattern-file "$RP_TMP/planpost.yaml" --idea x --branch feat/rp >/dev/null
rp lane set --repo "$RP_REPO" --lane pp --key pr --value "$RP_PR" >/dev/null
rpn --lane pp --node plan --status "done" --result pass --ref "$RP_TMP/posting.md"
rpn --lane pp --node review --status "done" --result pass --ref "$RP_TMP/posting.md"
check "a plan review skips the post step" "SKIP review-post (a plan review does not post)" "$(rpready pp)"

echo "== reviewposts: a review lane keeps its approve and poster =="
rp lane new --repo "$RP_REPO" --lane rv --pattern review --idea x --input pr="$RP_PR" >/dev/null
rpn --lane rv --node review --status "done" --result pass --ref "$RP_TMP/posting.md"
out="$(rpready rv)"
check "the approve node comes first" "READY approve human" "$out"
check_absent "its poster is no post step" "READY post " "$out"

echo "== reviewposts: AFK and auto-merge keep their rules =="
rp session afk on >/dev/null
rp session automerge on >/dev/null
rplane ap pair "$RP_PR"
rpround ap changes
out="$(rpready ap)"
check "AFK and auto-merge: the post step is not posted" "AFK review-post: decide now, do not wait: do not post" "$out"
check "with its class" "--class no-post" "$out"
out="$(rp engine tick --repo "$RP_REPO" --no-gh)"
check "the tick does not start it" "DO ap no-post review-post" "$out"
check_absent "nor does it start the poster" "start review-post poster" "$out"
check "decide.sh takes no-post for a post step" "DECIDED" "$(rp decide add --repo "$RP_REPO" --tier 1 --class no-post --lane ap --node review-post --what w --why y --reversible yes --undo u)"
rplane pv preview "$RP_PR"
rpn --lane pv --node plan --status "done" --result pass --ref "$RP_TMP/posting.md"
rpn --lane pv --node review --status "done" --result pass --ref "$RP_TMP/posting.md"
check "a plan approval before a post step is no posting node" "AFK approve: decide now, do not wait: second opinion" "$(rpready pv)"
rp session automerge off >/dev/null
out="$(rpready ap)"
check "AFK alone: posting waits for the user" "AFK review-post: posting waits for the user (tier 3)" "$out"
check "the tick asks, and does not start it" "DO ap ask review-post" "$(rp engine tick --repo "$RP_REPO" --no-gh)"
rp session afk off >/dev/null


echo "== reviewposts: the threads of a pull request are read once, for every reviewer (F5b) =="
RP_PR6="https://github.com/o/r/pull/6"
printf '[{"id": 1, "state": "COMMENTED", "commit_id": "abc", "user": {"login": "bot"}, "body": "looks off"}]' >"$RP_TMP/reviews-5.json"
echo '[]' >"$RP_TMP/reviews-6.json"
jq -n '{"repos/o/r/pulls/5/comments": [{id: 3, path: "a.sh", line: 4, body: "nit", html_url: "u3"}], "repos/o/r/pulls/6/comments": []}' >"$RP_TMP/gh-api.json"
: >"$RP_TMP/gh.log"
out="$(rp pr-threads --pr "$RP_PR" --out "$RP_TMP/t5.json")"
check "pr-threads.sh writes the file" "THREADS $RP_PR $RP_TMP/t5.json (1 reviews, 1 comments)" "$out"
check "with the reviews" "looks off" "$(jq -r '.reviews[0].body' "$RP_TMP/t5.json")"
check "and the review comments" "a.sh:4" "$(jq -r '.comments[0] | "\(.path):\(.line)"' "$RP_TMP/t5.json")"
check "two reads" "2" "$(grep -c . "$RP_TMP/gh.log")"
check "and no write" "0" "$(grep -cE -- '-X |--method|-f |--field' "$RP_TMP/gh.log")"
rp make-review-stack --pr "$RP_PR" --pr "$RP_PR6" --out "$RP_TMP/stack.yaml" >/dev/null
rp lane new --repo "$RP_REPO" --lane st --pattern-file "$RP_TMP/stack.yaml" --idea x --branch feat/rp >/dev/null
yq -i '.owned = [{"n": 1, "kind": "workspace", "status": "owned", "workspace": "w2", "path": "'"$RP_REPO"'"}]' "$RP_DIR/st.yaml"
: >"$RP_TMP/gh.log"
rp engine tick --repo "$RP_REPO" --no-gh >/dev/null
bf="$(find "$RP_DIR/reports" -name 'st-review-1-*.brief.md' | LC_ALL=C sort | tail -1)"
check "a pr-reviewer brief names the threads file" "## Pull request threads" "$(cat "$bf" 2>/dev/null)"
tf="$(sed -n "s|^- $RP_PR: ||p" "$bf" 2>/dev/null)"
check "the file holds the pull request's reviews" "looks off" "$(jq -r '.reviews[0].body' "$tf" 2>/dev/null)"
rpn --lane st --node review-1 --status "done" --result pass --ref "$RP_TMP/posting.md"
rpn --lane st --node review-2 --status "done" --result pass --ref "$RP_TMP/posting.md"
rp engine tick --repo "$RP_REPO" --no-gh >/dev/null
bf="$(find "$RP_DIR/reports" -name 'st-cross-*.brief.md' | LC_ALL=C sort | tail -1)"
check "the cross reviewer gets both files" "2" "$(grep -c "^- https://github.com/o/r/pull/[56]: " "$bf" 2>/dev/null)"
check "each pull request's reviews are read once for the three reviewers" "1" "$(grep -c 'pulls/5/reviews' "$RP_TMP/gh.log")"
check "and its comments once" "1" "$(grep -c 'pulls/5/comments' "$RP_TMP/gh.log")"

echo "== reviewposts: the documents say it =="
check "reviews.md: the section" "## Review rounds of a lane" "$(cat "$PLUGIN/references/reviews.md")"
check "reviews.md: post-check.sh" "post-check.sh\" --lane" "$(cat "$PLUGIN/references/reviews.md")"
check "running.md: the post step" "post step" "$(cat "$PLUGIN/references/running.md")"
check "poster.md: the summary in the body" "review-summary.md" "$(cat "$PLUGIN/roles/poster.md")"
check "reviewer.md: the posting file" "review-brief.md" "$(cat "$PLUGIN/roles/reviewer.md")"
check "pr-reviewer.md: the threads file, not gh" "the threads file" "$(cat "$PLUGIN/roles/pr-reviewer.md")"
check "reviews.md: pr-threads.sh" "pr-threads.sh" "$(cat "$PLUGIN/references/reviews.md")"
check "pair.yaml: the comment" "Review rounds of a lane" "$(cat "$PLUGIN/patterns/pair.yaml")"

export XDG_STATE_HOME="$RP_STATE_OLD"
rm -rf "${RP_TMP:?}"
unset -f rp rpl rpn rpready rpround rplane rpapi rpcheck
