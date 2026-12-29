#!/usr/bin/env bash
# section-prconflictmore.sh -- sourced by run-tests.sh; do not run standalone.
# The conflict mark (section-prconflict.sh) of a lane with several pull requests, in the standup
# summary, with facts that cannot be read, and of merged and closed pull requests.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }
# shellcheck source=plugins/herdr-graph-engineering/tests/_prconflict.sh
. "$HERE/_prconflict.sh"

echo "== conflict mark: several pull requests, each with its own fact =="
pcx lane pr --repo "$PC_REPO" --lane one --add "$PC_TWO" >/dev/null 2>&1
pcx lane pr --repo "$PC_REPO" --lane one --add "$PC_FAR" >/dev/null 2>&1
pcpr "$PC_ONE" OPEN MERGEABLE h2 feat/one; pcpr "$PC_TWO" OPEN MERGEABLE t1; pcpr "$PC_FAR" OPEN CONFLICTING f1; pcread
check_eq "only the one that conflicts, in another repository" '[7]' "$(pcmarks)"
pcpr "$PC_TWO" OPEN CONFLICTING t1; pcpr "$PC_FAR" OPEN UNKNOWN f1; pcread
check_eq "two that conflict, one of them UNKNOWN since" '[2,7]' "$(pcmarks)"
check_eq "a mentioned pull request still has no head commit in the view" '1' "$(pcview '[.prs[] | select(.headRefOid)] | length')"

echo "== conflict mark: the standup summary =="
pcpr "$PC_ONE" OPEN CONFLICTING h2 feat/one; pcread
pcsum() { pcx lane standup summary --json --repo "$PC_REPO" | jq -c '[.still_going[].pr | {n, conflict}]'; }
check_eq "the pull request of a change that still goes" '[{"n":1,"conflict":true}]' "$(pcsum)"

echo "== conflict mark: the schema =="
pcview '.prs[]' >"$PC_TMP/v.jsonl"
check_eq "each pull request of the view is valid" "" "$(jq -r --slurpfile s "$PLUGIN/references/view.schema.json" --arg def pullRequest -f "$PLUGIN/tests/view-schema.jq" "$PC_TMP/v.jsonl" 2>&1)"
check_eq "the schema names the field of a pull request" 'boolean' "$(jq -r '."$defs".pullRequest.properties.conflict.type' "$PLUGIN/references/view.schema.json")"
check_eq "and of a pull request of the standup" 'boolean' "$(jq -r '."$defs".standupPr.properties.conflict.type' "$PLUGIN/references/view.schema.json")"

echo "== conflict mark: facts that cannot be read, a merged and a closed pull request =="
pcview '.flow.post.pr | select(.conflict != true)' >"$PC_TMP/v.jsonl"
check_eq "the lane flow has the field" "" "$(cat "$PC_TMP/v.jsonl")"
jq '.stale_since = "2026-01-01T00:00:00Z" | .error = "network"' "$PC_DIR/gh-facts.json" >"$PC_TMP/c" && mv "$PC_TMP/c" "$PC_DIR/gh-facts.json"
pcx engine tick --repo "$PC_REPO" >/dev/null 2>&1
check "the facts are unknown now" "stale" "$(pcview '.prs[] | select(.number == 1) | .error')"
check_eq "a known conflict stays until GitHub answers: no change to and fro" '[1,2,7]' "$(pcmarks)"
pcpr "$PC_TWO" CLOSED CONFLICTING t1; pcpr "$PC_FAR" MERGED UNKNOWN f1; pcread
check_eq "closed and merged ones have no mark" '[1]' "$(pcmarks)"
pcpr "$PC_ONE" MERGED UNKNOWN h2 feat/one; pcread
check_eq "nor the lane's own one once it is merged" '[]' "$(pcmarks)"
check_eq "nor in the standup" '[]' "$(pcsum | jq -c '[.[] | select(.conflict == true)]')"
check_eq "no call to GitHub but the query of each cycle" "0" "$(grep -vc '^api -i graphql' "$PC_TMP/gh/gh.log")"

rm -rf "${PC_TMP:?}"
