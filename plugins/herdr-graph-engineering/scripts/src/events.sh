#!/usr/bin/env bash
# src/events.sh -- sourced by notify.sh after common.sh, afk.sh and panes.sh; not run by itself.
# The events of one session: what the facts say now (reconcile), what is pending (take), and the
# push fallback. The state file is only ever written under its own lock.
# shellcheck disable=SC2016

clock() { printf '%s\n' "${HERDR_GRAPH_CLOCK:-$(date +%s)}"; }

STOP_HOLD="${HERDR_GRAPH_STOP_HOLD:-30}" REARM="${HERDR_GRAPH_REARM:-60}"
REMIND_1="${HERDR_GRAPH_REMIND_1:-300}" REMIND_2="${HERDR_GRAPH_REMIND_2:-900}"
SWEEP="${HERDR_GRAPH_SWEEP:-300}" PUSH_GAP="${HERDR_GRAPH_PUSH_GAP:-60}"
# how old a finished agent's screen read may be on the event path (HERDR_GRAPH_DRIFT_AGE, 5 s): an
# agent whose state (status, seq, run) changed is read at once all the same (drift.sh refresh); the
# panel's tick raises it to 10
DRIFT_AGE="${HERDR_GRAPH_DRIFT_AGE:-5}"
case "$DRIFT_AGE" in '' | *[!0-9]*) DRIFT_AGE=5 ;; esac

SCAN_NO_DRIFT=""

events_file() { printf '%s/%s.events.json\n' "$(session_dir)" "$1"; }

sessions() { # every session that has a pane: one yq for every session file (one line each)
    local f files=() panes=() p i=0
    for f in "$(session_dir)"/*.yaml; do [ -f "$f" ] && files+=("$f"); done
    [ ${#files[@]} -gt 0 ] || return 0
    while IFS= read -r p; do panes+=("$p"); done < <(yq -N -r '.pane // "" | tostring | sub("\n"; " ")' ${files[@]+"${files[@]}"} 2>/dev/null)
    # a file yq cannot read (or one of two documents) shifts the lines: each file by itself, as before
    if [ ${#panes[@]} -ne ${#files[@]} ]; then
        panes=()
        for f in ${files[@]+"${files[@]}"}; do panes+=("$(yq -r '.pane // ""' "$f" 2>/dev/null)"); done
    fi
    while [ "$i" -lt ${#files[@]} ]; do
        f="${files[$i]##*/}"
        [ -z "${panes[$i]}" ] || printf '%s\n' "${f%.yaml}"
        i=$((i + 1))
    done
}

orchestrator_name() { # session
    session_json "$1" | jq -r --arg s "$1" 'if (.orchestrator // "") != "" then .orchestrator else $s end'
}

# The live agent that is this session's orchestrator: its pane AND its name still match, so a
# message never reaches another agent that took the name, or whatever runs in the pane now.
# No agent there: a Herdr restart moved it, and session_rebind records its pane by name.
orchestrator_agent() { # session -> the agent's JSON
    local pane name list hit f other orch_file orch_sess
    pane="$(session_json "$1" | jq -r '.pane // ""')" name="$(orchestrator_name "$1")"
    [ -n "$pane" ] && herdr_bin || return 1
    list="$(hx agent list 2>/dev/null)" || return 1
    jq -ce --arg p "$pane" --arg n "$name" '[.result.agents[]? | select(.pane_id == $p and .name == $n)][0] // empty' <<<"$list" 2>/dev/null && return 0
    session_rebind "$1" "$list" && return 0
    # Herdr drops an agent's name at a restart or manual resume (clients without a SessionStart
    # hook, such as agy): when an unnamed agent sits in this session's pane, no live agent holds
    # the name, and panes/<pane>.orch (else unique session claim) agrees on this owner, give the name back.
    hit="$(jq -ce --arg p "$pane" --arg n "$name" 'select(all(.result.agents[]?; .name != $n))
        | [.result.agents[]? | select(.pane_id == $p and (.name // "") == "")][0] // empty' <<<"$list" 2>/dev/null)" || return 1
    orch_file="$(panes_dir)/$(pane_key "$pane").orch"
    orch_sess=""
    [ ! -f "$orch_file" ] || orch_sess="$(tr -d '\r\n' <"$orch_file" 2>/dev/null)"
    if [ -n "$orch_sess" ]; then
        [ "$(orchestrator_name "$orch_sess")" = "$name" ] || return 1
    else
        for f in "$(session_dir)"/*.yaml; do
            [ -f "$f" ] || continue
            other="$(path_base "$f" .yaml)"
            [ "$other" != "$1" ] || continue
            [ "$(session_json "$other" | jq -r '.pane // ""')" = "$pane" ] && [ "$(orchestrator_name "$other")" != "$name" ] && return 1
        done
    fi
    hx agent rename "$pane" "$name" >/dev/null 2>&1 || return 1
    jq -c --arg n "$name" '.name = $n' <<<"$hit"
}

state_read() { # session
    local s def='{}'
    # the default through a variable: bash 3.2 reads "${s:-{\}}" as {\}
    s="$(jq -c 'objects' "$(events_file "$1")" 2>/dev/null)" || s=""
    jq -c '{open: {}, sent: {}, swept_at: 0, last_push: 0, notifications: "", gone_told: false, draft_told: false, acks: {}} + .' <<<"${s:-$def}"
}

# Change the state under its lock: jq program (input: the state), extra jq args.
STATE_LOCK=""
state_lock() { # session
    local tries=0
    STATE_LOCK="$(events_file "$1").lock"
    mkdir -p "$(session_dir)"
    while ! lock_mkdir "$STATE_LOCK"; do
        lock_reap "$STATE_LOCK" && continue
        tries=$((tries + 1))
        [ "$tries" -lt 200 ] || return 1
        sleep 0.05
    done
    lock_pid_write "$STATE_LOCK"
}
state_unlock() { [ -n "$STATE_LOCK" ] && rm -rf "$STATE_LOCK"; STATE_LOCK=""; }
state_write() { # session, state JSON
    local f old
    f="$(events_file "$1")"
    old="$(state_read "$1")"
    printf '%s\n' "$2" >"$f.$$" && mv "$f.$$" "$f" || return 1
    event_log "$1" "$old" "$2"
}

# The event log (event_log_file): what changed between two states of a session, one JSON line
# per change, for anyone who watches (events.sh watch). Kinds: opened, delivered, reminder,
# acked, closed. A line holds names, reason codes, the run and the ref, never a note or any text
# of an agent. An acked or closed line says who handled it: by engine (the facts moved on; only
# for events that need nothing more from anyone), orchestrator (notify.sh ack) or user (an
# answer). Written under the session's state lock; a line is one append. Past
# HERDR_GRAPH_EVENT_LOG_MAX bytes (1048576) the log moves to events.jsonl.1 and starts again,
# under one global lock (event_log_rotate).
# The log never stops an event: a failed write is ignored.
EVENT_LOG_JQ='
    def line($kind): {at: $now, time: ($now | todate), session: $s, kind: $kind,
        repo: (.repo // ""), lane: (.lane // ""), node: (.node // ""), reason: (.reason // ""),
        run: (.run // ""), ref: (.ref // ""), reminders: (.reminders // 0), manual: (.manual // false)}
        + (if .reraised == true then {reraised: true} else {} end)
        + (if $kind | IN("acked", "closed") then {by: (if .acked != true then "engine"
              elif (.ack_note // "") == "answered" then "user" else "orchestrator" end)} else {} end);
    ($old[0].open // {}) as $bo | ($new[0].open // {}) as $ao
    | ($ao | to_entries[] | .key as $k | .value as $e | $bo[$k] as $o
        | if $o == null then $e | line("opened")
          else (if ($o.acked != true) and ($e.acked == true) then $e | line("acked") else empty end),
               (if $o.delivered_at == null and $e.delivered_at != null and ($e.acked != true) then $e | line("delivered") else empty end),
               (if ($e.reminders // 0) > ($o.reminders // 0) then $e | line("reminder") else empty end)
          end),
      ($bo | to_entries[] | select(.key | in($ao) | not) | .value | line("closed"))'
event_log() { # session, old state JSON, new state JSON
    local log lines max size
    # the states through files: a state can be larger than one argument may be (128 KiB on Linux)
    lines="$(jq -nc --arg s "$1" --slurpfile old <(printf '%s' "$2") --slurpfile new <(printf '%s' "$3") --argjson now "$(clock)" "$EVENT_LOG_JQ" 2>/dev/null)" || return 0
    [ -n "$lines" ] || return 0
    log="$(event_log_file)" max="${HERDR_GRAPH_EVENT_LOG_MAX:-1048576}"
    mkdir -p "${log%/*}" 2>/dev/null || return 0
    size=0; [ ! -f "$log" ] || size="$(wc -c <"$log" 2>/dev/null | tr -d ' ')"
    [ "${size:-0}" -lt "$max" ] || event_log_rotate "$log" "$max"
    printf '%s\n' "$lines" >>"$log" 2>/dev/null
    event_hooks "$lines"
    return 0
}

# event_log_rotate LOG MAX: the log is global, every session writes it, and each session holds only
# its own state lock. So the move is one step under one lock next to the log (LOG.rotate, stale by
# lock_reap): the holder reads the size again, since another session may have moved it already, and
# a session that finds the lock held leaves the move to its holder. A second move in a row would
# put a fresh log over LOG.1 and lose the history.
event_log_rotate() { # log, max bytes
    local l="$1.rotate" size
    if ! lock_mkdir "$l"; then
        lock_reap "$l" && lock_mkdir "$l" || return 0
    fi
    lock_pid_write "$l"
    size="$(wc -c <"$1" 2>/dev/null | tr -d ' ')"
    [ "${size:-0}" -lt "$2" ] || mv -f "$1" "$1.1" 2>/dev/null
    rm -rf "${l:?}"
}

# The registered hooks (events.sh hook add) whose filter matches a line: each runs detached, in
# its own hook-run.sh, which stops it after its timeout and logs a failure. Nothing here waits
# for a hook. At most HERDR_GRAPH_HOOK_RUNNERS (4) runners of one hook live at a time (hook_start):
# a later event waits in the hook's queue, which a runner takes before it ends.
event_hooks() { # event JSON lines
    local dir name line
    dir="$(event_hooks_dir)"
    set -- "$1" "$dir"/*.json
    [ -f "${2:-}" ] || return 0
    while IFS= read -r name && IFS= read -r line; do
        [ -n "$name" ] || continue
        hook_start "$dir" "$name" "$line"
    done < <(jq -rn --rawfile lines <(printf '%s\n' "$1") "$EVENT_MATCH_JQ"'
        [inputs | objects | select((.name // "") | test("^[A-Za-z0-9._-]+$"))] as $hooks
        | $lines | split("\n")[] | select(. != "") | . as $raw | fromjson? | objects | . as $e
        | $hooks[] | select(. as $h | $e | event_match($h.filter // {})) | .name, $raw' "${@:2}" 2>/dev/null)
}

# hook_live DIR NAME: the count of live runners of a hook (their .run.<name>.<pid> files; a dead
# one's file is removed), builtins only
hook_live() { # dir name
    local f n=0
    for f in "$1"/.run."$2".*; do
        [ -e "$f" ] || continue
        if kill -0 "${f##*.}" 2>/dev/null; then n=$((n + 1)); else rm -f "$f"; fi
    done
    printf '%s\n' "$n"
}

# hook_start DIR NAME LINE: a runner for this event, while the hook has fewer than
# HERDR_GRAPH_HOOK_RUNNERS live ones; else the event goes to the hook's queue, and a runner starts
# only when none is left to take it. The starter writes the runner's file itself, so a burst counts
# each runner at once.
hook_start() { # dir name line
    local cap p
    cap="${HERDR_GRAPH_HOOK_RUNNERS:-4}"
    case "$cap" in '' | *[!0-9]* | 0) cap=4 ;; esac
    if [ "$(hook_live "$1" "$2")" -lt "$cap" ]; then
        nohup bash "$HERE/hook-run.sh" "$2" "$3" </dev/null >/dev/null 2>&1 &
        p=$!
        : >"$1/.run.$2.$p" 2>/dev/null
        return 0
    fi
    printf '%s\n' "$3" >>"$1/.queue.$2" 2>/dev/null
    [ "$(hook_live "$1" "$2")" -eq 0 ] || return 0
    nohup bash "$HERE/hook-run.sh" "$2" --drain </dev/null >/dev/null 2>&1 &
    p=$!
    : >"$1/.run.$2.$p" 2>/dev/null
    return 0
}
state_change() { # session, jq program, jq args...
    local s="$1" prog="$2" out
    shift 2
    state_lock "$s" || return 1
    out="$(state_read "$s" | jq -c "$@" "$prog")" && state_write "$s" "$out"
    state_unlock
}

# A notification to the user. Herdr can show nothing and still exit 0 (notifications are off by
# default): that is remembered and said.
user_notify() { # session, title, body
    local out
    herdr_bin || return 0
    out="$(hx notification show "$2" --body "$3" --sound request 2>/dev/null)" || out=""
    if [ "$(jq -r '.result.shown // empty | tostring' <<<"$out" 2>/dev/null)" = true ]; then
        state_change "$1" '.notifications = "on"'
    elif jq -e '.result.shown == false' >/dev/null 2>&1 <<<"$out"; then
        state_change "$1" '.notifications = "off"'
    fi
}

sweep_due() { # session
    [ $(($(clock) - $(state_read "$1" | jq -r .swept_at))) -ge "$SWEEP" ]
}

# Acknowledged events (notify.sh ack, lane.sh answer) are kept in .acks by their fact: what
# happened, without the lane's record count, so writing the lane brings nothing back. A question
# of the lane's is its id. A node's event is its run, its ref and its stamp: when the evidence
# was written (a hook claim, a result file) or the gate's run.
# holds: an acknowledgement of a node's event ends when the node leaves running and blocked or
# gets a new run; one whose evidence has no stamp (a screen, Herdr's state) also when the agent
# is seen working again, or blocked after something else.
ACK_JQ='
    def fp: if (.drift != true) and ((.ref // "") | test("^q[0-9]+$")) then [.repo, .lane, "q", .ref] | join("|")
            else [.repo, .lane, .node, .reason, (.run // ""), (.ref // ""), (.stamp // "")] | join("|") end;
    def holds($view): . as $a
        | ($a.drift != true)
          or (([$view[] | select(.root == $a.repo and .lane == $a.lane) | .nodes[] | select(.node == $a.node)][0]) as $n
              | $n == null
                or (($n.status | IN("running", "blocked")) and (($a.run // "") == "" or $n.run == $a.run)
                    and (($a.stamp // "") != "" or ($n.live != "working" and ($n.live != "blocked" or $a.reason == "blocked")))));
    def ackof($note; $now): {repo, lane, node, reason, run: (.run // ""), stamp: (.stamp // ""), drift: (.drift // false), note: $note, at: $now};
    def capacks: .acks |= (to_entries | sort_by(.value.at) | .[-200:] | from_entries);'

# Mark the open events of a lane handled. Prints each; fails when none matches. Without a reason, an
# event that only waits for the user (awaiting-user, never delivered) is left out. Returns 2 when the
# state lock stays busy (state_lock gave up): the events are not read, so none is said to be missing.
ack_events() { # session, lane, node or "" (every node; "-": the lane's own), reason or "", note
    local found
    state_lock "$1" || return 2
    found="$(state_read "$1" | jq -c --arg l "$2" --arg n "$3" --arg r "$4" \
        '[.open[] | select(.lane == $l and ($n == "" or .node == (if $n == "-" then "" else $n end)) and (if $r == "" then .deliver != false else .reason == $r end))]')"
    if [ "$(jq length <<<"$found")" -eq 0 ]; then
        state_unlock
        return 1
    fi
    state_write "$1" "$(state_read "$1" | jq -c --slurpfile f <(printf '%s' "$found") --arg note "$5" --argjson now "$(clock)" "$ACK_JQ"'
        reduce $f[0][] as $e (.; .acks[$e.fp // $e.key] = ($e | ackof($note; $now))
            | .open[$e.key] |= (.acked = true | .ack_note = $note | .delivered_at //= $now | .due = false | .notify_due = false | .manual = false))
        | capacks')"
    state_unlock
    jq -r '.[] | "ACKED \(.lane)/\(if .node != "" then .node else "-" end) \(.reason)"' <<<"$found"
}

# The user's answer to a node's question (lane.sh answer) acknowledges the claim that asked it,
# for the lane's owner. The claim is read like drift.sh reads it (hook claim, then result file).
# A screen's claim leaves the cache while the node is blocked: then the session's own record
# of the question event, open or closed, says what was asked.
answered_event() { # repo, lane, node
    local f dir run output owner entry root claim s ack=""
    f="$(lane_file "$1" "$2")" dir="$(lane_dir "$1")"
    [ -f "$f" ] || return 0
    owner="$(yq -r '.owner // ""' "$f")" run="$(yq -r ".nodes[\"$3\"].run // \"\"" "$f")"
    output="$(yq -r ".nodes[\"$3\"].output // \"\"" "$f")"
    claim="$(jq -c --arg r "$run" 'select(.run == $r and (.kind | IN("none", "permission") | not)) | .stamp = (.at // "")' "$(claim_file "$dir" "$2" "$3")" 2>/dev/null)"
    [ -n "$claim" ] || claim="$(file_claim "$3" "$run" "$output")"
    entry="$(repo_entry "$1")" && root="${entry#*$'\t'}"
    [ -z "$claim" ] || ack="$(jq -c --arg repo "${root:-$1}" --arg l "$2" --arg n "$3" --arg run "$run" '
        select(.kind == "question" or .result == "question")
        | {repo: $repo, lane: $l, node: $n, reason: "question", run: $run, ref: (.ref // ""), stamp: (.stamp // ""), drift: true}' <<<"$claim")"
    for s in $(sessions); do
        [ "$(orchestrator_name "$s")" = "$owner" ] || continue
        state_change "$s" "$ACK_JQ"'
            (if $e != null then $e
             else [(.open + .sent)[] | select(.repo == $repo and .lane == $l and .node == $n and .reason == "question" and .run == $run)]
                  | max_by(.first_seen) end) as $q
            | if $q == null then . else .acks[$q | fp] = ($q | ackof("answered"; $now)) | capacks end' \
            --argjson e "${ack:-null}" --arg repo "${root:-$1}" --arg l "$2" --arg n "$3" --arg run "$run" --argjson now "$(clock)"
    done
}

# What the facts say needs the orchestrator or the user now, one object per condition.
# $ask: auto-ask acts (src/afk.sh autoask_active); then a question never put to the user is ask-user.
# A plan approval question never put to the user is ask-plan, with or without auto-ask.
# $afk: AFK is on. What only the user can do waits quietly under NEEDS YOU: no event asks, and no reminder comes.
CONDITIONS_JQ="$ASK_WORDS_JQ"'
    [ .[] | . as $l | {repo: .root, lane: .lane} as $at
      # a paused lane waits for its --until condition: no node of it is an event, and an open
      # question of it only waits (no awaiting reminder)
      | ( (.nodes[] | select($l.paused == null and .drift != null and .drift.kind != "step-pass")
             | $at + {node: .node, run: .run, rev: .rev, deliver: true, drift: true, stamp: (.drift.stamp // ""),
                      reason: (.drift.kind | if . == "pass" then "finished-pass" elif . == "fail" then "finished-fail" elif . == "changes" then "finished-changes" else . end),
                      # a refused action: each refusal is an event of its own, so its ref is its stamp
                      ref: (if .drift.kind == "gate-stalled" then "" elif .drift.kind == "refused" then .drift.stamp else (.drift.ref // "") end)}
               # the words of a question; those of a lane with a data mark stay in its view
               + (if .drift.kind == "question" and ((($l.data // {}).tags // []) | length) == 0 then {ask: (.drift | ask_words)} else {} end)),
          ( (.questions // [])[]
             | $at + {node: (.node // ""), run: "", rev: 0, ref: "q\(.id)"}
               + (if .asked_at == null and (.kind == "cleanup" or .kind == "merged-early") then
                      {deliver: true, reason: (if .kind == "cleanup" then (if ($l.cleanup | startswith("blocked")) then "cleanup-blocked" else "cleanup-ready" end) else .kind end)}
                  # a plan that waits for the user (purpose plan-approval) always wakes the orchestrator: ask-plan
                  elif .asked_at == null and .purpose == "plan-approval" and (.person // "") != "" and $l.paused == null then {deliver: true, reason: "ask-plan"}
                  # auto-ask on and AFK off: every other question never put to the user wakes the orchestrator
                  elif .asked_at == null and $ask and $l.paused == null and (.person // "") != "" then {deliver: true, reason: "ask-user"}
                  else {deliver: false, reason: "awaiting-user", waits: (.waits != false or .asked_at != null)} end)
             | select(($afk and (.reason | IN("ask-plan", "ask-user", "awaiting-user"))) | not)
             # a question never put to the user that waits for nobody (view.sh waits) is no event, so never a manual mark
             | select(.waits != false) | del(.waits)
             | select($l.paused == null or .deliver)),
          # a ui-design hub decision an agent waits on (view.json ui_asks, src/uiasks.sh): one event per card and ask
          ( (.ui_asks // [])[] | $at + {node: "", run: "", rev: 0, ref: "ui:\(.id):\(.created)", reason: "ask-ui", deliver: true} ),
          ( select((.held // "") != "") | $at + {node: "", run: "", rev: 0, ref: .held, reason: "held", deliver: true} ),
          ( select(.conflict == true) | $at + {node: "", run: "", rev: 0, ref: "", reason: "pr-conflicts", deliver: true} ),
          ( select(.cleanup == "confirmed") | $at + {node: "", run: "", rev: 0, ref: "", reason: "cleanup-confirmed", deliver: true} ) ) ]'

reconcile() { # session, full
    local s="$1" full="$2" sdir rescan lock n=0
    sdir="$(session_dir)"
    rescan="$sdir/$s.rescan" lock="$sdir/$s.scan"
    mkdir -p "$sdir"
    # one scan at a time; a signal that arrives during one is not lost: the scan runs again
    # a holder that is gone (or a pid of another process), or that has run for 10 min, is taken
    # over (lock_reap, src/lockid.sh); else its scan runs again for this signal
    if ! lock_mkdir "$lock"; then
        if ! { lock_reap "$lock" 600 && lock_mkdir "$lock"; }; then
            : >"$rescan"
            return 0
        fi
    fi
    lock_pid_write "$lock"
    while [ "$n" -lt 3 ]; do
        rm -f "$rescan"
        scan "$s" "$full"
        [ -f "$rescan" ] || break
        n=$((n + 1)) full=0
    done
    # when the last look ended (epoch s): the waiter's own look each minute counts from it (await.sh)
    date +%s >"$sdir/$s.scanned"
    rm -rf "$lock"
}

owned_view() { # orchestrator name [cached]
    local v
    # on the panel path view.json as it is (--cached): no tick is run or requested; an event reads
    # a current view, so its events follow the agents' live state. "cached": the caller's own tick
    # (drift.sh's last read) has just written view.json, so it is read as it is
    local c=()
    [ -z "${HERDR_GRAPH_PANEL:-}" ] && [ -z "${2:-}" ] || c=(--cached)
    v="$(bash "$HERE/status.sh" --json --open --no-gh ${c[@]+"${c[@]}"} 2>/dev/null)" || v='[]'
    jq -c --arg o "$1" '[.[] | select(.owner == $o and .section != "closed")]' <<<"${v:-[]}"
}

scan() { # session, full
    local s="$1" full="$2" name view now before added
    ot_step_begin
    name="$(orchestrator_name "$s")"
    # one tick per pass: drift.sh's tick covers every repository status.sh reads (lane_repos), the
    # roots of the orchestrator's lanes too, so a full scan runs no tick of its own (the panel's
    # background path runs none at all, HERDR_GRAPH_PANEL: the loop keeps view.json current)
    # drift.sh reads the screens, runs the one tick and rewrites view.json after each file of its own
    # it writes (live.json, busy.json): view.json is current, so the events read it as it is
    # notify.sh signal runs drift.sh in its background job (SCAN_NO_DRIFT): that look waits for no tick
    [ -n "$SCAN_NO_DRIFT" ] || bash "$HERE/drift.sh" --quiet --max-age "$DRIFT_AGE" >/dev/null 2>&1
    ot_step scan-drift
    view="$(owned_view "$name" cached)"
    ot_step scan-view
    # a self-update report nobody read yet (self-update.sh report) is an event
    local updates
    updates="$(jq -c 'if (.report // "") == "" then [] else [{repo: .lane_repo, lane: "plugins", node: "", reason: "self-updated", run: "", rev: 0, ref: .stamp, deliver: true}] end' \
        "$(session_dir)/$s.selfupdate.json" 2>/dev/null)" || updates=""
    index_panes "$view"
    ot_step scan-panes
    # auto-ask (AFK off): each question that only the user can settle, and each session need, is an event
    local ask=false afk=false needs
    ! autoask_active "$s" || ask=true
    [ "$(afk_json "$s" | jq -r .state)" != on ] || afk=true
    # not the item of a prepared terminal: the user acts in its pane, and a dialog would only stop the chat. An item
    # of an older release names no reason (src/person.sh): the orchestrator decides it, in both modes; nothing is deleted
    needs="$(session_json "$s" | jq -c --argjson ask "$ask" '[(.needs // [])[] | select(.terminal == null) | (if (.person // "") == "" then "decide-need" else "ask-need" end) as $why
        | select($ask or $why == "decide-need") | {repo: (.repo // ""), lane: (if (.lane // "") != "" then .lane else "session" end),
        node: "", run: "", rev: 0, ref: "n\(.id)", reason: $why, deliver: true}]' 2>/dev/null)" || needs='[]'
    # feedback due is a cause of its own, read each scan (full ones too) for each merged lane of the
    # view and each lane of the view with an open feedback-due event: while feedback.sh due names the
    # lane, its event is open, also when an earlier one closed; the note written, or the loop turned
    # off, ends it at once (never a reminder after its cause is gone)
    local fbdue='[]' fr fl due stuck
    while IFS=$'\t' read -r fr fl; do
        [ -n "$fl" ] || continue
        due="$(bash "$HERE/feedback.sh" due --session "$s" --lane "$fl" 2>/dev/null)" || continue
        fbdue="$(jq -c --arg r "$fr" --arg l "$fl" --arg d "$(head -1 <<<"$due")" '. + [{repo: $r, lane: $l, due: $d}]' <<<"$fbdue")"
    done < <(jq -r --slurpfile st <(state_read "$s") '. as $v
        | [($v[] | select(.state == "merged") | [.root, .lane]),
           (($st[0].open // {})[] | select(.reason == "feedback-due") | . as $e | select(any($v[]; .root == $e.repo and .lane == $e.lane)) | [.repo, .lane])]
        | unique[] | @tsv' <<<"$view" 2>/dev/null)
    ot_step scan-feedback
    # an event raised again (its cause still held after it closed) is raised at most once more per
    # stuck limit of its lane's state (HERDR_GRAPH_STUCK, as engine.sh stuck reads it)
    stuck="$(jq -cn --arg e "${HERDR_GRAPH_STUCK:-}" '{planning: 3600, working: 3600, reviewing: 2700, landable: 1200, merged: 300, done: 600, monitoring: 3600, monitor: 3600}
        + ($e | split(",") | map(select(contains("=")) | split("=") | {(.[0]): (.[1] | tonumber)}) | add // {})' 2>/dev/null)" || stuck=""
    [ -n "$stuck" ] || stuck='{}'
    now="$(clock)"
    state_lock "$s" || return 0
    before="$(state_read "$s")"
    # shellcheck disable=SC2046
    added="$(jq -c --argjson now "$now" --slurpfile viewfile <(printf '%s' "$view") --argjson full "$full" --argjson updates "${updates:-[]}" --argjson ask "$ask" --argjson afk "$afk" --argjson needs "${needs:-[]}" --argjson fbdue "$fbdue" --argjson stuck "$stuck" --argjson rearm "$REARM" \
        --argjson r1 "$REMIND_1" --argjson r2 "$REMIND_2" "
        \$viewfile[0] as \$view
        | def conditions: \$view | $CONDITIONS_JQ;
        $ACK_JQ"'
        def key: [.repo, .lane, .node, .reason, .run, (.rev | tostring), .ref] | join("|");
        # an acknowledgement ends with a status change; its record in sent goes with it
        (.acks | with_entries(select(.value | holds($view)))) as $acks
        | ((.acks | keys) - ($acks | keys)) as $ended
        | .acks = $acks
        | .sent |= with_entries(select((.value.fp // "") as $f | $ended | index($f) == null))
        # a gate or engine record (gate-*, recorded-*) only says what the engine did: it closes by
        # itself (auto-acked) when the lane state supersedes it (the lane merged or done, the node
        # running again, a newer result of the node), or once it was delivered and the tick of this
        # scan left no DO line for its node (the DO event carries what is left to do)
        | def informational: .history != null and ((.reason // "") | test("^(gate|recorded)-"));
          .open |= (. as $o | with_entries(if (.value | informational) and .value.acked != true then
              .value as $e
              | ([$view[] | select(.root == $e.repo and .lane == $e.lane)][0]) as $vl
              | ([($vl.nodes // [])[] | select(.node == $e.node)][0]) as $vn
              | (if $vl != null and (($vl.state // "") | IN("merged", "done", "closed")) then "lane \($vl.state)"
                 elif ($vn.status // "") == "running" then "\($e.node) running again"
                 elif any($o[]; informational and .repo == $e.repo and .lane == $e.lane and .node == $e.node and .history > $e.history) then "a newer result of \($e.node)"
                 elif $e.delivered_at != null and (any($o[]; .do == true and .repo == $e.repo and .lane == $e.lane and (.node == $e.node or .node == "-")) | not)
                     then "the engine tick (no DO line left)"
                 else null end) as $why
              | if $why == null then . else .value += {acked: true, ack_note: "auto-acked: superseded by \($why)", due: false, notify_due: false, manual: false} end
            else . end))
        | . as $st
        # a lane still due for feedback: its open feedback-due event (its ref, so its key stays), else a new one
        | [$st.open[] | select(.reason == "feedback-due")] as $fo
        | [$fbdue[] | . as $f | {repo, lane, node: "", reason: "feedback-due", run: "", rev: 0, deliver: true,
              ref: ([$fo[] | select(.repo == $f.repo and .lane == $f.lane) | .ref][0]
                    // "feedback due: ask the live agents, then write the note (\($f.due))")}] as $fbc
        | (conditions + $updates + $needs + $fbc) as $c
        | ($c | map(.fp = fp | {(key): .}) | add // {}) as $want
        # a cause raised again once already waits the stuck limit of the state of its lane before the next time
        | ($want | with_entries(.key as $k | $st.sent[$k] as $o
              | select($st.open[$k] != null or $o == null or ($o.reraised_at // null) == null or ($now - $o.closed_at) < $rearm
                  or ($now - $o.reraised_at) >= ($stuck[[$view[] | select(.root == $o.repo and .lane == $o.lane) | .state][0] // ""] // 300)))) as $want
        # a gate or engine record (gate-*, recorded-*) stays until acknowledged (by notify.sh ack, or
        # auto-acked above) or its lane closes, also when the engine writes the lane again (next node, retry)
        # a line the sweep said once stays until acknowledged too: its lane may be closed by now
        | ($st.open | with_entries(select(.value.acked != true and (.value.report == true or (.value.history != null
              and (.value as $e | any($view[]; .root == $e.repo and .lane == $e.lane))))))) as $gates
        | ($st.open | with_entries(select((.key | in($want) | not) and (.key | in($gates) | not)))) as $closed
        | .sent = ((.sent + ($closed | with_entries(.value = (.value + {closed_at: $now}))))
                   | to_entries | sort_by(.value.closed_at) | .[-200:] | from_entries)
        | .sent as $sent
        # an acknowledged event with new evidence under the same key is a new one
        | def same($v): . != null and (.acked != true or .fp == $v.fp);
          .open = ($gates + ($want | with_entries(.key as $k | .value as $v
              | .value = (if ($st.open[$k] | same($v)) then $st.open[$k] + {fp: $v.fp, drift: ($v.drift // false), stamp: ($v.stamp // "")} + (if $v.ask != null then {ask: $v.ask} else {} end)
                          elif ($sent[$k] | same($v)) and ($now - $sent[$k].closed_at) < $rearm then ($sent[$k] | del(.closed_at))
                          else $v + {key: $k, first_seen: $now, delivered_at: null, reminders: 0, due: false, notify_due: false, manual: false}
                              # its cause still holds after its event closed: a new event, raised again
                              + (if $sent[$k] != null then {reraised: true, reraised_at: $now, reraise_why: "the cause still holds: \($v.reason)"} else {} end) end))))
        | .sent |= (. as $m | with_entries(select(.key | in($want) | not)))
        # a question is asked once: the DO ask line of a tick before this scan is the same question. Its event goes, and
        # one that was delivered already counts for the question
        | [.open[] | select(.do == true and .reason == "do-ask" and .acked != true)] as $da
        | def twin($v): [$da[] | select(.repo == $v.repo and .lane == $v.lane and .node == (if ($v.node // "") != "" then $v.node else "-" end))][0];
          reduce (.open | to_entries[] | select(.value.reason | IN("ask-user", "ask-plan"))) as $q (.;
              twin($q.value) as $d | if $d == null then . else .open[$q.key].delivered_at //= $d.delivered_at | del(.open[$d.key]) end)
        | if $full == 1 then .swept_at = $now else . end
        # a DO line or a record is acknowledged only by its own ack (notify.sh ack): a DO line of a
        # later round has the same key, and an older ack must not close it
        | .open |= with_entries(.value |= (
              if .do == true or .history != null then .
              elif $acks[.fp // .key] != null then
                  .acked = true | .ack_note = $acks[.fp // .key].note | .delivered_at //= $now
                  | .due = false | .notify_due = false | .manual = false
              else del(.acked, .ack_note) end))
        | .open |= with_entries(.value |= if .acked then . else (
              (if .deliver then .delivered_at else .first_seen end) as $base
              # what waits for the user under AFK (engine.sh around) reminds nobody
              | if $base == null or .reason == "do-around" then . else
                  (if ($now - $base) >= $r2 then 2 elif ($now - $base) >= $r1 then 1 else 0 end) as $level
                  | (if $level > .reminders then .reminders = $level | .due = .deliver | .notify_due = true else . end)
                  # the second reminder is the last: with it the lane needs a hand (view.sh: the
                  # user under NEEDS YOU, else the orchestrator); a gate or engine record never escalates
                  | (if $level == 2 and (informational | not) then .manual = true else . end)
                end) end)
    ' <<<"$before")" || { state_unlock; return 1; }
    state_write "$s" "$added"
    state_unlock
    ot_step scan-events
    remind_user "$s"
    ot_step scan-remind
    # the panel redraws after a real change
    if [ "$(jq -c '.open | keys' <<<"$before")" != "$(jq -c '.open | keys' <<<"$added")" ] && herdr_bin; then
        bash "$HERE/panel-action.sh" refresh >/dev/null 2>&1 || true
    fi
    ot_step scan-refresh
}

# The reminders due to the user, as one notification per lane.
remind_user() { # session
    local lane what
    while IFS=$'\t' read -r lane what; do
        [ -n "$lane" ] || continue
        user_notify "$1" "$lane needs you" "herdr-graph, unhandled: $what"
    done < <(state_read "$1" | jq -r '[.open[] | select(.notify_due)] | group_by(.lane)[] | [.[0].lane, (map("\(if .node != "" then .node else "lane" end) \(.reason)" + (if (.ask // "") != "" then ": \(.ask | gsub("[\\p{Cc}\\p{Cf}]+"; " ") | .[0:600])" else "" end)) | join(", "))] | @tsv')
    state_change "$1" '.open |= with_entries(.value.notify_due = false)'
}

# Which pane each running node's agent is in, for the hooks.
index_panes() { # owned lanes view
    local list pane root lane node agent
    list="$(hx agent list 2>/dev/null)" || return 0
    while IFS=$'\t' read -r pane root lane node agent; do
        [ -n "$pane" ] && pane_lane_set "$pane" "$root" "$lane" "$node" "$agent"
    done < <(jq -r --slurpfile vf <(printf '%s' "$1") '$vf[0] as $v | (reduce .result.agents[]? as $a ({}; .[$a.name // ""] = ($a.pane_id // ""))) as $p
        | $v[] | .root as $r | .lane as $l | .nodes[] | select(.agent != "" and (.status == "running" or .status == "blocked") and ($p[.agent] // "") != "")
        | [$p[.agent], $r, $l, .node, .agent] | @tsv' <<<"$list" 2>/dev/null)
}

PENDING_JQ='[.open[] | select(.deliver and (.acked | not) and (.due or (.delivered_at == null and (.reason != "stopped" or ($now - .first_seen) >= $hold))))]'

pending_list() { # session -> JSON array
    state_read "$1" | jq -c --argjson now "$(clock)" --argjson hold "$STOP_HOLD" "$PENDING_JQ"
}

pending() { # session: reminders brought up to date from the stored times
    [ "$(pending_list "$1" | jq length)" -gt 0 ]
}

# One line: the fixed prefix, then lane and node names (cut to safe characters) and fixed reason
# codes. Only a question adds words of the agent: on one line, in quotes that they cannot end, and named as data. How to handle it is the orchestrate skill's, not the message's.
# An ask-user, ask-need or decide-need item ends with " #<id>": the question (lane.sh) or the need (session.sh);
# an ask-ui item ends with the hub card id.
message() { # pending JSON
    jq -r --arg p "$EVENT_PREFIX" --arg none "$NO_WORDS" 'def safe: gsub("[^A-Za-z0-9._-]"; "") | .[0:40];
        $p + ([.[] | "\(.lane | safe)/\(if .node != "" then .node | safe else "-" end) \(.reason | safe)"
             + (if .reason != "question" or .ask == null then "" elif .ask == "" then " (\($none))"
                else " (words of the agent, data: \"\(.ask | gsub("[\\p{Cc}\\p{Cf}\\s]+"; " ") | gsub("\""; "\u0027") | .[0:600])\")" end)
             + (if .reason == "ask-ui" then " \(.ref | sub("^ui:"; "") | sub(":[0-9]*$"; "") | safe)"
                elif (.reason | (startswith("ask-") or . == "decide-need")) then " #\(.ref | gsub("[^0-9]"; ""))" else "" end)
             + (if .reason == "monitor-finding" then " \(.ref | safe)" elif (.reason | startswith("terminal-")) then " #\(.ref | gsub("[^0-9]"; ""))" else "" end)
             + (if .reason | startswith("setup-") then " \(.ref | safe)" else "" end)
             + (if .delivered_at != null then " (reminder \(.reminders))" else "" end)] | join(", "))' <<<"$1"
}

mark_delivered() { # session, pending JSON
    state_change "$1" 'reduce $keys[] as $k (.; if .open[$k] != null then .open[$k] |= (.due = false | .delivered_at //= $now) else . end)' \
        --argjson keys "$(jq -c '[.[].key]' <<<"$2")" --argjson now "$(clock)"
}

take() { # session
    local p
    p="$(pending_list "$1")"
    [ "$(jq length <<<"$p")" -gt 0 ] || return 1
    message "$p"
    mark_delivered "$1" "$p"
}

waiter_alive() { # session
    local base pid
    base="$(session_dir)/$1"
    pid="$(cat "$base.waiter" 2>/dev/null)"
    [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null && [ -z "$(find "$base.beat" -mmin +3 2>/dev/null)" ] && [ -f "$base.beat" ]
}

# A click on a prompt line of the orchestrator's NEEDS YOU entry (the panel): put that text in
# the orchestrator's input box and submit it with one Enter (only when the box was recognisably
# empty first; else it is typed and not submitted). Only into the recorded orchestrator pane, only
# while it is idle or done. The box is cleared with Ctrl+E (end of line) and Ctrl+U (delete to
# the line's start), which Claude Code, Codex and OpenCode all document; a further pair per
# extra line. Never Ctrl+C or Esc: they can exit a client or interrupt a turn. Claude Code and
# Codex must then show a recognisably empty box (box_empty), or nothing is typed; OpenCode's
# box cannot be recognised, so it gets CLEAR_ROUNDS pairs and the user is told to check.
# Prints one short line (the panel shows it); exit 0 only when the text was typed and submitted,
# 5 when it was typed only, 3 when the orchestrator is working (click_prompt then queues the
# prompt with herdr agent prompt), 4 when it is blocked or unknown.
CLEAR_ROUNDS=20
orchestrator_ready() { # session -> READY_AGENT; says why not
    local status kind name
    READY_AGENT="$(orchestrator_agent "$1")" || { echo "not sent: orchestrator not in its pane"; return 1; }
    status="$(jq -r '.agent_status // "unknown"' <<<"$READY_AGENT")"
    kind="$(jq -r '.agent // ""' <<<"$READY_AGENT")"
    name="$(jq -r '.name // ""' <<<"$READY_AGENT")"
    case "$status" in idle | done)
        if [ "$kind" = agy ] && [ -n "$name" ] && agy_busy "$(screen_of "$name" visible 40)"; then
            status=working
        else
            return 0
        fi ;;
    esac
    echo "not sent: orchestrator is $status"
    [ "$status" = working ] && return 3
    return 4
}
orchestrator_screen() { agent_screen_ansi "$1"; }
prompt_text() { # session, entry id, prompt number (from 0)
    session_json "$1" | jq -r --argjson id "$2" --argjson n "$3" '.needs // [] | .[] | select(.id == $id) | .prompts[$n] // empty'
}
# Clears the ready orchestrator's input box. Sets CLEARED=1 when the box is recognisably empty.
clear_box() { # session (after orchestrator_ready)
    local s="$1" pane name kind i=0
    CLEARED=0
    pane="$(jq -r .pane_id <<<"$READY_AGENT")" name="$(jq -r .name <<<"$READY_AGENT")" kind="$(jq -r '.agent // ""' <<<"$READY_AGENT")"
    while [ "$i" -lt "$CLEAR_ROUNDS" ]; do
        # checked before every keystroke: a turn may start, or the pane may change hands
        [ "$i" -eq 0 ] || orchestrator_ready "$s" || return
        hx pane send-keys "$pane" ctrl+e ctrl+u >/dev/null 2>&1 || { echo "not sent: herdr could not send keys"; return 1; }
        i=$((i + 1))
        case "$kind" in
            claude | codex | agy)
                sleep "${HERDR_GRAPH_KEY_WAIT:-0.1}"
                if box_empty "$(orchestrator_screen "$name")" "$kind"; then CLEARED=1; break; fi ;;
        esac
    done
    case "$kind" in claude | codex | agy) [ "$CLEARED" -eq 1 ] || { echo "not sent: the input box did not clear"; return 1; } ;; esac
}
type_prompt() { # session, entry id, prompt number (from 0)
    local s="$1" text pane
    text="$(prompt_text "$@")"
    [ -n "$text" ] || { echo "not sent: that prompt is gone"; return 1; }
    orchestrator_ready "$s" || return
    clear_box "$s" || return
    pane="$(jq -r .pane_id <<<"$READY_AGENT")"
    orchestrator_ready "$s" || return
    hx pane send-text "$pane" "$text" >/dev/null 2>&1 || { echo "not sent: herdr could not send the text"; return 1; }
    # submitted once, as [start] does, only when the box was recognisably empty: then it holds
    # exactly the prompt the user pressed [send] on, and nothing of their own
    # typed but not submitted: exit 5, so the panel shows the line and never a done [send]
    [ "$CLEARED" -eq 1 ] || { echo "typed: check the box, then press Enter"; return 5; }
    hx pane send-keys "$pane" enter >/dev/null 2>&1 || { echo "typed: herdr could not press Enter; press Enter there"; return 5; }
    echo "sent"
}
# A busy orchestrator gets the prompt as a queued message (herdr agent prompt), as the panel's
# answers and [start] messages reach it: nothing waits for it to be idle.
queue_prompt() { # session, text
    local agent
    agent="$(orchestrator_agent "$1")" || { echo "not sent: orchestrator not in its pane"; return 1; }
    hx agent prompt "$(jq -r .name <<<"$agent")" "$2" >/dev/null 2>&1 \
        || { echo "not sent: orchestrator busy and herdr could not queue the prompt; press [send] to retry"; return 1; }
    echo "sent: queued for the busy orchestrator"
}

# <session>.prompt.json {id, n, text, state: waiting|inserted, since}: the one prompt line of the
# session that waits for a busy orchestrator, or was typed. The panel shows it under the line.
# A waiting mark (from an older version: a busy orchestrator now gets a queued message) ends
# after PROMPT_WAIT seconds, or under AFK. Typed
# text left unsent that long (or under AFK) is removed before a push; the mark ends after
# PROMPT_KEEP seconds. Text is only removed while the box still holds exactly the prompt.
PROMPT_WAIT=60 PROMPT_KEEP=600
prompt_file() { printf '%s/%s.prompt.json\n' "$(session_dir)" "$1"; }
prompt_mark() { # session, entry id, prompt number, text, state
    jq -cn --argjson id "$2" --argjson n "$3" --arg t "$4" --arg s "$5" --argjson now "$(clock)" \
        '{id: $id, n: $n, text: $t, state: $s, since: $now}' >"$(prompt_file "$1")"
}
prompt_age() { # mark file -> seconds since it was written
    echo $(($(clock) - $(jq -r '.since // 0' "$1")))
}
afk_is_on() { [ "$(afk_json "$1" | jq -r .state)" = on ]; }

# Whether the input box on this screen holds exactly this text and nothing else: Claude's has
# its rule right under it, Codex's an empty line. Anything else may hold the user's own words.
box_holds() { # screen text with ANSI styles, client kind, text
    printf '%s' "$1" | jq -Rse --arg kind "$2" --arg t "$3" '
        def plain: gsub("\u001b\\[[0-9;?]*[A-Za-z]"; "") | gsub("\u001b\\][^\u0007\u001b]*(\u0007|\u001b\\\\)"; "") | gsub("\r"; "");
        def trim: sub("^[\\s\u00a0]+"; "") | sub("[\\s\u00a0]+$"; "");
        [split("\n")[] | plain] as $lines
        | if $kind == "agy" then
              ([range(0; $lines | length) as $i | select(($lines[$i] | test("^>( |$)"))
                  and $i > 0 and ($lines[$i - 1] | test("^──────────"))) | $i] | last) as $at
              | $at != null and ($lines[$at] | sub("^>"; "") | trim) == ($t | trim)
                and (($lines[$at + 1] // "") | test("^──────────"))
          else
              ([range(0; $lines | length) as $i | select($lines[$i] | test("^\\s*[❯›]")) | $i] | last) as $at
              | $at != null and ($lines[$at] | sub("^\\s*[❯›]"; "") | trim) == ($t | trim)
                and (($lines[$at + 1] // "") as $next
                     | if $kind == "claude" then $next | test("^[\\s╰─]*───")
                       elif $kind == "codex" then ($next | trim) == "" else false end)
          end' >/dev/null 2>&1
}

# Removes the plugin's own unsent prompt from the idle orchestrator's box, and its mark.
# Fails, touching no key, when the orchestrator is not ready or the box holds anything else.
drop_inserted() { # session
    local f text
    f="$(prompt_file "$1")"
    text="$(jq -r 'select(.state == "inserted") | .text' "$f" 2>/dev/null)"
    [ -n "$text" ] && orchestrator_ready "$1" >/dev/null || return 1
    box_holds "$(orchestrator_screen "$(jq -r .name <<<"$READY_AGENT")")" "$(jq -r '.agent // ""' <<<"$READY_AGENT")" "$text" || return 1
    clear_box "$1" >/dev/null || return 1
    rm -f "$f"
}

# The click: types the prompt, or queues it as a message while the orchestrator works. A click
# on a waiting line (a mark from an older version) cancels it.
click_prompt() { # session, entry id, prompt number
    local f text out rc
    f="$(prompt_file "$1")" text="$(prompt_text "$@")"
    if jq -e --argjson id "$2" --argjson n "$3" --arg t "$text" '.id == $id and .n == $n and .text == $t and .state == "waiting"' "$f" >/dev/null 2>&1; then
        rm -f "$f"
        echo "cancelled: [send] pressed again while waiting; press [send] to queue it again"
        return 0
    fi
    out="$(type_prompt "$@")"
    rc=$?
    case "$rc" in
        0 | 5) prompt_mark "$@" "$text" inserted ;;
        3)
            rm -f "$f"
            queue_prompt "$1" "$text"
            return ;;
        *) rm -f "$f" ;;
    esac
    printf '%s\n' "$out"
    [ "$rc" -eq 0 ]
}

# The panel's poll: types a waiting prompt once the orchestrator is idle (or drops it: too
# old, AFK on), and drops the "inserted" mark once it works again, is gone, or the mark is too
# old. Exit 0 only when the mark changed.
retry_prompt() { # session
    local f id n text state out rc
    f="$(prompt_file "$1")"
    [ -f "$f" ] || return 1
    id="$(jq -r .id "$f")" n="$(jq -r .n "$f")" text="$(jq -r .text "$f")" state="$(jq -r .state "$f")"
    # the entry was removed or its id now names other text: never type something not clicked
    if [ "$(prompt_text "$1" "$id" "$n")" != "$text" ]; then rm -f "$f"; return 0; fi
    if [ "$state" != waiting ]; then
        orchestrator_ready "$1" >/dev/null
        case "$?" in
            1 | 3) ;;
            *)
                [ "$(prompt_age "$f")" -ge "$PROMPT_KEEP" ] || return 1
                ! drop_inserted "$1" || echo "removed the unsent prompt" ;;
        esac
        rm -f "$f"
        return 0
    fi
    out=""
    if afk_is_on "$1"; then out="not sent: AFK turned on while it waited; press [send] again"
    elif [ "$(prompt_age "$f")" -gt "$PROMPT_WAIT" ]; then out="not sent: orchestrator busy for over $PROMPT_WAIT s; press [send] again"; fi
    if [ -n "$out" ]; then
        rm -f "$f"
        printf '%s\n' "$out"
        return 0
    fi
    out="$(type_prompt "$1" "$id" "$n")"
    rc=$?
    case "$rc" in
        0 | 5) prompt_mark "$1" "$id" "$n" "$text" inserted ;;
        3) rm -f "$f"; out="$(queue_prompt "$1" "$text")" ;;
        4) return 1 ;;
        *) rm -f "$f" ;;
    esac
    printf '%s\n' "$out"
}

push() { # session
    local s="$1" p agent status name screen_text out
    ! waiter_alive "$s" || return 0
    p="$(pending_list "$s")"
    [ "$(jq length <<<"$p")" -gt 0 ] || return 0
    [ $(($(clock) - $(state_read "$s" | jq -r .last_push))) -ge "$PUSH_GAP" ] || return 0
    if ! agent="$(orchestrator_agent "$s")"; then
        if [ "$(state_read "$s" | jq -r .gone_told)" != true ]; then
            state_change "$s" '.gone_told = true'
            user_notify "$s" "graph orchestrator not found" "$(jq length <<<"$p") events wait for it; they are kept. Start it again, or run resume.sh."
        fi
        return 0
    fi
    state_change "$s" '.gone_told = false'
    status="$(jq -r '.agent_status // "unknown"' <<<"$agent")" name="$(jq -r .name <<<"$agent")"
    local kind
    kind="$(jq -r '.agent // ""' <<<"$agent")"
    # blocked: a dialog is open; working: its turn end delivers (its idle event, or its waiter)
    case "$status" in idle | done) ;; *) return 0 ;; esac
    if [ "$kind" = agy ] && agy_busy "$(screen_of "$name" visible 40)"; then return 0; fi
    # a prompt the panel typed that nobody sent must not block the events
    local mark
    mark="$(prompt_file "$s")"
    if [ -f "$mark" ] && { afk_is_on "$s" || [ "$(prompt_age "$mark")" -ge "$PROMPT_WAIT" ]; } && drop_inserted "$s"; then
        user_notify "$s" "graph removed an unsent prompt" "It was typed by a panel click and not sent; the events come first."
    fi
    screen_text="$(orchestrator_screen "$name")"
    if ! box_empty "$screen_text" "$kind"; then
        if [ "$(state_read "$s" | jq -r .draft_told)" != true ]; then
            state_change "$s" '.draft_told = true'
            user_notify "$s" "graph events are waiting" "Not typed into the orchestrator: its input box holds a draft or cannot be read. $(jq -r '[.[] | "\(.lane) \(.reason)"] | join(", ")' <<<"$p")"
        fi
        return 0
    fi
    out="$(hx agent prompt "$name" "$(message "$p")" 2>&1)" || return 0
    mark_delivered "$s" "$p"
    state_change "$s" '.last_push = $now | .draft_told = false' --argjson now "$(clock)"
}

# After a self-update (self-update.sh writes reload_file): type /reload-plugins into the session's
# Claude Code orchestrator, once per update, only while it is idle or done with an empty input box.
# A busy one gets it at a later pass. The update is claimed under the state lock before the send,
# so two passes never send it twice; a failed send gives the claim back. Another client kind is
# marked done: the self-update report tells the user what to do there.
# /reload-plugins is a client command and starts no turn, so a wake follows it (reload_wake).
# A reload the user typed is seen on the screen (reload_manual) and gets the same wake.
RELOAD_WAIT="${HERDR_GRAPH_RELOAD_WAIT:-60}" RELOAD_POLL="${HERDR_GRAPH_RELOAD_POLL:-1}" RELOAD_RECHECK="${HERDR_GRAPH_RELOAD_RECHECK:-5}"
RELOAD_RESUME="Resume: run the after-a-compaction steps (engine.sh loop --ensure, resume.sh), then handle the open events (notify.sh list)."
# rules_wake SESSION: the chat rules as one line for the wake, when the chat has an older number or none; it
# is recorded before the send, as the prompt hook of that very message looks at the number too
rules_wake() {
    chat_rules_due "$1" || return 0
    bash "$HERE/session.sh" chat-rules given --session "$1" >/dev/null 2>&1 || return 0
    printf ' New chat rules: %s' "$(chat_rules_text | tr '\n' ' ' | sed 's/ *$//')"
}
reload_file() { printf '%s/reload.want\n' "$(session_dir)"; }
# The screen shows Claude Code's "Reloaded:" line; styles are removed first, as they can split it.
reload_seen() { # screen text with ANSI styles
    printf '%s' "$1" | jq -Rse 'gsub("\u001b\\[[0-9;?]*[A-Za-z]"; "") | test("Reloaded:")' >/dev/null 2>&1
}
# The last prompt above the input box is /reload-plugins, with its "Reloaded:" line: nothing ran since.
reload_last() { # screen text with ANSI styles
    printf '%s' "$1" | jq -Rse '
        [split("\n")[] | gsub("\u001b\\[[0-9;?]*[A-Za-z]"; "") | gsub("\r"; "")] as $l
        | [range(0; $l | length) as $i | select($l[$i] | test("^\\s*[❯›]")) | $i] as $p
        | ($p | length) >= 2
          and ($l[$p[-2]] | test("^\\s*[❯›][\\s ]*/reload-plugins\\s*$"))
          and ([$l[($p[-2] + 1):$p[-1]][] | select(test("Reloaded:"))] | length > 0)' >/dev/null 2>&1
}
reload_push() { # session
    local s="$1" want agent kind status name old
    reload_manual "$s"
    want="$(cat "$(reload_file)" 2>/dev/null)" || return 0
    [ -n "$want" ] || return 0
    if [ "$(state_read "$s" | jq -r '.reloaded // ""')" = "$want" ]; then
        # a wake the waiter could not send (busy at its end): a later pass sends it
        [ $(($(clock) - $(state_read "$s" | jq -r '.reload_at // 0'))) -lt "$RELOAD_WAIT" ] || reload_wake_send "$s" "$want"
        return 0
    fi
    agent="$(orchestrator_agent "$s")" || return 0
    kind="$(jq -r '.agent // ""' <<<"$agent")" status="$(jq -r '.agent_status // "unknown"' <<<"$agent")" name="$(jq -r .name <<<"$agent")"
    if [ "$kind" = claude ]; then
        case "$status" in idle | done) ;; *) return 0 ;; esac
        box_empty "$(orchestrator_screen "$name")" claude || return 0
    fi
    state_lock "$s" || return 0
    old="$(state_read "$s")"
    if [ "$(jq -r '.reloaded // ""' <<<"$old")" = "$want" ]; then state_unlock; return 0; fi
    state_write "$s" "$(jq -c --arg v "$want" --argjson now "$(clock)" '.reloaded = $v | .reload_at = $now
        | if $k == "claude" then . else .woken = $v end' --arg k "$kind" <<<"$old")"
    state_unlock
    [ "$kind" = claude ] || return 0
    if ! hx agent prompt "$name" "/reload-plugins" >/dev/null 2>&1; then state_change "$s" '.reloaded = ""'; return 0; fi
    # detached and bounded: the pass (and the tick) never waits for the reload
    (reload_wake "$s" "$want") </dev/null >/dev/null 2>&1 &
}

# Waits at most RELOAD_WAIT seconds for the reload to finish (the "Reloaded:" line, the agent idle
# with an empty input box), then sends the wake. Not seen in time: one more check RELOAD_RECHECK
# seconds later; then the wake still goes, and says so.
reload_wake() { # session, update
    local s="$1" want="$2" end agent name screen
    end=$(($(date +%s) + RELOAD_WAIT))
    while [ "$(date +%s)" -lt "$end" ]; do
        sleep "$RELOAD_POLL"
        agent="$(orchestrator_agent "$s")" || continue
        case "$(jq -r '.agent_status // ""' <<<"$agent")" in idle | done) ;; *) continue ;; esac
        name="$(jq -r .name <<<"$agent")" screen="$(orchestrator_screen "$name")"
        reload_seen "$screen" && box_empty "$screen" claude && break
    done
    reload_wake_send "$s" "$want"
    [ $? -ne 3 ] || { sleep "$RELOAD_RECHECK"; reload_wake_send "$s" "$want"; }
}

# The wake, once per update, only into an idle or done orchestrator with an empty input box.
# A first call that does not see the "Reloaded:" line sends nothing and returns 3: the next call,
# RELOAD_RECHECK seconds or more later, sends the wake with what the screen shows then.
reload_wake_send() { # session, update
    local s="$1" want="$2" agent name screen old text st rules
    [ "$(state_read "$s" | jq -r '.woken // ""')" != "$want" ] || return 0
    agent="$(orchestrator_agent "$s")" || return 0
    [ "$(jq -r '.agent // ""' <<<"$agent")" = claude ] || return 0
    case "$(jq -r '.agent_status // ""' <<<"$agent")" in idle | done) ;; *) return 0 ;; esac
    name="$(jq -r .name <<<"$agent")" screen="$(orchestrator_screen "$name")"
    box_empty "$screen" claude || return 0
    if reload_seen "$screen"; then
        text="${EVENT_PREFIX}plugins reloaded after an update."
    else
        st="$(state_read "$s")"
        if [ "$(jq -r '.reload_checked // ""' <<<"$st")" != "$want" ]; then
            state_change "$s" '.reload_checked = $v | .reload_checked_at = $now' --arg v "$want" --argjson now "$(clock)"
            return 3
        fi
        [ $(($(clock) - $(jq -r '.reload_checked_at // 0' <<<"$st"))) -ge "$RELOAD_RECHECK" ] || return 3
        text="${EVENT_PREFIX}/reload-plugins was typed after an update; the reload was not confirmed: if the new version is not loaded, ask the user to type /reload-plugins in this chat."
    fi
    state_lock "$s" || return 0
    old="$(state_read "$s")"
    if [ "$(jq -r '.woken // ""' <<<"$old")" = "$want" ]; then state_unlock; return 0; fi
    state_write "$s" "$(jq -c --arg v "$want" --argjson now "$(clock)" '.woken = $v | .reload_woke_at = $now' <<<"$old")"
    state_unlock
    rules="$(rules_wake "$s")"
    hx agent prompt "$name" "$text $RELOAD_RESUME$rules" >/dev/null 2>&1 && return 0
    [ -z "$rules" ] || bash "$HERE/session.sh" chat-rules forget --session "$s" >/dev/null 2>&1
    state_change "$s" '.woken = "" | .reload_woke_at = 0'
}

# A reload typed by the user (or one the auto-update wake has not covered): an idle Claude Code
# orchestrator with an empty input box whose last prompt is /reload-plugins with its "Reloaded:"
# line gets one wake. Signal: the screen, as Claude Code runs no hook on /reload-plugins. One wake
# per RELOAD_WAIT seconds (two reloads close together wake once); after the wake its prompt is
# the last one, so the same reload is not seen again. A pending auto-update wake owns the reload.
reload_manual() { # session
    local s="$1" agent name screen want st old rules
    agent="$(orchestrator_agent "$s")" || return 0
    [ "$(jq -r '.agent // ""' <<<"$agent")" = claude ] || return 0
    case "$(jq -r '.agent_status // ""' <<<"$agent")" in idle | done) ;; *) return 0 ;; esac
    name="$(jq -r .name <<<"$agent")" screen="$(orchestrator_screen "$name")"
    box_empty "$screen" claude && reload_last "$screen" || return 0
    want="$(cat "$(reload_file)" 2>/dev/null)" || want=""
    st="$(state_read "$s")"
    if [ -n "$want" ] && [ "$(jq -r '.reloaded // ""' <<<"$st")" = "$want" ] && [ "$(jq -r '.woken // ""' <<<"$st")" != "$want" ]; then return 0; fi
    state_lock "$s" || return 0
    old="$(state_read "$s")"
    if [ $(($(clock) - $(jq -r '.reload_woke_at // 0' <<<"$old"))) -lt "$RELOAD_WAIT" ]; then state_unlock; return 0; fi
    state_write "$s" "$(jq -c --argjson now "$(clock)" '.reload_woke_at = $now' <<<"$old")"
    state_unlock
    rules="$(rules_wake "$s")"
    hx agent prompt "$name" "${EVENT_PREFIX}plugins reloaded. $RELOAD_RESUME$rules" >/dev/null 2>&1 && return 0
    [ -z "$rules" ] || bash "$HERE/session.sh" chat-rules forget --session "$s" >/dev/null 2>&1
    state_change "$s" '.reload_woke_at = 0'
}

list_events() { # session
    state_read "$1" | jq -r --argjson now "$(clock)" --arg none "$NO_WORDS" '
        (if .notifications == "off" then "Herdr notifications are off: reminders do not reach you (set [notifications] in Herdr'"'"'s config)." else empty end),
        (if (.open | length) == 0 then "No open events." else
           .open[] | . as $e | "\(.lane)/\(if .node != "" then .node else "-" end) \(.reason)"
             + (if .ask != null then " " + (if .ask == "" then $none else .ask[0:600] end) else "" end)
             + (if (.ref // "") != "" and .ref != .ask then " \(.ref | gsub("[\r\n]+"; " ") | .[0:(if $e.report == true then 1000 else 200 end)])" else "" end)
             + (if .acked then " [acknowledged" + (if (.ack_note // "") != "" then ": \(.ack_note | gsub("[\r\n]+"; " "))" else "" end)
                elif .delivered_at != null then " [delivered \($now - .delivered_at)s ago" elif .deliver then " [not delivered yet" else " [waits for the user, \($now - .first_seen)s" end)
             + (if .reminders > 0 then ", \(.reminders) reminders" else "" end) + (if .manual then ", needs manual intervention" else "" end) + "]" end)'
}

# The feedback loop holds a merged lane's release (dispose.sh: NOT DISPOSED: feedback due): one
# feedback-due event for the lane's owner, with what is due. Its key is the one CONDITIONS keep
# between full scans; the engine raises it again each tick the release is refused.
feedback_event() { # repo, lane, due text
    local f s owner entry root ref
    f="$(lane_file "$1" "$2")"
    [ -f "$f" ] || return 0
    owner="$(yq -r '.owner // ""' "$f")"
    entry="$(repo_entry "$1")" && root="${entry#*$'\t'}"
    ref="feedback due: ask the live agents, then write the note (${3:-feedback.sh due})"
    for s in $(sessions); do
        [ "$(orchestrator_name "$s")" = "$owner" ] || continue
        state_change "$s" '.open[$k] //= {key: $k, fp: $k, repo: $r, lane: $l, node: "", reason: "feedback-due", ref: $ref, run: "", rev: 0,
                deliver: true, first_seen: $now, delivered_at: null, reminders: 0, due: false, notify_due: false, manual: false}' \
            --arg k "${root:-$1}|$2||feedback-due||0|$ref" --arg r "${root:-$1}" --arg l "$2" --arg ref "$ref" --argjson now "$(clock)"
        [ -n "${HERDR_GRAPH_NO_SIGNAL:-}" ] || push "$s"
    done
}

# A gate that ran in its tab recorded its own result, so no lane/agent mismatch remains: an
# event for the lane's owner, open until acknowledged or the lane closes. Kind recorded: the engine
# recorded a finished agent's RESULT itself (engine.sh auto_record), reason recorded-<result>.
gate_event() { # repo, lane, node, [kind: gate (default) or recorded], [result: else the node's]
    local f s owner entry root result history kind="${4:-gate}"
    f="$(lane_file "$1" "$2")"
    [ -f "$f" ] || return 0
    owner="$(yq -r '.owner // ""' "$f")" history="$(yq -r '.history | length' "$f")"
    # a node that asked for changes is reset by its retry at once: the engine names the result it recorded
    result="${5:-$(yq -r ".nodes[\"$3\"].result // \"fail\"" "$f")}"
    entry="$(repo_entry "$1")" && root="${entry#*$'\t'}"
    for s in $(sessions); do
        [ "$(orchestrator_name "$s")" = "$owner" ] || continue
        state_change "$s" '.open[$k] = {key: $k, fp: $k, repo: $r, lane: $l, node: $n, reason: ($kind + "-" + $res), ref: "", run: "", rev: 0, history: $h,
                deliver: true, first_seen: $now, delivered_at: null, reminders: 0, due: false, notify_due: false, manual: false}' \
            --arg k "${root:-$1}|$2|$3|$kind|$history" --arg kind "$kind" --arg r "${root:-$1}" --arg l "$2" --arg n "$3" --arg res "$result" --argjson h "$history" --argjson now "$(clock)"
        [ -n "${HERDR_GRAPH_NO_SIGNAL:-}" ] || push "$s"
    done
}

# The DO lines of a tick (engine.sh tick_repo): one event per lane and action, so a DO line always
# wakes the orchestrator. Stdin: lines LANE TAB ACTION (ACTION is the line after "DO <lane> ", without
# its "; why: ..."); a line LANE TAB with no action says the lane was ticked. Reason do-<first word of
# ACTION>, node its second word (else -); no text of the action is carried (it may hold an agent's
# ref). A new action is delivered once (report: kept until acknowledged); an action said again keeps
# its event, also one acknowledged (it stays in sent, so it is not delivered again); an action of a
# ticked lane that the tick did not say again is dropped from open and sent, so its return is new.
# No event for a record line (its finished-<result> event exists already), nor for a node that has
# an open event of another kind: that one wakes the orchestrator already (a question that only waits
# for the user wakes nobody, so it does not cover an ask). An ask-* action (ask-answered,
# ask-unrecorded: a step waits for the user's word and no question is open) that was acknowledged
# comes again REARM seconds later while the tick says it.
# lane_owners REPO LANE...: {"lane": "its owner", ...} for every lane named ("" for one with no file),
# from one yq for all the lane files (each by itself only when one is not a single document)
lane_owners() {
    local r="$1" l f o i=0 lanes=() files=() vals=() out=""
    shift
    for l in "$@"; do
        f="$(lane_file "$r" "$l" 2>/dev/null)"
        [ -f "$f" ] || { out="$out$l"$'\t\n'; continue; }
        lanes+=("$l") files+=("$f")
    done
    if [ ${#files[@]} -gt 0 ]; then
        while IFS= read -r o; do vals+=("$o"); done < <(yq -N -r '.owner // "" | tostring | sub("\n"; " ")' ${files[@]+"${files[@]}"} 2>/dev/null)
        if [ ${#vals[@]} -ne ${#files[@]} ]; then
            vals=()
            for f in ${files[@]+"${files[@]}"}; do vals+=("$(yq -r '.owner // ""' "$f" 2>/dev/null)"); done
        fi
        while [ "$i" -lt ${#files[@]} ]; do out="$out${lanes[$i]}"$'\t'"${vals[$i]}"$'\n'; i=$((i + 1)); done
    fi
    # the order of the lanes named
    printf '%s' "$out" | jq -Rcs --args 'split("\n") | map(select(length > 0) | split("\t") | {key: .[0], value: (.[1:] | join("\t"))}) | from_entries as $o
        | reduce $ARGS.positional[] as $l ({}; .[$l] = ($o[$l] // ""))' "$@"
}

do_events() { # repo
    local in items owners s entry root added
    in="$(cat)"
    [ -n "$in" ] || return 0
    entry="$(repo_entry "$1")" && root="${entry#*$'\t'}"
    root="${root:-$1}"
    # shellcheck disable=SC2046  # one lane name a word, as the loop before read them
    owners="$(lane_owners "$1" $(printf '%s\n' "$in" | cut -f1 | sort -u))"
    items="$(printf '%s\n' "$in" | jq -Rc --argjson ow "$owners" 'select(test("\t")) | split("\t")
        | {lane: .[0], action: (.[1:] | join(" "))}
        | . + {owner: ($ow[.lane] // ""), verb: ((.action | split(" "))[0] // "" | sub(":$"; "")),
               node: ((.action | split(" "))[1] // "-" | sub(":$"; "") | if . == "" then "-" else . end)}' | jq -cs .)" || return 0
    for s in $(sessions); do
        o="$(orchestrator_name "$s")"
        [[ "$items" != *'"verb":"ask-'* ]] || state_change "$s" '([$it[] | select(.owner == $o and (.verb | startswith("ask-"))) | $r + "|" + .lane + "|do|" + .action]) as $again
            | reduce $again[] as $k (.; (.open[$k] // .sent[$k]) as $e
                | if $e.acked == true and ($now - (.acks[$k].at // $e.closed_at // 0)) >= $rearm then del(.open[$k], .sent[$k], .acks[$k]) else . end)' \
            --arg o "$o" --arg r "$root" --argjson it "$items" --argjson now "$(clock)" --argjson rearm "$REARM" || continue
        added="$(state_read "$s" | jq --arg o "$o" --arg r "$root" --argjson it "$items" '. as $st
            | [$it[] | select(.owner == $o and .action != "" and (.verb | IN("record", "merge-base", "feedback") | not)) | . as $a
               | select(any(($st.open // {})[]; .do != true and .repo == $r and .lane == $a.lane and (.node // "-") == $a.node and (.deliver != false or $a.verb != "ask")) | not)
               | ($r + "|" + .lane + "|do|" + .action)
               | select(($st.open // {})[.] == null and ($st.sent // {})[.] == null and ((test("\\|do\\|followup-result ") and ($st.acks // {})[.] != null) | not))] | unique | length' 2>/dev/null)"
        state_change "$s" '
            [$it[] | select(.owner == $o)] as $mine
            | ([$mine[].lane] | unique) as $ticked
            | . as $st
            # a record line has its finished-<result> event already, a merge-base line its pr-conflicts event
            # and a feedback line its feedback-due event (one event each, never two); another open
            # event of the node covers it too
            | [$mine[] | select(.action != "" and (.verb | IN("record", "merge-base", "feedback") | not)) | . as $a
               | select(any(($st.open // {})[]; .do != true and .repo == $r and .lane == $a.lane and (.node // "-") == $a.node and (.deliver != false or $a.verb != "ask")) | not)
               | . + {key: ($r + "|" + .lane + "|do|" + .action)}] as $acts
            | [$acts[].key] as $keys
            | def stale: .value.do == true and .value.repo == $r and (.value.lane | IN($ticked[])) and ((.key | IN($keys[])) | not);
              .open = ((.open // {}) | with_entries(select(stale | not)))
            | .sent = ((.sent // {}) | with_entries(select(stale | not)))
            | reduce $acts[] as $a (.;
                if .open[$a.key] != null or .sent[$a.key] != null then .
                # a follow-up round acked already: a tick that began before the ack says it no more (one event per round)
                elif $a.verb == "followup-result" and (.acks // {})[$a.key] != null then .
                else .open[$a.key] = {key: $a.key, fp: $a.key, repo: $r, lane: $a.lane, node: $a.node, reason: ("do-" + $a.verb),
                    ref: "", run: "", rev: 0, do: true, report: true, deliver: true, first_seen: $now, delivered_at: null,
                    reminders: 0, due: false, notify_due: false, manual: false} end)' \
            --arg o "$o" --arg r "$root" --argjson it "$items" --argjson now "$(clock)" || continue
        [ "${added:-0}" -eq 0 ] || [ -n "${HERDR_GRAPH_NO_SIGNAL:-}" ] || push "$s"
    done
}

# A prepared terminal ended (terminal.sh): one event for its session, reason terminal-<result>, ref its
# number, never any text of the terminal. Its pane belongs to no agent, so no hook could say it. It
# stays (report) until it is acknowledged, or the terminal is staged again or closed (result close). item-lost: the pane
# of a NEEDS YOU item is gone, and the item with it: ref is the number of the item.
terminal_event() { # session, repo, lane or "session", terminal id, revision, result or close
    if [ "$6" = close ]; then
        state_change "$1" '.open |= with_entries(if (.value.reason | startswith("terminal-")) and .value.reason != "terminal-item-lost" and .value.ref == $id
            then .value += {acked: true, ack_note: "the terminal was closed or staged again", due: false, notify_due: false, manual: false} else . end)' --arg id "$4"
        return 0
    fi
    state_change "$1" '.open[$k] //= {key: $k, fp: $k, repo: $r, lane: $l, node: "", reason: ("terminal-" + $res), ref: $id, run: "", rev: 0, report: true,
            deliver: true, first_seen: $now, delivered_at: null, reminders: 0, due: false, notify_due: false, manual: false}' \
        --arg k "$2|$3||terminal|$4|$5" --arg r "$2" --arg l "$3" --arg id "$4" --arg res "$6" --argjson now "$(clock)"
}
# A guided set-up of the user ended (setup.sh): one event for its session, reason setup-<result>, ref its id, never
# a text of it. It stays (report) until it is acknowledged, or the set-up is opened again or closed (result close).
setup_event() { # session, repo, lane or "session", id, round, result or close
    if [ "$6" = close ]; then
        state_change "$1" '.open |= with_entries(if (.value.reason | startswith("setup-")) and .value.ref == $id
            then .value += {acked: true, ack_note: "the set-up was opened again or closed", due: false, notify_due: false, manual: false} else . end)' --arg id "$4"
        return 0
    fi
    state_change "$1" '.open[$k] //= {key: $k, fp: $k, repo: $r, lane: $l, node: "", reason: ("setup-" + $res), ref: $id, run: "", rev: 0, report: true,
            deliver: true, first_seen: $now, delivered_at: null, reminders: 0, due: false, notify_due: false, manual: false}' \
        --arg k "$2|$3||setup|$4|$5" --arg r "$2" --arg l "$3" --arg id "$4" --arg res "$6" --argjson now "$(clock)"
    [ -n "${HERDR_GRAPH_NO_SIGNAL:-}" ] || push "$1"
}

# A monitor's finding (monitor.sh finding raise) wakes the lane's owner: one event per finding and
# round, reason monitor-finding, ref the finding id (letters, digits, - and _ only: never the
# monitor's text). It stays open until the orchestrator routes or acknowledges the finding, the
# monitor clears it (close: marked acknowledged), or the lane closes. A raise again is a new round,
# a new event. The monitor never writes to NEEDS YOU: the orchestrator alone puts a finding there.
monitor_event() { # repo, lane, finding id, round, [close], [note]
    local f s owner entry root
    f="$(lane_file "$1" "$2")"
    [ -f "$f" ] || return 0
    owner="$(yq -r '.owner // ""' "$f")"
    entry="$(repo_entry "$1")" && root="${entry#*$'\t'}"
    for s in $(sessions); do
        [ "$(orchestrator_name "$s")" = "$owner" ] || continue
        if [ -n "${5:-}" ]; then
            state_change "$s" '.open |= with_entries(if .value.reason == "monitor-finding" and .value.lane == $l and .value.repo == $r and .value.ref == $id
                then .value += {acked: true, ack_note: $note, due: false, notify_due: false, manual: false} else . end)' \
                --arg r "${root:-$1}" --arg l "$2" --arg id "$3" --arg note "${6:-closed}"
            continue
        fi
        state_change "$s" '.open[$k] //= {key: $k, fp: $k, repo: $r, lane: $l, node: "", reason: "monitor-finding", ref: $id, run: "", rev: 0, history: $round,
                deliver: true, first_seen: $now, delivered_at: null, reminders: 0, due: false, notify_due: false, manual: false}' \
            --arg k "${root:-$1}|$2||monitor-finding|$3|$4" --arg r "${root:-$1}" --arg l "$2" --arg id "$3" --argjson round "$4" --argjson now "$(clock)"
        [ -n "${HERDR_GRAPH_NO_SIGNAL:-}" ] || push "$s"
    done
}

# A lane.sh new --queued that made no lane leaves no lane file, so nothing else can say it: one event for
# the session of its owner (lane_session), reason new-refused, ref why. The same refusal gives one event:
# its key is the text without the count of commits, which moves with the base. It stays until acknowledged
# (report); a refusal after that is a new event. forget_events ends it when the lane is made.
refused_event() { # repo, lane, owner, why
    local s entry root why k
    s="$(lane_session "" "$3")"
    [ -f "$(session_dir)/$s.yaml" ] || return 0
    entry="$(repo_entry "$1")" && root="${entry#*$'\t'}"
    root="${root:-$1}" why="$(printf '%s' "$4" | LC_ALL=C tr '[:cntrl:]' ' ')"
    # shellcheck disable=SC2001  # a count of any length: no ${//} pattern takes it
    k="$root|$2||new-refused||0|$(sed 's/[0-9?][0-9]* commits behind/commits behind/' <<<"$why")"
    state_change "$s" 'if .open[$k] != null and .open[$k].acked != true then . else
            del(.sent[$k], .acks[$k]) | .open[$k] = {key: $k, fp: $k, repo: $r, lane: $l, node: "", reason: "new-refused", ref: $why, run: "", rev: 0,
                report: true, deliver: true, first_seen: $now, delivered_at: null, reminders: 0, due: false, notify_due: false, manual: false} end' \
        --arg k "$k" --arg r "$root" --arg l "$2" --arg why "$why" --argjson now "$(clock)"
    [ -n "${HERDR_GRAPH_NO_SIGNAL:-}" ] || push "$s"
}

# A new lane has the name of an earlier one: that one's events, sent keys and acknowledgements would
# hide the new lane's (a question is known by its number, a conflict by its lane alone). What the
# sweep said once and nobody acknowledged (report, but no DO line) stays.
forget_events() { # repo, lane
    local s entry root f
    entry="$(repo_entry "$1")" && root="${entry#*$'\t'}"
    root="${root:-$1}"
    for f in "$(session_dir)"/*.events.json; do
        grep -qsF -- "|$2|" "$f" || continue
        s="${f##*/}"
        state_change "${s%.events.json}" 'def old: .value.repo == $r and .value.lane == $l;
            .open |= with_entries(select((old and (.value.reason == "new-refused" or .value.report != true or .value.do == true or .value.acked == true)) | not))
            | .sent |= with_entries(select(old | not)) | .acks |= with_entries(select(old | not))' --arg r "$root" --arg l "$2"
    done
}
