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
# The crash log ($XDG_STATE_HOME/herdr-graph/panel-crash.log, the file the panel writes its own
# uncaught errors to): a non-zero node exit and the last 50 lines of its stderr. exec keeps the pid,
# so the launcher cannot wait for node: the panel writes its exit code to HERDR_GRAPH_PANEL_STATUS,
# and the stderr reader below logs once node's stderr closes. No status but some stderr (node killed
# before it could write one) is logged as "exit unknown". Past 256 KiB the log moves to .1.
crash_dir="${XDG_STATE_HOME:-$HOME/.local/state}/herdr-graph"
crash_log="$crash_dir/panel-crash.log"
crash_tmp=""
if mkdir -p "$crash_dir" 2>/dev/null; then
    crash_tmp="$(mktemp -d "$crash_dir/panel-ink.XXXXXX" 2>/dev/null)" || crash_tmp=""
fi
record_crash() { # stdin: node's stderr; passes it on, then logs a non-zero exit
    trap '' HUP INT TERM # the pane closing must not stop the entry being written
    local line rc entry size
    while IFS= read -r line || [ -n "$line" ]; do
        printf '%s\n' "$line" >&2 2>/dev/null
        printf '%s\n' "$line" >>"$crash_tmp/stderr"
    done
    rc="$(head -n 1 "$crash_tmp/status" 2>/dev/null)"
    if [ "${rc:-0}" != 0 ] || { [ -z "$rc" ] && [ -s "$crash_tmp/stderr" ]; }; then
        entry="$(printf '=== %s panel-ink.sh: node exit %s pid %s mode %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "${rc:-unknown}" "$$" "${mode_name}"
            printf 'last 50 lines of stderr:\n'
            tail -n 50 "$crash_tmp/stderr" 2>/dev/null)"
        size="$(wc -c <"$crash_log" 2>/dev/null | tr -d ' ')"
        [ "$(( ${size:-0} + ${#entry} ))" -le 262144 ] || mv -f "$crash_log" "$crash_log.1" 2>/dev/null
        printf '%s\n\n' "$entry" >>"$crash_log" 2>/dev/null
    fi
    rm -rf "${crash_tmp:?}"
}
mode_name=panel
[ "${1:-}" != --data ] || mode_name=data
if [ -n "$crash_tmp" ]; then
    export HERDR_GRAPH_PANEL_STATUS="$crash_tmp/status"
    # shellcheck disable=SC2086  # the flags split on purpose
    exec node $node_opts "$bundle" ${mode[@]+"${mode[@]}"} 2> >(record_crash)
fi
# shellcheck disable=SC2086  # the flags split on purpose
[ "${1:-}" != --data ] || [ "${HERDR_PLUGIN_ENTRYPOINT_ID:-}" != data-popup ] || exec node $node_opts "$bundle" ${mode[@]+"${mode[@]}"}
# a crash closes the pane, and its error with it: node's stderr goes to a file, and an exit that is
# no close of the pane (0, hangup, interrupt, terminate) appends a record to panel-crash.log, which
# graph: health (src/health.sh) gives as panel_crash for the plugin-health monitor
sd="${XDG_STATE_HOME:-$HOME/.local/state}/herdr-graph"
err="$sd/panel-stderr.$$"
{ mkdir -p "$sd" && : >"$err"; } 2>/dev/null || err=""
# a closed pane hangs up bash too: the trap runs once node has ended, and the stderr file goes with it
trap '[ -z "$err" ] || rm -f "$err"' EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM
# shellcheck disable=SC2086  # the flags split on purpose
node $node_opts "$bundle" ${mode[@]+"${mode[@]}"} 2>"${err:-/dev/stderr}"
rc=$?
[ -n "$err" ] || exit "$rc"
case "$rc" in
0 | 129 | 130 | 143) ;;
*)
    pane=panel
    [ "${1:-}" != --data ] || pane=data
    log="$sd/panel-crash.log"
    {
        printf '== panel crash %s %s %s exit %s\n' "$(date +%s)" "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$pane" "$rc"
        tail -n 60 "$err"
    } >>"$log" 2>/dev/null
    # the log keeps its last 2000 lines
    [ "$(wc -l <"$log" 2>/dev/null || echo 0)" -le 2000 ] || { tail -n 2000 "$log" >"$log.$$" && mv -f "$log.$$" "$log"; }
    ;;
esac
cat "$err" >&2
exit "$rc"
