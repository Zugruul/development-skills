#!/usr/bin/env bash
# shellcheck source-path=SCRIPTDIR
# await.sh -- the waiter: it waits for the session's next event and ends with it, which wakes the
# chat. It types nothing, so a half-typed message is never touched.
# Usage: await.sh [--session S] [--hook [--client claude|opencode]]
#   --hook   how it is armed after every turn of the orchestrator. It reads the hook's input and does
#            nothing outside the orchestrator's pane, or when Herdr shows that pane running another
#            client than --client (default claude):
#            claude    hooks/hooks.json, a Stop hook with asyncRewake: it runs in the background and
#                      exit 2 wakes the idle chat with what it wrote to stderr. A client that does
#                      not know asyncRewake (Codex) would hold its turn until the waiter ends, so
#                      there it returns at once and the Herdr plugin's push wakes the chat.
#            opencode  opencode/herdr-graph.js runs it beside the chat and sends what it wrote to
#                      stderr through OpenCode's API on exit 2. It ends when the process that started
#                      it is gone: a killed OpenCode stops nothing, and an orphan would take events
#                      that no chat receives and keep the push away.
# One waiter per session: a newer one takes over and the older ends quietly. While it waits it
# costs no tokens. Hooks and Herdr events update the events; the waiter looks at them every
# HERDR_GRAPH_TICK seconds (2). It looks at the lanes itself only when nobody did for a minute
# (<session>.scanned, src/events.sh reconcile). It runs at low priority. It runs no full sweep: the
# engine's timer (engine.sh loop) reads the pull requests and the gate heartbeats on every tick.
# It ends quietly (exit 0) after HERDR_GRAPH_WAIT_MAX seconds (85800, under the hook's 86400:
# Claude kills a hook at its timeout without a word); the push fallback then covers.
# Exit codes: 2 an event (message on stderr), 0 nothing to say.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=src/common.sh
. "$HERE/src/common.sh"
# shellcheck source=src/copies.sh
. "$HERE/src/copies.sh"
# started from another copy of the plugin: run the copy the loop runs (src/copies.sh)
copy_handover await.sh "$@"
# shellcheck source=src/afk.sh
. "$HERE/src/afk.sh"
# shellcheck source=src/chatrules.sh
. "$HERE/src/chatrules.sh"
# shellcheck source=src/panes.sh
. "$HERE/src/panes.sh"
# shellcheck source=src/events.sh
. "$HERE/src/events.sh"
# the storage epoch fence: act on nothing in a storage this release does not know (src/epoch.sh)
case " $* " in *" --hook "*) epoch_guard --hook ;; *) epoch_guard ;; esac

session="" hook=0 client=claude parent=""
while [ $# -gt 0 ]; do
    case "$1" in
        --session) need_value "$1" $#; session="$2"; shift 2 ;;
        --hook) hook=1; shift ;;
        --client) need_value "$1" $#; client="$2"; shift 2 ;;
        *) usage "await.sh [--session S] [--hook [--client claude|opencode]]" ;;
    esac
done
case "$client" in claude | opencode) ;; *) die "--client must be claude or opencode" 2 ;; esac
if [ "$hook" -eq 1 ]; then
    [ -n "${HERDR_PANE_ID:-}" ] || exit 0
    ofile="$(panes_dir)/$(pane_key "$HERDR_PANE_ID").orch"
    [ -f "$ofile" ] || exit 0
    cat >/dev/null 2>&1
    for t in jq yq git herdr; do command -v "$t" >/dev/null 2>&1 || exit 0; done
    session="$(cat "$ofile")"
    agent="$(orchestrator_agent "$session")" || exit 0
    [ "$(jq -r '.agent // ""' <<<"$agent")" = "$client" ] || exit 0
    [ "$client" != opencode ] || parent="$PPID"
fi
require_tools jq yq git
session="${session:-$(default_session)}"

mine="$(session_dir)/$session.waiter" beat="$(session_dir)/$session.beat"
rescan="$(session_dir)/$session.rescan" scanned="$(session_dir)/$session.scanned" scanlock="$(session_dir)/$session.scan"
mkdir -p "$(session_dir)"
printf '%s' "$$" >"$mine"
low_priority
touch "$beat"
orphaned() { [ -n "$parent" ] && ! kill -0 "$parent" 2>/dev/null; }
# a waiter that ends during its own scan (a newer one took over) leaves no scan lock behind
bye() {
    [ "$(cat "$mine" 2>/dev/null)" != "$$" ] || rm -f "$mine" "$beat"
    [ "$(cat "$scanlock/pid" 2>/dev/null)" != "$$" ] || rm -rf "$scanlock"
}
trap bye EXIT
trap 'exit 0' INT TERM HUP

tick="${HERDR_GRAPH_TICK:-2}" batch="${HERDR_GRAPH_BATCH:-5}" max="${HERDR_GRAPH_WAIT_MAX:-85800}"
start="$(date +%s)"
# a first look, for what changed during the turn
reconcile "$session" 0 >/dev/null 2>&1
checked="$(date +%s)"
while :; do
    [ "$(cat "$mine" 2>/dev/null)" = "$$" ] || exit 0
    ! orphaned || exit 0
    touch "$beat"
    if pending "$session"; then
        sleep "$batch" # one message for what happens together
        reconcile "$session" 0 >/dev/null 2>&1
        [ "$(cat "$mine" 2>/dev/null)" = "$$" ] || exit 0
        ! orphaned || exit 0 # leave the events for whoever can deliver them
        if msg="$(take "$session")"; then
            printf '%s\n' "$msg" >&2
            exit 2
        fi
    fi
    now="$(date +%s)"
    # a look of the event chain counts as the waiter's own: no second pass for the same minute
    if [ $((now - checked)) -ge 60 ]; then
        seen=""; { read -r seen <"$scanned"; } 2>/dev/null
        case "$seen" in '' | *[!0-9]*) ;; *) if [ "$seen" -gt "$checked" ] && [ "$seen" -le "$now" ]; then checked="$seen"; fi ;; esac
    fi
    [ $((now - start)) -lt "$max" ] || exit 0
    # a look that found another scan running left a rescan request: look again at the next tick. While
    # a live scan holds the lock, its holder scans again for that request itself (reconcile): this
    # waiter does not look, or the two would keep each other scanning while events arrive
    if [ -d "$scanlock" ] && ! lock_reap "$scanlock" 600; then
        :
    elif [ -e "$rescan" ] || [ $((now - checked)) -ge 60 ]; then
        # reminder times and a "stopped" that now has held need no lane read, but a fresh look is cheap once a minute
        reconcile "$session" 0 >/dev/null 2>&1
        checked="$now"
    fi
    sleep "$tick"
done
