#!/usr/bin/env bash
# src/optime.sh -- sourced by src/common.sh; not run by itself. The operation time log: one JSON
# line per timed command in ${XDG_STATE_HOME:-~/.local/state}/herdr-graph/optime.jsonl:
#   {"ts": <end, epoch s>, "start": <start, epoch s with ms>, "op": "<kind>", "ms": <run time in ms>,
#    "dir": "<lane folder>" | null}
# The kinds: full-tick, lane-tick (src/ticktime.sh tt_write), hook:<name> (hook-run.sh, one line per
# event hook run), agent-hook:<event> (hook.sh, a client hook of a graph pane), lane-write (lane.sh,
# each command that takes the lane lock), resume (resume.sh), close (engine.sh close), notify
# (notify.sh reconcile), event-tick:N (drift.sh on the event path: its tick of N repositories; all
# when it ticked every one), facts-fetch and facts-fetch:failed (engine.sh facts
#   --refresh: the GitHub fetch, without the tick after it), merge-run and merge-run:refused (merge.sh
#   run, from start to end), step:NAME (a step of the lanes pass, ot_step), brief-send (brief.sh send),
# panel-refresh (the Ink panel, one line per refresh of its view: panel/src/source/optime.ts).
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
    local op="$1" ms="$2" dir="${3:-}" f d r e st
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
    # the start: the end less the run time, in ms (the clock in ms, else whole seconds)
    if [ -n "${EPOCHREALTIME:-}" ]; then e="${EPOCHREALTIME/[.,]/}"; e=$((10#$e / 1000)); else e=$((${EPOCHSECONDS:-$(date +%s)} * 1000)); fi
    st=$((e - ms))
    [ "$st" -ge 0 ] || st=0
    printf -v st '%d.%03d' $((st / 1000)) $((st % 1000))
    printf '{"ts":%s,"start":%s,"op":"%s","ms":%s,"dir":%s}\n' "${EPOCHSECONDS:-$((e / 1000))}" "$st" "$op" "$ms" "$r" >>"$f" 2>/dev/null || return 0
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

# ot_step_begin, ot_step NAME [DIR]: the time of one step of a pass, as op "step:NAME" (the time since
# ot_step_begin or the last ot_step). The lanes pass (signal.sh, notify.sh signal, scan in
# src/events.sh) times its steps so the plugin-health monitor sees where the pass spends its time.
# Only where OT_STEPS is set (notify.sh signal): a scan of the panel's refresh writes no step lines.
OT_S0="" OT_STEPS=""
ot_step_begin() {
    [ -n "$OT_STEPS" ] && [ "${HERDR_GRAPH_TICKTIME:-1}" != 0 ] && [ -n "${EPOCHREALTIME:-}" ] || return 0
    OT_S0="${EPOCHREALTIME/[.,]/}"
}
ot_step() {
    [ -n "$OT_S0" ] && [ -n "${EPOCHREALTIME:-}" ] || return 0
    local e="${EPOCHREALTIME/[.,]/}"
    ot_add "step:$1" "$(((10#$e - 10#$OT_S0) / 1000))" "${2:-}"
    OT_S0="$e"
    return 0
}
