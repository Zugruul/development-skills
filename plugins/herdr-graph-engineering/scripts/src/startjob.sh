#!/usr/bin/env bash
# src/startjob.sh -- sourced by engine.sh; not run by itself. Bash 3.2.
# An agent start takes from seconds to minutes, so a tick never runs one under its lock (as the merge
# sweep, engine.sh land_job). The tick:
#   1. takes a slot, <state folder>/starts/slot.K (HERDR_GRAPH_START_JOBS slots for the user, 3);
#   2. starts the job, engine.sh start-job, which waits for the slot's `go` file;
#   3. claims the node for the job's process (lane.sh claim --pid), and writes `go`.
# The claim is the only guard: the job goes on only while the claim names it (start_ok), before each step
# that cannot be taken back. It runs start_node, the code of the chat's engine.sh start, writes its lines to
# <lane folder>/start.out.PID (start_take prints them in the next tick), frees its slot and asks for a tick
# when the node runs. A job that dies leaves its claim and its slot: the claim is released by the next tick
# (claims_step), the slot by the next start (lock_reap), and the start goes on from its last finished step.
# Settings: HERDR_GRAPH_START_JOBS (3) starts at one time; HERDR_GRAPH_START_LIMIT (300) seconds, after
# which a tick stops a job; HERDR_GRAPH_START_JOB_WAIT (0) seconds a tick waits for the job (the test suite).
# The job that makes a queued lane's worktree (src/lanestart.sh) uses the same slots, files and steps.

# start_num VALUE DEFAULT: a whole number of at least 1, else the default
start_num() { case "$1" in '' | *[!0-9]* | 0) printf '%s' "$2" ;; *) printf '%s' "$1" ;; esac; }
starts_dir() { printf '%s/herdr-graph/starts' "${XDG_STATE_HOME:-$HOME/.local/state}"; }

# start_slot_take: START_SLOT is a free slot, now taken; 1 when every slot is held by a live job
start_slot_take() {
    local d k=1 max
    d="$(starts_dir)" max="$(start_num "${HERDR_GRAPH_START_JOBS:-}" 3)" START_SLOT=""
    mkdir -p "$d" 2>/dev/null || return 1
    while [ "$k" -le "$max" ]; do
        if lock_mkdir "$d/slot.$k" || { lock_reap "$d/slot.$k" && lock_mkdir "$d/slot.$k"; }; then START_SLOT="$d/slot.$k"; return 0; fi
        k=$((k + 1))
    done
    return 1
}
# start_slot_free SLOT PID: only while PID holds it (another job may have taken it since)
start_slot_free() {
    [ -n "$1" ] && [ "$(cat "$1/pid" 2>/dev/null)" = "$2" ] || return 0
    rm -f "$1/go" "$1/ident" "$1/pid" "$1/listed"
    lock_rmdir "$1"
}
# start_listed: the agent of this start is in Herdr's list, so the cap counts it there and not as a start
start_listed() { [ -z "${START_SLOT:-}" ] || : >"$START_SLOT/listed"; } 2>/dev/null
# starts_live [SLOT]: how many live jobs hold a slot and have no agent in the list yet (start_listed). Read it
# before the agent list: an agent that comes in between then counts twice, never not at all. With SLOT, only
# the ones that took theirs before it (at the same time: the lower slot), so that of two jobs that count
# each other one goes on (the agent cap)
starts_live() {
    local s p n=0
    for s in "$(starts_dir)"/slot.*; do
        [ -d "$s" ] || continue
        case "$s" in *.reap | *.stale.*) continue ;; esac
        [ ! -e "$s/listed" ] || continue
        if [ -n "${1:-}" ]; then
            [ "$s" != "$1" ] && [ ! "$s/pid" -nt "$1/pid" ] || continue
            [ "$s/pid" -ot "$1/pid" ] || [[ "$s" < "$1" ]] || continue
        fi
        p=""; { read -r p <"$s/pid"; } 2>/dev/null
        [ -z "$p" ] || ! lock_pid_live "$s" "$p" || n=$((n + 1))
    done
    printf '%s' "$n"
}
# start_wait_add REPO LANE: the lane waits for a slot (one file per lane, its age kept); start_wake: the
# lane that waits longest gets a tick of its own. One lane per free slot, so lanes that cannot start yet
# never keep each other's ticks going
start_wait_file() { printf '%s/wait.%s' "$(starts_dir)" "$(printf '%s\n%s' "$1" "$2" | cksum | awk '{print $1 "-" $2}')"; }
start_wait_add() {
    local w
    w="$(start_wait_file "$1" "$2")"
    [ -e "$w" ] || printf '%s\n%s\n' "$1" "$2" >"$w" 2>/dev/null
}
start_wake() {
    local w r="" n=""
    # shellcheck disable=SC2012  # names this file makes, by age
    while IFS= read -r w; do
        [ -n "$w" ] && [ -f "$w" ] || continue
        r="" n=""
        { read -r r && read -r n; } <"$w" 2>/dev/null
        rm -f "$w"
        # a lane that is gone waits for nothing
        [ -n "$n" ] && [ -f "$(lane_file "$r" "$n" 2>/dev/null)" ] || continue
        start_tick "$r" "$n"
        return 0
    done < <(ls -tr "$(starts_dir)"/wait.* 2>/dev/null)
}
# start_tick REPO LANE: a detached tick of the lane. It waits for the lock: a request that does not wait
# folds into a tick of another lane, which runs only its own
start_tick() {
    (nohup nice -n 10 env -u HERDR_GRAPH_EVENT bash "$HERE/engine.sh" tick --repo "$1" --lane "$2" --no-gh --wait </dev/null >/dev/null 2>&1 &)
}

# start_spawn OUT ARG...: engine.sh ARG... as a job with the slot START_SLOT, its lines in OUT; START_PID is it.
# Detached, with none of the tick's open files: a caller that reads the tick's output waits for no start, and
# the tick's watchdog (kill_tree) does not find it
# shellcheck disable=SC2094  # the job gets the name of its own output file
start_spawn() {
    local o="$1" fd
    shift
    START_PID="$(
        for fd in 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do eval "exec $fd>&-"; done
        HERDR_GRAPH_START_SLOT="$START_SLOT" HERDR_GRAPH_START_OUT="$o" nohup env -u HERDR_GRAPH_AGENT_LIST_MEMO -u HERDR_GRAPH_EVENT -u HERDR_GRAPH_TICK_LIMITED \
            bash "$HERE/engine.sh" "$@" </dev/null >"$o" 2>/dev/null &
        echo "$!")"
    lock_pid_write "$START_SLOT" "$START_PID"
}
# start_unspawn OUT: the job of start_spawn has no claim: it has done nothing yet, and ends
start_unspawn() {
    kill "$START_PID" 2>/dev/null
    start_slot_free "$START_SLOT" "$START_PID"
    rm -f "$1"
}
# start_await DIR LATE: the job may go; with HERDR_GRAPH_START_JOB_WAIT its lines are printed when it ends in
# time (without brief-late when LATE is 1). 1: it still runs
start_await() {
    local d="$1" i=0 w="${HERDR_GRAPH_START_JOB_WAIT:-0}"
    : >"$START_SLOT/go"
    case "$w" in '' | *[!0-9]*) w=0 ;; esac
    while [ "$i" -lt $((w * 10)) ] && [ ! -f "$d/start.out.$START_PID" ] && kill -0 "$START_PID" 2>/dev/null; do sleep 0.1; i=$((i + 1)); done
    [ -f "$d/start.out.$START_PID" ] || return 1
    if [ "$2" -eq 1 ]; then grep -v '^DO [^ ]* brief-late ' "$d/start.out.$START_PID"; else cat "$d/start.out.$START_PID"; fi
    rm -f "$d/start.out.$START_PID"
    return 0
}

# start_launch REPO LANE NODE LANE-JSON [LATE]: the tick's part of a start. 0: a job runs (or, with
# HERDR_GRAPH_START_JOB_WAIT, ran: its lines are printed, without brief-late when LATE is 1); 1: nothing started
start_launch() {
    local r="$1" n="$2" node="$3" lj="$4" d o out w role
    d="$(lane_dir "$r")"
    role="$(jq -r --arg n "$node" '.graph[$n].agent // ""' <<<"$lj")"
    if ! jq -e 'any((.owned // [])[]; .status == "owned" and (.kind == "worktree" or .kind == "workspace") and (.workspace // "") != "")' >/dev/null 2>&1 <<<"$lj"; then
        printf 'DO %s start %s %s; why: the lane owns no workspace\n' "$n" "$node" "$role"
        return 1
    fi
    if ! start_slot_take; then
        start_wait_add "$r" "$n"
        # a slot that was freed before that file was there wakes nobody: one more look
        if ! start_slot_take; then
            w="$(start_num "${HERDR_GRAPH_START_JOBS:-}" 3) agent starts run now"
            printf 'WAIT %s %s: %s (the limit, HERDR_GRAPH_START_JOBS); next: one of them ends\n' "$n" "$node" "$w"
            # kept as the node's wait (engine.sh why, the view), written once
            w="$(jq -r --arg n "$node" --arg w "$w" '(.nodes[$n] // {}) as $s | (if ($s.start.agent // "") != "" then "its agent \($s.start.agent) waits for its brief: " else "" end) + $w | select(. != ($s.wait // ""))' <<<"$lj")"
            # shellcheck disable=SC2034  # MOVED: read by the tick, which writes the view again
            [ -z "$w" ] || { lane_sh claim --repo "$r" --lane "$n" --node "$node" --wait-reason "$w" >/dev/null 2>&1 && MOVED=1; }
            return 1
        fi
    fi
    rm -f "$(start_wait_file "$r" "$n")"
    if ! o="$(mktemp "$d/.start-out.XXXXXX" 2>/dev/null)"; then lock_rmdir "$START_SLOT"; printf 'WAIT %s %s: no file for its start in %s; next: the next tick\n' "$n" "$node" "$d"; return 1; fi
    start_spawn "$o" start-job --repo "$r" --lane "$n" --node "$node"
    if ! out="$(lane_sh claim --repo "$r" --lane "$n" --node "$node" --pid "$START_PID" 2>&1)"; then
        # another start has the node
        start_unspawn "$o"
        case "$out" in "NOT STARTED: "*) printf 'WAIT %s %s: %s\n' "$n" "$node" "${out#*: }"; return 1 ;; esac
        printf '%s\n' "${out#*: }" | sed "s/^/STARTED: /;s/^STARTED: STARTED: /STARTED: /"
        return 0
    fi
    start_await "$d" "${5:-0}" || printf 'DID %s start %s: it runs as a job (process %s)\n' "$n" "$node" "$START_PID"
    return 0
}

# start_take DIR: the lines of each start job that ended, once, into the tick's output. A DO line is left
# out: the lane's own step says it in each tick while it holds (start_error, brief_late)
start_take() {
    local o line
    # the slot of a job that died is free at once, not only at the next start
    for o in "$(starts_dir)"/slot.*; do
        case "$o" in *.reap | *.stale.*) continue ;; esac
        [ ! -d "$o" ] || lock_reap "$o" || true
    done
    for o in "$1"/start.out.[0-9]*; do
        [ -f "$o" ] || continue
        while IFS= read -r line; do
            case "$line" in '' | DO\ *) ;; *) printf '%s\n' "$line" ;; esac
        done <"$o"
        rm -f "$o"
    done
    return 0
}

# job_begin: the job of a tick takes its slot and its file (start_spawn), and waits until the tick gave it its
# claim. The tick writes go once the claim names this process; one that died in between left the claim, or
# none: the job reads it before it does anything
job_begin() {
    local i=0
    START_SLOT="${HERDR_GRAPH_START_SLOT:-}" START_OUT="${HERDR_GRAPH_START_OUT:-}"
    unset HERDR_GRAPH_START_SLOT HERDR_GRAPH_START_OUT
    [ -n "$START_SLOT" ] && [ -n "$START_OUT" ] || { echo "NOT STARTED: a start job is run by a tick only" >&2; return 2; }
    trap 'start_slot_free "$START_SLOT" "$$"' EXIT
    while [ ! -e "$START_SLOT/go" ] && [ -d "$START_SLOT" ] && [ "$i" -lt 400 ]; do sleep 0.1; i=$((i + 1)); done
    return 0
}
# job_end REPO LANE FILTER: the job is over: its lines are there for the next tick and its slot is free. FILTER
# (jq, on the lane file): there is something new for a tick, which runs now. Else a start that only waits would
# start the next job at once, without end: then only the view is written again (no lane step), once no tick
# runs. --wait: two jobs that end together would else leave a full request, one for the other, and that tick
# starts both again
job_end() {
    local r="$1" n="$2" d i=0
    d="$(lane_dir "$r")"
    mv -f "$START_OUT" "$d/start.out.$$" 2>/dev/null
    start_slot_free "$START_SLOT" "$$"
    # a tick that waited for this job took its lines and builds the view itself
    case "${HERDR_GRAPH_START_JOB_WAIT:-0}" in '' | 0 | *[!0-9]*) ;; *)
        while [ -f "$d/start.out.$$" ] && [ "$i" -lt 20 ]; do sleep 0.1; i=$((i + 1)); done
        [ -f "$d/start.out.$$" ] || { start_wake; return 0; } ;;
    esac
    if read_json "$(lane_file "$r" "$n")" 2>/dev/null | jq -e --arg n "${node:-}" "$3" >/dev/null 2>&1; then start_tick "$r" "$n"
    else
        bash "$HERE/engine.sh" view --repo "$r" --wait >/dev/null 2>&1
    fi
    start_wake
}

# start_job REPO LANE NODE: the job of an agent start (engine.sh start-job)
start_job() {
    local r="$1" n="$2" node="$3" lj rc=0
    START_JOB=1
    job_begin || return 2
    lj="$(read_json "$(lane_file "$r" "$n")" 2>/dev/null)" || lj="{}"
    if start_node "$r" "$n" "$node"; then afk_post_decided "$r" "$n" "$node" "$lj"
    else rc=1; brief_late "$r" "$n" "$node" "$(lane_file "$r" "$n")" || true; fi
    # new for a tick: the node runs, or its start failed for good
    # shellcheck disable=SC2016  # jq text
    job_end "$r" "$n" '.nodes[$n] | .status == "running" or (.start_error // "") != ""'
    return "$rc"
}

# start_ok: 0 while this start may go on; else START_NO: gone (no lane file), lost (the claim does not name
# this process: taken back, taken over, the lane closes) or paused (a start of the chat on a lane that was
# paused before goes on). Reads the variables of start_node: f, node, me, paused0
start_ok() {
    local st pid paused
    START_NO=""
    [ -f "$f" ] || { START_NO=gone; return 1; }
    IFS=$'\x1f' read -r st pid paused < <(read_json "$f" 2>/dev/null | jq -r --arg n "$node" '[(.nodes[$n].status // ""), (.nodes[$n].claim.pid // "" | tostring), (if .paused == null then "" else "y" end)] | join("\u001f")')
    [ -f "$f" ] || { START_NO=gone; return 1; }
    # shellcheck disable=SC2154  # me: the process of start_node
    if [ "${st:-}" != starting ] || [ "${pid:-}" != "$me" ]; then START_NO=lost
    elif [ -n "${paused:-}" ] && { [ -n "${START_JOB:-}" ] || [ -z "$paused0" ]; }; then START_NO=paused; fi
    [ -z "$START_NO" ]
}
# start_halted: ends a start that start_ok or a step refused, with one line. The agent it made stays the
# lane's, for the next start or the close; of a lane that is gone it is closed here, with its tab. Reads the
# variables of start_node: n, node, pane and tab (what this start works with)
start_halted() {
    [ -n "$START_NO" ] || start_ok || true
    case "$START_NO" in
        paused) release_claim "the lane is paused"
            printf 'WAIT %s %s: the lane is paused; next: its start goes on after the resume\n' "$n" "$node" ;;
        gone) [ -z "$pane" ] || hx pane close "$pane" >/dev/null 2>&1
            [ -z "$tab" ] || hx tab close "$tab" >/dev/null 2>&1
            printf 'WAIT %s %s: the lane is closed; its start ends\n' "$n" "$node" ;;
        lost) printf 'WAIT %s %s: another start took it over, or it was taken back\n' "$n" "$node" ;;
        *) release_claim "a step of its start could not be recorded"
            printf 'WAIT %s %s: a step of its start could not be recorded; next: the next tick\n' "$n" "$node" ;;
    esac
    return 1
}

# start_memos_drop REPO: a tick that runs now read its agent list before this agent was there: it reads again
start_memos_drop() {
    local m
    for m in "$(lane_dir "$1")"/.tick-out.agents.*; do [ ! -f "$m" ] || : >"$m"; done 2>/dev/null
}

# start_kill PID: stop a start's process and all it started, and wait until it is gone
start_kill() {
    local i=0
    kill_tree "$1"
    while kill -0 "$1" 2>/dev/null && [ "$i" -lt 30 ]; do sleep 0.1; i=$((i + 1)); done
    ! kill -0 "$1" 2>/dev/null || kill -9 "$1" 2>/dev/null
    return 0
}

# claims_step REPO LANE FILE LANE-JSON [PAUSED]: each node that is starting: a claim whose process is gone is
# released (its start goes on when the node may run); one that runs past HERDR_GRAPH_START_LIMIT is stopped
# first, and said; else the start is left alone, and an agent that has no brief for too long is said
claims_step() {
    local r="$1" n="$2" f="$3" lj="$4" node pid id age agent why lim
    # (a lane whose JSON holds no "starting" text has no starting node: no jq)
    case "$lj" in *'"starting"'*) ;; *) return 0 ;; esac
    lim="$(start_num "${HERDR_GRAPH_START_LIMIT:-}" 300)"
    while IFS=$'\x1f' read -r node pid id age agent; do
        [ -n "$node" ] || continue
        if pid_is "$pid" "$id"; then
            if [ "$age" -lt "$lim" ]; then [ -n "${5:-}" ] || brief_late "$r" "$n" "$node" "$f" || true; continue; fi
            start_kill "$pid"
            why="its start ran past $lim s and was stopped"
            printf 'DO %s look; why: the start of %s ran past %s s and was stopped; it goes on from its last finished step (engine.sh why --lane %s)\n' "$n" "$node" "$lim" "$n"
        else why="its start stopped (process ${pid:-none} is gone)"; fi
        # shellcheck disable=SC2034  # read by the tick (engine.sh lane_tick)
        MOVED=1
        lane_sh claim --repo "$r" --lane "$n" --node "$node" --release --pid "${pid:-0}" \
            --wait-reason "${agent:+its agent $agent waits for its brief: }$why; it goes on when the node may run" >/dev/null
    done < <(jq -r --argjson now "$(($(date +%s) + ${HERDR_GRAPH_TEST_SKEW:-0}))" '(.nodes // {}) | to_entries[] | select(.value.status == "starting")
        | [.key, (.value.claim.pid // 0 | tostring), (.value.claim.ident // ""), ($now - ((.value.claim.at // "") | try fromdate catch $now) | tostring), (.value.start.agent // "")] | join("\u001f")' <<<"$lj")
}

# start_hold REPO LANE: before a lane ends (engine.sh close, done): every start that runs loses its claim to
# this process first, so each stops at its next step and no start of the lane begins meanwhile (lane.sh
# claim); then this waits until they are over (HERDR_GRAPH_START_HALT seconds for all, 60; 5 in a tick), and
# stops the ones that are left. start_unhold: the claims this process holds go back
start_hold() {
    local r="$1" n="$2" node pid id i=0 max k held=""
    max="$(start_num "${HERDR_GRAPH_START_HALT:-}" 60)"
    [ -z "${IN_ACT:-}" ] || max=5
    # read twice: a start claimed between the first read and the first claim taken here
    for k in 1 2; do
        [ "$k" -eq 1 ] || [ -n "$held" ] || break
        while IFS=$'\x1f' read -r node pid id; do
            [ -n "$node" ] && pid_is "$pid" "$id" && [ "$pid" != "$$" ] || continue
            lane_sh claim --repo "$r" --lane "$n" --node "$node" --take-from "$pid" --pid "$$" >/dev/null 2>&1 || continue
            held="$held$pid"$'\x1f'"$id"$'\n'
        done < <(read_json "$(lane_file "$r" "$n")" 2>/dev/null | jq -r '(.nodes // {}) | to_entries[] | select(.value.status == "starting") | [.key, (.value.claim.pid // 0 | tostring), (.value.claim.ident // "")] | join("\u001f")')
    done
    # the job that makes the lane's worktree (src/lanestart.sh): what it made is recorded before it stops
    IFS=$'\x1f' read -r pid id < <(read_json "$(lane_file "$r" "$n")" 2>/dev/null | jq -r '.queue.claim // empty | [(.pid // 0 | tostring), (.ident // "")] | join("\u001f")')
    if [ -n "${pid:-}" ] && [ "$pid" != "$$" ] && pid_is "$pid" "$id" &&
        lane_sh set --repo "$r" --lane "$n" --key queue_claim --value "$$" --take-from "$pid" >/dev/null 2>&1; then held="$held$pid"$'\x1f'"$id"$'\n'; fi
    [ -n "$held" ] || return 0
    # nothing of them runs after this: what they left creating is settled at once (engine.sh close)
    # shellcheck disable=SC2034  # read by close_lane
    START_HELD=0
    while IFS=$'\x1f' read -r pid id; do
        [ -n "$pid" ] || continue
        while pid_is "$pid" "$id" && [ "$i" -lt $((max * 10)) ]; do sleep 0.1; i=$((i + 1)); done
        ! pid_is "$pid" "$id" || start_kill "$pid"
    done <<<"$held"
}
start_unhold() {
    local node
    for node in $(read_json "$(lane_file "$1" "$2")" 2>/dev/null | jq -r --arg p "$$" '(.nodes // {}) | to_entries[] | select(.value.status == "starting" and ((.value.claim.pid // 0) | tostring) == $p) | .key'); do
        lane_sh claim --repo "$1" --lane "$2" --node "$node" --release --pid "$$" >/dev/null 2>&1
    done
    return 0
}
