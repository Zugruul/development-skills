#!/usr/bin/env bash
# section-prstatus.sh -- sourced by run-tests.sh; do not run standalone.
# The merge status of a pull request (src/prconflict.sh pr_status): ready, blocked, draft, merged, closed
# or null (not known), from the facts that the fetcher reads already. The view and the standup summary
# give it; a front end only picks a colour for it.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }
# shellcheck source=plugins/herdr-graph-engineering/tests/_prconflict.sh
. "$HERE/_prconflict.sh"
pcstatus() { pcview '[.prs[] | {key: "\(.number)", value: .merge_status}] | from_entries' | jq -cS .; }
# psq PR-JSON [OLD]: pr_status of a pull request; with OLD (null: no cached entry), status_next against it
psq() {
    # shellcheck source=plugins/herdr-graph-engineering/scripts/src/prconflict.sh
    (. "$PLUGIN/scripts/src/prconflict.sh" && jq -nc --argjson p "$1" --argjson o "${2:-null}" --arg n "$#" "$PR_CONFLICT_JQ"' $p | if $n == "1" then pr_status else status_next($o) end')
}
# the JSON stands in variables: bash 3.2 expands the braces of a quoted string inside "$(...)"
# psok MORE [OLD]: psq of an open, ready, mergeable pull request with the facts MORE
psok() {
    local p
    p="$(jq -nc --argjson m "$1" '{state: "OPEN", isDraft: false, mergeable: "MERGEABLE", headRefOid: "h1"} + $m')"
    shift
    psq "$p" "$@"
}
WAS='{"state":"OPEN","isDraft":false,"mergeable":"MERGEABLE","headRefOid":"h1","merge_status":"ready"}'

echo "== merge status: the rule =="
check_eq "open, ready and mergeable, no check, no review rule" '"ready"' "$(psok '{}')"
J='{"reviewDecision":"APPROVED","checkState":"SUCCESS","checks":[{"status":"COMPLETED","conclusion":"SKIPPED"},{"status":"COMPLETED","conclusion":"NEUTRAL"},{"context":"x","state":"SUCCESS"}]}'
check_eq "approved, every check passed, skipped or neutral" '"ready"' "$(psok "$J")"
for w in FAILURE ERROR PENDING EXPECTED; do
    J='{"checkState":"'$w'"}'
    check_eq "the checks are $w" '"blocked"' "$(psok "$J")"
done
J='{"checks":[{"status":"IN_PROGRESS","conclusion":null}]}'
check_eq "one check runs, no rollup" '"blocked"' "$(psok "$J")"
J='{"checks":[{"status":"COMPLETED","conclusion":"FAILURE"}]}'
check_eq "one check failed, no rollup" '"blocked"' "$(psok "$J")"
for w in REVIEW_REQUIRED CHANGES_REQUESTED; do
    J='{"reviewDecision":"'$w'"}'
    check_eq "the review is $w" '"blocked"' "$(psok "$J")"
done
J='{"mergeable":"CONFLICTING"}'
check_eq "a merge conflict" '"blocked"' "$(psok "$J")"
J='{"isDraft":true,"mergeable":"CONFLICTING","checkState":"FAILURE"}'
check_eq "a draft is a draft, also with a conflict and failed checks" '"draft"' "$(psok "$J")"
J='{"state":"MERGED","isDraft":true}'
check_eq "merged wins over draft" '"merged"' "$(psok "$J")"
J='{"state":"CLOSED","isDraft":true}'
check_eq "closed" '"closed"' "$(psok "$J")"
for J in '{}' '{"state":"UNKNOWN"}' '{"state":"OPEN"}' '{"state":"OPEN","isDraft":false}' '{"state":"OPEN","isDraft":false,"mergeable":"UNKNOWN"}'; do
    check_eq "not known: $J" 'null' "$(psq "$J")"
done

echo "== merge status: GitHub works out mergeable again after each push to the base =="
J='{"mergeable":"UNKNOWN"}'
check_eq "a first read, no cached entry: not known" 'null' "$(psok "$J" null)"
check_eq "ready stays for the same head" '"ready"' "$(psok "$J" "$WAS")"
J='{"mergeable":"UNKNOWN","headRefOid":"h2"}'
check_eq "but not for a new head" 'null' "$(psok "$J" "$WAS")"
J='{"mergeable":"UNKNOWN","checkState":"FAILURE"}'
check_eq "and not when a check fails now" '"blocked"' "$(psok "$J" "$WAS")"
J='{"mergeable":"UNKNOWN","merge_status":"blocked"}'
O='{"state":"OPEN","headRefOid":"h1","merge_status":"blocked"}'
check_eq "an old blocked is no answer" 'null' "$(psok "$J" "$O")"

echo "== merge status: the view, for the lane's own and its other pull requests =="
pcx lane pr --repo "$PC_REPO" --lane one --add "$PC_TWO" >/dev/null 2>&1
pcx lane pr --repo "$PC_REPO" --lane one --add "$PC_FAR" >/dev/null 2>&1
# pcmore URL JSON: more facts of the pull request that pcpr made
pcmore() { jq -c --arg u "$1" --argjson j "$2" '.[$u] += $j' "$PC_TMP/gh/gh.json" >"$PC_TMP/g" && mv "$PC_TMP/g" "$PC_TMP/gh/gh.json"; }
pcpr "$PC_ONE" OPEN MERGEABLE h1 feat/one; pcpr "$PC_TWO" OPEN MERGEABLE t1; pcpr "$PC_FAR" OPEN MERGEABLE f1
pcmore "$PC_TWO" '{"statusCheckRollup": [{"name": "ci", "status": "COMPLETED", "conclusion": "FAILURE"}], "checkState": "FAILURE"}'
# made now: the standup files no merge before the day its change started
J='{"createdAt":"'"$(date -u +%Y-%m-%dT%H:%M:%SZ)"'"}'; pcmore "$PC_ONE" "$J"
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
J='{"mergedAt":"'"$(date -u +%Y-%m-%dT%H:%M:%SZ)"'"}'
pcpr "$PC_ONE" MERGED UNKNOWN h1 feat/one; pcmore "$PC_ONE" "$J"; pcread
check_eq "a merged one, going or done" '["merged"]' "$(pssum '[.still_going[].pr, .days[].done[].pr | objects | .merge_status] | unique')"
check_eq "no call to GitHub but the query of each cycle" "0" "$(grep -vc '^api -i graphql' "$PC_TMP/gh/gh.log")"

rm -rf "${PC_TMP:?}"
