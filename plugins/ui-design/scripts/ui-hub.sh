#!/usr/bin/env bash
# ui-hub.sh — the local decision hub for Iterative UI mode.
#
# One long-lived page (http://127.0.0.1:<port>) the human keeps open. The agent
# enqueues decision cards (self-contained HTML pages), the human answers in
# place (the page POSTs back), and the agent collects the answers. State is
# plain files, so everything survives restarts.
#
#   ui-hub.sh start [--port N|auto]   start the server in the background (idempotent);
#       auto takes the first free port from the default up
#   ui-hub.sh status [--json]         RUNNING <url> pending=N answered=N | STOPPED (exit 1);
#       --json: {running, url, port, stateDir, hubId, pending[], drafts[], answered[]}
#   ui-hub.sh stop
#   ui-hub.sh doctor                  what the hub and the gate need, in one table (exit 1
#       when the gate cannot run)
#   ui-hub.sh ask <id> <title> <html-file> [--blocking] [--draft]
#       enqueue a decision card; the card names the worktree that asks ("worktree"),
#       so a graph engine lane shows it under NEEDS YOU; --draft serves the page at /decision/<id> for
#       ui-gate.sh without showing a card. Exit 3 when the hub is stopped or its
#       port answers as another hub (the card is still written).
#   ui-hub.sh publish <id> [--force]  show a draft card, once ui-gate.sh passed on
#       this exact page (--force skips that check)
#   ui-hub.sh answers [--consume (--id ID | --all)] [--id ID]
#       print answers as JSON lines; --consume archives them and needs --id (one
#       exact card id and its kept fixes) or --all (every agent's answers)
#   ui-hub.sh wait --id ID [--timeout SECONDS]
#       block until that card has an answer: ANSWERED ID (exit 0), WAITING ID after
#       SECONDS (exit 5; default 600, 0 = no limit), or HUB GONE when the hub
#       stops while it waits (exit 4). It consumes nothing. SUPERSEDED ID by NEW
#       (exit 0): a newer round replaced the card, so no answer comes.
#   ui-hub.sh supersede --id ID
#       close every older round of that card's design that still waits (pending or
#       parked): <design>-r<M> with M below ID's round, and a bare <design>. ask
#       (without --draft), publish and the final answer to a round do this by
#       themselves. Another design stays, and so does a card that another lane asked
#       from another worktree. The record in archive/answers names the new round
#       ("superseded"); answers never prints it
#   ui-hub.sh serve --pid PID --port N [--design ID] [--lane L] [--node N]
#       record a preview server you started for ui-mode, with its owner (the card id
#       it serves, the lane and node that started it; the worktree is added), in
#       servers/<pid>.json, so it is stopped when no longer needed
#   ui-hub.sh servers [--json]        the hub and each recorded server: pid, port,
#       running|gone, in-use|unused, owner. A server is unused when its process is
#       gone or its design has its final answer; the hub, when no card is pending or
#       drafted and no recorded server in use is left
#   ui-hub.sh release [--design ID] [--lane L] [--node N] [--worktree W] [--unused]
#       [--keep-hub] [--dry-run]
#       stop the recorded servers that match every owner given (or, with --unused,
#       the unused ones) and drop their records; then stop the hub when nothing uses
#       it (not with --keep-hub). --dry-run prints WOULD STOP lines and stops nothing.
#       The hub's answer handler runs release --design ID --keep-hub on a final answer.
#   ui-hub.sh beat --id ID [--state pending|answered]
#       send one heartbeat of that card to the ui-mode index (ui-index.sh): exit 0
#       indexed, 4 not indexed, 3 the index does not answer
#   ui-hub.sh keepalive [--once]
#       the loop start runs beside the hub: every $UI_INDEX_BEAT s it sends a heartbeat
#       for each pending card. A card the index does not hold is parked (parked/<id>.json)
#       and its servers stop. An index that does not answer is started again (not one that
#       ui-index.sh stop stopped). When nothing indexed is left, or the index does not answer
#       for $UI_INDEX_TTL s, the hub and its servers stop (TEARDOWN). Opening the card in the
#       index brings its hub back (or ui-index.sh restore --id ID).
#
# ask (without --draft) and publish register the card with the index on :4747
# (ask --lane L names the lane), and start starts the index when it is down.
# $UI_INDEX_OFF=1 turns the index off for this hub.
#
# State dir: $UI_HUB_STATE, else <PRIMARY repo root>/.claude/ui-hub (gitignore it).
# Port: --port, else $UI_HUB_PORT, else 4748; never the index port (4747, $UI_INDEX_PORT).
# Binds 127.0.0.1 only.
#
# The server is socat listening on 127.0.0.1 and forking scripts/src/hub-handler.sh
# for each connection. socat is the one extra tool: bash cannot accept TCP
# connections itself, and nc variants differ and serve one connection at a time.
# When socat is missing, start falls back to a small server in node, else in
# python3, with the same handler contract and bind, and prints which one runs
# (SERVER socat|node|python3). $UI_HUB_SOCAT, $UI_HUB_NODE and $UI_HUB_PYTHON
# name other binaries. The handshake (#298) reads GET /api/state on the port
# through bash's /dev/tcp ($UI_HUB_PROBE <port> names another reader).
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=plugins/ui-design/scripts/src/repo-root.sh
source "$HERE/src/repo-root.sh"
# shellcheck source=plugins/ui-design/scripts/src/listen.sh
source "$HERE/src/listen.sh"
# shellcheck source=plugins/ui-design/scripts/src/index-lib.sh
source "$HERE/src/index-lib.sh"

# #463: the PRIMARY repo root, so a hub asked from a linked worktree is the
# same hub the main checkout and every other worktree see.
S="$(ui_design_hub_state)"
INBOX="$S/inbox"; OUTBOX="$S/outbox"; ARCHIVE="$S/archive"; HTML="$S/html"; DRAFTS="$S/drafts"; GATE="$S/gate"
PIDFILE="$S/pid"; PORTFILE="$S/port"; HUBID="$S/hub-id"; SERVERS="$S/servers"; PARKED="$S/parked"; UNSENT="$S/unsent"
DEFAULT_PORT="${UI_HUB_PORT:-4748}"
INDEX_PORT="$(ui_index_port)"
SOCAT="${UI_HUB_SOCAT:-socat}"
NODE="${UI_HUB_NODE:-node}"
PYTHON="${UI_HUB_PYTHON:-python3}"

usage() {
    sed -n '9,67p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
}

ensure_dirs() { mkdir -p "$INBOX" "$OUTBOX" "$HTML" "$DRAFTS" "$GATE" "$SERVERS" "$PARKED" "$UNSENT" "$ARCHIVE/asked" "$ARCHIVE/answers"; }

# pid_alive — prints the server pid when its pid file names a live process.
pid_alive() {
    local pid
    pid="$(cat "$PIDFILE" 2>/dev/null)" || return 1
    [[ "$pid" =~ ^[0-9]+$ ]] || return 1
    kill -0 "$pid" 2>/dev/null || return 1
    echo "$pid"
}

port_of() { # <args...> -- the --port value, else the default
    while [[ $# -gt 0 ]]; do
        if [[ "$1" == --port && $# -ge 2 ]]; then echo "$2"; return; fi
        shift
    done
    echo "$DEFAULT_PORT"
}

has_flag() { # <flag> <args...>
    local f="$1"; shift
    local a
    for a in "$@"; do [[ "$a" == "$f" ]] && return 0; done
    return 1
}

# probe <port> — prints the body of GET /api/state on that port; fails when
# nothing answers. A reply that is not a hub's state prints as it came.
probe() { ui_design_hub_probe "$1"; }

# owner <port> — who answers there: none | self | hub <state dir> | other
owner() { ui_design_hub_owner "$S" "$1"; }

hub_url() { echo "http://127.0.0.1:$(tr -d '[:space:]' <"$PORTFILE")"; }

# check_live — the running hub answers as itself; prints the url, or explains
# and returns 3.
check_live() {
    local port who
    if ! pid_alive >/dev/null; then
        echo "(server STOPPED — run: ui-hub.sh start)"
        return 3
    fi
    port="$(tr -d '[:space:]' <"$PORTFILE")"
    who="$(owner "$port")"
    case "$who" in
        self) hub_url ;;
        none) echo "FAILED: the hub process is alive but nothing answers on port $port -- run: ui-hub.sh stop, then ui-hub.sh start"; return 3 ;;
        other) echo "FAILED: another program answers on port $port, not this hub -- run: ui-hub.sh stop, then ui-hub.sh start --port auto"; return 3 ;;
        *) echo "FAILED: port $port answers as another ${who/hub /hub (state dir }) -- the human would not see this card; run: ui-hub.sh stop, then ui-hub.sh start --port auto"; return 3 ;;
    esac
}

# cksum_of <file> — the checksum ui-gate.sh records for a page that passed.
cksum_of() { cksum <"$1" | cut -d' ' -f1; }

json_cards() { # <dir> -- the cards in that dir with their age, oldest first
    local f now
    now="$(date +%s)"
    for f in "$1"/*.json; do [[ -f "$f" ]] && cat "$f" && echo; done \
        | jq -sc --argjson now "$now" 'sort_by(.created // .answered // 0)
            | map({id, title, blocking: (.blocking // false), ageSeconds: ($now - (.created // .answered // $now))})'
}

# note_script — this script's path in the state dir, so another tool (the graph
# engine at a lane's close) can run release on this hub.
note_script() { printf '%s\n' "$HERE/$(basename "${BASH_SOURCE[0]}")" >"$S/script"; }

# stop_pid <pid> — SIGTERM, then wait up to 3 s for the process to end.
stop_pid() {
    local _
    kill -TERM "$1" 2>/dev/null
    for _ in $(seq 1 20); do
        kill -0 "$1" 2>/dev/null || return 0
        sleep 0.15
    done
    return 1
}

# server_state <record file> — running|gone, and in-use|unused (gone, or its
# design has a final answer and no card of it is pending or drafted).
server_state() {
    local pid d run=gone use=in-use
    pid="$(jq -r '.pid // ""' "$1" 2>/dev/null)"
    [[ "$pid" =~ ^[0-9]+$ ]] && kill -0 "$pid" 2>/dev/null && run=running
    d="$(jq -r '.design // ""' "$1" 2>/dev/null)"
    if [[ "$run" == gone ]]; then use=unused
    elif [[ -n "$d" && ! -f "$INBOX/$d.json" && ! -f "$DRAFTS/$d.json" \
        && ( -f "$OUTBOX/$d.json" || -f "$ARCHIVE/answers/$d.json" ) ]]; then use=unused
    fi
    echo "$run $use"
}

owner_text() { # <record file>
    jq -r '[("design=" + (.design // "")), ("lane=" + (.lane // "")), ("node=" + (.node // "")),
        ("worktree=" + (.worktree // ""))] | map(select(test("=$") | not)) | join(" ")' "$1"
}

# hub_users [<pid>...] — why the hub is still needed, leaving out the servers
# named: "pending=N drafts=N servers=N"; prints nothing when nothing uses it.
hub_users() {
    local f p pending=0 drafts=0 servers=0 skip
    for f in "$INBOX"/*.json; do [[ -f "$f" ]] && pending=$((pending + 1)); done
    for f in "$DRAFTS"/*.json; do [[ -f "$f" ]] && drafts=$((drafts + 1)); done
    for f in "$SERVERS"/*.json; do
        [[ -f "$f" ]] || continue
        skip=0
        for p in "$@"; do [[ "${f##*/}" == "$p.json" ]] && skip=1; done
        [[ $skip -eq 0 && "$(server_state "$f")" == "running in-use" ]] && servers=$((servers + 1))
    done
    [[ $((pending + drafts + servers)) -gt 0 ]] && echo "pending=$pending drafts=$drafts servers=$servers"
}

# --- the ui-mode index (ui-index.sh) ---------------------------------------

# index_register <id> -- register a pending card with the index; prints one line.
index_register() {
    local id="$1" card body res code
    ui_index_off && return 0
    card="$INBOX/$id.json"
    [[ -f "$card" ]] || return 0
    body="$(jq -c --arg u "$(hub_url)/decision/$id" --arg h "$(hub_url)" --arg sd "$S" \
        --arg repo "$(ui_design_repo_root)" --arg lane "${UI_MODE_LANE:-}" '
        {id, title, url: $u, hub: $h, hubState: $sd, repo: $repo, state: "pending", started: .created,
         lane: (.lane // $lane), worktree: (.worktree // "")}' "$card")"
    if ! res="$(ui_index_request POST /api/register "$body")"; then
        echo "NOT INDEXED '$id': the index does not answer on $(ui_index_url) -- run: ui-index.sh start; without it this hub tears down after $(ui_index_ttl)s"
        return 0
    fi
    code="$(head -1 <<<"$res")"
    if [[ "$code" == 200 ]]; then echo "indexed '$id' — open it: $(ui_index_url)/go/$id"
    else echo "NOT INDEXED '$id': the index answered $code $(tail -n +2 <<<"$res" | jq -r '.error // empty' 2>/dev/null)"
    fi
}

# beat_one <id> <state> -- one heartbeat: 0 indexed, 4 not indexed, 3 no answer.
beat_one() {
    local res body url=""
    pid_alive >/dev/null && [[ -f "$PORTFILE" ]] && url="$(hub_url)"
    body="$(jq -cn --arg id "$1" --arg st "$2" --arg sd "$S" --arg h "$url" \
        '{id: $id, state: $st, hubState: $sd} + (if $h != "" then {hub: $h, url: ($h + "/decision/" + $id)} else {} end)')"
    res="$(ui_index_request POST /api/heartbeat "$body")" || return 3
    case "$(head -1 <<<"$res")" in
        200) return 0 ;;
        404) return 4 ;;
        *) return 3 ;;
    esac
}

# tell_answered <id> -- the card does not wait any more. An index that does not answer
# hears it at a later heartbeat round (unsent/<id>). Returns what beat_one returns.
tell_answered() {
    local rc
    beat_one "$1" answered; rc=$?
    if [[ $rc -eq 3 ]]; then : >"$UNSENT/$1"; else rm -f "$UNSENT/$1"; fi
    return "$rc"
}

# --- rounds: <design>-r<N> ---------------------------------------------------

# reopen <id> -- the card is asked again: the record that a newer round replaced it goes.
reopen() {
    rm -f "$UNSENT/$1"
    ui_index_superseded "$ARCHIVE/answers/$1.json" >/dev/null && rm -f "$ARCHIVE/answers/$1.json"
    return 0
}

# same_asker <card> <card> -- 1 only when two lanes asked from two worktrees: then the two
# cards share a name, not a design.
same_asker() {
    jq -en --slurpfile a "$1" --slurpfile b "$2" '($a[0] // {}) as $a | ($b[0] // {}) as $b
        | ($a.worktree // "") as $w | ($a.lane // "") as $l
        | $w == "" or ($b.worktree // "") == "" or $w == $b.worktree or ($l != "" and $l == $b.lane)' >/dev/null
}

# supersede <id> -- close the older rounds of this card's design that still wait.
supersede() {
    local id="$1" base n new="" f card old m ans t
    [[ "$id" =~ ^(.+)-r([0-9]+)$ ]] || return 0   # an id without a round replaces nothing
    base="${BASH_REMATCH[1]}"; n="${BASH_REMATCH[2]}"
    for f in "$INBOX/$id.json" "$OUTBOX/$id.json" "$ARCHIVE/asked/$id.json" "$ARCHIVE/answers/$id.json"; do
        if [[ -f "$f" ]]; then new="$f"; break; fi
    done
    [[ -n "$new" ]] || return 1
    for card in "$INBOX/$base.json" "$PARKED/$base.json" "$INBOX/$base"-r*.json "$PARKED/$base"-r*.json; do
        [[ -f "$card" ]] || continue
        old="${card##*/}"; old="${old%.json}"
        if [[ "$old" != "$base" ]]; then
            m="${old#"$base"-r}"
            [[ "$m" =~ ^[0-9]+$ ]] || continue
            (( 10#$m < 10#$n )) || continue
        fi
        same_asker "$card" "$new" || continue
        # the move decides: a Send at the same moment moves the card too
        mv "$card" "$ARCHIVE/asked/$old.json" 2>/dev/null || continue
        ans=""
        for f in "$OUTBOX/$old.json" "$ARCHIVE/answers/$old.json"; do
            [[ -f "$f" ]] && jq -e --slurpfile c "$ARCHIVE/asked/$old.json" \
                '(.superseded | not) and (.answered // 0) > ($c[0].created // 0)' "$f" >/dev/null && ans="$f"
        done
        if [[ -z "$ans" ]]; then   # else the human answered this card: that stays its answer
            f="$ARCHIVE/answers/$old.json"
            # an answer to an earlier card of this id is kept, like a kept fix
            if [[ -f "$f" ]] && ! ui_index_superseded "$f" >/dev/null; then
                t="$(jq -r '.answered // 0' "$f")"
                mv "$f" "$ARCHIVE/answers/$old.fix-$t.json"
            fi
            jq --indent 1 --arg by "$id" --argjson t "$(date +%s)" '. + {answered: $t, superseded: $by,
                selection: "### UI round superseded\n- The round \($by) replaced this one before an answer was sent here."}' \
                "$ARCHIVE/asked/$old.json" >"$f.tmp.$$" && mv -f "$f.tmp.$$" "$f"
        fi
        if ls "$SERVERS"/*.json >/dev/null 2>&1; then
            bash "$HERE/ui-hub.sh" release --design "$old" --keep-hub </dev/null >/dev/null 2>&1
        fi
        ui_index_off || tell_answered "$old"
        echo "superseded '$old' — the round '$id' replaced it"
    done
    return 0
}

# teardown <reason> -- stop every recorded server and the hub; the cards stay on disk.
teardown() {
    local f spid hpid
    for f in "$SERVERS"/*.json; do
        [[ -f "$f" ]] || continue
        spid="$(jq -r '.pid // ""' "$f")"
        [[ "$spid" =~ ^[0-9]+$ ]] && kill -0 "$spid" 2>/dev/null && stop_pid "$spid"
        rm -f "$f"
    done
    if hpid="$(pid_alive)"; then
        stop_pid "$hpid" && rm -f "$PIDFILE"
        echo "TEARDOWN hub $hpid: $1 -- restore a card from the index: ui-index.sh restore --id ID"
    fi
    rm -f "$S/index-lost"
}

# keepalive_tick -- one round of heartbeats; exit 1 after a teardown.
keepalive_tick() {
    local f id ok=0 lost=0 parked=0 rc first now
    for f in "$UNSENT"/*; do
        [[ -f "$f" ]] && tell_answered "${f##*/}"
    done
    for f in "$INBOX"/*.json; do
        [[ -f "$f" ]] || continue
        id="$(jq -r '.id // empty' "$f")"
        [[ -n "$id" ]] || continue
        beat_one "$id" pending; rc=$?
        case "$rc" in
            0) ok=1
               # answered or replaced while this heartbeat was on its way: that state is the last word
               [[ ! -f "$f" && ( -f "$OUTBOX/$id.json" || -f "$ARCHIVE/answers/$id.json" ) ]] && tell_answered "$id" ;;
            4) mv -f "$f" "$PARKED/$id.json"
               parked=1
               bash "$HERE/ui-hub.sh" release --design "$id" --keep-hub >/dev/null 2>&1
               echo "UNINDEXED $id: the index does not hold it; card parked, its servers stopped" ;;
            *) lost=1 ;;
        esac
    done
    now="$(date +%s)"
    if [[ $lost -eq 1 && $ok -eq 0 ]]; then
        # a card waits here: bring a lost index back, before the hub gives up on it
        if [[ "${UI_INDEX_AUTOSTART:-1}" != 0 && ! -f "$(ui_index_state)/stopped" ]]; then
            echo "INDEX LOST: $(bash "$HERE/ui-index.sh" start </dev/null 2>&1 | tail -1)"
        fi
        first="$(cat "$S/index-lost" 2>/dev/null)"
        [[ "$first" =~ ^[0-9]+$ ]] || { first="$now"; echo "$now" >"$S/index-lost"; }
        if [[ $((now - first)) -ge "$(ui_index_ttl)" ]]; then
            teardown "the index did not answer for $((now - first))s"
            return 1
        fi
    else
        rm -f "$S/index-lost"
    fi
    if [[ $parked -eq 1 && -z "$(hub_users)" ]]; then
        teardown "nothing on this hub is indexed"
        return 1
    fi
    return 0
}

# is_keepalive <pid> -- 0 when that process is a heartbeat loop (not another program that
# has the number of an old one).
is_keepalive() { [[ "$1" =~ ^[0-9]+$ && "$(ps -o args= -p "$1" 2>/dev/null)" == *"ui-hub.sh keepalive"* ]]; }

# start_keepalive -- the heartbeat loop beside a running hub (not with the index off).
start_keepalive() {
    local kp own
    ui_index_off && return 0
    [[ "${UI_INDEX_KEEPALIVE:-1}" == 0 ]] && return 0
    kp="$(cat "$S/keepalive.pid" 2>/dev/null)"
    is_keepalive "$kp" && return 0
    own="$(ui_design_detach)"
    # shellcheck disable=SC2086  # $own is one word or nothing
    nohup $own bash "$HERE/ui-hub.sh" keepalive >>"$S/keepalive.log" 2>&1 </dev/null &
    echo "$!" >"$S/keepalive.pid"
}

stop_keepalive() {
    local kp
    kp="$(cat "$S/keepalive.pid" 2>/dev/null)"
    is_keepalive "$kp" && kill -TERM "$kp" 2>/dev/null
    rm -f "$S/keepalive.pid"
}

cmd="${1:-status}"
[[ $# -gt 0 ]] && shift
ensure_dirs

case "$cmd" in
    start)
        if pid="$(pid_alive)" && ! ui_design_is_listener "$pid" \
            && [[ "$(owner "$(cat "$PORTFILE" 2>/dev/null)")" != self ]]; then
            rm -f "$PIDFILE"   # another program has that number now: it is no hub, and it stays
        fi
        if pid_alive >/dev/null; then
            echo "RUNNING $(hub_url)"
            start_keepalive
            exit 0
        fi
        port="$(port_of "$@")"
        if [[ "$port" == auto ]]; then
            port=""
            for p in $(seq "$DEFAULT_PORT" $((DEFAULT_PORT + 20))); do
                [[ "$p" == "$INDEX_PORT" ]] && continue
                if [[ "$(owner "$p")" == none ]]; then port="$p"; break; fi
            done
            if [[ -z "$port" ]]; then
                echo "FAILED to start -- no free port from $DEFAULT_PORT to $((DEFAULT_PORT + 20))"
                exit 1
            fi
        fi
        if ! [[ "$port" =~ ^[0-9]+$ ]]; then echo "FAILED to start -- --port takes a number or auto"; exit 1; fi
        if [[ "$port" == "$INDEX_PORT" ]]; then
            echo "FAILED to start on port $port -- it is the ui-mode index port (ui-index.sh); use --port auto"
            exit 1
        fi
        who="$(owner "$port")"
        case "$who" in
            none) ;;
            other) echo "FAILED to start on port $port -- another program holds it; use --port auto"; exit 1 ;;
            "hub $S") echo "FAILED to start on port $port -- a hub for this state dir answers there but its pid file is gone; stop that process, or use --port auto"; exit 1 ;;
            *) echo "FAILED to start on port $port -- another ${who/hub /hub (state dir }) holds it; use --port auto"; exit 1 ;;
        esac
        if ! server="$(ui_design_server_kind)"; then
            echo "FAILED to start on port $port -- socat is not installed, and no node or python3 for the fallback server (macOS: brew install socat; Debian/Ubuntu/WSL: apt-get install socat)"
            exit 1
        fi
        # A new hub id for each start: ask checks that the port answers with it.
        printf '%s-%s-%s\n' "$(date +%s)" "$$" "$RANDOM" >"$HUBID"
        UI_HUB_STATE_DIR="$S"
        export UI_HUB_STATE_DIR
        ui_design_listen "$server" "$port" "$HERE/src/hub-handler.sh" "$S/server.log"
        child="$UI_DESIGN_LISTEN_PID"
        # A bind failure (the port is held — #55) ends socat within
        # milliseconds. Only a listener still alive after that window writes
        # the pid and port files, so a loser never clobbers the winner's.
        for _ in 1 2 3 4; do
            sleep 0.15
            if ! kill -0 "$child" 2>/dev/null; then
                echo "FAILED to start on port $port -- see $S/server.log"
                exit 1
            fi
        done
        echo "$port" >"$PORTFILE"
        echo "$child" >"$PIDFILE"
        note_script
        echo "RUNNING http://127.0.0.1:$port"
        if ! ui_index_off && [[ "${UI_INDEX_AUTOSTART:-1}" != 0 ]]; then
            echo "INDEX $(bash "$HERE/ui-index.sh" start </dev/null 2>&1 | tail -1)"
        fi
        start_keepalive
        ;;
    status)
        if has_flag --json "$@"; then
            running=false; url=""; port=""
            if pid_alive >/dev/null; then running=true; port="$(tr -d '[:space:]' <"$PORTFILE")"; url="$(hub_url)"; fi
            jq -n --argjson running "$running" --arg url "$url" --arg port "$port" --arg sd "$S" \
                --arg hid "$(cat "$HUBID" 2>/dev/null)" \
                --argjson pending "$(json_cards "$INBOX")" --argjson drafts "$(json_cards "$DRAFTS")" \
                --argjson answered "$(json_cards "$OUTBOX")" \
                '{running: $running, url: $url, port: ($port | tonumber? // null), stateDir: $sd, hubId: $hid,
                  pending: $pending, drafts: $drafts, answered: $answered}'
            [[ "$running" == true ]] || exit 1
            exit 0
        fi
        if pid_alive >/dev/null; then
            pending=0; answered=0
            for f in "$INBOX"/*.json; do [[ -f "$f" ]] && pending=$((pending + 1)); done
            for f in "$OUTBOX"/*.json; do [[ -f "$f" ]] && answered=$((answered + 1)); done
            echo "RUNNING $(hub_url) pending=$pending answered=$answered"
        else
            echo "STOPPED"
            exit 1
        fi ;;
    stop)
        if pid="$(pid_alive)"; then
            kill -TERM "$pid" 2>/dev/null
            # Claim "stopped" only once the process is really gone (#98). No
            # SIGKILL: stopping is polite; forcing it is the caller's decision.
            for _ in $(seq 1 20); do
                sleep 0.15
                if ! kill -0 "$pid" 2>/dev/null; then
                    rm -f "$PIDFILE"
                    stop_keepalive
                    echo "stopped"
                    exit 0
                fi
            done
            echo "still running after SIGTERM -- kill $pid yourself or retry"
            exit 1
        else
            echo "not running"
        fi ;;
    doctor)
        # shellcheck source=plugins/ui-design/scripts/src/chrome.sh
        source "$HERE/src/chrome.sh"
        bad=0
        row() { printf '%-8s %-8s %s\n' "$1" "$2" "$3"; }
        if p="$(command -v jq 2>/dev/null)"; then row jq OK "$p"; else row jq MISSING "install jq: the hub and the gate need it"; bad=1; fi
        if p="$(command -v "$SOCAT" 2>/dev/null)"; then row server OK "socat ($p)"
        elif p="$(command -v "$NODE" 2>/dev/null)"; then row server OK "node fallback ($p); socat is not installed"
        elif p="$(command -v "$PYTHON" 2>/dev/null)"; then row server OK "python3 fallback ($p); socat is not installed"
        else row server MISSING "no socat, node or python3 (macOS: brew install socat; Debian/Ubuntu/WSL: apt-get install socat)"; bad=1; fi
        if p="$(ui_design_find_chrome 2>"$S/doctor.err")"; then row chrome OK "$p"
        else row chrome MISSING "$(cat "$S/doctor.err")"; bad=1; fi
        rm -f "$S/doctor.err"
        row state OK "$S"
        port="$DEFAULT_PORT"
        if pid="$(pid_alive)"; then
            port="$(tr -d '[:space:]' <"$PORTFILE")"
            row hub RUNNING "pid $pid, $(hub_url)"
        else
            row hub STOPPED "run: ui-hub.sh start"
        fi
        who="$(owner "$port")"
        case "$who" in
            none) row "port" FREE "$port: nothing answers" ;;
            self) row "port" OK "$port: this hub" ;;
            other) row "port" HELD "$port: another program; use start --port auto" ;;
            *) row "port" HELD "$port: another ${who/hub /hub (state dir }); use start --port auto" ;;
        esac
        if [[ $bad -eq 1 ]]; then echo "doctor: the gate cannot run until the MISSING rows are fixed"; exit 1; fi
        echo "doctor: the hub and the gate can run" ;;
    ask)
        if [[ $# -lt 3 ]]; then
            echo "usage: ui-hub.sh ask <id> <title> <html-file> [--blocking] [--draft] [--lane L]" >&2
            exit 1
        fi
        did="$1"; title="$2"; html_file="$3"
        blocking=false
        has_flag --blocking "$@" && blocking=true
        lane=""
        for ((i = 4; i <= $#; i++)); do
            if [[ "${!i}" == --lane ]]; then j=$((i + 1)); lane="${!j:-}"; fi
        done
        # the worktree that asks (its top folder): the graph engine shows the card under that lane's NEEDS YOU
        wt="$(git rev-parse --show-toplevel 2>/dev/null)" && wt="$(_ui_design_canon "$wt")" || wt=""
        card="$(jq -n --indent 1 --arg id "$did" --arg t "$title" --argjson b "$blocking" --argjson c "$(date +%s)" --arg wt "$wt" --arg lane "$lane" \
            '{id: $id, title: $t, blocking: $b, created: $c} + (if $wt != "" then {worktree: $wt} else {} end)
                + (if $lane != "" then {lane: $lane} else {} end)')"
        reopen "$did"
        if has_flag --draft "$@"; then
            # D2: served for the gate, not shown. A pending card of this id
            # leaves the hub BEFORE its page changes, so an open hub tab never
            # reloads into a page that has not passed the gate.
            printf '%s' "$card" >"$DRAFTS/$did.json"
            rm -f "$INBOX/$did.json"
            cp "$html_file" "$HTML/$did.html" || exit 1
            url="$(check_live)"; live=$?
            echo "drafted '$did' — gate it: ui-gate.sh $did, then: ui-hub.sh publish $did — hub: $url"
        else
            cp "$html_file" "$HTML/$did.html" || exit 1
            printf '%s' "$card" >"$INBOX/$did.json"
            rm -f "$DRAFTS/$did.json"
            supersede "$did"
            url="$(check_live)"; live=$?
            echo "asked '$did' — hub: $url"
            [[ $live -eq 0 ]] && index_register "$did"
        fi
        exit "$live" ;;
    publish)
        did="${1:-}"
        if [[ -z "$did" ]]; then echo "usage: ui-hub.sh publish <id> [--force]" >&2; exit 1; fi
        if [[ ! -f "$DRAFTS/$did.json" ]]; then
            if [[ -f "$INBOX/$did.json" ]]; then echo "'$did' is already published"; exit 0; fi
            echo "no draft '$did' -- ask it first: ui-hub.sh ask $did <title> <html-file> --draft"
            exit 1
        fi
        note=""
        if ! has_flag --force "$@"; then
            if [[ ! -f "$GATE/$did.pass" || "$(cat "$GATE/$did.pass")" != "$(cksum_of "$HTML/$did.html")" ]]; then
                echo "not published: no passing gate for this page of '$did' -- run: ui-gate.sh $did (fix what it prints), then publish again"
                exit 1
            fi
        else
            note=" without a passing gate (--force)"
        fi
        jq --indent 1 --argjson c "$(date +%s)" '.created = $c' "$DRAFTS/$did.json" >"$INBOX/$did.json" && rm -f "$DRAFTS/$did.json"
        supersede "$did"
        url="$(check_live)"; live=$?
        echo "published '$did'$note — hub: $url"
        [[ $live -eq 0 ]] && index_register "$did"
        exit "$live" ;;
    answers)
        want=""; consume=0; all=0
        while [[ $# -gt 0 ]]; do
            case "$1" in
                --id) want="${2:-}"; shift ;;
                --consume) consume=1 ;;
                --all) all=1 ;;
            esac
            shift
        done
        # D9: a bare --consume archived every agent's answers on the shared hub.
        if [[ $consume -eq 1 && -z "$want" && $all -eq 0 ]]; then
            echo "answers --consume needs --id ID (your own round id), or --all to archive every agent's answers" >&2
            exit 2
        fi
        for f in "$OUTBOX"/*.json; do
            [[ -f "$f" ]] || continue
            name="${f##*/}"; stem="${name%.json}"
            # The final "<id>.json" and any kept "<id>.fix-<ts>.json" — never
            # a different id that merely starts with this one.
            if [[ -n "$want" && "$stem" != "$want" && "$stem" != "$want".fix-* ]]; then continue; fi
            tr '\n' ' ' <"$f"; echo
            [[ $consume -eq 1 ]] && mv "$f" "$ARCHIVE/answers/$name"
        done ;;
    wait)
        want=""; limit=600
        while [[ $# -gt 0 ]]; do
            case "$1" in
                --id) want="${2:-}"; shift ;;
                --timeout) limit="${2:-}"; shift ;;
            esac
            shift
        done
        if [[ -z "$want" || ! "$limit" =~ ^[0-9]+$ ]]; then
            echo "usage: ui-hub.sh wait --id ID [--timeout SECONDS]" >&2
            exit 1
        fi
        deadline=$((SECONDS + limit))
        until [[ -f "$OUTBOX/$want.json" ]]; do
            # a newer round replaced it (not when it is asked again): no answer comes
            if [[ ! -f "$INBOX/$want.json" && ! -f "$DRAFTS/$want.json" ]] && by="$(ui_index_superseded "$ARCHIVE/answers/$want.json")"; then
                echo "SUPERSEDED $want by $by: no answer comes for $want; wait for $by"
                exit 0
            fi
            # D10: a stopped hub never delivers an answer: say so, never wait forever.
            if ! pid_alive >/dev/null; then
                echo "HUB GONE: the hub is not running, so no answer for $want can arrive -- run: ui-hub.sh start, then wait again"
                exit 4
            fi
            if [[ $limit -gt 0 && $SECONDS -ge $deadline ]]; then
                echo "WAITING $want: no answer after ${limit}s"
                exit 5
            fi
            sleep "${UI_HUB_WAIT_TICK:-2}"
        done
        echo "ANSWERED $want" ;;
    supersede)
        want=""
        [[ "${1:-}" == --id ]] && want="${2:-}"
        if [[ -z "$want" ]]; then echo "usage: ui-hub.sh supersede --id ID" >&2; exit 1; fi
        if ! supersede "$want"; then echo "no card '$want' on this hub"; exit 1; fi ;;
    serve)
        spid=""; sport=""; design=""; lane=""; node=""
        while [[ $# -gt 0 ]]; do
            case "$1" in
                --pid) spid="${2:-}"; shift ;;
                --port) sport="${2:-}"; shift ;;
                --design) design="${2:-}"; shift ;;
                --lane) lane="${2:-}"; shift ;;
                --node) node="${2:-}"; shift ;;
            esac
            shift
        done
        if [[ ! "$spid" =~ ^[0-9]+$ || ! "$sport" =~ ^[0-9]+$ ]]; then
            echo "usage: ui-hub.sh serve --pid PID --port N [--design ID] [--lane L] [--node N]" >&2
            exit 1
        fi
        if [[ "$spid" == "$(pid_alive)" ]]; then echo "not recorded: $spid is the hub itself; release stops the hub when nothing uses it" >&2; exit 1; fi
        if ! kill -0 "$spid" 2>/dev/null; then echo "not recorded: no process $spid" >&2; exit 1; fi
        if [[ "$sport" == "$INDEX_PORT" ]]; then echo "not recorded: port $sport is the ui-mode index port; only the index binds it" >&2; exit 1; fi
        wt="$(git rev-parse --show-toplevel 2>/dev/null)" && wt="$(_ui_design_canon "$wt")" || wt=""
        jq -n --indent 1 --argjson pid "$spid" --argjson port "$sport" --arg d "$design" --arg l "$lane" \
            --arg n "$node" --arg wt "$wt" --argjson c "$(date +%s)" \
            '{pid: $pid, port: $port, started: $c} + ({design: $d, lane: $l, node: $n, worktree: $wt}
                | with_entries(select(.value != "")))' >"$SERVERS/$spid.json"
        note_script
        echo "RECORDED server $spid port $sport $(owner_text "$SERVERS/$spid.json")" ;;
    servers)
        if has_flag --json "$@"; then
            for f in "$SERVERS"/*.json; do
                [[ -f "$f" ]] || continue
                read -r run use <<<"$(server_state "$f")"
                jq -c --arg r "$run" --arg u "$use" '. + {state: $r, use: $u}' "$f"
            done | jq -s --argjson hub "$(pid_alive || echo null)" --arg users "$(hub_users)" \
                '{hub: {pid: $hub, inUse: ($users != "")}, servers: .}'
            exit 0
        fi
        if hpid="$(pid_alive)"; then
            users="$(hub_users)"
            if [[ -n "$users" ]]; then users="in-use $users"; else users=unused; fi
            echo "HUB $hpid port $(tr -d '[:space:]' <"$PORTFILE") running $users"
        else
            echo "HUB - stopped"
        fi
        for f in "$SERVERS"/*.json; do
            [[ -f "$f" ]] || continue
            echo "SERVER $(jq -r '"\(.pid) port \(.port)"' "$f") $(server_state "$f") $(owner_text "$f")"
        done ;;
    release)
        design=""; lane=""; node=""; wt=""; unused=0; keep=0; dry=0
        while [[ $# -gt 0 ]]; do
            case "$1" in
                --design) design="${2:-}"; shift ;;
                --lane) lane="${2:-}"; shift ;;
                --node) node="${2:-}"; shift ;;
                --worktree) wt="${2:-}"; shift ;;
                --unused) unused=1 ;;
                --keep-hub) keep=1 ;;
                --dry-run) dry=1 ;;
            esac
            shift
        done
        if [[ -z "$design$lane$node$wt" && $unused -eq 0 ]]; then
            echo "usage: ui-hub.sh release [--design ID] [--lane L] [--node N] [--worktree W] [--unused] [--keep-hub] [--dry-run] (an owner or --unused)" >&2
            exit 1
        fi
        [[ -n "$wt" ]] && wt="$(_ui_design_canon "$wt")"
        gone=(); rc=0; matched=0
        for f in "$SERVERS"/*.json; do
            [[ -f "$f" ]] || continue
            rec="$(cat "$f")"
            read -r run use <<<"$(server_state "$f")"
            if [[ $unused -eq 1 ]]; then [[ "$use" == unused ]] || continue
            else
                jq -e --arg d "$design" --arg l "$lane" --arg n "$node" --arg w "$wt" '
                    ($d == "" or .design == $d) and ($l == "" or .lane == $l)
                    and ($n == "" or .node == $n) and ($w == "" or .worktree == $w)' >/dev/null <<<"$rec" || continue
            fi
            spid="$(jq -r .pid <<<"$rec")"; what="server $spid port $(jq -r .port <<<"$rec") ($(owner_text "$f"))"
            matched=1
            # gone: the servers that no longer keep the hub (a failed stop still does)
            if [[ "$run" == gone ]]; then
                gone+=("$spid")
                if [[ $dry -eq 1 ]]; then echo "WOULD DROP $what: its process is gone"
                else rm -f "$f"; echo "GONE $what: its process was gone, record dropped"; fi
            elif [[ $dry -eq 1 ]]; then gone+=("$spid"); echo "WOULD STOP $what"
            elif stop_pid "$spid"; then gone+=("$spid"); rm -f "$f"; echo "STOP $what"
            else echo "FAILED to stop $what: still running after SIGTERM"; rc=1
            fi
        done
        [[ $matched -eq 1 ]] || echo "no recorded server matches"
        if [[ $keep -eq 0 ]] && hpid="$(pid_alive)"; then
            users="$(hub_users ${gone[@]+"${gone[@]}"})"
            if [[ -n "$users" ]]; then echo "KEEP hub $hpid: still in use ($users)"
            elif [[ $dry -eq 1 ]]; then echo "WOULD STOP hub $hpid: nothing uses it"
            elif stop_pid "$hpid"; then rm -f "$PIDFILE"; stop_keepalive; echo "STOP hub $hpid: nothing uses it"
            else echo "FAILED to stop hub $hpid: still running after SIGTERM"; rc=1
            fi
        fi
        exit "$rc" ;;
    beat)
        want=""; st=pending
        while [[ $# -gt 0 ]]; do
            case "$1" in
                --id) want="${2:-}"; shift ;;
                --state) st="${2:-}"; shift ;;
            esac
            shift
        done
        if [[ -z "$want" ]]; then echo "usage: ui-hub.sh beat --id ID [--state pending|answered]" >&2; exit 1; fi
        ui_index_off && { echo "the index is off (UI_INDEX_OFF=1)"; exit 0; }
        if [[ "$st" == answered ]]; then tell_answered "$want"; else beat_one "$want" "$st"; fi
        rc=$?
        case "$rc" in
            0) echo "INDEXED $want" ;;
            4) echo "NOT INDEXED $want" ;;
            *) echo "NO INDEX: nothing answers on $(ui_index_url)" ;;
        esac
        exit "$rc" ;;
    keepalive)
        ui_index_off && { echo "the index is off (UI_INDEX_OFF=1)"; exit 0; }
        if has_flag --once "$@"; then keepalive_tick; exit $?; fi
        while pid_alive >/dev/null; do
            keepalive_tick || exit 0
            sleep "$(ui_index_beat)"
        done ;;
    *)
        usage
        exit 1 ;;
esac
