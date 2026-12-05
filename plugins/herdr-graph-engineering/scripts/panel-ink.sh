#!/usr/bin/env bash
# panel-ink.sh -- starts the graph side panel: the Ink panel (panel/dist/panel.mjs, Node 20 or
# later). herdr-plugin.toml runs it for the "panel" pane, and with --data for the data pane. The Ink panel is the only panel (user
# 2026-12-01: the bash panel is removed).
# It checks that node is 20 or later and that the bundle exists. When a check fails it prints the
# reason and how to fix it, and waits for a key, so the pane shows the error instead of closing.
# Plan: docs/panel-ink-plan.md, section 11.
set -u
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
plugin="$(dirname "$here")"
bundle="$plugin/panel/dist/panel.mjs"

fail() { # reason: print the error and its fix, wait for a key on a terminal, exit 1
    printf 'graph panel: %s\n' "$1" >&2
    printf 'The graph panel needs Node.js 20 or later on PATH. Install it (https://nodejs.org), then reopen the panel.\n' >&2
    if [ -t 0 ]; then
        printf 'Press a key to close this pane.\n' >&2
        read -r -n 1 _ 2>/dev/null || true
    fi
    exit 1
}

command -v node >/dev/null 2>&1 || fail "Node 20 or later needed (no node on PATH)"
version="$(node --version 2>/dev/null)"
major="${version#v}"; major="${major%%.*}"
case "$major" in '' | *[!0-9]*) major=0 ;; esac
[ "$major" -ge 20 ] || fail "Node 20 or later needed (found ${version:-no version})"
[ -f "$bundle" ] || fail "panel bundle missing: $bundle"
# V8 young generation cap: new space grows to 128 MB under frame and view.json bursts and RSS keeps
# that high-water mark (live heap 18-22 MB). 4 MB semi-spaces cut the RSS plateau from 298 MB to
# 176 MB for +17 % CPU, same worst GC pause. HERDR_GRAPH_PANEL_NODE_OPTS replaces these flags (empty: none).
node_opts="${HERDR_GRAPH_PANEL_NODE_OPTS---max-semi-space-size=4}"
# --data: the data pane (herdr-plugin.toml "data" and "data-popup"), the same bundle in its own process
mode=()
[ "${1:-}" != --data ] || mode=(--data)
# the data popup: Herdr 0.9.5 gives a popup no pane id and no keys, so data-toggle (D in the graph
# panel) ends it by this pid; exec keeps the pid
if [ "${1:-}" = --data ] && [ "${HERDR_PLUGIN_ENTRYPOINT_ID:-}" = data-popup ]; then
    sd="${HERDR_PLUGIN_STATE_DIR:-${XDG_STATE_HOME:-$HOME/.local/state}/herdr/plugins/herdr-graph-engineering.graph}"
    mkdir -p "$sd" 2>/dev/null && printf '%s\n' "$$" >"$sd/data-popup.pid"
fi
# shellcheck disable=SC2086  # the flags split on purpose
exec node $node_opts "$bundle" ${mode[@]+"${mode[@]}"}
