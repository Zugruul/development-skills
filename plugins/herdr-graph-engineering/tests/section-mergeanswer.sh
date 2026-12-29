#!/usr/bin/env bash
# section-mergeanswer.sh -- sourced by run-tests.sh; do not run standalone.
# The merge question of a lane that is DONE at its open pull request: a plain "merge it" of the user
# merges it (merge.sh run --words), another answer keeps the lane, AFK never answers it. A merged or closed
# pull request is final.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

# shellcheck source=plugins/herdr-graph-engineering/tests/_mergeword.sh
. "$HERE/_mergeword.sh"

mwlane ans 10
mwlane keep 11
mwlane shut 12
mwtick >/dev/null
# the merge question of an older release: its answer still counts
for l in ans keep shut; do yq -i '.questions = [{"id": 1, "kind": "merge", "text": "Merge it?", "at": "2026-01-01T00:00:00Z", "asked_at": null, "answer": null, "options": ["Merge it", "Keep it open"]}]' "$MW_DIR/$l.yaml"; done

echo "== mergeanswer: only the user answers it, with AFK on too =="
mw session afk on >/dev/null 2>&1
id="$(mwl ans '.questions[] | select(.kind == "merge") | .id')"
check "an answer of the orchestrator" "the merge follows auto-merge; recorded as ready to merge" "$(mw lane answer --repo "$MW_REPO" --lane ans --id "$id" --by orchestrator --text "Merge it" 2>&1)"
mw session afk off >/dev/null 2>&1
check "the question stays open" "1" "$(mwq ans merge)"

echo "== mergeanswer: the answer to the question merges; another answer keeps the lane =="
id="$(mwl keep '.questions[] | select(.kind == "merge") | .id')"
check "not a plain yes: kept" "KEPT keep" "$(mw lane answer --repo "$MW_REPO" --lane keep --id "$id" --text "merge it after the demo" 2>&1)"
check "nothing merges" "done draft" "$(mwl keep '.state + " " + .definition.pr')"
mwtick >/dev/null
check "it is not asked again" "0" "$(mwq keep merge)"
check "it shows as done, still there" "done" "$(mwv keep .section)"
: >"$MW_TMP/gh.log"
id="$(mwl ans '.questions[] | select(.kind == "merge") | .id')"
out="$(mw lane answer --repo "$MW_REPO" --lane ans --id "$id" --text "Merge it" 2>&1)"
check "the answer merges" "MERGED ans https://github.com/o/r/pull/10" "$out"
check "one merge call" "1" "$(grep -c "^pr merge .*/10 " "$MW_TMP/gh.log")"
check "the question has the answer" "Merge it user" "$(mwl ans '.questions[] | select(.kind == "merge") | .answer + " " + .answered_by')"

echo "== mergeanswer: a closed or merged pull request is never merged again =="
mwpr shut 12 CLOSED MERGEABLE
check "closed: refused" "the pull request is CLOSED: that is final" "$(mwword shut)"
yq -i '.facts.pr.state = "CLOSED"' "$MW_DIR/shut.yaml"
mwn node --repo "$MW_REPO" --lane shut --node impl --status running
mwtick >/dev/null
check "closed: a new run opens the lane again, the merge stays refused" "working draft" "$(mwl shut '.state + " " + .definition.pr')"
check "closed: the merge question is over" "0" "$(mwq shut merge)"
mwpr keep 11 MERGED MERGEABLE
check "merged: refused" "the pull request is MERGED" "$(mwword keep)"
check "merged: the lane is as it was" "done draft" "$(mwl keep '.state + " " + .definition.pr')"

mw_end
