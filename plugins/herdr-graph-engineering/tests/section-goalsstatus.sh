#!/usr/bin/env bash
# section-goalsstatus.sh -- sourced by run-tests.sh; do not run standalone.
# Phase goals, part 3 (tests/_goals.sh): status.sh gives one small summary of the goals, never
# their history, and the skill and the docs record them.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }
# shellcheck source=plugins/herdr-graph-engineering/tests/_goals.sh
. "$HERE/_goals.sh"

echo "== goals: status.sh gives one small summary, never the history =="
sj() { og status --json --repo "$O_REPO" 2>/dev/null; }
sg() { sj | jq -c --arg l "$1" '.[] | select(.lane == $l) | .goal'; }
line() { sg "$1" | jq -r 'if . == null then "none" else "\(.state) \(.node) \(.text) \(.result)" end'; }
onew v pair
check "a lane made before goals has none" "null" "$(sg v)"
onode v impl running --goal "Make it work" >/dev/null
check "the current goal is the running node's" "current impl Make it work " "$(line v)"
check "with its start, retry count, no limit and no more" "true 0 0 0 false" "$(sg v | jq -r '"\(.started != null) \(.retry) \(.max) \(.more) \(.answered)"')"
check "the view carries no goal history" "false" "$(sj | jq 'any(.[]; has("goals"))')"
check "nor a goal for each node" "false" "$(sj | jq 'any(.[].nodes[]; has("goal"))')"
onode v impl "done" >/dev/null
check "between two good steps there is no line" "none" "$(line v)"
onode v tests running >/dev/null
ofail v tests --ref "$O_TMP/log1" >/dev/null
check "a failed node shows its last goal and result" "last tests Gate passes: npm test fail" "$(line v)"
ol retry --lane v --node tests >/dev/null
check "after retry, before the target runs, the failure stays visible" "last tests Gate passes: npm test fail" "$(line v)"
onode v impl running --goal "Fix it" >/dev/null
check "an open goal comes first, with the retry count" "current impl Fix it  1" "$(line v) $(sg v | jq .retry)"
onode v impl "done" >/dev/null; onode v tests "done" >/dev/null
onode v review running --goal "Check it" >/dev/null
onode v review "done" --result changes >/dev/null
check "a reviewer asking for changes shows that goal" "last review Check it changes" "$(line v)"

onew stop pair
onode stop impl running --goal "go on" >/dev/null
onode stop impl waiting >/dev/null
check "a stopped goal shows as stopped" "last impl go on stopped" "$(line stop)"

onew lim pair
for _ in 1 2 3; do onode lim impl "done" >/dev/null; ofail lim tests >/dev/null; ol retry --lane lim --node tests >/dev/null; done
onode lim impl "done" >/dev/null; ofail lim tests >/dev/null; ol retry --lane lim --node tests >/dev/null 2>&1
check "at the retry limit the failed goal shows" "last tests Gate passes: npm test fail" "$(line lim)"
# a gate of "true" passes at once in a tick (engine.sh, #716), and status.sh ticks too: these lanes
# run a real gate command, which the engine cannot start (the lanes own no workspace), and the
# writes run without the tick; the checks are of the recorded goals only
export HERDR_GRAPH_IN_TICK=1
printf 'when: "x"\nnodes:\n  a: {agent: implementer, brief: "{idea}"}\n  t: {gate: "{gate}", needs: [a], retry: {to: a, max: 1}}\n  b: {agent: implementer, brief: "{idea}"}\ndone: [report]\n' >"$O_TMP/par.yaml"
og lane new --repo "$O_REPO" --lane par --pattern-file "$O_TMP/par.yaml" --idea x --gate "git status" >/dev/null
onode par a "done" >/dev/null; ofail par t >/dev/null; ol retry --lane par --node t >/dev/null
onode par a "done" >/dev/null; ofail par t >/dev/null; ol retry --lane par --node t >/dev/null 2>&1
onode par b running --goal "other branch" >/dev/null
check "an open goal on another branch comes first" "current b other branch " "$(line par)"
sleep 1
onode par b "done" >/dev/null
check "a later pass on another branch does not hide the retry limit's failure" "last t Gate passes: git status fail" "$(line par)"

printf 'when: "x"\nnodes:\n  a: {agent: implementer, brief: "{idea}"}\n  t: {gate: "{gate}", needs: [a], retry: {to: a, max: 3}}\n  c: {agent: reviewer, needs: [a], brief: "{idea}"}\n  d: {agent: implementer, brief: "{idea}"}\ndone: [report]\n' >"$O_TMP/par2.yaml"
og lane new --repo "$O_REPO" --lane par2 --pattern-file "$O_TMP/par2.yaml" --idea x --gate "git status" >/dev/null
onode par2 a "done" >/dev/null
onode par2 c running --goal "beside" >/dev/null
onode par2 d running --goal "outside" >/dev/null
check "two open goals: the first in graph order, plus one more" "current c beside  1" "$(line par2) $(sg par2 | jq .more)"
ofail par2 t >/dev/null
ol retry --lane par2 --node t >/dev/null
check "a node outside the reset set keeps its goal" "current d outside " "$(line par2)"
onode par2 d waiting >/dev/null
onode par2 d "done" >/dev/null
check "a reset goal does not hide the failure" "last t Gate passes: git status fail" "$(line par2)"
unset HERDR_GRAPH_IN_TICK

hnew hq
ol ask --person access --lane hq --node approve --kind human --text "OK to go?" >/dev/null
check "a human node whose goal is the open question has no line" "null" "$(sg hq)"
ol answer --lane hq --text yes >/dev/null
check "answered, not yet recorded" "current approve true" "$(sg hq | jq -r '"\(.state) \(.node) \(.answered)"')"
onode hq approve "done" >/dev/null
lane_done "$O_DIR/hq.yaml"
check "a done lane has no goal" "null" "$(sg hq)"
lane_close_fixture og "$O_REPO" hq >/dev/null
check "a closed one neither" "null" "$(sg hq)"

out="$(og status --text --repo "$O_REPO")"
check "status --text shows the current goal" "goal: d: outside" "$(onode par2 d running --goal outside >/dev/null; og status --text --repo "$O_REPO")"
check "and the last one with its result" "last goal tests: Gate passes: npm test · fail" "$out"
out="$(og resume --repo "$O_REPO" 2>/dev/null)"
check "resume.sh shows each open goal from the lane file" "  goal: d (open): outside" "$out"

echo "== goals: the skill and the docs record them =="
sk="$(cat "$PLUGIN/skills/orchestrate/SKILL.md" "$PLUGIN"/references/*.md)"
check "a node start records its goal and its own output file" '--status running --agent <agent name> --tab <its tab id> --goal "<goal>" --output <output_path>' "$sk"
check "with one output file for each goal" '<lane>-<node>-<UTC time, YYYYMMDDTHHMMSS>.md' "$sk"
check "the goal says what is true when the work ends" "one sentence that says what is true when the work ends" "$sk"
check "a retry opens a new goal" '--goal "<what to fix, naming what failed>" --output <new output_path>' "$sk"
check "a forwarded finding says why and where it came from" '--why finding --from <summary path or URL>' "$sk"
check "scope the user adds says so" '--why user' "$sk"
check "a failed agent keeps its report as the ref" '--status failed --result fail --ref <report>' "$sk"
check "a nudge changes no goal" "A nudge" "$sk"
check "the brief uses the same sentence" "the sentence passed as" "$(cat "$PLUGIN/references/brief-format.md")"
check "the report format names the goal line" "goal:" "$(cat "$PLUGIN/references/report.md")"
check "the README explains phase goals" "## Phase goals" "$(plugin_docs)"

goals_end
