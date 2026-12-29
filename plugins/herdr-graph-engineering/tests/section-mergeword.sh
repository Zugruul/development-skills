#!/usr/bin/env bash
# section-mergeword.sh -- sourced by run-tests.sh; do not run standalone.
# A lane whose definition ends at its open pull request (a hotfix lane with merge=off) is DONE by
# itself, and the user says to merge it later: merge.sh run --words opens the lane again and makes every
# merge check. A new run of a node opens it again too; the merge question asks, and its answer merges.
# Never by an engine tick, a lane agent or under AFK; a merged or closed pull request is final.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

# shellcheck source=plugins/herdr-graph-engineering/tests/_mergeword.sh
. "$HERE/_mergeword.sh"

echo "== mergeword: a lane done at its open pull request asks for the merge, and auto-close keeps it =="
mw session autoclose on --repo "$MW_REPO" >/dev/null 2>&1
mw session automerge on --repo "$MW_REPO" >/dev/null 2>&1
mwlane inc 9 release
: >"$MW_TMP/gh.log"
out="$(mwtick)"
check "it is done by itself" "done" "$(mwl inc .state)"
check "the tick says what it waits for" "WAIT inc PR #9 is ready to merge" "$out"
check "no merge question, no close question" "0 0" "$(mwq inc merge) $(mwq inc close)"
check_eq "one line of the digest says it" 1 "$(mw decide list --json | jq '[.[] | select(.class == "ready-to-merge" and .lane == "inc")] | length')"
check "it stands under DONE: it waits for nobody" "done" "$(mwv inc .section)"
check "its next step is the merge" "your merge" "$(mwv inc .next_step.waits_for)"
mwtick >/dev/null
check_eq "another tick adds no second line" 1 "$(mw decide list --json | jq '[.[] | select(.class == "ready-to-merge" and .lane == "inc")] | length')"
check "auto-close leaves its worktree" "owned" "$(mwl inc '.owned[0].status')"
check "and its folder" "yes" "$([ -d "$MW_TMP/wt-inc" ] && echo yes)"
check_absent "an engine tick never merges it, also with auto-merge on" "pr merge" "$(cat "$MW_TMP/gh.log")"
check "it stays done" "done" "$(mwl inc .state)"

echo "== mergeword: every refusal names the command =="
check "merge.sh check" 'merge.sh run --lane inc --words "<the user' "$(mw merge check --repo "$MW_REPO" --lane inc 2>&1)"
printf -- '- pr: merged\n' >"$MW_TMP/def.yaml"
check "done.sh reapply without the user's words" "NO WORDS" "$(mw "done" reapply --repo "$MW_REPO" --lane inc --file "$MW_TMP/def.yaml" 2>&1)"
printf 'pr: merged\n' >"$MW_TMP/map.yaml"
check "a definition that is a map: the right form in the message" "such as: - pr: merged" "$(mw lane new --repo "$MW_REPO" --lane map --pattern solo --idea x --gate true --definition "$MW_TMP/map.yaml" 2>&1)"

echo "== mergeword: a new run of a node opens the lane again =="
mwn node --repo "$MW_REPO" --lane inc --node impl --status running
mwtick >/dev/null
check "its state follows its nodes" "working" "$(mwl inc .state)"
check "no merge question" "0" "$(mwq inc merge)"
mwn node --repo "$MW_REPO" --lane inc --node impl --status "done" --result pass
mwtick >/dev/null
check "done again once the run passed" "done" "$(mwl inc .state)"

echo "== mergeword: never the word of the engine or a lane agent, with AFK on too =="
mw session afk on >/dev/null 2>&1
check "in a tick" "REFUSED" "$(cd "$MW_REPO" && HERDR_GRAPH_LANE_AGENT='' HERDR_GRAPH_IN_TICK=1 bash "$PLUGIN/scripts/merge.sh" run --repo "$MW_REPO" --lane inc --words "Yes, merge it" 2>&1)"
check "a lane agent" "REFUSED" "$(MW_AGENT=1 mwword inc)"
mw session afk off >/dev/null 2>&1
check "nothing changed" "done draft none" "$(mwl inc '.state + " " + .definition.pr + " " + (.merge_word.text // "none")')"
check "no words" "words" "$(mw merge run --repo "$MW_REPO" --lane inc --words "" 2>&1)"

echo "== mergeword: the user's word, with a conflict, into a base that is not the primary branch =="
mw session automerge off >/dev/null 2>&1
echo theirs >"$MW_REPO/file" && git -C "$MW_REPO" commit -qam "theirs" && git -C "$MW_REPO" push -q origin main:release 2>/dev/null
mwpr inc 9 OPEN CONFLICTING release
out="$(mwword inc)"
check "the conflict refuses the merge" "the pull request has a conflict; next: merge origin/release" "$out"
check "the words are recorded" "Yes, merge it" "$(mwl inc .merge_word.text)"
check "the definition ends at the merge, into the base of the pull request" "merged release" "$(mwl inc '.definition.pr + " " + .definition.base')"
check "the lane is open" "working" "$(mwl inc .state)"
check "its assert waits for the merge again" "waiting" "$(mwl inc .nodes.assert.status)"
check "auto-merge is on for this lane only" "on (lane)" "$(mw session automerge status --repo "$MW_REPO" --lane inc 2>&1)"
check_absent "not for another" "on (lane)" "$(mw session automerge status --repo "$MW_REPO" --lane other 2>&1)"
out="$(mwtick)"
check "the implementer gets the conflict" "DO inc merge-base: PR #9 conflicts with release" "$out"
mwn node --repo "$MW_REPO" --lane inc --node impl --status running
git -C "$MW_TMP/wt-inc" fetch -q origin && git -C "$MW_TMP/wt-inc" merge -q -X ours -m "merge release" origin/release >/dev/null 2>&1
git -C "$MW_TMP/wt-inc" push -q origin fix/inc 2>/dev/null
mwn node --repo "$MW_REPO" --lane inc --node impl --status "done" --result pass
mwpr inc 9 OPEN MERGEABLE release
: >"$MW_TMP/gh.log"
HERDR_GRAPH_LAND_WAIT=60 mwtick >/dev/null
check "then the engine merges it on the recorded word" "pr merge https://github.com/o/r/pull/9" "$(cat "$MW_TMP/gh.log")"
check "the lane is merged" "merged" "$(mwl inc .state)"

mw_end
