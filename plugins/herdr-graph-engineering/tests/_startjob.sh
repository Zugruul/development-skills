#!/usr/bin/env bash
# _startjob.sh -- shared helpers of section-startjob.sh, section-startjobdies.sh and section-startjobstop.sh;
# sourced after _startresume.sh, not run. The tick does not wait for its start jobs here, as in real use.
J_OLD="${HERDR_GRAPH_START_JOB_WAIT:-}"
export HERDR_GRAPH_START_JOB_WAIT=0
J_STARTS="${XDG_STATE_HOME:?}/herdr-graph/starts"
# jst JSON: the stub's state, with real Herdr's rules: a live name is taken, an agent works in its folder
jst() { rm -f "${L_TMP:?}/answer.go"; lst "$(jq -c '{unique_names: true, start_cwd: "pane"} + .' <<<"$1")"; }
# jgo: the answers that the stub holds back (start_delay or prompt_delay "hold") come now, and later ones at once
jgo() { : >"$L_TMP/answer.go"; }
# jgo_ends LANE N: in the background, jgo once N starts of the lane lost their claim to the process that ends it
# (lane.sh claim --take-from; 60 s at most): the starts still run at that moment. Then: wait "$J_GO"
jgo_ends() {
    (n=0; while [ "$n" -lt 600 ] && [ "$(ll "$1" "[.nodes[] | select(.claim.ends == true)] | length" 2>/dev/null)" != "$2" ]; do sleep 0.1; n=$((n + 1)); done; jgo) &
    # shellcheck disable=SC2034  # read by the sections
    J_GO=$!
}
# jlane LANE: a lane with a checkout folder of its own, as each real lane has
jlane() { llane "$1"; mkdir -p "$L_TMP/co-$1"; P="$L_TMP/co-$1" yq -i '(.owned[] | select(.kind == "worktree")).path = strenv(P)' "$L_DIR/$1.yaml"; }
jwait() { local i=0; while [ "$i" -lt "${3:-400}" ] && [ "$(ll "$1" .nodes.impl.status 2>/dev/null)" != "$2" ]; do sleep 0.1; i=$((i + 1)); done; }
# jidle: every start job is over, and the ticks they asked for too (a tick that starts holds no lock yet, so
# their processes count: each names this section's repository). Quiet 10 times in a row: a process that
# changes its program (exec: nohup, nice, env, bash) shows no command text for a moment
jbusy() {
    compgen -G "$J_STARTS/slot.*" >/dev/null || [ -d "$L_DIR/.tick" ] || [ -d "$L_DIR/.tick-start" ] || [ -e "$L_DIR/.tick-again" ] ||
        pgrep -f "engine.sh .*$L_REPO" >/dev/null 2>&1
}
jidle() {
    local i=0 q=0
    while [ "$i" -lt 600 ] && [ "$q" -lt 10 ]; do
        if jbusy; then q=0; else q=$((q + 1)); fi
        sleep 0.1; i=$((i + 1))
    done
}
# jmade LANE: the agent of its impl node was made (its job still waits for the answer)
jmade() { local i=0; while [ "$(lcount "agent start claude-$1-impl")" -lt 1 ] && [ "$i" -lt 200 ]; do sleep 0.1; i=$((i + 1)); done; }
jpid() { ll "$1" '.nodes.impl.claim.pid // 0'; }
jalive() { if [ "${1:-0}" -gt 0 ] && kill -0 "$1" 2>/dev/null; then echo alive; else echo gone; fi; }
# jgone PID: until the process has ended (20 s at most): a killed one may take its time on a busy host
jgone() { local i=0; while [ "$(jalive "$1")" = alive ] && [ "$i" -lt 200 ]; do sleep 0.1; i=$((i + 1)); done; }
jview() { jq -r --arg l "$1" ".[] | select(.lane == \$l) | .nodes[] | select(.node == \"impl\") | $2" "$L_DIR/view.json"; }
jend() {
    jidle
    if [ -n "$J_OLD" ]; then export HERDR_GRAPH_START_JOB_WAIT="$J_OLD"; else unset HERDR_GRAPH_START_JOB_WAIT; fi
    unset -f jst jgo jgo_ends jlane jwait jbusy jidle jmade jpid jalive jgone jview
}
