#!/usr/bin/env bash
# section-prconflict.sh -- sourced by run-tests.sh; do not run standalone.
# The conflict mark of a pull request: the fetcher's cache keeps one fact, "conflict" (src/gh.sh
# CONFLICT_JQ). GitHub's UNKNOWN never clears a known conflict of the same head commit, and never makes
# one. The view (prs, flow.post.pr), the standup summary and status.sh --text read that fact.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }
# shellcheck source=plugins/herdr-graph-engineering/tests/_prconflict.sh
. "$HERE/_prconflict.sh"

echo "== conflict mark: no conflict, and a state that GitHub does not know yet =="
pcpr "$PC_ONE" OPEN UNKNOWN h1 feat/one; pcread
check_eq "UNKNOWN with no known conflict: no conflict, no guess" 'false' "$(pccache '.prs["1"].conflict')"
check_eq "the view says no" '[false,false]' "$(pcview '[.prs[0].conflict, .flow.post.pr.conflict]')"
pcpr "$PC_ONE" OPEN MERGEABLE h1 feat/one; pcread
check_eq "mergeable: no conflict" '[]' "$(pcmarks)"
check_eq "the text has no mark" 'pr: #1 ' "$(pctext)"

echo "== conflict mark: a conflict stays until GitHub answers =="
pcpr "$PC_ONE" OPEN CONFLICTING h1 feat/one; pcread
check_eq "the view marks the pull request" '[1]' "$(pcmarks)"
check_eq "and the pull request of the lane flow" 'true' "$(pcview '.flow.post.pr.conflict')"
check_eq "status.sh --text shows it after the number" 'pr: #1* ' "$(pctext)"
check "the words of the lane stay" "PR #1 conflicts with main" "$(pcview '.attention')"
pcpr "$PC_ONE" OPEN UNKNOWN h1 feat/one; pcread
check_eq "UNKNOWN, the same head: the mark stays" '[1]' "$(pcmarks)"
check_eq "GitHub's own word stays as it is" '"UNKNOWN"' "$(pccache '.prs["1"].mergeable')"
pcread
check_eq "UNKNOWN again: it still stays" '[1]' "$(pcmarks)"
# shellcheck source=/dev/null
(cd "$PC_REPO" && . "$PLUGIN/scripts/src/common.sh" && . "$PLUGIN/scripts/src/gh.sh" && gh_cache_patch "$PC_REPO" "$PC_ONE" '{"mergeable": "UNKNOWN", "headRefOid": "h1"}') >/dev/null 2>&1
check_eq "a fresh read of merge.sh keeps it too" 'true' "$(pccache '.prs["1"].conflict')"
pcpr "$PC_ONE" OPEN UNKNOWN h2 feat/one; pcread
check_eq "UNKNOWN with a new head: no mark" '[]' "$(pcmarks)"
pcpr "$PC_ONE" OPEN CONFLICTING h2 feat/one; pcread
pcpr "$PC_ONE" OPEN MERGEABLE h2 feat/one; pcread
check_eq "solved: gone at the next read" '[]' "$(pcmarks)"

rm -rf "${PC_TMP:?}"
