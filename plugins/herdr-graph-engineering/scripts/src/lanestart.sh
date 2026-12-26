#!/usr/bin/env bash
# src/lanestart.sh -- sourced by engine.sh, after src/startjob.sh; not run by itself. Bash 3.2.
# The worktree and the workspace of a queued lane that starts (engine.sh start_queued). On a busy computer their
# create takes longer than the lane budget of a tick, so a job makes them, as an agent start (src/startjob.sh:
# the same slots, files and steps). The tick:
#   1. takes a slot and starts the job, engine.sh lane-job, which waits for its claim;
#   2. moves the lane to its first state with the claim of the job (.queue.claim) in the same write.
# Every step can be repeated. The job goes on only while the claim names it (lane_start_ok), and the claim ends in
# the write that sets the workspace, after its owned entry is recorded. A job that dies leaves its claim: the next
# tick starts another one, which looks at what is there before it makes anything:
#   - the intent (a `creating` worktree or workspace entry) is written only when no workspace was open on the
#     branch's checkout, so a workspace with the lane's name on that checkout is what this start made: taken;
#   - without an intent of the lane, such a workspace is somebody else's: never taken, and no second one is
#     opened beside it: the start fails and says so. A label alone says nothing.
# .lane_start holds since when the lane starts, .why (what the job waits for) and .late (start_late_step); it goes
# when a node runs (lane.sh node).
# Settings: HERDR_GRAPH_LANE_START_LIMIT (600) seconds, after which a tick stops the job;
# HERDR_GRAPH_LANE_SETTLE (10) seconds a job waits for a workspace that a stopped create may still open;
# HERDR_GRAPH_LANE_START_LATE (180) seconds after which a start is late.

# LANE_WS_JQ: def lane_ws: the workspace the lane owns, or "". def ws_unfinished($now; $age): a queued lane that has left
# QUEUED with no workspace and no claim (an older release ended the claim although its record failed): no node
# ran, no worktree of it was ever recorded, and no create of it is younger than $age seconds (one by hand)
# shellcheck disable=SC2016  # jq text
LANE_WS_JQ='
    def lane_ws: [(.owned // [])[] | select(.status == "owned" and (.kind == "worktree" or .kind == "workspace") and (.workspace // "") != "")][-1].workspace // "";
    def ws_unfinished($now; $age): .queue != null and .queue.claim == null and (.restored // null) == null and (.adopted // false) != true
        and ((.state // "") | IN("planning", "working", "reviewing", "monitoring"))
        and all((.nodes // {})[]; (.status // "waiting") == "waiting" and (.runs // 0) == 0)
        and all((.owned // [])[] | select((.kind == "worktree" or .kind == "workspace") and (.extra | not));
            .status == "failed" or (.status == "creating" and ($now - ((.at // "") | try fromdate catch 0)) >= $age));'

# lane_unfinished LANE-JSON: 0 for a lane of ws_unfinished
lane_unfinished() {
    case "$1" in *'"queue"'*) ;; *) return 1 ;; esac
    jq -e --argjson now "$(date +%s)" --argjson age "$(start_num "${HERDR_GRAPH_LANE_START_LATE:-}" 180)" "$LANE_WS_JQ"' ws_unfinished($now; $age)' >/dev/null 2>&1 <<<"$1"
}

# lane_launch REPO FILE LANE STATE [COND WHY]: the tick's part. With COND (the lane is queued and its condition holds:
# WHY) the lane moves to STATE; else the start goes on. 0: the job ran and the lane has its workspace (only
# with HERDR_GRAPH_START_JOB_WAIT); 1: it runs, or nothing started
lane_launch() {
    local r="$1" f="$2" n="$3" to="$4" cond="${5:-}" why="${6:-}" d o out cur
    d="$(lane_dir "$r")"
    if ! start_slot_take; then
        start_wait_add "$r" "$n"
        # a slot that was freed before that file was there wakes nobody: one more look
        if ! start_slot_take; then
            printf 'WAIT %s start: %s starts run now (the limit, HERDR_GRAPH_START_JOBS); next: one of them ends\n' "$n" "$(start_num "${HERDR_GRAPH_START_JOBS:-}" 3)"
            return 1
        fi
    fi
    rm -f "$(start_wait_file "$r" "$n")"
    if ! o="$(mktemp "$d/.start-out.XXXXXX" 2>/dev/null)"; then lock_rmdir "$START_SLOT"; printf 'WAIT %s start: no file for its job in %s; next: the next tick\n' "$n" "$d"; return 1; fi
    start_spawn "$o" lane-job --repo "$r" --lane "$n"
    if [ -n "$cond" ]; then
        out="$(lane_sh transition --repo "$r" --lane "$n" --to "$to" --reason "start condition holds: $why" --if-after "$cond" --pid "$START_PID" 2>&1)"
    else out="$(lane_sh set --repo "$r" --lane "$n" --key queue_claim --value "$START_PID" 2>&1)"; fi || {
        start_unspawn "$o"
        # the condition changed after this tick read it (read again under the lane lock): the next tick reads
        # the new one
        case "$out" in
            *"start condition is "*) cur="${out#*start condition is }"; printf 'WAIT %s queued: the start condition changed to %s while it started; next: the next tick\n' "$n" "${cur%% now*}" ;;
            *) printf 'WAIT %s start: %s; next: the next tick\n' "$n" "$(head -1 <<<"$out")" ;;
        esac
        return 1
    }
    # the row leaves QUEUED now; the final view of this tick is built again also when the start fails
    # shellcheck disable=SC2034  # read by the tick (engine.sh lane_tick)
    MOVED=1
    view_move "$d" "$r" "$f"
    if ! start_await "$d" 0; then printf 'DID %s start: its worktree is made by a job (process %s)\n' "$n" "$START_PID"; return 1; fi
    jq -e "$LANE_WS_JQ"' .queue.claim == null and .state != "queued" and lane_ws != ""' >/dev/null 2>&1 <<<"$(read_json "$f")"
}

# lane_job REPO LANE: the job (engine.sh lane-job)
lane_job() {
    local rc=0
    job_begin || return 2
    lane_start_work "$1" "$2" || rc=1
    # new for a tick: the lane has its workspace, or its start failed for good. Else (Herdr gave no answer, git
    # still works) the timer's next tick tries again
    job_end "$1" "$2" '.queue.claim == null'
    return "$rc"
}

# lane_start_ok: 0 while the claim names this process and the lane is not paused. Reads f of lane_start_work
lane_start_ok() {
    [ -f "$f" ] && read_json "$f" 2>/dev/null | jq -e --arg p "$$" '((.queue.claim.pid // 0) | tostring) == $p and .queue.claim.ends != true and (.paused // null) == null' >/dev/null 2>&1
}
# lane_start_why TEXT: what the start waits for now (.lane_start.why; "": nothing)
lane_start_why() {
    [ "$(read_json "$f" | jq -r '.lane_start.why // ""')" = "$1" ] || lane_sh set --repo "$r" --lane "$n" --key start_why --value "$1" >/dev/null 2>&1
}
# lane_start_stop TEXT: this try ends and the claim stays, so the next tick goes on
lane_start_stop() {
    lane_start_why "$1"
    printf 'WAIT %s start: %s; next: the next tick goes on\n' "$n" "$1"
    return 1
}
# lane_start_fail TEXT: the start failed for good: back to QUEUED with the error
lane_start_fail() {
    ! lane_start_ok || {
        [ -z "$ent" ] || lane_sh own --repo "$r" --lane "$n" --kind "$kind" --entry "$ent" --failed "$1" >/dev/null
        lane_sh set --repo "$r" --lane "$n" --key queue_error --value "$1" >/dev/null
        printf 'DO %s start-queued; why: %s\n' "$n" "$1"
    }
    return 1
}
# phys PATH: the resolved path, or PATH when it is no folder
phys() { (cd "$1" 2>/dev/null && pwd -P) || printf '%s\n' "$1"; }
# lane_checkout: CO is the checkout of the branch br ("" when none), CO_BUSY 1 while git still makes it
lane_checkout() {
    local out
    CO="" CO_BUSY=0
    out="$(git -C "$r" worktree list --porcelain 2>/dev/null | awk -v b="branch refs/heads/$br" '
        /^worktree / {p = substr($0, 10); hit = 0; next}
        $0 == b {co = p; hit = 1; next}
        hit && /^locked initializing/ {busy = 1}
        END {if (co != "") printf "%d%s\n", busy, co}')"
    [ -n "$out" ] || return 0
    CO_BUSY="${out%"${out#?}"}" CO="${out#?}"
    [ -d "$CO" ] || CO="" CO_BUSY=0
}
# lane_workspaces: the workspaces on CO, into WS_OURS (with the lane's name) and WS_OTHER; 1 when Herdr gave no list
lane_workspaces() {
    local list w l p
    WS_OURS="" WS_OTHER=""
    list="$(hx workspace list 2>/dev/null)" && jq -e '.result.workspaces | arrays' >/dev/null 2>&1 <<<"$list" || return 1
    [ -n "$CO" ] || return 0
    while IFS=$'\x1f' read -r w l p; do
        [ -n "$w" ] && [ -n "$p" ] || continue
        [ "$p" = "$CO" ] || [ "$(phys "$p")" = "$(phys "$CO")" ] || continue
        if [ "$l" = "$n" ]; then WS_OURS="$w"; else WS_OTHER="$w"; fi
    done < <(jq -r '.result.workspaces[] | [(.workspace_id // ""), (.label // ""), (.worktree.checkout_path // .checkout_path // "")] | join("\u001f")' <<<"$list")
    return 0
}
# lane_made SECONDS: what a create of this start made (its intent is recorded): waits while git works on the
# checkout, then up to SECONDS for the workspace. 0 with CO and WS_OURS (or "": none came); 1: no answer of Herdr
lane_made() {
    local i=0
    while :; do
        lane_checkout
        if [ "$CO_BUSY" -eq 1 ]; then
            lane_start_ok || return 1
            lane_start_why "git still makes the checkout $CO"
            sleep 1; continue
        fi
        lane_workspaces || return 1
        [ -z "$WS_OURS" ] && [ "$i" -lt "$1" ] || return 0
        sleep 1; i=$((i + 1))
    done
}

lane_start_work() {
    local r="$1" n="$2" f lj br base qpath ws="" ent="" kind="" out err="" why bc="" i settle CO="" CO_BUSY=0 WS_OURS="" WS_OTHER=""
    local cargs=()
    f="$(lane_file "$r" "$n")"
    lane_start_ok || { printf 'WAIT %s start: it was taken back, or the lane is paused\n' "$n"; return 1; }
    lj="$(read_json "$f")" || return 1
    settle="${HERDR_GRAPH_LANE_SETTLE:-10}"
    case "$settle" in '' | *[!0-9]*) settle=10 ;; esac
    why="$(jq -r '.state_reason // "" | if startswith("start condition holds: ") then .[23:] else "its start goes on" end' <<<"$lj")"
    br="$(jq -r '.branch // ""' <<<"$lj")" base="$(jq -r '.queue.base // ""' <<<"$lj")" qpath="$(jq -r '.queue.path // ""' <<<"$lj")"
    [ -n "$br" ] || { lane_start_fail "the lane has no branch"; return 1; }
    herdr_bin || { lane_start_stop "herdr is not available"; return 1; }
    # recorded already: only the last write is missing
    ws="$(jq -r "$LANE_WS_JQ lane_ws" <<<"$lj")"
    if [ -z "$ws" ]; then
        # the unfinished intent of an earlier try
        IFS=$'\x1f' read -r ent kind < <(jq -r '[(.owned // [])[] | select(.status == "creating" and (.kind == "worktree" or .kind == "workspace") and (.extra | not))][-1] // empty | [(.n | tostring), .kind] | join("\u001f")' <<<"$lj")
        if [ -n "$ent" ]; then
            lane_checkout
            [ -z "$CO" ] || lane_made "$settle" || { lane_start_stop "Herdr gave no list of its workspaces"; return 1; }
            # a worktree somewhere else is not the one this start asked for; nor can one be opened that is gone
            if { [ -n "$CO" ] && [ "$kind" = worktree ] && [ -n "$qpath" ] && [ "$(phys "$CO")" != "$(phys "$qpath")" ]; } || { [ -z "$CO" ] && [ "$kind" = workspace ]; }; then
                lane_sh own --repo "$r" --lane "$n" --kind "$kind" --entry "$ent" --failed "found absent: branch $br has ${CO:-no checkout}" >/dev/null
                ent="" kind="" WS_OURS=""
            fi
            ws="$WS_OURS"
        else
            lane_checkout
        fi
        if [ -z "$ws" ]; then
            # a workspace that is there now is not of this start: never taken, and none is opened beside it
            lane_workspaces || { lane_start_stop "Herdr gave no list of its workspaces"; return 1; }
            out="${WS_OTHER:-$WS_OURS}"
            [ -z "$out" ] || { lane_start_fail "workspace $out is open on $CO and is not of this lane: close it, or give the lane another branch"; return 1; }
            lane_start_ok || return 1
        fi
        if [ -z "$ws" ] && [ -n "$CO" ]; then
            # the checkout is there with no workspace: opened (of an earlier try of this start: still its worktree)
            if [ -z "$ent" ]; then
                kind=workspace
                ent="$(lane_sh own --repo "$r" --lane "$n" --kind workspace --intent | awk '/^ENTRY / {print $2}')"
                [ -n "$ent" ] || { lane_start_stop "its intent could not be recorded"; return 1; }
            fi
            out="$(hx worktree open --cwd "$r" --path "$CO" --label "$n" --no-focus 2>&1)" || err="herdr worktree open: $(head -1 <<<"$out")"
        elif [ -z "$ws" ]; then
            # a new branch starts from the fresh remote base (fresh_base); its commit is recorded
            if ! git -C "$r" rev-parse -q --verify "refs/heads/$br" >/dev/null; then
                base="$(fresh_base "$r" "$base")"
                [ -z "$base" ] || bc="$(git -C "$r" rev-parse -q --verify "$base^{commit}" 2>/dev/null)" || bc=""
                [ -z "$bc" ] || lane_sh set --repo "$r" --lane "$n" --key base_commit --value "$bc" >/dev/null
            fi
            cargs=(--cwd "$r" --branch "$br")
            [ -z "$base" ] || cargs+=(--base "$base")
            [ -z "$qpath" ] || cargs+=(--path "$qpath")
            if [ -z "$ent" ]; then
                kind=worktree
                ent="$(lane_sh own --repo "$r" --lane "$n" --kind worktree --intent | awk '/^ENTRY / {print $2}')"
                [ -n "$ent" ] || { lane_start_stop "its intent could not be recorded"; return 1; }
            fi
            lane_start_ok || return 1
            out="$(hx worktree create ${cargs[@]+"${cargs[@]}"} --label "$n" --no-focus 2>&1)" || err="herdr worktree create: $(head -1 <<<"$out")"
        fi
        if [ -z "$ws" ]; then
            [ -n "$err" ] || ws="$(jq -r '.result.workspace.workspace_id // ""' <<<"$out" 2>/dev/null)"
            [ -n "$err" ] || [ -n "$ws" ] || err="herdr gave no workspace id: $(head -1 <<<"$out")"
            if [ -z "$ws" ]; then
                # an answer can be an error with the worktree there (a timeout, or an earlier create that went on in Herdr)
                lane_checkout
                if [ -n "$CO" ]; then
                    lane_made "$settle" || { lane_start_stop "Herdr gave no list of its workspaces"; return 1; }
                    ws="$WS_OURS"
                    # the worktree of this start, with no workspace yet: the next try opens it
                    [ -n "$ws" ] || [ "$kind" != worktree ] || { lane_start_stop "$err"; return 1; }
                fi
                [ -n "$ws" ] || { lane_start_fail "$err"; return 1; }
            fi
        fi
        lane_checkout
        # recorded also when the claim is lost now (the lane closes): its close then releases it
        out=(--entry "$ent" --workspace "$ws")
        [ "$kind" != worktree ] || out+=(--path "$CO")
        i=0
        until lane_sh own --repo "$r" --lane "$n" --kind "$kind" ${out[@]+"${out[@]}"} >/dev/null 2>&1; do
            i=$((i + 1))
            [ "$i" -lt 3 ] || { lane_start_stop "its workspace $ws could not be recorded"; return 1; }
            sleep 1
        done
    fi
    lane_start_ok || { printf 'WAIT %s start: it was taken back, or the lane is paused\n' "$n"; return 1; }
    # the workspace is recorded: the claim ends in the same write
    lane_sh set --repo "$r" --lane "$n" --key workspace --value "$ws" >/dev/null 2>&1 || { lane_start_stop "its workspace $ws could not be recorded"; return 1; }
    printf 'DID %s queued lane started: %s; type %s\n' "$n" "$why" "$(jq -r "$LANE_TYPE_JQ type_text" <<<"$lj")"
    return 0
}

# start_late_step REPO LANE LANE-JSON: a start that did not end in HERDR_GRAPH_LANE_START_LATE seconds (180): one DO
# line (an event, notify.sh do, one per reason) and .lane_start.late {why, run}: the lane then shows under NEEDS
# YOU with both (src/state.sh start_late), never as working. The start ends when a node runs. A lane whose
# first step is no agent, a paused one, and one that waits for the agent cap of the user are not late
start_late_step() {
    local r="$1" n="$2" lj="$3" why run was nd
    case "$lj" in *'"lane_start"'*) ;; *) return 0 ;; esac
    # act runs more than once in a tick
    [ "${LATE_LANE:-}" != "$n" ] || return 0
    LATE_LANE="$n"
    IFS=$'\x1f' read -r why run was nd < <(jq -r --argjson now "$(($(date +%s) + ${HERDR_GRAPH_TEST_SKEW:-0}))" --argjson late "$(start_num "${HERDR_GRAPH_LANE_START_LATE:-}" 180)" "$STATE_JQ$LANE_WS_JQ"'
        . as $l | (.lane_start.late.why // "") as $was | "engine.sh start --lane \(.lane)" as $start
        | (if (starts | not) or ($now - ((.lane_start.since // "") | try fromdate catch $now)) < $late then {}
           elif .queue != null and lane_ws == "" then {node: "-", why: ("its worktree is not ready" + (if (.lane_start.why // "") != "" then ": \(.lane_start.why)" else "" end)), run: $start}
           else ([.graph | keys_unsorted[] | . as $k | select($l | current == $k and .graph[$k].agent != null)][0]) as $k
               | if $k == null then {} else .nodes[$k] as $s
                   | if $s.trust != null then {node: $k, why: "\($k): \(if ($s.wait // "" | test(" waits on ")) then $s.wait else "its agent \($s.trust.agent) waits on a dialog in pane \($s.trust.pane)" end)", run: "herdr agent focus \($s.trust.agent)"}
                     elif ($s.start_error // "") == "" and (($s.wait // "") | test("^agent cap [0-9]+ reached$")) then {}
                     else {node: $k, why: "\($k): \([$s.start_error, $s.wait, "its agent is not there yet"] | map(select((. // "") != ""))[0])", run: $start} end end end)
        | [(.why // "" | gsub("[\r\n\t\u001f]+"; " ") | .[0:240]), (.run // ""), $was, (.node // "-")] | join("\u001f")' <<<"$lj" 2>/dev/null)
    if [ "${why:-}" != "${was:-}" ]; then
        lane_sh set --repo "$r" --lane "$n" --key start_late --value "$why" --text "$run" >/dev/null 2>&1
        # shellcheck disable=SC2034  # read by the tick (engine.sh lane_tick)
        MOVED=1
    fi
    [ -z "${why:-}" ] || printf 'DO %s start-late %s: %s; run: %s\n' "$n" "$nd" "${why#"$nd: "}" "$run"
    return 0
}

# start_lane REPO LANE: engine.sh start --lane L with no --node: the one command that repairs a start. What runs
# of it is stopped, and it goes on from what is there
start_lane() {
    local r="$1" n="$2" f lj st pid id nd
    f="$(lane_file "$r" "$n")"
    lj="$(read_json "$f")" || return 1
    st="$(jq -r 'if .paused != null then "paused" elif .state == "queued" and (.queue.error // "") == "" then "queued" else .state // "" end' <<<"$lj")"
    case "$st" in
        paused) printf 'NOT STARTED: lane %s is paused; engine.sh resume --lane %s first\n' "$n" "$n"; return 6 ;;
        queued) printf 'NOT STARTED: lane %s is queued; lane.sh set --lane %s --key after --value now starts it\n' "$n" "$n"; return 6 ;;
        merged | done | closed) printf 'NOT STARTED: lane %s is %s\n' "$n" "$st"; return 6 ;;
    esac
    while IFS=$'\x1f' read -r nd pid id; do
        ! pid_is "$pid" "$id" || start_kill "$pid"
        [ "$nd" = - ] || lane_sh claim --repo "$r" --lane "$n" --node "$nd" --release --pid "$pid" >/dev/null 2>&1
    done < <(jq -r '(.queue.claim // empty | ["-", (.pid // 0 | tostring), (.ident // "")] | join("\u001f")),
        ((.nodes // {}) | to_entries[] | select(.value.status == "starting") | [.key, (.value.claim.pid // 0 | tostring), (.value.claim.ident // "")] | join("\u001f"))' <<<"$lj")
    # a start that failed is tried again
    [ "$st" != queued ] && [ -z "$(jq -r '.queue.error // ""' <<<"$lj")" ] || lane_sh set --repo "$r" --lane "$n" --key after --value now >/dev/null || return 1
    if jq -e "$LANE_WS_JQ"' lane_ws != "" or .queue == null' >/dev/null <<<"$lj"; then
        nd="$(read_json "$f" | jq -r "$STATE_JQ"'. as $l | current as $k | if $k != null and $l.graph[$k].agent != null and (($l.nodes[$k].status // "waiting") == "waiting") then $k else "" end')"
        [ -n "$nd" ] || { printf 'NOTHING TO START: no agent step of lane %s is ready (engine.sh why --lane %s)\n' "$n" "$n"; return 6; }
        start_node "$r" "$n" "$nd"
        return
    fi
    bash "$HERE/engine.sh" tick --repo "$r" --lane "$n" --no-gh --wait
}
