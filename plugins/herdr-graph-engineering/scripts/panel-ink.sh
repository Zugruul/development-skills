#!/usr/bin/env bash
# panel-ink.sh -- starts the graph side panel: the Ink panel (panel/dist/panel.mjs, Node 20 or
# later) or the bash panel (scripts/panel.sh). herdr-plugin.toml runs it for the "panel" pane.
#
# The choice, first match wins:
#   1. GRAPH_PANEL in the environment, when it is "ink" or "bash"
#   2. the last panel=ink or panel=bash line in $HERDR_PLUGIN_CONFIG_DIR/config
#   3. the default: bash (the Ink panel reads the real lanes; its actions and parity work land later)
# For "ink" it checks that node is 20 or later and that the bundle exists. When a check fails it
# starts the bash panel with GRAPH_PANEL_NOTE set to the reason; the bash panel shows it in its
# footer. Plan: docs/panel-ink-plan.md, sections 11 and 12.
set -u
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
plugin="$(dirname "$here")"
bundle="$plugin/panel/dist/panel.mjs"

choice=""
case "${GRAPH_PANEL:-}" in ink | bash) choice="$GRAPH_PANEL" ;; esac
config="${HERDR_PLUGIN_CONFIG_DIR:-}/config"
if [ -z "$choice" ] && [ -n "${HERDR_PLUGIN_CONFIG_DIR:-}" ] && [ -f "$config" ]; then
    choice="$(sed -n -E 's/^[[:space:]]*panel[[:space:]]*=[[:space:]]*(ink|bash)[[:space:]]*$/\1/p' "$config" | tail -n 1)"
fi
[ -n "$choice" ] || choice=bash

bash_panel() { # [note]: the bash panel, with the reason the Ink panel did not start
    if [ -n "${1:-}" ]; then export GRAPH_PANEL_NOTE="$1"; fi
    exec bash "$here/panel.sh"
}

if [ "$choice" = ink ]; then
    if ! command -v node >/dev/null 2>&1; then
        bash_panel "Node 20 or later needed for the Ink panel (no node on PATH)"
    fi
    version="$(node --version 2>/dev/null)"
    major="${version#v}"; major="${major%%.*}"
    case "$major" in '' | *[!0-9]*) major=0 ;; esac
    if [ "$major" -lt 20 ]; then
        bash_panel "Node 20 or later needed for the Ink panel (found ${version:-no version})"
    fi
    if [ ! -f "$bundle" ]; then
        bash_panel "Ink panel bundle missing: $bundle"
    fi
    exec node "$bundle"
fi
bash_panel ""
