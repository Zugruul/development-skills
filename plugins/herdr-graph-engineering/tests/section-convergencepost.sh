#!/usr/bin/env bash
# section-convergencepost.sh -- sourced by run-tests.sh; do not run standalone.
# post-check.sh and the convergence summary format (references/review-summary.md): a summary whose
# count line says 0 blocking needs no "Prompt for AI Agents" block, one with a blocking finding still
# does, and the verdicts of a later round (fixed, partly fixed, not fixed, conceded, disputed) are
# verdict words: alone they are no reply text. Stub gh; each check stops at a BAD line or an
# approval, so nothing is recorded. A section of its own: section-reviewposts.sh is near its time limit.
# the jq programs passed to cpapi name jq variables: single quotes on purpose
# shellcheck disable=SC2016
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

CP_TMP="$(mktemp -d)"
CP_REPO="$CP_TMP/repo"
git init -q -b main "$CP_REPO" && git -C "$CP_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
git -C "$CP_REPO" branch feat/cp
CP_HEAD="$(git -C "$CP_REPO" rev-parse feat/cp)"
CP_DIR="$CP_REPO/.git/herdr-graph"
CP_STATE_OLD="$XDG_STATE_HOME"; export XDG_STATE_HOME="$CP_TMP/state" XDG_CONFIG_HOME="$CP_TMP/config"
CP_PR="https://github.com/o/r/pull/5"
cp_() { local s="$1"; shift; (cd "$CP_REPO" && env -u HERDR_GRAPH_IN_TICK HERDR_GRAPH_GH_PER_MIN=0 PATH="$FIX/stub-herdr:$FIX/stub-gh:$PATH" HERDR_STUB_DIR="$CP_TMP" GH_STUB_DIR="$CP_TMP" GRAPH_GH="$FIX/stub-gh/gh" HERDR_ENV=1 HERDR_PANE_ID=w1:p1 NO_COLOR=1 bash "$PLUGIN/scripts/$s.sh" "$@" 2>&1); }
cpn() { cp_ lane node --repo "$CP_REPO" "$@" >/dev/null; }
printf '%s' '{"tabs":{}}' >"$CP_TMP/state.json"
printf '{"%s": {"url": "%s", "state": "OPEN", "isDraft": true, "headRefOid": "%s"}}' "$CP_PR" "$CP_PR" "$CP_HEAD" >"$CP_TMP/gh.json"
printf '## Review: x\n\n**1 finding (1 blocking, 0 non-blocking):** 0 critical, 1 major (blocking); 0 minor (non-blocking).\n\n<details>\n<summary>🤖 Prompt for AI Agents (all findings)</summary>\n\n```\nYou are fixing review findings on pull request #5.\n```\n\n</details>\n' >"$CP_TMP/summary.md"
cp_ session set --key pane --value w1:p1 >/dev/null

# a pair lane whose round 1 asked for changes, its post step running
cp_ lane new --repo "$CP_REPO" --lane pc --pattern pair --idea x --gate true --branch feat/cp >/dev/null
cp_ lane set --repo "$CP_REPO" --lane pc --key pr --value "$CP_PR" >/dev/null
cpn --lane pc --node impl --status "done" --result pass
cpn --lane pc --node tests --status "done" --result pass
cpn --lane pc --node review --status "done" --result changes --ref "$CP_TMP/posting.md"
cpn --lane pc --node review-post --status running --agent claude-pc-review-post

# the round's posting file (references/review-brief.md, draft format): one finding and one reply
cat >"$CP_TMP/posting.md" <<EOF
# Draft: codex-pc-review - $CP_PR

Reviewed at $CP_HEAD. Tests: not run: none needed.

## Replies
### $CP_PR#discussion_r3
Verdict: already fixed
The fix holds: a.sh:4 quotes the path now.

## Findings
### Unquoted path breaks the copy
- Pull request that should change: $CP_PR
- Where: \`a.sh\`, lines 3-4 (in the pull request's diff: yes)
- Severity: major - Category: bug
- Verified by: ran it with a space in the path
**🟠 Major: Unquoted path breaks the copy.** A path with a space splits.

Fix: quote "\$src" in a.sh:3-4 and add a test with a space.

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
R1='The fix holds: a.sh:4 quotes the path now.'
# cpapi STATE BODY: the review 99 at the reviewed head, its inline comment 11 and the reply 7
cpapi() {
    local all
    all="$(jq -n --arg s "$1" --arg b "$2" --arg pr "$CP_PR" --arg h "$CP_HEAD" --arg old "$OLD" --arg new "$NEW" --arg b1 "$B1" --arg r1 "$R1" '
        def me: {login: "me"};
        [{id: 3, user: {login: "bot"}, path: "a.sh", line: 4, body: "quote it", created_at: $old, pull_request_review_id: 1, html_url: ($pr + "#discussion_r3")},
         {id: 11, user: me, path: "a.sh", start_line: 3, line: 4, body: $b1, created_at: $new, pull_request_review_id: 99, html_url: ($pr + "#discussion_r11")},
         {id: 7, user: me, path: "a.sh", line: 4, body: $r1, in_reply_to_id: 3, created_at: $new, pull_request_review_id: 100, html_url: ($pr + "#discussion_r7")}] as $comments
        | [{id: 1, user: {login: "bot"}, state: "COMMENTED", commit_id: "abc", submitted_at: $old},
           {id: 99, user: me, state: $s, commit_id: $h, submitted_at: $new},
           {id: 100, user: me, state: "COMMENTED", commit_id: $h, submitted_at: $new}] as $reviews
        | {api: {"repos/o/r/pulls/5/reviews/99": {id: 99, state: $s, commit_id: $h, body: $b, user: me, html_url: ($pr + "#pullrequestreview-99")},
                 "repos/o/r/pulls/5/comments": {pages: [$comments]}},
           reviews: {pages: [$reviews]}}')"
    jq '.api' <<<"$all" >"$CP_TMP/gh-api.json"
    jq '.reviews' <<<"$all" >"$CP_TMP/reviews-5.json"
}
cpvar() { sed "$1" "$CP_TMP/posting.md" >"$CP_TMP/posting3.md" || { echo "FAIL cpvar: sed refused the script: $1"; fails=$((fails + 1)); }; }
cpcheck() { cp_ post-check --repo "$CP_REPO" --lane pc --node review-post --review 99 --summary "$1" --posting "$2" --reply 7; }

echo "== convergencepost: the base post holds =="
cpapi APPROVED "$(cat "$CP_TMP/summary.md")"
out="$(cpcheck "$CP_TMP/summary.md" "$CP_TMP/posting.md")"
check "the check runs to the review state" "POST BAD: review 99 is APPROVED, not COMMENTED" "$out"
for bad in "is not posted" "is not in the posting file" "has no text" "is not the"; do
    check_absent "the base posting file matches the comments: no \"$bad\"" "$bad" "$out"
done

echo "== convergencepost: the Prompt block is optional only with 0 blocking findings =="
printf '## Review: x, adversarial round 2\n\nRound 2/3 · Agents: implementer claude · reviewer codex · Scope: incremental since abc1234.\n\n**2 findings (0 blocking, 2 non-blocking):** 0 critical, 0 major (blocking); 2 minor (non-blocking).\n\n**Convergence:** clean · 1 fixed, 1 conceded, 0 still open, 0 disputed, 0 new regressions.\n' >"$CP_TMP/summarynb.md"
cpapi APPROVED "$(cat "$CP_TMP/summarynb.md")"
out="$(cpcheck "$CP_TMP/summarynb.md" "$CP_TMP/posting.md")"
check "a summary of 0 blocking findings: the check runs" "POST BAD: review 99 is APPROVED, not COMMENTED" "$out"
check_absent "a summary of 0 blocking findings needs no fix prompt" 'Prompt for AI Agents' "$out"
printf '## Review: x\n\n**2 findings (1 blocking, 1 non-blocking):** 0 critical, 1 major (blocking); 1 minor (non-blocking).\n' >"$CP_TMP/summaryb.md"
cpapi COMMENTED "$(cat "$CP_TMP/summaryb.md")"
check "a blocking finding still needs its fix prompt" 'POST BAD: the summary has no "Prompt for AI Agents" block' "$(cpcheck "$CP_TMP/summaryb.md" "$CP_TMP/posting.md")"

echo "== convergencepost: the verdicts of a later round are verdict words =="
cpapi APPROVED "$(cat "$CP_TMP/summary.md")"
for vw in fixed "partly fixed" "not fixed" conceded disputed; do
    cpvar "/^Verdict: /{s/.*/Verdict: $vw/;n;d;}"
    check "a reply of the verdict \"$vw\" alone is refused" "POST BAD: the reply to $CP_PR#discussion_r3 has no text" "$(cpcheck "$CP_TMP/summary.md" "$CP_TMP/posting3.md")"
done
cpvar 's/^Verdict: already fixed$/Verdict: conceded/'
out="$(cpcheck "$CP_TMP/summary.md" "$CP_TMP/posting3.md")"
check "a conceded verdict with its text: the check runs" "POST BAD: review 99 is APPROVED, not COMMENTED" "$out"
check_absent "a conceded verdict with its text is a reply" "has no text" "$out"
check_absent "nothing was recorded" "pullrequestreview" "$(yq -o=json "$CP_DIR/pc.yaml" | jq -r '.nodes["review-post"].posted // "" | tostring')"

stop_loops
export XDG_STATE_HOME="$CP_STATE_OLD"
rm -rf "${CP_TMP:?}"
unset -f cp_ cpn cpapi cpvar cpcheck
