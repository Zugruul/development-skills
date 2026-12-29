#!/usr/bin/env bash
# section-startjoblimit.sh -- sourced by run-tests.sh; do not run standalone.
# How many start jobs (engine.sh start-job) run at one time: HERDR_GRAPH_START_JOBS, and the agent cap.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }
# shellcheck source=plugins/herdr-graph-engineering/tests/_startresume.sh
. "$HERE/_startresume.sh"
# shellcheck source=plugins/herdr-graph-engineering/tests/_startjob.sh
. "$HERE/_startjob.sh"

echo "== startjoblimit: at most 3 starts at one time =="
for l in m1 m2 m3 m4 m5; do jlane "$l"; done; jst '{"start_delay": "hold"}'
mst() { local l; for l in m1 m2 m3 m4 m5; do ll "$l" '.nodes.impl.status // "waiting"'; done; }
out="$(ls_ engine tick --repo "$L_REPO" --no-gh --wait 2>&1)"
check_eq "one tick claims 3 of 5 ready lanes" "3" "$(grep -c '^DID m[1-5] start impl' <<<"$out")"
check_eq "and says that the others wait" "2" "$(grep -c '^WAIT m[1-5] impl: 3 agent starts run now' <<<"$out")"
w="$(mst | awk '/waiting/ {print "m" NR; exit}')"
check "why says it too" "impl waits: 3 agent starts run now" "$(ls_ engine why --repo "$L_REPO" --lane "$w" 2>&1)"
check "and the view" "3 agent starts run now" "$(jq -r --arg l "$w" '.[] | select(.lane == $l) | .why' "$L_DIR/view.json")"
check_eq "a waiting lane is not claimed" "2" "$(mst | grep -c waiting)"
jgo
J_MAX=0; n=0
while [ "$n" -lt 400 ]; do
    c="$(mst)"
    s="$(grep -c starting <<<"$c")"; [ "$s" -le "$J_MAX" ] || J_MAX="$s"
    [ "$(grep -c running <<<"$c")" -lt 5 ] || break
    sleep 0.2; n=$((n + 1))
done
jidle
check_eq "all 5 run in the end, with no tick from outside" "5" "$(mst | grep -c running)"
check_eq "never more than 3 at one time ($J_MAX)" "ok" "$([ "$J_MAX" -le 3 ] && echo ok || echo "$J_MAX")"
check_eq "one agent and one brief each" "5 5" "$(lcount "agent start claude") $(lcount "agent prompt")"

echo "== startjoblimit: the agent cap counts the starts that run =="
for l in m1 m2 m3 m4 m5; do rm -f "${L_DIR:?}/${l:?}.yaml"; done
for l in g1 g2 g3; do jlane "$l"; done; jst '{"start_delay": 3}'
rm -f "${L_DIR:?}/ticktime.jsonl"
HERDR_GRAPH_CAP=1 ls_ engine tick --repo "$L_REPO" --no-gh --wait >/dev/null 2>&1
jidle
check_eq "a cap of 1 and 3 ready lanes: one agent" "1" "$(lcount "agent start claude")"
# 2 starts that the cap refuses end at the same time: each writes the view, and neither asks for a tick, or
# that tick would start both again, without end
check_eq "the starts that the cap refuses ask for no full tick" "1" "$(jq -s '[.[] | select(.scope == "full")] | length' "$L_DIR/ticktime.jsonl")"
check "and the view says why they wait" "agent cap 1 reached" "$(jq -r '.[] | select(.lane == "g3") | .why' "$L_DIR/view.json")"

# the view of such a start (engine.sh view --wait) waits for the tick lock and leaves no request behind
mkdir "$L_DIR/.tick"; sleep 60 & lp=$!; printf '%s\n' "$lp" >"$L_DIR/.tick/pid"
rm -f "$L_DIR/view.json"
ls_ engine view --repo "$L_REPO" --wait >/dev/null 2>&1 & vp=$!
sleep 2
check_eq "view --wait, the lock is held: no request for a tick" "none" "$([ -e "$L_DIR/.tick-again" ] || [ -e "$L_DIR/.tick-again-all" ] && echo asked || echo none)"
check_eq "and it waits" "alive" "$(jalive "$vp")"
rm -rf "${L_DIR:?}/.tick"; kill "$lp"; wait "$lp" 2>/dev/null; wait "$vp"
check_eq "the lock is free: it writes the view" "3" "$(jq length "$L_DIR/view.json" 2>/dev/null)"
rm -f "${L_DIR:?}/.tick-again" "${L_DIR:?}/.tick-again-all"
jidle

# such a view frees the lock while the flag of the start that ran is there, and before that request is a
# waiter: it hands on what was asked, a tick of that lane, never a full tick. jasked LANE...: each lane asks
# while the lock is held, then the view takes the lock and frees it. Prints the runs after it: scope and lane
jasked() {
    local l lp
    mkdir "$L_DIR/.tick"; sleep 60 & lp=$!; printf '%s\n' "$lp" >"$L_DIR/.tick/pid"
    for l in "$@"; do HERDR_GRAPH_CAP=1 ls_ engine tick --repo "$L_REPO" --lane "$l" --no-gh >/dev/null 2>&1; done
    rm -f "${L_DIR:?}/ticktime.jsonl"
    rm -rf "${L_DIR:?}/.tick"; kill "$lp"; wait "$lp" 2>/dev/null
    HERDR_GRAPH_CAP=1 ls_ engine view --repo "$L_REPO" --wait >/dev/null 2>&1
    jidle
    jq -rs '[.[] | .scope + " " + (.lane // "-")] | join(",")' "$L_DIR/ticktime.jsonl" 2>/dev/null
}
g="$(for l in g1 g2 g3; do [ "$(ll "$l" '.nodes.impl.status // ""')" != running ] || echo "$l"; done)"
check_eq "the view hands on the request of one lane as a tick of that lane" "lane $g" "$(jasked "$g")"
check_eq "the same lane asks twice: one tick of that lane" "lane $g" "$(jasked "$g" "$g")"
check_eq "two lanes ask: one full tick runs both, no request is lost" "full -" "$(jasked g1 g2)"
unset -f jasked

# an agent in the list whose brief is on its way is one agent, not an agent and a start
rm -f "${L_DIR:?}"/g[1-3].yaml
jlane k1; jlane k2; jst '{"prompt_delay": "hold"}'
export HERDR_GRAPH_CAP=2
ltick k1 >/dev/null
n=0; while [ "$(ll k1 '.nodes.impl.start.step // ""')" != sending ] && [ "$n" -lt 200 ]; do sleep 0.1; n=$((n + 1)); done
ltick k2 >/dev/null
n=0; while [ "$(lcount "agent start claude-k2-impl")" -lt 1 ] && [ "$(ll k2 '.nodes.impl.wait // ""')" = "" ] && [ "$n" -lt 200 ]; do sleep 0.1; n=$((n + 1)); done
check_eq "a cap of 2 with one agent that waits for its brief: the second starts" "1 " "$(lcount "agent start claude-k2-impl") $(ll k2 '.nodes.impl.wait // ""')"
jgo; jwait k1 running; jwait k2 running; jidle
unset HERDR_GRAPH_CAP

unset -f mst
jend
stop_loops
rm -rf "${L_TMP:?}"
