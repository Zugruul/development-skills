#!/usr/bin/env bash
# ui-index.sh — the ui-mode index: one server on http://127.0.0.1:4747 that lists
# every active ui-mode card of every repository, lane and session, and redirects to
# each (/go/<id>). Each hub registers its cards here and sends a heartbeat; a hub
# whose cards are not indexed tears itself down. The index keeps each card's page,
# card and answers on disk, so a torn-down card can be restored with no answer lost.
#
#   ui-index.sh start                 start the index in the background (idempotent)
#   ui-index.sh status [--json]       RUNNING <url> entries=N live=N | STOPPED (exit 1)
#   ui-index.sh stop                  stop it; no hub starts it again until the next start
#   ui-index.sh list [--json]         every entry from disk (also with the index stopped):
#       ENTRY <id> <pending|answered> <live|down> lane=L title=T
#   ui-index.sh unregister --id ID    drop an entry and its saved state (its hub then
#       tears that card down)
#   ui-index.sh restore --id ID       restart a torn-down card: its page, its answers,
#       its card (without a final answer) and its hub (--port auto)
#
# HTTP API (scripts/src/index-handler.sh): POST /api/register, /api/heartbeat,
# /api/unregister, /api/restore; GET /api/index, /go/<id>, /.
# State: $UI_INDEX_STATE, else $XDG_STATE_HOME/ui-design/index (one for every
# repository). Port: $UI_INDEX_PORT, else 4747. Binds 127.0.0.1 only. No hub binds
# the index port. Settings: scripts/src/index-lib.sh.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=plugins/ui-design/scripts/src/repo-root.sh
source "$HERE/src/repo-root.sh"
# shellcheck source=plugins/ui-design/scripts/src/index-lib.sh
source "$HERE/src/index-lib.sh"
# shellcheck source=plugins/ui-design/scripts/src/listen.sh
source "$HERE/src/listen.sh"

IS="$(ui_index_state)"
PIDFILE="$IS/pid"; PORTFILE="$IS/port"
mkdir -p "$IS/entries" "$IS/saved"

usage() { sed -n '8,19p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; }

pid_alive() {
    local pid
    pid="$(cat "$PIDFILE" 2>/dev/null)" || return 1
    [[ "$pid" =~ ^[0-9]+$ ]] && kill -0 "$pid" 2>/dev/null || return 1
    echo "$pid"
}

id_arg() { # <args...> -- the --id value
    while [[ $# -gt 0 ]]; do
        if [[ "$1" == --id && $# -ge 2 ]]; then echo "$2"; return; fi
        shift
    done
}

cmd="${1:-status}"
[[ $# -gt 0 ]] && shift

case "$cmd" in
    start)
        rm -f "$IS/stopped"
        if pid="$(pid_alive)"; then
            if ui_design_is_listener "$pid" || ui_design_hub_probe "$(ui_index_port)" >/dev/null; then
                echo "RUNNING $(ui_index_url)"
                exit 0
            fi
            rm -f "$PIDFILE"   # another program has that number now (after a restart of the computer)
        fi
        port="$(ui_index_port)"
        if ui_design_hub_probe "$port" >/dev/null; then
            echo "FAILED to start the index on port $port -- another program answers there; stop it (only the index binds $port)"
            exit 1
        fi
        if ! kind="$(ui_design_server_kind)"; then
            echo "FAILED to start the index -- socat is not installed, and no node or python3 for the fallback server (macOS: brew install socat; Debian/Ubuntu/WSL: apt-get install socat)"
            exit 1
        fi
        printf '%s-%s-%s\n' "$(date +%s)" "$$" "$RANDOM" >"$IS/hub-id"
        UI_INDEX_STATE_DIR="$IS"
        export UI_INDEX_STATE_DIR
        ui_design_listen "$kind" "$port" "$HERE/src/index-handler.sh" "$IS/server.log"
        child="$UI_DESIGN_LISTEN_PID"
        for _ in 1 2 3 4; do
            sleep 0.15
            if ! kill -0 "$child" 2>/dev/null; then echo "FAILED to start the index on port $port -- see $IS/server.log"; exit 1; fi
        done
        echo "$port" >"$PORTFILE"
        echo "$child" >"$PIDFILE"
        echo "RUNNING $(ui_index_url) entries=$(ui_index_entries "$IS" | jq length)" ;;
    status)
        running=false
        pid_alive >/dev/null && running=true
        if [[ " $* " == *" --json "* ]]; then
            ui_index_entries "$IS" | jq --argjson r "$running" --arg url "$(ui_index_url)" --arg sd "$IS" \
                '{running: $r, url: $url, stateDir: $sd, entries: .}'
        elif [[ "$running" == true ]]; then
            echo "RUNNING $(ui_index_url) $(ui_index_entries "$IS" | jq -r '"entries=\(length) live=\(map(select(.live)) | length)"')"
        else
            echo "STOPPED"
        fi
        [[ "$running" == true ]] ;;
    stop)
        : >"$IS/stopped"
        if pid="$(pid_alive)"; then
            kill -TERM "$pid" 2>/dev/null
            for _ in $(seq 1 20); do
                sleep 0.15
                if ! kill -0 "$pid" 2>/dev/null; then rm -f "$PIDFILE"; echo "stopped"; exit 0; fi
            done
            echo "still running after SIGTERM -- kill $pid yourself or retry"
            exit 1
        fi
        echo "not running" ;;
    list)
        if [[ " $* " == *" --json "* ]]; then ui_index_entries "$IS"; exit 0; fi
        ui_index_entries "$IS" | jq -r '.[] | "ENTRY \(.id) \(.state) \(if .live then "live" else "down" end) lane=\(.lane) title=\(.title)"' ;;
    unregister)
        id="$(id_arg "$@")"
        if ! ui_index_id_ok "${id:-}"; then echo "usage: ui-index.sh unregister --id ID" >&2; exit 1; fi
        if [[ ! -f "$IS/entries/$id.json" ]]; then echo "no index entry '$id'"; exit 1; fi
        rm -f "$IS/entries/$id.json"
        rm -rf "${IS:?}/saved/${id:?}"
        echo "UNREGISTERED $id: its hub tears this card down at its next heartbeat" ;;
    restore)
        id="$(id_arg "$@")"
        if [[ -z "${id:-}" ]]; then echo "usage: ui-index.sh restore --id ID" >&2; exit 1; fi
        ui_index_restore "$IS" "$id" "$HERE/ui-hub.sh" ;;
    *)
        usage
        exit 1 ;;
esac
