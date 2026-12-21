#!/usr/bin/env bash
# shellcheck source-path=SCRIPTDIR
# signal.sh -- the Herdr plugin's event hook (herdr-plugin.toml): something changed, go look.
# Usage: signal.sh herdr          (HERDR_PLUGIN_EVENT_JSON: {event, data: {pane_id, agent_status, ...}})
# It runs on every agent change of every workspace, so an event of a pane that is neither a lane
# agent's nor the orchestrator's leaves after one file test. An event is never truth: notify.sh
# reads the lane files and the live state again. tab.closed and workspace.closed name no pane:
# every session is reconciled. A closed pane never closes a lane.
# The orchestrator turning idle delivers what waited, after a few seconds' grace
# (HERDR_GRAPH_PUSH_GRACE, 5) so its own waiter can take it first.
# A burst of events coalesces (src/coalesce.sh): one pass runs and one waits, every other event
# leaves at once; on this path no engine.sh tick waits for the tick lock (HERDR_GRAPH_EVENT).
# A steady stream of events runs a pass at most once per HERDR_GRAPH_SIGNAL_GAP seconds (5; 0 turns
# it off), and after a slow pass it waits longer (SIGNAL_GAP_MAX, src/coalesce.sh): the events of the
# wait fold into the next pass. All of it runs at low priority. The idle flush keeps its own grace.
# The orchestrator's own look reads view.json as it is (HERDR_GRAPH_PANEL: no tick): an event tick of
# every due repository took 30-130 s on a busy host. The lanes pass (notify.sh signal) starts a
# background job that ticks, and the engine loop keeps ticking.
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
[ "${1:-}" = herdr ] || { echo "usage: signal.sh herdr" >&2; exit 2; }
# the storage epoch fence: a hook acts on nothing in a storage this release does not know
# shellcheck source=src/epoch.sh
. "$HERE/src/epoch.sh"
epoch_guard --hook
state="${XDG_STATE_HOME:-$HOME/.local/state}/herdr-graph"
compgen -G "$state/sessions/*.yaml" >/dev/null || exit 0
ev="${HERDR_PLUGIN_EVENT_JSON:-}"
re='"pane_id" *: *"([^"]+)"'
pane=""
[[ "$ev" =~ $re ]] && pane="${BASH_REMATCH[1]}"
key="${pane//[^A-Za-z0-9]/_}"
if [ -n "$pane" ]; then
    [ -f "$state/panes/$key.lane" ] || [ -f "$state/panes/$key.orch" ] || exit 0
fi
# a plugin hook's PATH may not hold the herdr binary: the scripts it starts find it through
# HERDR_BIN_PATH, which Herdr sets for plugin commands (herdr_bin in src/herdr.sh)
command -v jq >/dev/null 2>&1 || exit 0
# started from another copy of the plugin: run the copy the loop runs (src/copies.sh). Herdr runs its
# installed copy, which goes on at once; only another copy loads src/common.sh for loop_newest.
# shellcheck source=src/copies.sh
. "$HERE/src/copies.sh"
# shellcheck source=src/common.sh
copy_installed "$HERE" || . "$HERE/src/common.sh"
copy_handover signal.sh "$@"
# shellcheck source=src/coalesce.sh
. "$HERE/src/coalesce.sh"
export HERDR_GRAPH_EVENT=1
low_priority
# shellcheck disable=SC2329  # coalesce calls it
orch_flush() { # session
    sleep "${HERDR_GRAPH_PUSH_GRACE:-5}"
    bash "$HERE/notify.sh" reconcile --session "$1"
    bash "$HERE/notify.sh" push --session "$1"
}
# shellcheck disable=SC2329  # coalesce calls it
lanes_pass() {
    bash "$HERE/notify.sh" signal --read
    # "stopped" counts only after it held: look once more then (the hold is wait, not work: coalesce_sleep)
    if [ -z "${HERDR_GRAPH_NO_SIGNAL:-}" ] && grep -qs "$STOPPED_RE" "$state"/sessions/*.events.json; then
        coalesce_sleep $((${HERDR_GRAPH_STOP_HOLD:-30} + 1))
        bash "$HERE/notify.sh" signal --read
    fi
}
if [ -n "$pane" ] && [ -f "$state/panes/$key.orch" ]; then
    session="$(cat "$state/panes/$key.orch")"
    case "$ev" in
        *'"agent_status":"idle"'* | *'"agent_status":"done"'*) coalesce "flush-$session" orch_flush "$session" ;;
        *) coalesce --gap "${HERDR_GRAPH_SIGNAL_GAP:-5}" --gap-max "$SIGNAL_GAP_MAX" "look-$session" env HERDR_GRAPH_PANEL=1 bash "$HERE/notify.sh" reconcile --session "$session" ;;
    esac
    exit 0
fi
# ask for the background job (drift.sh: the screens and the tick; notify.sh signal starts it) here, not in
# the pass: an event that folds into a running pass asks for it too. The job's own look asks for none.
[ -n "${HERDR_GRAPH_AFTER_DRIFT:-}" ] || { mkdir -p "$state/coalesce" && : >"$state/coalesce/signal-drift.want"; }
coalesce lanes lanes_pass
exit 0
