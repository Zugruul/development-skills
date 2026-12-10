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
#       enqueue a decision card; --draft serves the page at /decision/<id> for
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
#       stops while it waits (exit 4). It consumes nothing.
#
# State dir: $UI_HUB_STATE, else <PRIMARY repo root>/.claude/ui-hub (gitignore it).
# Port: --port, else $UI_HUB_PORT, else 4747. Binds 127.0.0.1 only.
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

# #463: the PRIMARY repo root, so a hub asked from a linked worktree is the
# same hub the main checkout and every other worktree see.
S="$(ui_design_hub_state)"
INBOX="$S/inbox"; OUTBOX="$S/outbox"; ARCHIVE="$S/archive"; HTML="$S/html"; DRAFTS="$S/drafts"; GATE="$S/gate"
PIDFILE="$S/pid"; PORTFILE="$S/port"; HUBID="$S/hub-id"
DEFAULT_PORT="${UI_HUB_PORT:-4747}"
SOCAT="${UI_HUB_SOCAT:-socat}"
NODE="${UI_HUB_NODE:-node}"
PYTHON="${UI_HUB_PYTHON:-python3}"

# The fallback servers when socat is missing: the same contract as the socat
# listener (127.0.0.1 only, one `eval $UI_HUB_EXEC` through /bin/sh per
# connection, the connection on its stdin and stdout, closed when it exits).
read -r -d '' NODE_SERVER <<'JS'
const net = require('net'), { spawn } = require('child_process');
const server = net.createServer((c) => {
  const p = spawn('/bin/sh', ['-c', 'eval "$UI_HUB_EXEC"'], { stdio: ['pipe', 'pipe', 'inherit'] });
  c.on('error', () => p.kill());
  p.stdin.on('error', () => {});
  p.on('error', () => c.destroy());
  c.pipe(p.stdin);
  p.stdout.pipe(c);
});
server.on('error', (e) => { console.error('hub server: ' + e.message); process.exit(1); });
server.listen(Number(process.env.UI_HUB_LISTEN_PORT), '127.0.0.1');
process.on('SIGTERM', () => process.exit(0));
JS
read -r -d '' PYTHON_SERVER <<'PY'
import os, socketserver, subprocess
class Handler(socketserver.BaseRequestHandler):
    def handle(self):
        fd = self.request.fileno()
        subprocess.call(['/bin/sh', '-c', 'eval "$UI_HUB_EXEC"'], stdin=fd, stdout=fd)
class Server(socketserver.ThreadingTCPServer):
    allow_reuse_address = True
    daemon_threads = True
Server(('127.0.0.1', int(os.environ['UI_HUB_LISTEN_PORT'])), Handler).serve_forever()
PY

usage() {
    sed -n '9,28p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
}

ensure_dirs() { mkdir -p "$INBOX" "$OUTBOX" "$HTML" "$DRAFTS" "$GATE" "$ARCHIVE/asked" "$ARCHIVE/answers"; }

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
probe() {
    if [[ -n "${UI_HUB_PROBE:-}" ]]; then
        "$UI_HUB_PROBE" "$1" 2>/dev/null
        return
    fi
    ( exec 3<>"/dev/tcp/127.0.0.1/$1" || exit 1
      printf 'GET /api/state HTTP/1.0\r\nHost: 127.0.0.1\r\n\r\n' >&3
      body=0
      while IFS= read -r -t 3 line <&3 || [[ -n "$line" ]]; do
          if [[ $body -eq 1 ]]; then printf '%s\n' "$line"
          elif [[ "${line%$'\r'}" == "" ]]; then body=1; fi
      done ) 2>/dev/null
}

# owner <port> — who answers there: none | self | hub <state dir> | other
owner() {
    local body sd hid
    body="$(probe "$1")" || { echo none; return; }
    sd="$(jq -r '.stateDir // empty' <<<"$body" 2>/dev/null)"
    hid="$(jq -r '.hubId // empty' <<<"$body" 2>/dev/null)"
    if [[ -z "$sd" ]]; then
        # an older hub (no stateDir) or another program
        if jq -e 'has("pending")' >/dev/null 2>&1 <<<"$body"; then echo "hub unknown"; else echo other; fi
    elif [[ "$sd" == "$S" && -n "$hid" && "$hid" == "$(cat "$HUBID" 2>/dev/null)" ]]; then echo self
    else echo "hub $sd"
    fi
}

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

cmd="${1:-status}"
[[ $# -gt 0 ]] && shift
ensure_dirs

case "$cmd" in
    start)
        if pid_alive >/dev/null; then
            echo "RUNNING $(hub_url)"
            exit 0
        fi
        port="$(port_of "$@")"
        if [[ "$port" == auto ]]; then
            port=""
            for p in $(seq "$DEFAULT_PORT" $((DEFAULT_PORT + 20))); do
                if [[ "$(owner "$p")" == none ]]; then port="$p"; break; fi
            done
            if [[ -z "$port" ]]; then
                echo "FAILED to start -- no free port from $DEFAULT_PORT to $((DEFAULT_PORT + 20))"
                exit 1
            fi
        fi
        if ! [[ "$port" =~ ^[0-9]+$ ]]; then echo "FAILED to start -- --port takes a number or auto"; exit 1; fi
        who="$(owner "$port")"
        case "$who" in
            none) ;;
            other) echo "FAILED to start on port $port -- another program holds it; use --port auto"; exit 1 ;;
            "hub $S") echo "FAILED to start on port $port -- a hub for this state dir answers there but its pid file is gone; stop that process, or use --port auto"; exit 1 ;;
            *) echo "FAILED to start on port $port -- another ${who/hub /hub (state dir }) holds it; use --port auto"; exit 1 ;;
        esac
        if command -v "$SOCAT" >/dev/null 2>&1; then server=socat
        elif command -v "$NODE" >/dev/null 2>&1; then server=node
        elif command -v "$PYTHON" >/dev/null 2>&1; then server=python3
        else
            echo "FAILED to start on port $port -- socat is not installed, and no node or python3 for the fallback server (macOS: brew install socat; Debian/Ubuntu/WSL: apt-get install socat)"
            exit 1
        fi
        # A new hub id for each start: ask checks that the port answers with it.
        printf '%s-%s-%s\n' "$(date +%s)" "$$" "$RANDOM" >"$HUBID"
        # The listener runs `eval $UI_HUB_EXEC` through /bin/sh for each
        # connection: the handler path is %q-quoted inside the variable, so a
        # plugin path with spaces survives socat's own address parsing.
        UI_HUB_EXEC="exec bash $(printf '%q' "$HERE/src/hub-handler.sh")"
        export UI_HUB_EXEC
        UI_HUB_STATE_DIR="$S"
        export UI_HUB_STATE_DIR
        UI_HUB_LISTEN_PORT="$port"
        export UI_HUB_LISTEN_PORT
        case "$server" in
            socat)
                echo "SERVER socat"
                # shellcheck disable=SC2016  # $UI_HUB_EXEC is expanded by the listener's /bin/sh, not here
                nohup "$SOCAT" "TCP-LISTEN:$port,bind=127.0.0.1,reuseaddr,fork" 'SYSTEM:eval $UI_HUB_EXEC' \
                    >>"$S/server.log" 2>&1 </dev/null & ;;
            node)
                echo "SERVER node (socat is not installed)"
                nohup "$NODE" -e "$NODE_SERVER" >>"$S/server.log" 2>&1 </dev/null & ;;
            python3)
                echo "SERVER python3 (socat is not installed)"
                nohup "$PYTHON" -c "$PYTHON_SERVER" >>"$S/server.log" 2>&1 </dev/null & ;;
        esac
        child=$!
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
        echo "RUNNING http://127.0.0.1:$port"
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
            echo "usage: ui-hub.sh ask <id> <title> <html-file> [--blocking] [--draft]" >&2
            exit 1
        fi
        did="$1"; title="$2"; html_file="$3"
        cp "$html_file" "$HTML/$did.html" || exit 1
        blocking=false
        has_flag --blocking "$@" && blocking=true
        card="$(jq -n --indent 1 --arg id "$did" --arg t "$title" --argjson b "$blocking" --argjson c "$(date +%s)" \
            '{id: $id, title: $t, blocking: $b, created: $c}')"
        url="$(check_live)"; live=$?
        if has_flag --draft "$@"; then
            # D2: served for the gate, not shown: a pending card of this id leaves the hub.
            printf '%s' "$card" >"$DRAFTS/$did.json"
            rm -f "$INBOX/$did.json"
            echo "drafted '$did' — gate it: ui-gate.sh $did, then: ui-hub.sh publish $did — hub: $url"
        else
            printf '%s' "$card" >"$INBOX/$did.json"
            rm -f "$DRAFTS/$did.json"
            echo "asked '$did' — hub: $url"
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
        url="$(check_live)"; live=$?
        echo "published '$did'$note — hub: $url"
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
    *)
        usage
        exit 1 ;;
esac
