#!/usr/bin/env bash
# section-definition2.sh -- sourced by run-tests.sh; do not run standalone.
# shellcheck disable=SC2016  # literal backticks of the settings table
# The definition of done, complete (plan F.4-F.7; the reviewed plan's G.9, G.10): bot approval read
# from the own PR's reviews (only the bot's verified account; the latest deciding review decides),
# ready before bots, the session level, a team pr: ready only with auto-merge on, reapply by the
# user only, and the definition-of-lane-done skill. test_definition_levels, test_definition_reapply,
# test_done_skill_points.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

B_TMP="$(mktemp -d)"
B_REPO="$B_TMP/repo"
export GIT_CONFIG_GLOBAL=/dev/null GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
git init -q -b main "$B_REPO" && git -C "$B_REPO" commit -q --allow-empty -m init
B_DIR="$B_REPO/.git/herdr-graph"
B_PATH="$FIX/stub-herdr:$FIX/stub-gh:$PATH"
bd() { local s="$1"; shift; (cd "$B_REPO" && unset HERDR_PANE_ID HERDR_GRAPH_IN_TICK && export XDG_CONFIG_HOME="$B_TMP/config" PATH="$FIX/stub-herdr:$FIX/stub-gh:$PATH" GRAPH_GH="$FIX/stub-gh/gh" HERDR_STUB_DIR="$B_TMP" GH_STUB_DIR="$B_TMP" NO_COLOR=1 && gh_run "$s" "$@"); }
bl() { yq -r "$2" "$B_DIR/$1.yaml"; }
printf '{}' >"$B_TMP/state.json"
bdef() { printf '%s\n' "$2" >"$B_TMP/$1.yaml"; echo "$B_TMP/$1.yaml"; }
BOT="$(bdef bot '- pr: ready
- bot-approved: {bot: rabbit}')"
bpr() { # lane number draft: the lane's own PR at its branch head
    jq -cn --arg b "feat/$1" --argjson n "$2" --argjson d "$3" --arg h "$(git -C "$B_TMP/wt-$1" rev-parse HEAD)" \
        '{("https://github.com/o/r/pull/\($n)"): {number: $n, url: "https://github.com/o/r/pull/\($n)", state: "OPEN", isDraft: $d, isCrossRepository: false, headRefName: $b, headRefOid: $h, baseRefName: "main", reviewDecision: "", mergeable: "MERGEABLE", statusCheckRollup: [], createdAt: "2999-01-01T00:00:00Z"}}' >"$B_TMP/gh.json"
}
brev() { printf '%s' "$2" >"$B_TMP/reviews-$1.json"; }
rv() { # login type state commit id time
    jq -cn --arg l "$1" --arg t "$2" --arg s "$3" --arg c "$4" --argjson i "$5" --arg at "2026-01-01T00:00:0$5Z" '{id: $i, user: {login: $l, type: $t}, state: $s, commit_id: $c, submitted_at: $at}'; }
blane() { # lane number definition
    bd lane new --repo "$B_REPO" --lane "$1" --pattern solo --idea x --gate true --branch "feat/$1" --definition "$3" >/dev/null
    git -C "$B_REPO" worktree add -q -b "feat/$1" "$B_TMP/wt-$1" main
    git -C "$B_TMP/wt-$1" commit -q --allow-empty -m "fix: $1"
    bd lane set --repo "$B_REPO" --lane "$1" --key pr --value "https://github.com/o/r/pull/$2" >/dev/null
    for n in impl tests review; do bd lane node --repo "$B_REPO" --lane "$1" --node "$n" --status "done" --result pass >/dev/null 2>&1; done
}
bwhy() { bd engine tick --repo "$B_REPO" >/dev/null 2>&1; bd engine why --repo "$B_REPO" --lane "$1"; }

echo "== definition: G.10 ready before bots =="
blane rb 5 "$BOT"
bpr rb 5 true
: >"$B_TMP/gh.log"
bd engine tick --repo "$B_REPO" >/dev/null 2>&1
check "gates passed: the engine marks the draft ready first" "pr ready https://github.com/o/r/pull/5" "$(cat "$B_TMP/gh.log")"
check "once" "1" "$(grep -c 'pr ready' "$B_TMP/gh.log")"
check "the bot's reviews of the own PR are read, in the batched query" "reviews(last: 30)" "$(cat "$B_TMP/gh.log")"
check_absent "not one REST read per pull request" "pulls/5/reviews" "$(cat "$B_TMP/gh.log")"
check "no review yet: not done, the bot waits" "bot rabbit: WAIT" "$(bwhy rb)"
H="$(git -C "$B_TMP/wt-rb" rev-parse HEAD)"

echo "== definition: G.9 bot approval =="
brev 5 "[$(rv 'rabbit[bot]' Bot APPROVED "$H" 1)]"
bd engine tick --repo "$B_REPO" >/dev/null 2>&1
check "a Bot-type approval on the head: MET, the lane is done" "done" "$(bl rb .state)"
blane b2 6 "$BOT"; bpr b2 6 false; H="$(git -C "$B_TMP/wt-b2" rev-parse HEAD)"
brev 6 "[$(rv 'rabbit[bot]' Bot APPROVED "$H" 1), $(rv 'rabbit[bot]' Bot CHANGES_REQUESTED "$H" 2)]"
check "approved, then changes requested: NO" "bot rabbit: NO" "$(bwhy b2)"
brev 6 "[$(rv 'rabbit[bot]' Bot CHANGES_REQUESTED "$H" 1), $(rv 'rabbit[bot]' Bot APPROVED "$H" 2)]"
check "changes requested, then approved: MET" "done" "$(bwhy b2 >/dev/null; bl b2 .state)"
blane b3 7 "$BOT"; bpr b3 7 false; H="$(git -C "$B_TMP/wt-b3" rev-parse HEAD)"
brev 7 "[$(rv 'rabbit[bot]' Bot COMMENTED "$H" 1)]"
check "only a comment: WAIT" "bot rabbit: WAIT" "$(bwhy b3)"
brev 7 "[$(rv 'rabbit[bot]' User APPROVED "$H" 1)]"
check "a user account named like the bot is ignored" "bot rabbit: WAIT" "$(bwhy b3)"
brev 7 "[$(rv 'rabbit[bot]' Bot APPROVED "$H" 1), $(rv 'rabbit[bot]' Bot DISMISSED "$H" 2)]"
check "a dismissed approval: WAIT, the older one never counts again" "bot rabbit: WAIT" "$(bwhy b3)"
touch "$B_TMP/reviews-fail"
check "an API error: the facts are stale, unknown, nothing moves" "GitHub facts stale since" "$(bwhy b3)"
rm -f "$B_TMP/reviews-fail"
git -C "$B_TMP/wt-b3" commit -q --allow-empty -m "fix: more"; echo c >"$B_TMP/wt-b3/c"; git -C "$B_TMP/wt-b3" add c; git -C "$B_TMP/wt-b3" commit -qm "fix: c"
bpr b3 7 false
brev 7 "[$(rv 'rabbit[bot]' Bot APPROVED "$H" 1)]"
check "an approval of an older commit with a changed diff: WAIT" "bot rabbit: WAIT" "$(bwhy b3)"
brev 7 "[$(rv 'rabbit[bot]' Bot APPROVED "$H" 1), $(rv 'rabbit[bot]' Bot DISMISSED "$H" 2), $(rv 'rabbit[bot]' Bot APPROVED "$(git -C "$B_TMP/wt-b3" rev-parse HEAD)" 3)]"
check "approved, dismissed, approved again on the head: MET" "done" "$(bwhy b3 >/dev/null; bl b3 .state)"

echo "== definition: engine.sh facts --refresh acts (ready), a plain tick does not =="
bdx() { local s="$1"; shift; (cd "$B_REPO" && env -u HERDR_PANE_ID -u HERDR_GRAPH_IN_TICK XDG_CONFIG_HOME="$B_TMP/config" PATH="$B_PATH" \
    GRAPH_GH="$FIX/stub-gh/gh" HERDR_STUB_DIR="$B_TMP" GH_STUB_DIR="$B_TMP" NO_COLOR=1 bash "$PLUGIN/scripts/$s.sh" "$@"); }
bstale() { jq '.fetched_at = null' "$B_DIR/gh-facts.json" >"$B_DIR/gh-facts.tmp" && mv "$B_DIR/gh-facts.tmp" "$B_DIR/gh-facts.json"; }
blane fr 9 "$(bdef ready '- pr: ready')"
bpr fr 9 true
bstale; bdx ghfacts fetch --repo "$B_REPO" >/dev/null 2>&1
: >"$B_TMP/gh.log"
bdx engine tick --repo "$B_REPO" >/dev/null 2>&1
check_absent "a plain tick reads the cache and never marks ready" "pr ready" "$(cat "$B_TMP/gh.log")"
bstale
out="$(bdx engine facts --refresh --repo "$B_REPO" 2>&1)"
check "facts --refresh fetches" "FETCHED" "$out"
check "and its tick acts: gh pr ready" "pr ready https://github.com/o/r/pull/9" "$(cat "$B_TMP/gh.log")"
unset -f bdx bstale

echo "== definition: test_definition_levels (F.1, F.6) =="
bd "done" set --level session --file "$(bdef sess '- pr: draft')" >/dev/null
bd lane new --repo "$B_REPO" --lane lv --pattern solo --idea x --gate true >/dev/null
check "the session level is copied at lane start" "session draft" "$(bl lv '.definition_from + " " + .definition.pr')"
bd "done" clear --level session >/dev/null
check "the session's end does not change the running lane" "draft" "$(bl lv .definition.pr)"
bd "done" set --level repo --file "$(bdef rp '- pr: merged')" >/dev/null
bd "done" set --level session --file "$(bdef sess2 '- pr: ready')" >/dev/null
bd lane new --repo "$B_REPO" --lane lv2 --pattern solo --idea x --gate true >/dev/null
check "session over repo" "session ready" "$(bl lv2 '.definition_from + " " + .definition.pr')"
bd "done" clear --level session >/dev/null; bd "done" clear --level repo >/dev/null
mkdir -p "$B_REPO/.herdr-graph"; cp "$BOT" "$B_REPO/.herdr-graph/done.yaml"
blane tm 8 ""; bpr tm 8 true
: >"$B_TMP/gh.log"
check "a team pr: ready with auto-merge off: waits for the user" "mark ready: waits for the user" "$(bwhy tm)"
check_absent "no pr ready" "pr ready" "$(cat "$B_TMP/gh.log")"
bd session automerge on --repo "$B_REPO" --lane tm >/dev/null
bd engine tick --repo "$B_REPO" >/dev/null 2>&1
check "with auto-merge on: gh pr ready once" "pr ready https://github.com/o/r/pull/8" "$(cat "$B_TMP/gh.log")"
rm -f "$B_REPO/.herdr-graph/done.yaml"

echo "== definition: test_definition_reapply (F.7) =="
FULL="$(bdef full '- pr: merged
- adversarial-review-clean: {rounds: 2, kind: other}
- custom: {text: "it runs", before-merge: false}')"
bd lane new --repo "$B_REPO" --lane ra --pattern solo --idea x --gate true --definition "$(bdef one '- pr: merged
- adversarial-review-clean: {rounds: 1, kind: other}
- custom: {text: "old check", before-merge: false}')" >/dev/null
bd lane node --repo "$B_REPO" --lane ra --node done-review --status running --agent codex-ra --kind codex >/dev/null 2>&1
bd lane node --repo "$B_REPO" --lane ra --node done-review --status "done" --result pass >/dev/null 2>&1
bd lane done-extra --repo "$B_REPO" --lane ra --met 1 >/dev/null
check "with no words of the user: refused" "NO WORDS" "$(bd "done" reapply --repo "$B_REPO" --lane ra --file "$FULL" 2>&1)"
out="$(bd "done" reapply --repo "$B_REPO" --lane ra --file "$FULL" --words "use the full definition" 2>&1)"
check "reapply by the user" "REAPPLIED ra" "$out"
check "the done-review result is cleared, to run again" "waiting" "$(bl ra '.nodes."done-review".status')"
check "with the new rounds" "2" "$(bl ra '.graph."done-review".retry.max')"
check "the new custom is unmet, with a new id" "it runs false" "$(bl ra '[.done_extra[] | select(.from == "definition" and (.dropped // false | not)) | "\(.text) \(.met)"] | join(",")')"
check_absent "the old met flag does not attach" "old check true" "$(bl ra '[.done_extra[] | select(.dropped // false | not) | "\(.text) \(.met)"] | join(",")')"
check "a history line" "definition reapplied" "$(bl ra '.history | join("\n")')"
bd session afk on >/dev/null 2>&1
check "under AFK with no words: refused" "NO WORDS" "$(bd "done" reapply --repo "$B_REPO" --lane ra --file "$FULL" 2>&1)"
bd session afk off >/dev/null 2>&1
check "refused from the engine" "REFUSED" "$(HERDR_GRAPH_IN_TICK=1 bash -c "cd '$B_REPO' && XDG_CONFIG_HOME='$B_TMP/config' bash '$PLUGIN/scripts/done.sh' reapply --repo '$B_REPO' --lane ra --file '$FULL'" 2>&1)"
check "refused for a merged or done lane" "REFUSED" "$(bd "done" reapply --repo "$B_REPO" --lane rb --file "$FULL" --words "use it" 2>&1)"

echo "== definition: test_done_skill_points (F.4) =="
SK="$PLUGIN/skills/definition-of-lane-done/SKILL.md"
check "the skill exists" "name: definition-of-lane-done" "$(cat "$SK" 2>/dev/null)"
check "its description names the review bot phrase" "'require the review bot'" "$(grep '^description:' "$SK" 2>/dev/null)"
check "it asks For what, with This session" "This session" "$(cat "$SK" 2>/dev/null)"
check "it ends with done.sh set --level" 'done.sh" set --level' "$(cat "$SK" 2>/dev/null)"
check "it points to the done row of the settings skill" "the \`done\` row" "$(cat "$SK" 2>/dev/null)"
check_absent "it holds no level order (written once, in the settings skill)" "lane > session > repo" "$(cat "$SK" 2>/dev/null)"
check "the settings skill's done row holds the levels" "lane, session, repository, team, user" "$(grep '^| `done` |' "$PLUGIN/skills/settings/SKILL.md")"

for w in "$B_TMP"/wt-*; do git -C "$B_REPO" worktree remove --force "$w" 2>/dev/null; done
rm -rf "$B_TMP"
unset GIT_CONFIG_GLOBAL GIT_AUTHOR_NAME GIT_AUTHOR_EMAIL GIT_COMMITTER_NAME GIT_COMMITTER_EMAIL
unset -f bd bl bdef bpr brev rv blane bwhy
