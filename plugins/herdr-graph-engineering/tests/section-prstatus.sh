#!/usr/bin/env bash
# section-prstatus.sh -- sourced by run-tests.sh; do not run standalone.
# The merge status of a pull request (src/prconflict.sh pr_status): ready, blocked, draft, merged, closed
# or null (not known), from the facts that the fetcher reads already. The view and the standup summary
# give it; a front end only picks a colour for it.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }
# shellcheck source=plugins/herdr-graph-engineering/tests/_prconflict.sh
. "$HERE/_prconflict.sh"
pcstatus() { pcview '[.prs[] | {key: "\(.number)", value: .merge_status}] | from_entries' | jq -cS .; }
# psq PR-JSON [OLD]: pr_status of a pull request; with OLD, status_next against the cached entry
psq() {
    # shellcheck source=plugins/herdr-graph-engineering/scripts/src/prconflict.sh
    (. "$PLUGIN/scripts/src/prconflict.sh" && jq -nc --argjson p "$1" --argjson o "${2:-null}" "$PR_CONFLICT_JQ"' $p | if $o == null then pr_status else status_next($o) end')
}
OK='"state":"OPEN","isDraft":false,"mergeable":"MERGEABLE","headRefOid":"h1"'

echo "== merge status: the rule =="
check_eq "open, ready and mergeable, no check, no review rule" '"ready"' "$(psq "{$OK}")"
check_eq "approved, every check passed, skipped or neutral" '"ready"' "$(psq "{$OK,\"reviewDecision\":\"APPROVED\",\"checkState\":\"SUCCESS\",\"checks\":[{\"status\":\"COMPLETED\",\"conclusion\":\"SKIPPED\"},{\"status\":\"COMPLETED\",\"conclusion\":\"NEUTRAL\"},{\"context\":\"x\",\"state\":\"SUCCESS\"}]}")"
for w in FAILURE ERROR PENDING EXPECTED; do check_eq "the checks are $w" '"blocked"' "$(psq "{$OK,\"checkState\":\"$w\"}")"; done
check_eq "one check runs, no rollup" '"blocked"' "$(psq "{$OK,\"checks\":[{\"status\":\"IN_PROGRESS\",\"conclusion\":null}]}")"
check_eq "one check failed, no rollup" '"blocked"' "$(psq "{$OK,\"checks\":[{\"status\":\"COMPLETED\",\"conclusion\":\"FAILURE\"}]}")"
for w in REVIEW_REQUIRED CHANGES_REQUESTED; do check_eq "the review is $w" '"blocked"' "$(psq "{$OK,\"reviewDecision\":\"$w\"}")"; done
check_eq "a merge conflict" '"blocked"' "$(psq '{"state":"OPEN","isDraft":false,"mergeable":"CONFLICTING"}')"
check_eq "a draft is a draft, also with a conflict and failed checks" '"draft"' "$(psq '{"state":"OPEN","isDraft":true,"mergeable":"CONFLICTING","checkState":"FAILURE"}')"
check_eq "merged wins over draft" '"merged"' "$(psq '{"state":"MERGED","isDraft":true}')"
check_eq "closed" '"closed"' "$(psq '{"state":"CLOSED","isDraft":true}')"
for p in '{}' '{"state":"UNKNOWN"}' '{"state":"OPEN"}' '{"state":"OPEN","isDraft":false}' '{"state":"OPEN","isDraft":false,"mergeable":"UNKNOWN"}'; do check_eq "not known: $p" 'null' "$(psq "$p")"; done

echo "== merge status: GitHub works out mergeable again after each push to the base =="
U='"state":"OPEN","isDraft":false,"mergeable":"UNKNOWN"'
check_eq "ready stays for the same head" '"ready"' "$(psq "{$U,\"headRefOid\":\"h1\"}" "{$OK,\"merge_status\":\"ready\"}")"
check_eq "but not for a new head" 'null' "$(psq "{$U,\"headRefOid\":\"h2\"}" "{$OK,\"merge_status\":\"ready\"}")"
check_eq "and not when a check fails now" '"blocked"' "$(psq "{$U,\"headRefOid\":\"h1\",\"checkState\":\"FAILURE\"}" "{$OK,\"merge_status\":\"ready\"}")"
check_eq "an old blocked is no answer" 'null' "$(psq "{$U,\"headRefOid\":\"h1\",\"merge_status\":\"blocked\"}" '{"state":"OPEN","headRefOid":"h1","merge_status":"blocked"}')"

echo "== merge status: the view, for the lane's own and its other pull requests =="
pcx lane pr --repo "$PC_REPO" --lane one --add "$PC_TWO" >/dev/null 2>&1
pcx lane pr --repo "$PC_REPO" --lane one --add "$PC_FAR" >/dev/null 2>&1
# pcmore URL JSON: more facts of the pull request that pcpr made
pcmore() { jq -c --arg u "$1" --argjson j "$2" '.[$u] += $j' "$PC_TMP/gh/gh.json" >"$PC_TMP/g" && mv "$PC_TMP/g" "$PC_TMP/gh/gh.json"; }
pcpr "$PC_ONE" OPEN MERGEABLE h1 feat/one; pcpr "$PC_TWO" OPEN MERGEABLE t1; pcpr "$PC_FAR" OPEN MERGEABLE f1
pcmore "$PC_TWO" '{"statusCheckRollup": [{"name": "ci", "status": "COMPLETED", "conclusion": "FAILURE"}], "checkState": "FAILURE"}'
pcmore "$PC_FAR" '{"isDraft": true}'; pcread
check_eq "ready, failed checks, a draft of another repository" '{"1":"ready","2":"blocked","7":"draft"}' "$(pcstatus)"
pcpr "$PC_ONE" OPEN UNKNOWN h1 feat/one; pcpr "$PC_TWO" MERGED UNKNOWN t1; pcpr "$PC_FAR" CLOSED UNKNOWN f1; pcread
check_eq "ready stays while GitHub works it out; merged; closed" '{"1":"ready","2":"merged","7":"closed"}' "$(pcstatus)"
pcview '.prs[]' >"$PC_TMP/v.jsonl"
check_eq "each pull request of the view is valid" "" "$(jq -r --slurpfile s "$PLUGIN/references/view.schema.json" --arg def pullRequest -f "$PLUGIN/tests/view-schema.jq" "$PC_TMP/v.jsonl" 2>&1)"
check_eq "the schema has the words" '["blocked","closed","draft","merged","ready",null]' "$(jq -c '."$defs".mergeStatus.enum | sort_by(. == null, .)' "$PLUGIN/references/view.schema.json")"

echo "== merge status: the standup summary =="
pssum() { pcx lane standup summary --json --repo "$PC_REPO" | jq -c "$1"; }
check_eq "a change that still goes" '["ready"]' "$(pssum '[.still_going[].pr.merge_status]')"
pcpr "$PC_ONE" OPEN CONFLICTING h1 feat/one; pcread
check_eq "the same one with a conflict" '["blocked"]' "$(pssum '[.still_going[].pr.merge_status]')"
pcpr "$PC_ONE" MERGED UNKNOWN h1 feat/one; pcread
check_eq "a merged one, going or done" '["merged"]' "$(pssum '[.still_going[].pr, .days[].done[].pr | objects | .merge_status] | unique')"
check_eq "no call to GitHub but the query of each cycle" "0" "$(grep -vc '^api -i graphql' "$PC_TMP/gh/gh.log")"

rm -rf "${PC_TMP:?}"
