#!/usr/bin/env bash
# shellcheck disable=SC2329  # tt_init defines tool wrappers (git, jq, yq, gh, bash, hx) that every caller of the tool runs
# src/ticktime.sh -- sourced by engine.sh; not run by itself. Where a tick spends its time.
# Each tick run of a lane folder appends one JSON line to <lane folder>/ticktime.jsonl:
#   ts, end         the end of the run (epoch seconds, UTC ISO-8601)
#   pid             the tick process
#   scope           "full" (every lane) or "lane" (engine.sh tick --lane L); lane: L or null
#   event           true for a detached tick that does not wait (HERDR_GRAPH_EVENT)
#   wait_ms         the wait for the tick lock before this run (tick --wait), else 0
#   total_ms        the run, from its start to view.json written and the events sent
#   phases          {name: ms}: sweep (the temporary-file sweep, the skip check and the read of
#                   the closed-lane cache), migrate, resources, monitors, gh_cache, own_pr, build,
#                   lanes, closed, closed_keep, spaces, streams, land, rebuild, view, recorded, notify
#   lanes           [{lane, ms, skip}]: each open lane's step (skip: its last run's lines again)
#   calls           {tool: {n, ms}}: external calls (git, yq, jq, gh, herdr, the plugin's own
#                   bash scripts as bash:<name>), with the time they took, the lane steps' own
#                   included; {} unless call timing is on (HERDR_GRAPH_TICKTIME=calls)
#   top             the 15 heaviest (where, tool) pairs: where is a phase name or a lane name; [] the same way
# The file keeps its last TT_KEEP lines (500). engine.sh ticktime prints a summary of it, and
# graph: health (src/health.sh) gives the last run's numbers to the plugin-health monitor.
# HERDR_GRAPH_TICKTIME: 1 (the default) times the phases and the lane steps, with builtins only (a
# clock read is the shell's EPOCHREALTIME, bash 5): no process, no file but the line. "calls" also
# times each external call: the tools become shell functions, so each call costs one more fork of
# the engine process and one appended line (about 6% of a tick); turn it on to investigate only.
# 0 turns it all off. Bash 3.2 has no EPOCHREALTIME: phases then count whole seconds and calls are
# never timed.

TT_KEEP=500
TT_ON=0 TT_RT=0 TT_T0=0 TT_LAST=0 TT_PH="" TT_LANES="" TT_CALLS="" TT_WHERE="" TT_WAIT=0 TT_MS=0

# tt_ms: TT_MS is now in ms (whole seconds in bash 3.2)
tt_ms() {
    if [ "$TT_RT" -eq 1 ]; then
        local e="${EPOCHREALTIME/[.,]/}"
        TT_MS=$((10#$e / 1000))
    else
        TT_MS=$((SECONDS * 1000))
    fi
}

# tt_init: once per tick process. With HERDR_GRAPH_TICKTIME=calls it wraps the external tools in
# functions that time each call (TT_CW=1).
TT_CW=0
tt_init() {
    [ "${HERDR_GRAPH_TICKTIME:-1}" != 0 ] || return 0
    TT_ON=1
    [ -z "${EPOCHREALTIME:-}" ] || TT_RT=1
    [ "$TT_RT" -eq 1 ] && [ "${HERDR_GRAPH_TICKTIME:-1}" = calls ] || return 0
    TT_CW=1
    # the wrapped tools; hx is the plugin's one herdr call (src/herdr.sh)
    git() { tt_call git git "$@"; }
    yq() { tt_call yq yq "$@"; }
    jq() { tt_call jq jq "$@"; }
    gh() { tt_call gh gh "$@"; }
    bash() { tt_call "bash:${1##*/}" bash "$@"; }
    if declare -f hx >/dev/null && ! declare -f tt_hx >/dev/null; then
        eval "tt_hx() $(declare -f hx | tail -n +2)"
        hx() {
            local s="${EPOCHREALTIME/[.,]/}" rc=0
            tt_hx "$@" || rc=$?
            tt_note "herdr" "$s"
            return "$rc"
        }
    fi
}

# tt_call NAME CMD ARGS...: run the command (never a function) and note its time
tt_call() {
    local n="$1" s="${EPOCHREALTIME/[.,]/}" rc=0
    shift
    command "$@" || rc=$?
    tt_note "$n" "$s"
    return "$rc"
}

# tt_note NAME START_US: one line "where<TAB>name<TAB>us" in the run's calls file
tt_note() {
    [ -n "$TT_CALLS" ] || return 0
    local e="${EPOCHREALTIME/[.,]/}"
    printf '%s\t%s\t%s\n' "${TT_WHERE:-tick}" "$1" "$((10#$e - 10#$2))" >>"$TT_CALLS" 2>/dev/null
    return 0
}

# tt_start DIR: the start of one run of a lane folder
tt_start() {
    [ "$TT_ON" -eq 1 ] || return 0
    tt_ms
    TT_T0=$TT_MS TT_LAST=$TT_MS TT_PH="" TT_LANES="" TT_WHERE=tick
    TT_CALLS=""
    [ "$TT_CW" -eq 0 ] || TT_CALLS="$(mktemp "$1/.tick-calls.XXXXXX" 2>/dev/null)" || TT_CALLS=""
    [ -z "$TT_CALLS" ] || tick_tmp "$TT_CALLS"
}

# tt_mark NAME: the time since the last mark goes to phase NAME; the next calls are noted under NEXT
tt_mark() {
    [ "$TT_ON" -eq 1 ] || return 0
    tt_ms
    TT_PH="$TT_PH$1 $((TT_MS - TT_LAST))"$'\n'
    TT_LAST=$TT_MS
    TT_WHERE="${2:-tick}"
}

# tt_lane NAME MS SKIP: one lane step
tt_lane() {
    [ "$TT_ON" -eq 1 ] || return 0
    TT_LANES="$TT_LANES$1 $2 $3"$'\n'
}

# tt_write DIR: append the run's line, then trim the file
tt_write() {
    [ "$TT_ON" -eq 1 ] || return 0
    local f="$1/ticktime.jsonl" n calls="" now
    tt_ms
    now="$(date +%s)"
    [ -z "$TT_CALLS" ] || [ ! -s "$TT_CALLS" ] || calls="$(cat "$TT_CALLS" 2>/dev/null)"
    command jq -cn --arg ph "$TT_PH" --arg ln "$TT_LANES" --arg calls "$calls" \
        --argjson ts "$now" --argjson pid "$$" --arg lane "${lane:-}" --argjson ev "$([ -n "${HERDR_GRAPH_EVENT:-}" ] && echo true || echo false)" \
        --argjson wait "$TT_WAIT" --argjson total "$((TT_MS - TT_T0))" '
        def rows($s): $s | split("\n") | map(select(length > 0));
        (rows($calls) | map(split("\t") | {w: .[0], t: .[1], us: (.[2] | tonumber? // 0)})) as $c
        | {ts: $ts, end: ($ts | todate), pid: $pid, scope: (if $lane == "" then "full" else "lane" end),
           lane: (if $lane == "" then null else $lane end), event: $ev, wait_ms: $wait, total_ms: $total,
           phases: (reduce (rows($ph)[] | split(" ")) as $p ({}; .[$p[0]] += ($p[1] | tonumber))),
           lanes: (rows($ln) | map(split(" ") | {lane: .[0], ms: (.[1] | tonumber), skip: (.[2] == "1")})),
           calls: ($c | group_by(.t) | map({key: .[0].t, value: {n: length, ms: ((map(.us) | add) / 1000 | floor)}}) | from_entries),
           top: ($c | group_by([.w, .t]) | map({where: .[0].w, tool: .[0].t, n: length, ms: ((map(.us) | add) / 1000 | floor)})
                 | sort_by(-.ms) | .[:15])}' >>"$f" 2>/dev/null
    n="$(wc -l <"$f" 2>/dev/null | tr -d ' ')"
    if [ "${n:-0}" -gt $((TT_KEEP + TT_KEEP / 5)) ]; then
        tail -n "$TT_KEEP" "$f" >"$f.tmp.$$" 2>/dev/null && mv -f "$f.tmp.$$" "$f" 2>/dev/null
        rm -f "$f.tmp.$$"
    fi
    [ -z "$TT_CALLS" ] || rm -f "$TT_CALLS"
    # the same run time in the operation time log (src/optime.sh), for the plugin-health percentiles
    if [ -z "${lane:-}" ]; then ot_add full-tick "$((TT_MS - TT_T0))" "$1"; else ot_add lane-tick "$((TT_MS - TT_T0))" "$1"; fi
    TT_CALLS="" TT_WAIT=0
    return 0
}
