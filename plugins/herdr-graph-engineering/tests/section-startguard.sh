#!/usr/bin/env bash
# section-startguard.sh -- sourced by run-tests.sh; do not run standalone.
# A brief is sent once or its silence is said (engine.sh start_node, brief_late): an unconfirmed send is
# never repeated, two starts never both run, a brief without the lane's own text is refused, what waits
# for its brief says so, and one that stays unsent becomes an event and a NEEDS YOU item.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }
# shellcheck source=plugins/herdr-graph-engineering/tests/_startresume.sh
. "$HERE/_startresume.sh"

echo "== startguard: a stop during the send never sends twice =="
llane s1; lst '{}'; rm -f "$L_TMP/stopped"
L_STOP="after brief send" L_FILE="$L_DIR/s1.yaml" ls_ engine start --repo "$L_REPO" --lane s1 --node impl >/dev/null 2>&1
# the agent finished the turn and is idle: it did take the text (its state moved), so nothing is sent again
ljq '.agents["claude-s1-impl"] |= (.agent_status = "idle" | .state_change_seq += 1)'
rm -rf "${XDG_STATE_HOME:?}/herdr-graph/followups"
ltick s1 >/dev/null
check_eq "an agent whose state moved: no second send" "1" "$(lcount "agent prompt claude-s1-impl")"
llane s2; lst '{"prompt": "stalled"}'
ls_ engine start --repo "$L_REPO" --lane s2 --node impl >/dev/null 2>&1
ljq '.prompt = "ok"'
ltick s2 >/dev/null
check_eq "an unconfirmed send is never repeated by itself" "1" "$(lcount "agent prompt claude-s2-impl")"
check_eq "and the node is not running" "waiting" "$(ll s2 .nodes.impl.status)"
L_SKEW=200 ltick s2 >/dev/null; out="$(L_SKEW=200 ltick s2)"
check "it is said" "DO s2 brief-late impl:" "$out"
ljq '.agents["claude-s2-impl"].agent_status = "working"'
ltick s2 >/dev/null
check_eq "once the agent works on it, the node runs, with no second send" "running 1" "$(ll s2 .nodes.impl.status) $(lcount "agent prompt claude-s2-impl")"

echo "== startguard: two starts at one time =="
llane t1; lst '{"busy": 1}'
( ls_ engine start --repo "$L_REPO" --lane t1 --node impl >"$L_TMP/a" 2>&1 & ls_ engine start --repo "$L_REPO" --lane t1 --node impl >"$L_TMP/b" 2>&1 & wait )
check_eq "one brief" "1" "$(lcount "agent prompt claude-t1-impl")"
check_eq "one brief file" "1" "$(find "$L_DIR/reports" -name 't1-impl-*.brief.md' | wc -l | tr -d ' ')"
# the stale rule of a tick read a dead claim; another start took the node over before the release
llane t2
lw claim --lane t2 --node impl --pid "$$"
lw claim --lane t2 --node impl --release --pid 999999 --wait-reason "its start stopped"
check_eq "a release for a gone process never frees the claim of a live start" "starting $$" "$(ll t2 '.nodes.impl | "\(.status) \(.claim.pid)"')"
lw start-step --lane t2 --node impl --pid 999999 --step sending
check_eq "a start that lost its claim records no step" "null" "$(ll t2 .nodes.impl.start)"
lw claim --lane t2 --node impl --release --pid "$$"
check_eq "its own release works" "waiting" "$(ll t2 .nodes.impl.status)"

echo "== startguard: a brief without the lane's own text is refused =="
for c in missing empty; do
    llane "r-$c"; lst '{}'
    [ "$c" = missing ] || printf ' \n' >"$L_TMP/r-$c.md"
    P="$L_TMP/r-$c.md" yq -i '.queue.brief = strenv(P)' "$L_DIR/r-$c.yaml"
    out="$(ls_ engine start --repo "$L_REPO" --lane "r-$c" --node impl 2>&1)"
    check "$c brief file: a clear message names it" "the lane's own text is missing: its brief file $L_TMP/r-$c.md is missing or empty" "$out"
    check_eq "$c brief file: no agent and no prompt" "0 0" "$(lcount "agent start") $(lcount "agent prompt")"
done
printf 'the prepared text\n' >"$L_TMP/r-missing.md"
check "with the file back, the start goes on" "STARTED r-missing impl" "$(ls_ engine start --repo "$L_REPO" --lane r-missing --node impl 2>&1)"
check "with that text" "the prepared text" "$(jq -r '.agents["claude-r-missing-impl"].last_prompt' "$L_TMP/state.json")"

echo "== startguard: what waits for its brief says so =="
lst '{}'; lstop w1
check "why: starting, waits for its brief" "impl starting: waits for its brief" "$(ls_ engine why --repo "$L_REPO" --lane w1 2>&1)"
ls_ engine view --repo "$L_REPO" >/dev/null 2>&1
check_eq "the view: starting, waits for its brief" "starting waits for its brief" "$(jq -r '.[] | select(.lane == "w1") | .nodes[] | select(.node == "impl") | "\(.status) \(.progress)"' "$L_DIR/view.json")"

echo "== startguard: the guard sends it, or says why not =="
ljq '.agents["claude-w1-impl"].screen = "────────────\n❯ my own words\n────────────"'
ltick w1 >/dev/null; out="$(ltick w1)"
check_eq "text in its input box: nothing is sent" "0" "$(lcount "agent prompt")"
check_absent "not late yet: no DO line" "brief-late" "$out"
check "the wait names it" "impl waits: its agent claude-w1-impl waits for its brief: its input box holds text" "$(ls_ engine why --repo "$L_REPO" --lane w1 2>&1)"
check_eq "the view still says starting" "starting" "$(jq -r '.[] | select(.lane == "w1") | .nodes[] | select(.node == "impl") | .status' "$L_DIR/view.json")"
out="$(L_SKEW=200 ltick w1)"
check "after 2 minutes: an event line" "DO w1 brief-late impl: claude-w1-impl" "$out"
check "and one NEEDS YOU item" "Brief not sent: w1 impl" "$(lneeds)"
L_SKEW=260 ltick w1 >/dev/null
check_eq "never a second item" "1" "$(lneeds | tr '|' '\n' | grep -c 'Brief not sent: w1 impl')"
check_eq "one history line for the same reason" "1" "$(ll w1 '[.history[] | select(test("input box holds text"))] | length')"
ljq '.agents["claude-w1-impl"].screen = "────────────\n❯ \n────────────"'
ltick w1 >/dev/null
check_eq "the box is empty again: the engine sends it by itself, once" "running 1" "$(ll w1 .nodes.impl.status) $(lcount "agent prompt claude-w1-impl")"
check_absent "the item is gone" "Brief not sent: w1 impl" "$(lneeds)"

echo "== startguard: an agent that waits rightly gets nothing =="
lst '{}'; lstop n1
lw pause --lane n1 --value pause --text "hold it"
L_SKEW=400 ltick n1 >/dev/null; out="$(L_SKEW=400 ltick n1)"
check_eq "a paused lane: nothing sent" "0" "$(lcount "agent prompt")"
check_absent "and nothing said" "brief-late" "$out"
lst '{}'; lstop n2
yq -i '(.owned[] | select(.kind == "agent")).owned_by = "reopened"' "$L_DIR/n2.yaml"
ltick n2 >/dev/null
check_eq "a reopened agent gets no brief" "0" "$(jq -r '[.agents[] | select(.pane_id == "w-n2:p12" and (.last_prompt // "") != "")] | length' "$L_TMP/state.json")"
lst '{}'; lstop n3
yq -i '.graph.impl.needs = ["tests"] | .graph.tests.needs = []  | .nodes.tests.status = "blocked"' "$L_DIR/n3.yaml"
L_SKEW=400 ltick n3 >/dev/null; out="$(L_SKEW=400 ltick n3)"
check_eq "a node that may not run now: nothing sent" "0" "$(lcount "agent prompt")"
check_absent "and nothing said" "brief-late" "$out"

echo "== startguard: a node recorded running by an older release, its brief file cut off =="
lst '{}'; llane o1
ls_ engine start --repo "$L_REPO" --lane o1 --node impl >/dev/null 2>&1
o="$(ll o1 .nodes.impl.output)"
printf '## Objective\nx\n\n## Run\n' >"${o%.md}.brief.md"
yq -i 'del(.nodes.impl.briefed)' "$L_DIR/o1.yaml"
ljq '.agents["claude-o1-impl"] |= (.agent_status = "idle" | del(.last_prompt))'; : >"$L_TMP/calls.log"
ltick o1 >/dev/null
check_eq "its idle agent gets the complete brief once" "1 running" "$(lcount "agent prompt claude-o1-impl") $(ll o1 .nodes.impl.status)"
check "with the lane's own text" "build the o1 thing" "$(jq -r '.agents["claude-o1-impl"].last_prompt // ""' "$L_TMP/state.json")"
ljq '.agents["claude-o1-impl"].agent_status = "idle"'
ltick o1 >/dev/null
check_eq "an idle agent that had its brief gets none again" "1" "$(lcount "agent prompt claude-o1-impl.*Objective")"

echo "== startguard: a report that comes before running is recorded =="
lst '{}'; llane q1; rm -f "$L_TMP/stopped"
L_STOP="before --status running" L_FILE="$L_DIR/q1.yaml" ls_ engine start --repo "$L_REPO" --lane q1 --node impl >/dev/null 2>&1
printf 'cannot build\n' >"$L_TMP/q1.md"
out="$(ls_ report --repo "$L_REPO" --lane q1 --node impl --run "$(ll q1 .nodes.impl.start.run)" --result fail --ref "$L_TMP/q1.md" 2>&1)"
check "it is no late result" "REPORTED q1 impl fail" "$out"
stop_loops
rm -rf "${L_TMP:?}"
