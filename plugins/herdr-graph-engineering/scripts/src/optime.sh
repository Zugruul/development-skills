#!/usr/bin/env bash
# src/optime.sh -- sourced by src/common.sh; not run by itself. The operation time log: one JSON
# line per timed command in ${XDG_STATE_HOME:-~/.local/state}/herdr-graph/optime.jsonl:
#   {"ts": <end, epoch s>, "op": "<kind>", "ms": <run time in ms>, "dir": "<lane folder>" | null}
# The kinds: full-tick, lane-tick (src/ticktime.sh tt_write), hook:<name> (hook-run.sh, one line per
# hook run), lane-write (lane.sh, each command that takes the lane lock), resume (resume.sh),
# close (engine.sh close), notify (notify.sh reconcile), brief-send (brief.sh send).
# The plugin-health monitor reads it for its p50, p75, p95 and p99 per kind (stream op-times).
# Builtins only (bash 5 EPOCHREALTIME): no process, one appended line. Bash 3.2 has no
# EPOCHREALTIME: nothing is timed there. HERDR_GRAPH_TICKTIME=0 turns it off with the tick timings.
# The file keeps its last OT_KEEP lines (20000); a trim runs about once in 200 writes.

OT_KEEP=20000
OT_T0=""

# ot_begin: the start of a timed command
ot_begin() {
    [ "${HERDR_GRAPH_TICKTIME:-1}" != 0 ] && [ -n "${EPOCHREALTIME:-}" ] || return 0
    OT_T0="${EPOCHREALTIME/[.,]/}"
}

# ot_add OP MS [DIR]: append one line; the op is a word of [A-Za-z0-9:._-], DIR the lane folder
# (<git common dir>/herdr-graph) of the repository it worked on, when it has one
ot_add() {
    [ "${HERDR_GRAPH_TICKTIME:-1}" != 0 ] || return 0
    local op="$1" ms="$2" dir="${3:-}" f d r
    case "$op" in "" | *[!A-Za-z0-9:._-]*) return 0 ;; esac
    case "$ms" in "" | *[!0-9]*) return 0 ;; esac
    d="${XDG_STATE_HOME:-$HOME/.local/state}/herdr-graph"
    [ -d "$d" ] || return 0
    f="$d/optime.jsonl"
    r=null
    if [ -n "$dir" ]; then
        dir="${dir//\\/\\\\}"
        r="\"${dir//\"/\\\"}\""
    fi
    printf '{"ts":%s,"op":"%s","ms":%s,"dir":%s}\n' "${EPOCHSECONDS:-$(date +%s)}" "$op" "$ms" "$r" >>"$f" 2>/dev/null || return 0
    if [ $((RANDOM % 200)) -eq 0 ] && [ "$(wc -l <"$f" 2>/dev/null | tr -d ' ')" -gt $((OT_KEEP + OT_KEEP / 5)) ]; then
        tail -n "$OT_KEEP" "$f" >"$f.tmp.$$" 2>/dev/null && mv -f "$f.tmp.$$" "$f" 2>/dev/null
        rm -f "$f.tmp.$$"
    fi
    return 0
}

# ot_end OP [DIR]: the time since ot_begin, as one line; nothing without ot_begin
ot_end() {
    [ -n "$OT_T0" ] && [ -n "${EPOCHREALTIME:-}" ] || return 0
    local e="${EPOCHREALTIME/[.,]/}"
    ot_add "$1" "$(((10#$e - 10#$OT_T0) / 1000))" "${2:-}"
    OT_T0=""
    return 0
}
