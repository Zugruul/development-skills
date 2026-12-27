#!/usr/bin/env bash
# section-reviewpostsafk.sh -- sourced by run-tests.sh; do not run standalone.
# Review rounds post on GitHub, part 2 (tests/_reviewposts.sh): the reviews that do not post (no open pull
# request, a plan review, a review lane), and the post under AFK.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }
# shellcheck source=plugins/herdr-graph-engineering/tests/_reviewposts.sh
. "$HERE/_reviewposts.sh"

rpold() { # lane: the question to post that an older release left open (it names no reason)
    Q="Post the round of review to $RP_PR?" yq -i '.questions = [{"id": 1, "kind": "human", "node": "review-post", "by": "engine", "source": "afk-waits", "text": strenv(Q), "answer": null}] | .question = strenv(Q)' "$RP_DIR/$1.yaml"
}

echo "== reviewposts: no open pull request, no post =="
rplane np pair
rpround np pass
# the tick after the write records the skip at once (engine.sh, #698); case nb checks ready.sh's own line
check "a lane without a pull request skips the post step" "skipped|when|no open pull request" "$(rpl np '.nodes["review-post"] | [.status, .by, .words] | join("|")')"
# the post step's skip never hides the other nodes the round made ready (the browser check)
rplane nb pair
rp lane set --repo "$RP_REPO" --lane nb --key pr --value "" >/dev/null
(cd "$RP_REPO" && HERDR_GRAPH_IN_TICK=1 PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$RP_TMP" bash "$PLUGIN/scripts/lane.sh" node --repo "$RP_REPO" --lane nb --node impl --status "done" --result pass >/dev/null 2>&1
 HERDR_GRAPH_IN_TICK=1 PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$RP_TMP" bash "$PLUGIN/scripts/lane.sh" node --repo "$RP_REPO" --lane nb --node tests --status "done" --result pass >/dev/null 2>&1
 HERDR_GRAPH_IN_TICK=1 PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$RP_TMP" bash "$PLUGIN/scripts/lane.sh" node --repo "$RP_REPO" --lane nb --node review --status "done" --result pass >/dev/null 2>&1)
RP_OUT="$(rpready nb)"
check "the browser check without a url was skipped from the start" "skipped|when|input url not given" "$(rpl nb '.nodes.browser | [.status, .by, .words] | join("|")')"
check "and the post step's skip" "SKIP review-post (no open pull request)" "$RP_OUT"
rp engine tick --repo "$RP_REPO" >/dev/null
check "the tick records the post step's skip by when" "skipped|when|no open pull request" "$(rpl nb '.nodes["review-post"] | [.status, .by, .words] | join("|")')"
check "and the browser skip" "skipped|when" "$(rpl nb '.nodes.browser | [.status, .by] | join("|")')"
rplane mp pair "$RP_PR"
rpq lane facts --repo "$RP_REPO" --lane mp --key pr --value "{\"url\": \"$RP_PR\", \"state\": \"MERGED\"}" >/dev/null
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
rpq lane new --repo "$RP_REPO" --lane pp --pattern-file "$RP_TMP/planpost.yaml" --idea x --branch feat/rp >/dev/null
rpq lane set --repo "$RP_REPO" --lane pp --key pr --value "$RP_PR" >/dev/null
# written without the tick (it records the skip at once, #698), so ready.sh's own line shows first
for pp_node in plan review; do
    (cd "$RP_REPO" && HERDR_GRAPH_IN_TICK=1 PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$RP_TMP" bash "$PLUGIN/scripts/lane.sh" node --repo "$RP_REPO" --lane pp --node "$pp_node" --status "done" --result pass --ref "$RP_TMP/posting.md" >/dev/null 2>&1)
done
check "a plan review skips the post step" "SKIP review-post (a plan review does not post)" "$(rpready pp)"
rp engine tick --repo "$RP_REPO" --lane pp --no-gh >/dev/null
check "the tick records the plan review's skip by when" "skipped|when|a plan review does not post" "$(rpl pp '.nodes["review-post"] | [.status, .by, .words] | join("|")')"

echo "== reviewposts: a review lane keeps its approve and poster =="
rpq lane new --repo "$RP_REPO" --lane rv --pattern review --idea x --input pr="$RP_PR" >/dev/null
rpn --lane rv --node review --status "done" --result pass --ref "$RP_TMP/posting.md"
out="$(rpready rv)"
check "the approve node comes first, its question asked" "open question: Post the review of" "$out"
check_absent "its poster is no post step" "READY post " "$out"

echo "== reviewposts: AFK posts a lane's own review round at once, with no question =="
rp session afk on >/dev/null
rp session automerge on >/dev/null
rplane ap pair "$RP_PR"
rpround ap changes
rpown ap
out="$(rpready ap)"
check "AFK and auto-merge: the post step is ready" "READY review-post agent poster" "$out"
check_absent "no AFK line holds or declines it" "AFK review-post" "$out"
out="$(rp engine tick --repo "$RP_REPO" --no-gh)"
check "the tick starts the poster, as with AFK off" "STARTED ap review-post" "$out"
check_absent "it does not decline the post" "no-post review-post" "$out"
check_absent "nor ask" "ask review-post" "$out"
check "no question waits (NEEDS YOU)" "0" "$(rpl ap '[(.questions // [])[] | select(.answer == null)] | length')"
check "the post is recorded as a start-node decision" "orchestrator start-node review-post yes posted round 1 of review" "$(rp decide list --json | jq -r '[.[] | select(.lane == "ap")][-1] | "\(.tier) \(.class) \(.node) \(.reversible) \(.what)"')"
rp engine tick --repo "$RP_REPO" --no-gh >/dev/null
check "once per round" "1" "$(rp decide list --json | jq '[.[] | select(.lane == "ap" and .class == "start-node")] | length')"
rp session automerge off >/dev/null
rplane aa pair "$RP_PR"
rpround aa changes
rpown aa
check_absent "AFK alone: the post does not wait for the user" "posting waits for the user" "$(rpready aa)"
out="$(rp engine tick --repo "$RP_REPO" --no-gh)"
check "AFK alone: the tick starts the poster" "STARTED aa review-post" "$out"
check "AFK alone: no question waits" "0" "$(rpl aa '[(.questions // [])[] | select(.answer == null)] | length')"
check "AFK alone: the post is recorded" "orchestrator start-node review-post" "$(rp decide list --json | jq -r '[.[] | select(.lane == "aa")][-1] | "\(.tier) \(.class) \(.node)"')"
# a question to post from the older AFK rule: withdrawn at the next tick, then the poster starts
rplane aw pair "$RP_PR"
rpround aw pass
rpown aw
rpold aw
rp engine tick --repo "$RP_REPO" --no-gh >/dev/null
check "AFK on: the old question is withdrawn" "0" "$(rpl aw '[(.questions // [])[] | select(.answer == null)] | length')"
check "with the reason" "a lane's own review round needs no word of the user" "$(rpl aw '.questions[0].withdrawn_reason')"
rp engine tick --repo "$RP_REPO" --no-gh >/dev/null
check "and the poster starts" "running" "$(rpl aw '.nodes["review-post"].status')"
rp session automerge on >/dev/null
# Addition 9: a declined post is a skip merge.sh counts, and the browser check with no url input is
# skipped with its reason: neither holds the merge
rplane am pair "$RP_PR"
rpround am pass
rp decide add --repo "$RP_REPO" --class no-post --lane am --node review-post --what w --why y --reversible yes --undo u >/dev/null
rpn --lane am --node review-post --status skipped --by setting --text no-post
rp engine tick --repo "$RP_REPO" --no-gh >/dev/null
check "the declined post is a skip by the setting" "skipped|setting|no-post" "$(rpl am '.nodes["review-post"] | [.status, .by, .words] | join("|")')"
check "the browser check without a url is skipped with its reason" "skipped|when|input url not given" "$(rpl am '.nodes.browser | [.status, .by, .words] | join("|")')"
out="$(rp merge check --repo "$RP_REPO" --lane am)"
check_absent "merge.sh counts the declined post as skipped" "review-post" "$(grep -o 'nodes not passed: .*' <<<"$out")"
check_absent "and the skipped browser check" "browser" "$(grep -o 'nodes not passed: .*' <<<"$out")"
# a post recorded the old way (result fail): the browser check without a url is still skipped at once
rplane af pair "$RP_PR"
rpround af pass
rpn --lane af --node review-post --status "done" --result fail
rp engine tick --repo "$RP_REPO" --no-gh >/dev/null
check "a failed node does not hold the browser skip" "skipped|when|input url not given" "$(rpl af '.nodes.browser | [.status, .by, .words] | join("|")')"
# ready.sh's own line, before any tick records it
rplane a0 pair "$RP_PR"
yq -i '.nodes.browser.status = "waiting" | del(.nodes.browser.by, .nodes.browser.words)' "$RP_DIR/a0.yaml"
check "ready.sh skips a browser check without a url from the start" "SKIP browser (input url not given)" "$(rpready a0)"
check "while its first node is ready" "READY impl agent implementer" "$(rpready a0)"
rplane pv preview "$RP_PR"
rpnq --lane pv --node plan --status "done" --result pass --ref "$RP_TMP/posting.md"
rpn --lane pv --node review --status "done" --result pass --ref "$RP_TMP/posting.md"
check "a plan approval before a post step is no posting node" "DECIDE approve" "$(rpready pv)"
rp session automerge off >/dev/null
rplane ao pair "$RP_PR"
rpround ao pass
rpold ao
rp session afk off >/dev/null
rp engine tick --repo "$RP_REPO" --no-gh >/dev/null
check "AFK off: the question nobody saw is withdrawn, so the engine posts as before" "0" "$(rpl ao '[(.questions // [])[] | select(.answer == null)] | length')"

unset -f rpold
rp_end
