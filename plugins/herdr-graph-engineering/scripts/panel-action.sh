#!/usr/bin/env bash
# shellcheck source-path=SCRIPTDIR
# panel-action.sh -- the Herdr plugin's actions and hooks (see herdr-plugin.toml).
# Usage: panel-action.sh toggle | restart | refresh | next-needs-me | open-link | restore | worktree-removed
#   toggle           close the graph panel in this tab, or open it to the right of the orchestrator
#   restart          (after a plugin update) replace each open panel with a new one in its place: the
#                    new panel opens split from the old one, then the old one closes; no panel open
#                    stays none, and an old panel stays when the new one cannot open. One locked run:
#                    two toggles race, as the action call returns before the action ran
#   refresh          ask the engine loop for new facts and a tick (ghfacts.sh request, honoured within
#                    5 s); it sends no key to a panel pane: the Ink panel watches view.json
#   next-needs-me    focus the next agent that waits on the user
#   open-link        (a link handler) open a clicked report path or pull request in a popup
#   restore          (startup hook) replace stale panel shells in place, reopen the panel next to the
#                    orchestrator, rewrite the sidebar tokens
#   worktree-removed (event hook) close the lanes whose worktree was removed by hand
# A panel is a pane whose terminal title is the panel's, or a pane this plugin opened as the
# panel entrypoint (its pane id is kept in the plugin state folder, and forgotten once Herdr
# no longer lists it). Herdr's pane records carry no plugin identity, and the title is only
# set once the panel runs, so the title alone misses a panel that is starting or lost it.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=src/common.sh
. "$HERE/src/common.sh"
# the storage epoch fence: act on nothing in a storage this release does not know (src/epoch.sh)
epoch_guard

PANEL_TITLE="herdr-graph-panel"
PLUGIN_ID="${HERDR_PLUGIN_ID:-herdr-graph-engineering.graph}"
# One state folder for every run: Herdr sets HERDR_PLUGIN_STATE_DIR for plugin actions and startup
# entries only, so a run without it (the SessionStart hook's detached restore) takes Herdr's own
# plugin state path, and shares the toggle lock and the panels file with them.
STATE_DIR="${HERDR_PLUGIN_STATE_DIR:-${XDG_STATE_HOME:-$HOME/.local/state}/herdr/plugins/$PLUGIN_ID}"
OPENED="$STATE_DIR/panels" # the panels this plugin opened: "pane id<TAB>terminal id" per line
# The panels file of the old fallback folder (earlier releases) joins this one once, then goes.
OLD_OPENED="${XDG_STATE_HOME:-$HOME/.local/state}/herdr-graph-engineering/panels"
if [ -s "$OLD_OPENED" ] && [ "$OLD_OPENED" != "$OPENED" ]; then
    mkdir -p "$STATE_DIR" && { cat "$OPENED" 2>/dev/null; cat "$OLD_OPENED"; } | awk 'NF && !seen[$0]++' >"$OPENED.$$" &&
        mv "$OPENED.$$" "$OPENED" && rm -f "$OLD_OPENED"
    rm -f "$OPENED.$$"
fi
require_tools jq herdr

# The recorded panes still listed by Herdr, as the same lines. A recorded terminal id must
# match too, so a pane id Herdr hands to a new pane later is not taken for the panel.
# shellcheck disable=SC2016  # a jq program, not shell
LIVE_OPENED='($k | split("\n") | map(select(. != "") | split("\t") | {p: .[0], t: (.[1] // "")})) as $k
    | [.result.panes[]? | . as $x | select(any($k[]; .p == $x.pane_id and (.t == "" or .t == ($x.terminal_id // ""))))]'

panels() { # [tab] -> pane ids of open panels, in that tab when given; forgets closed ones
    local list known=""
    list="$(hx pane list 2>/dev/null)" || list='{}'
    [ -s "$OPENED" ] && known="$(cat "$OPENED")"
    if [ -n "$known" ]; then
        jq -r --arg k "$known" "$LIVE_OPENED"' | .[] | "\(.pane_id)\t\(.terminal_id // "")"' <<<"$list" >"$OPENED.tmp" 2>/dev/null &&
            mv "$OPENED.tmp" "$OPENED"
    fi
    jq -r --arg tab "${1:-}" --arg t "$PANEL_TITLE" --arg k "$known" "$LIVE_OPENED"' as $mine
        | .result.panes[]? | select(((.terminal_title_stripped // .terminal_title // "") == $t) or (.pane_id as $p | any($mine[]; .pane_id == $p)))
        | select($tab == "" or .tab_id == $tab) | .pane_id' <<<"$list"
}

forget() { # pane id
    [ -s "$OPENED" ] || return 0
    awk -F '\t' -v p="$1" '$1 != p' "$OPENED" >"$OPENED.tmp"
    mv "$OPENED.tmp" "$OPENED"
}

# Toggle and restore run one at a time, so two quick presses (or a press during the startup
# restore) cannot both see no panel and open two. A lock whose process is gone is taken over.
LOCK="$STATE_DIR/toggle.lock"
take_lock() {
    local tries=0 max="${HERDR_GRAPH_LOCK_TRIES:-30}"
    mkdir -p "$STATE_DIR"
    while ! mkdir "$LOCK" 2>/dev/null; do
        lock_reap "$LOCK" && continue
        tries=$((tries + 1))
        [ "$tries" -lt "$max" ] || die "another graph panel toggle is running; try again" 1
        sleep 0.1
    done
    lock_pid_write "$LOCK"
    trap 'rm -rf "$LOCK"' EXIT
}

orchestrator_pane() { # the pane of the live graph orchestrator, if any
    hx agent list 2>/dev/null | jq -r '[.result.agents[]? | select((.name // "") | test("^graph(-[0-9]+)?$"))][0].pane_id // empty'
}

# The first orchestrator with an open NEEDS YOU entry of its own (session.sh add --list needs).
orchestrator_needing() {
    local f
    for f in "$(session_dir)"/*.yaml; do
        [ -f "$f" ] || continue
        read_json "$f" | jq -er --arg s "$(basename "$f" .yaml)" 'select((.needs // []) | length > 0) | if (.orchestrator // "") != "" then .orchestrator else $s end' && return 0
    done 2>/dev/null
    return 1
}

open_panel() { # target pane
    local args=(plugin pane open --plugin "$PLUGIN_ID" --entrypoint panel --placement split --direction right --no-focus)
    local out pane
    [ -n "$1" ] && args+=(--target-pane "$1")
    if ! out="$(hx ${args[@]+"${args[@]}"} 2>&1)"; then
        # An action's output is not on screen: say it where the user looks.
        hx notification show "Graph panel did not open" --body "Is the herdr-graph-engineering plugin linked and enabled? herdr plugin list" >/dev/null 2>&1
        die "could not open the graph panel (is the plugin linked and enabled?): $out"
    fi
    pane="$(jq -r '.result.plugin_pane.pane | select(.pane_id) | "\(.pane_id)\t\(.terminal_id // "")"' <<<"$out" 2>/dev/null)"
    [ -n "$pane" ] && printf '%s\n' "$pane" >>"$OPENED"
    return 0
}

# A stale panel: after a Herdr restart the panel pane comes back as a plain shell, with the
# label "Graph", a folder of this plugin as its cwd, a new terminal id and no title. The folder
# is the current one or any other copy of this plugin (an older installed update, a link, a
# pruned copy that no longer exists), matched by its path alone. It is not a panel by title or
# record, so it is replaced in place: a new panel opens split from it (it takes
# the stale pane's spot and width), then the stale pane closes. A pane that fails either check
# (label and cwd) is never closed. Prints how many it replaced.
ROOT_REAL="$(cd "$PLUGIN_ROOT" 2>/dev/null && pwd -P)"
sweep_stale() { # [tab] -> replaces the stale panels in that tab, in every tab when none is given
    local list known="" stale p n=0
    list="$(hx pane list 2>/dev/null)" || { echo 0; return 0; }
    [ -s "$OPENED" ] && known="$(cat "$OPENED")"
    stale="$(jq -r --arg tab "${1:-}" --arg t "$PANEL_TITLE" --arg k "$known" --arg r "$PLUGIN_ROOT" --arg rr "$ROOT_REAL" "$LIVE_OPENED"' as $mine
        | .result.panes[]? | select((.label // "") == "Graph" and ((.cwd // "") as $c | $c != "" and ($c == $r or $c == $rr or ($c | test("(^|/)plugins/herdr-graph-engineering/?$")))))
        | select((.terminal_title_stripped // .terminal_title // "") != $t)
        | .pane_id as $p | select(any($mine[]; .pane_id == $p) | not)
        | select($tab == "" or .tab_id == $tab) | .pane_id' <<<"$list" 2>/dev/null)"
    for p in $stale; do
        open_panel "$p" >&2
        hx pane close "$p" >/dev/null 2>&1
        forget "$p"
        n=$((n + 1))
    done
    echo "$n"
}

# the panel's actions never call gh (src/gh.sh refuses it on this path). Not worktree-removed: its
# checked close (engine.sh close) reads the lane's pull request once, as the user's own action.
[ "${1:-}" = worktree-removed ] || export HERDR_GRAPH_PANEL=1
case "${1:-}" in
toggle)
    # The tab this is about: the caller's, else the tab of the pane the panel would open next to.
    target="${HERDR_PANE_ID:-}"
    [ -n "$target" ] || target="$(orchestrator_pane)"
    tab="${HERDR_TAB_ID:-}"
    if [ -z "$tab" ] && [ -n "$target" ]; then
        tab="$(hx pane get "$target" 2>/dev/null | jq -r '.result.pane.tab_id // empty')"
    fi
    [ -n "$tab" ] || die "no tab to toggle the panel in: run this from a Herdr pane, or start the orchestrator first" 2
    take_lock
    # a stale panel shell in this tab becomes the panel: never a second one beside it
    swept="$(sweep_stale "$tab")"
    if [ "${swept:-0}" -gt 0 ] 2>/dev/null; then
        echo "PANEL OPEN"
        exit 0
    fi
    open="$(panels "$tab")"
    if [ -n "$open" ]; then
        for p in $open; do
            hx plugin pane close "$p" >/dev/null 2>&1
            forget "$p"
        done
        echo "PANEL CLOSED"
    else
        open_panel "$target"
        echo "PANEL OPEN"
    fi ;;
restart)
    take_lock
    n=0
    for p in $(panels); do
        (open_panel "$p") >&2 || continue # it dies when the open fails: the old panel stays
        hx plugin pane close "$p" >/dev/null 2>&1
        forget "$p"
        n=$((n + 1))
    done
    echo "PANEL RESTARTED $n" ;;
refresh)
    # a refresh request for the loop: within 5 s it refreshes the GitHub facts (15 s gap, never in
    # backoff) and runs a tick; the panel watches view.json and redraws by itself, so no key is sent
    # to it, and it never runs a tick itself
    bash "$HERE/ghfacts.sh" request >/dev/null 2>&1 || true ;;
next-needs-me)
    agent="$(bash "$HERE/status.sh" --json --cached | jq -r '[.[] | select(.section == "needs") | .nodes[] | select(.live == "blocked") | .agent][0] // empty')"
    if [ -n "$agent" ]; then
        hx agent focus "$agent" >/dev/null 2>&1 && echo "FOCUSED $agent"
    elif orch="$(orchestrator_needing)" && [ -n "$orch" ]; then
        hx agent focus "$orch" >/dev/null 2>&1 && echo "FOCUSED $orch"
    else
        hx notification show "Nothing needs you" --body "No lane agent is waiting on you." >/dev/null 2>&1
        echo "NOTHING NEEDS YOU"
    fi ;;
open-link)
    url="${HERDR_PLUGIN_CLICKED_URL:-}"
    [ -n "$url" ] || die "no clicked URL" 2
    hx plugin pane open --plugin "$PLUGIN_ID" --entrypoint viewer --env "GRAPH_URL=$url" >/dev/null 2>&1 ||
        die "could not open the viewer" ;;
restore)
    # first the stale panel shells of every tab: a restart leaves one even with no named orchestrator
    take_lock
    sweep_stale >/dev/null
    target="$(orchestrator_pane)"
    if [ -n "$target" ]; then
        tab="$(hx pane get "$target" 2>/dev/null | jq -r '.result.pane.tab_id // empty')"
        [ -n "$(panels "$tab")" ] || open_panel "$target"
    fi
    # the cached view: the engine loop writes view.json; an action never runs a tick
    bash "$HERE/status.sh" --tokens --cached ;;
worktree-removed)
    ev="${HERDR_PLUGIN_EVENT_JSON:-}"
    [ -n "$ev" ] || ev='{}'
    ws="$(jq -r '.workspace_id // .data.workspace_id // empty' <<<"$ev" 2>/dev/null)"
    repo="$(jq -r '.worktree.repo_root // .data.worktree.repo_root // empty' <<<"$ev" 2>/dev/null)"
    [ -n "$ws" ] || exit 0
    { printf '%s\n' "$repo"; lane_repos; } | while IFS= read -r r; do
        [ -n "$r" ] && [ -d "$r" ] || continue
        bash "$HERE/lane.sh" list --repo "$r" 2>/dev/null | cut -f1 | while IFS= read -r lane; do
            [ -n "$lane" ] || continue
            [ "$(yq -r '.workspace // ""' "$(lane_file "$r" "$lane")")" = "$ws" ] || continue
            # the checked close: only a DONE lane with the close permission closes (engine.sh close)
            bash "$HERE/engine.sh" close --repo "$r" --lane "$lane"
        done
    done ;;
*) usage "panel-action.sh toggle|refresh|next-needs-me|open-link|restore|worktree-removed" ;;
esac
