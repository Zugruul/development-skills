#!/usr/bin/env bash
# section-reviewpostsbrief.sh -- sourced by run-tests.sh; do not run standalone.
# Review rounds post on GitHub, part 3 (tests/_reviewposts.sh): what a reviewer gets (the threads file, the
# posting format), the steps that wait for a post, and the reviewed head.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }
# shellcheck source=plugins/herdr-graph-engineering/tests/_reviewposts.sh
. "$HERE/_reviewposts.sh"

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
gh_hint >"$RP_TMP/gh-hint-err"
check "pr-threads.sh: gh's hint on stderr stays out of the JSON" "THREADS $RP_PR $RP_TMP/t5h.json (1 reviews, 1 comments)" "$(rp pr-threads --pr "$RP_PR" --out "$RP_TMP/t5h.json")"
echo "gh: Not Found (HTTP 404)" >"$RP_TMP/gh-fail"
out="$(rp pr-threads --pr "$RP_PR" --out "$RP_TMP/t5h.json")"; rc=$?
check_rc "pr-threads.sh: the hint and a failing gh: exit 1" 1 "$rc"
check "pr-threads.sh: the message is gh's error, not the hint" "gh: could not read the reviews of $RP_PR: gh: Not Found (HTTP 404)" "$out"
rm -f "$RP_TMP/gh-fail" "$RP_TMP/gh-hint-err"
rp make-review-stack --pr "$RP_PR" --pr "$RP_PR6" --out "$RP_TMP/stack.yaml" >/dev/null
rpq lane new --repo "$RP_REPO" --lane st --pattern-file "$RP_TMP/stack.yaml" --idea x --branch feat/rp >/dev/null
yq -i '.owned = [{"n": 1, "kind": "workspace", "status": "owned", "workspace": "w2", "path": "'"$RP_REPO"'"}]' "$RP_DIR/st.yaml"
: >"$RP_TMP/gh.log"
rp engine tick --repo "$RP_REPO" --no-gh >/dev/null
bf="$(find "$RP_DIR/reports" -name 'st-review-1-*.brief.md' | LC_ALL=C sort | tail -1)"
check "a pr-reviewer brief names the threads file" "## Pull request threads" "$(cat "$bf" 2>/dev/null)"
tf="$(sed -n "s|^- $RP_PR: ||p" "$bf" 2>/dev/null)"
check "the file holds the pull request's reviews" "looks off" "$(jq -r '.reviews[0].body' "$tf" 2>/dev/null)"
rpnq --lane st --node review-1 --status "done" --result pass --ref "$RP_TMP/posting.md"
rpn --lane st --node review-2 --status "done" --result pass --ref "$RP_TMP/posting.md"
rp engine tick --repo "$RP_REPO" --no-gh >/dev/null
bf="$(find "$RP_DIR/reports" -name 'st-cross-*.brief.md' | LC_ALL=C sort | tail -1)"
check "the cross reviewer gets both files" "2" "$(grep -c "^- https://github.com/o/r/pull/[56]: " "$bf" 2>/dev/null)"
check "each pull request's reviews are read once for the three reviewers" "1" "$(grep -c 'pulls/5/reviews' "$RP_TMP/gh.log")"
check "and its comments once" "1" "$(grep -c 'pulls/5/comments' "$RP_TMP/gh.log")"

echo "== reviewposts: a code reviewer of an open pull request always gets it and the posting format =="
rplane rb pair "$RP_PR"
rpnq --lane rb --node impl --status "done" --result pass
rpnq --lane rb --node tests --status "done" --result pass
rpown rb
touch "$RP_TMP/gh-fail"
rp engine tick --repo "$RP_REPO" --no-gh >/dev/null
rm -f "$RP_TMP/gh-fail"
bf="$(rpbrief rb review)"
check "the reviewer's brief names the pull request" "## Pull request review" "$(cat "$bf" 2>/dev/null)"
check "with its URL" "Pull request: $RP_PR" "$(cat "$bf" 2>/dev/null)"
check "its post step" "Post step: review-post" "$(cat "$bf" 2>/dev/null)"
check "and the posting format" "draft format of references/review-brief.md" "$(cat "$bf" 2>/dev/null)"
check "threads that could not be read get an explicit fallback" "Not read for you: $RP_PR" "$(cat "$bf" 2>/dev/null)"
check "with the read-only calls" "pulls/5/comments --paginate" "$(cat "$bf" 2>/dev/null)"
rp make-review-stack --pr "$RP_PR" --pr "$RP_PR6" --out "$RP_TMP/stack2.yaml" >/dev/null
rpq lane new --repo "$RP_REPO" --lane s2 --pattern-file "$RP_TMP/stack2.yaml" --idea x --branch feat/rp >/dev/null
rpown s2
touch "$RP_TMP/gh-fail"
rp engine tick --repo "$RP_REPO" --no-gh >/dev/null
rm -f "$RP_TMP/gh-fail"
check "a pr-reviewer gets the same fallback" "Not read for you: $RP_PR" "$(cat "$(rpbrief s2 review-1)" 2>/dev/null)"
rplane pr2 preview "$RP_PR"
rpnq --lane pr2 --node plan --status "done" --result pass --ref "$RP_TMP/posting.md"
rpown pr2
rp engine tick --repo "$RP_REPO" --no-gh >/dev/null
bf="$(rpbrief pr2 review)"
check "a plan review starts" "pr2-review" "$bf"
check "and gets no posting format" "0" "$(grep -c '^## Pull request review$' "$bf" 2>/dev/null)"

echo "== reviewposts: no step after a review runs while its post runs (round 2, class 3) =="
printf '{"%s": {"url": "%s", "state": "OPEN", "isDraft": true, "headRefOid": "%s"}}' "$RP_PR" "$RP_PR" "$RP_HEAD" >"$RP_TMP/gh.json"
rplane pg preview "$RP_PR"
for nd in plan review approve impl; do rpnq --lane pg --node "$nd" --status "done" --result pass --ref "$RP_TMP/posting.md"; done
rpn --lane pg --node impl-review --status "done" --result pass --ref "$RP_TMP/posting.md"
with_live "$RP_TMP" claude-pg-impl-review-post rpn --lane pg --node impl-review-post --status running --agent claude-pg-impl-review-post
out="$(rpready pg)"
check_absent "the preview gate does not start while the post runs" "READY tests" "$out"
check "and says why" "NOTHING READY (posting first: impl-review-post posts the round of impl-review)" "$out"
out="$(rp lane node --repo "$RP_REPO" --lane pg --node tests --status running)"; rc=$?
check_rc "lane.sh refuses to start it by hand" 6 "$rc"
check "with the post step" "POST FIRST: impl-review-post" "$out"
rpn --lane pg --node tests --status failed --exit 1
out="$(rp lane retry --repo "$RP_REPO" --lane pg --node tests)"; rc=$?
check_rc "a failed gate's retry that resets the review waits for the post" 6 "$rc"
check "and names it" "POST FIRST: impl-review-post" "$out"
check_absent "the tick routes no such retry" "DO pg retry tests" "$(rp engine tick --repo "$RP_REPO" --no-gh)"
cat >"$RP_TMP/cg.yaml" <<'EOF'
when: "test: a custom graph with a gate after a posted review"
inputs: [idea]
nodes:
  impl:
    agent: implementer
    access: write
    brief: "{idea}"
  review:
    agent: reviewer
    access: read
    needs: [impl]
    brief: "review"
    retry: { to: impl, on: changes }
  post:
    agent: poster
    needs: [review]
    brief: "post"
  check:
    gate: "true"
    needs: [review]
    when: pass
    retry: { to: impl, on: fail }
done:
  - report
EOF
rpq lane new --repo "$RP_REPO" --lane cg --pattern-file "$RP_TMP/cg.yaml" --idea x --branch feat/rp >/dev/null
rpq lane set --repo "$RP_REPO" --lane cg --key pr --value "$RP_PR" >/dev/null
rpnq --lane cg --node impl --status "done" --result pass
rpn --lane cg --node review --status "done" --result pass --ref "$RP_TMP/posting.md"
with_live "$RP_TMP" claude-cg-post rpn --lane cg --node post --status running --agent claude-cg-post
check_absent "a custom graph's gate waits for the post too" "READY check" "$(rpready cg)"

echo "== reviewposts: the review head is the head at the review start (round 2, class 4) =="
git -C "$RP_REPO" branch feat/hd
HD_A="$(git -C "$RP_REPO" rev-parse feat/hd)"
rpq lane new --repo "$RP_REPO" --lane hd --pattern pair --idea x --gate true --branch feat/hd >/dev/null
rpq lane set --repo "$RP_REPO" --lane hd --key pr --value "$RP_PR" >/dev/null
rpnq --lane hd --node impl --status "done" --result pass
rpnq --lane hd --node tests --status "done" --result pass
with_live "$RP_TMP" claude-hd-review rpn --lane hd --node review --status running --agent claude-hd-review
check "the review start records the head" "$HD_A" "$(rpl hd '.nodes.review.start_head')"
HD_B="$(git -C "$RP_REPO" -c user.name=t -c user.email=t@t commit-tree -p "$HD_A" -m moved "$HD_A^{tree}")"
git -C "$RP_REPO" update-ref refs/heads/feat/hd "$HD_B"
out="$(rp lane node --repo "$RP_REPO" --lane hd --node review --status "done" --result changes --ref "$RP_TMP/posting.md" --head "$HD_B")"; rc=$?
check_rc "a review done at another head than its start is refused" 6 "$rc"
check "and named" "HEAD MISMATCH: review" "$out"
rpn --lane hd --node review --status "done" --result changes --ref "$RP_TMP/posting.md"
check "the reviewed head is the head at the start, not at the end" "$HD_A" "$(rpl hd '.nodes.review.head')"
out="$(rpready hd)"
check_absent "the post step does not start on a moved head" "READY review-post" "$out"
check "it asks for a new review round" "HOLD review-post (the head moved" "$out"

echo "== reviewposts: the threads file is read again for each review round (round 2, class 2) =="
# the stub keeps a started agent working: idle, it takes the next brief in its pane
rpidle() { jq -c '.agents |= map_values(.agent_status = "idle")' "$RP_TMP/state.json" >"$RP_TMP/state.tmp" && mv "$RP_TMP/state.tmp" "$RP_TMP/state.json"; }
printf '[]' >"$RP_TMP/reviews-5.json"
jq -n '{"repos/o/r/pulls/5/comments": [{id: 3, path: "a.sh", line: 4, body: "first round note", html_url: "u3"}]}' >"$RP_TMP/gh-api.json"
rplane t2 pair "$RP_PR"
rpnq --lane t2 --node impl --status "done" --result pass
rpnq --lane t2 --node tests --status "done" --result pass
rpown t2
rp engine tick --repo "$RP_REPO" --no-gh >/dev/null
tf1="$(sed -n "s|^- $RP_PR: ||p" "$(rpbrief t2 review)" 2>/dev/null)"
check "round 1 reads the threads" "first round note" "$(cat "$tf1" 2>/dev/null)"
jq -n '{"repos/o/r/pulls/5/comments": [{id: 3, path: "a.sh", line: 4, body: "second round note", html_url: "u3"}]}' >"$RP_TMP/gh-api.json"
rpn --lane t2 --node review --status "done" --result changes --ref "$RP_TMP/posting.md"
rpn --lane t2 --node review-post --status skipped
rp lane retry --repo "$RP_REPO" --lane t2 --node review >/dev/null
rpnq --lane t2 --node impl --status "done" --result pass
rpnq --lane t2 --node tests --status "done" --result pass
rpidle
rp engine tick --repo "$RP_REPO" --no-gh >/dev/null
tf2="$(sed -n "s|^- $RP_PR: ||p" "$(rpbrief t2 review)" 2>/dev/null)"
check "a round after a skipped post reads them again" "second round note" "$(cat "$tf2" 2>/dev/null)"
check "into another file" "yes" "$([ -n "$tf2" ] && [ "$tf1" != "$tf2" ] && echo yes)"
rpq lane new --repo "$RP_REPO" --lane rr --pattern review --idea x --input pr="$RP_PR" >/dev/null
rpown rr
jq -n '{"repos/o/r/pulls/5/comments": [{id: 3, path: "a.sh", line: 4, body: "first run note", html_url: "u3"}]}' >"$RP_TMP/gh-api.json"
rp engine tick --repo "$RP_REPO" --no-gh >/dev/null
tf1="$(sed -n "s|^- $RP_PR: ||p" "$(rpbrief rr review)" 2>/dev/null)"
check "a pr-reviewer reads the threads" "first run note" "$(cat "$tf1" 2>/dev/null)"
jq -n '{"repos/o/r/pulls/5/comments": [{id: 3, path: "a.sh", line: 4, body: "rerun note", html_url: "u3"}]}' >"$RP_TMP/gh-api.json"
rpn --lane rr --node review --status "done" --result pass --ref "$RP_TMP/posting.md"
rpn --lane rr --node review --status waiting
rpidle
out="$(rp engine start --repo "$RP_REPO" --lane rr --node review)"
check "the pr-reviewer runs again" "STARTED rr review" "$out"
tf2="$(sed -n "s|^- $RP_PR: ||p" "$(rpbrief rr review)" 2>/dev/null)"
check "a rerun of a pr-reviewer reads them again" "rerun note" "$(cat "$tf2" 2>/dev/null)"

rp_end
unset -f rpidle
