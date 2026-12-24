#!/usr/bin/env bash
# section-startjob.sh -- sourced by run-tests.sh; do not run standalone.
# A tick only claims a start; the start runs as a job outside the tick lock (engine.sh start_launch,
# start-job): one node gets one agent and one brief whatever two ticks, a dead job, a slow job, a pause or
# a close do meanwhile; at most HERDR_GRAPH_START_JOBS jobs run at one time.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }
# shellcheck source=plugins/herdr-graph-engineering/tests/_startresume.sh
. "$HERE/_startresume.sh"
# shellcheck source=plugins/herdr-graph-engineering/tests/_startjob.sh
. "$HERE/_startjob.sh"

echo "== startjob: the tick ends while the start still runs, and the lock is free =="
jlane a1; jst '{"start_delay": "hold"}'
out="$(ltick a1)"
check "the tick says that it started the job" "DID a1 start impl" "$out"
check_eq "the node is claimed when the tick ends" "starting" "$(ll a1 .nodes.impl.status)"
pid="$(jpid a1)"
check_eq "by the live process of the job" "alive" "$(jalive "$pid")"
check_eq "nobody holds the tick lock" "free" "$([ -d "$L_DIR/.tick" ] && echo held || echo free)"
ltick a1 >/dev/null
check_eq "another tick runs meanwhile and leaves the claim as it is" "starting $pid" "$(ll a1 '.nodes.impl | .status + " " + (.claim.pid | tostring)')"
out="$(ls_ engine why --repo "$L_REPO" --lane a1 2>&1)"
check "why: a start runs, and for how long" "impl starting: its start runs for " "$out"
check "why: it waits for its brief" "waits for its brief" "$out"
check_eq "the view: the start runs, since the claim" "starting its start runs; waits for its brief $(ll a1 .nodes.impl.claim.at)" "$(jview a1 '"\(.status) \(.progress) \(.starting_at)"')"
check "the resume block says it too" "impl: its start runs for " "$(ls_ resume --session graph --repo "$L_REPO" 2>&1)"
jgo; jwait a1 running; jidle
check_eq "the job ends the start by itself" "running claude-a1-impl 1 1" "$(ll a1 '.nodes.impl | .status + " " + .agent') $(lcount "agent start claude-a1-impl") $(lcount "agent prompt claude-a1-impl")"
check_eq "and asks for a tick: the view shows it, with no start time" "running null" "$(jview a1 '"\(.status) \(.starting_at)"')"
check_eq "no slot and no result file is left" "0" "$(find "$J_STARTS" "$L_DIR" -maxdepth 1 \( -name 'slot.*' -o -name '*start*out*' \) | wc -l | tr -d ' ')"

echo "== startjob: two ticks, and a tick and the chat, at one time =="
jlane b1; jlane b2; jst '{}'
( ltick b1 >/dev/null & ltick b1 >/dev/null & ltick b1 >/dev/null & wait )
( ltick b2 >/dev/null & ls_ engine start --repo "$L_REPO" --lane b2 --node impl >/dev/null 2>&1 & wait )
jwait b1 running; jwait b2 running; jidle
for l in b1 b2; do
    check_eq "$l: one agent, one brief, one brief file" "1 1 1" "$(lcount "agent start claude-$l-impl") $(lcount "agent prompt claude-$l-impl") $(find "$L_DIR/reports" -name "$l-impl-*.brief.md" | wc -l | tr -d ' ')"
done

echo "== startjob: a claim names one process, never a later one with the same pid =="
jlane r1; jst '{}'
lw claim --lane r1 --node impl --pid "$$"
yq -i '.nodes.impl.claim.ident = "another process"' "$L_DIR/r1.yaml"
ltick r1 >/dev/null; jwait r1 running; jidle
check_eq "the pid lives, its process is another one: the start goes on" "running 1" "$(ll r1 .nodes.impl.status) $(lcount "agent start claude-r1-impl")"

echo "== startjob: a slow job is left alone up to its limit, then stopped, and goes on =="
jlane s1; jst '{"start_delay": "hold"}'
ltick s1 >/dev/null; jmade s1; sleep 0.5; pid="$(jpid s1)"
L_SKEW=200 ltick s1 >/dev/null
check_eq "after 200 s: the same job" "starting $pid" "$(ll s1 '.nodes.impl | .status + " " + (.claim.pid | tostring)')"
ljq '.start_delay = 0'
out="$(L_SKEW=400 ltick s1)"
check "past 300 s: stopped, and said" "DO s1 look; why: the start of impl ran past 300 s and was stopped" "$out"
check_eq "its process is gone" "gone" "$(jalive "$pid")"
jwait s1 running; jidle
check_eq "and the start went on: one agent, one brief" "running 1 1" "$(ll s1 .nodes.impl.status) $(lcount "agent start claude-s1-impl") $(lcount "agent prompt claude-s1-impl")"
jlane s2; jst '{"prompt_delay": "hold"}'
ltick s2 >/dev/null
n=0; while [ "$(ll s2 '.nodes.impl.start.step // ""')" != sending ] && [ "$n" -lt 200 ]; do sleep 0.1; n=$((n + 1)); done
check "an agent without its brief for 2 minutes is said while its job still runs" "DO s2 brief-late impl: claude-s2-impl" "$(L_SKEW=200 ltick s2)"
jgo; jwait s2 running; jidle

echo "== startjob: two nodes of one lane start at one time =="
cat >"$L_TMP/two.yaml" <<'YAML'
when: "x"
nodes:
  one: {agent: investigator, access: read, brief: "{idea}"}
  two: {agent: investigator, access: read, brief: "{idea} again"}
done: [report]
YAML
lw new --lane two --pattern-file "$L_TMP/two.yaml" --idea "look at it" --branch feat/two
lw own --lane two --kind worktree --id x --workspace w-two --path "$L_REPO"
jst '{"start_delay": 2}'
ltick two >/dev/null
n=0; while [ "$(ll two '[.nodes[] | select(.status == "running")] | length')" != 2 ] && [ "$n" -lt 200 ]; do sleep 0.1; n=$((n + 1)); done; jidle
check_eq "both run, with an agent each" "running running 2" "$(ll two '[.nodes.one.status, .nodes.two.status] | join(" ")') $(lcount "agent start claude")"
check_eq "and neither took the other for a stranger" "0" "$(ll two '[.history[] | select(test("not started by the engine"))] | length')"
for x in 1 2 3 4 5 6; do (cd "$L_REPO" && HERDR_GRAPH_IN_TICK=1 bash "$PLUGIN/scripts/lane.sh" own --repo "$L_REPO" --lane two --kind tab --intent --workspace w-two >"$L_TMP/own.$x" 2>/dev/null) & done; wait
check_eq "each of 6 entries made at one time gets its own number" "6" "$(cat "$L_TMP"/own.[1-6] | sort -u | grep -c ENTRY)"

jend
stop_loops
rm -rf "${L_TMP:?}"
