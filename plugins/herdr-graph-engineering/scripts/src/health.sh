#!/usr/bin/env bash
# health.sh -- sourced, never run. graph_health_json REPO prints the read kind graph: health of
# monitor.sh probe: one JSON object, a stable contract (version 1; a new key may come, a key never
# changes its meaning or goes without a new version). Read-only: it writes nothing, takes no lock
# and runs no tick. Needs lane_dir (src/common.sh) and jq.
#
#   version          1
#   time             now, UTC ISO-8601
#   loops            top-level engine loops of this user (engine.sh loop whose parent is no loop)
#   live_loops       those loops that are not a test run's: a loop whose environment has
#                    HERDR_GRAPH_TEST_RUN, or an XDG_STATE_HOME other than this one, is a test loop
#                    (its own state folder); a loop whose environment ps cannot show counts as live
#   test_loops       the other top-level loops
#   tick_lock_held   true while the tick lock of REPO's lane folder has a pid
#   lock_pid         that pid, else null
#   lock_age_s       seconds since the lock was taken, else null
#   last_tick        the end of the engine loop's last tick, UTC ISO-8601, else null
#   last_tick_epoch  the same in epoch seconds, else null
#   view_age_s       seconds since REPO's view.json was written, else null
#   load1 load5 load15  the load averages, else null
#   cpus             the CPU count, else null
#   engine_rss_mb    resident memory of this user's engine.sh processes, MB (rounded)
#   engine_procs     how many engine.sh processes that is
#   panel_crash      the newest entry of the graph panel's crash log ("=== <UTC time> ..."): the
#                    panel's own uncaught error or panel-ink.sh's non-zero exit, with its stderr, else null
#   panel_crash_epoch  the time of that record in epoch seconds, else null
#   self_update_epoch  the time of the last self-update that changed a plugin (the mtime of
#                    sessions/reload.want, self-update.sh), epoch seconds, else null: its panel
#                    restart ends the old panel, which a crash entry next to that time records
#   tick_ms          the last tick run's total in ms (<lane folder>/ticktime.jsonl, src/ticktime.sh), else null
#   tick_at          the end of that run, UTC ISO-8601, else null
#   tick_scope       "full" or "lane", else null
#   tick_wait_ms     its wait for the tick lock in ms, else null
#   tick_phases      its phases {name: ms}, else null
#   tick_slowest     its slowest phase {phase, ms}, else null

# graph_mtime PATH: the epoch modification time, or nothing
graph_mtime() { stat -c %Y "$1" 2>/dev/null || stat -f %m "$1" 2>/dev/null; }

graph_epoch_iso() { date -u -d "@$1" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -r "$1" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null; }

graph_health_json() {
    local r="$1" d tt now procs loops rss nprocs held=false lpid="" lage="" m tick="" tiso="" vage="" ld="" l1="" l5="" l15="" cpus crash cepoch tops lpd tloops=0 live sh supd=""
    d="$(lane_dir "$r")" || return 1
    now="$(date +%s)"
    # this user's engine processes: pid, ppid, resident KB, args
    procs="$(ps -u "$(id -u)" -o pid=,ppid=,rss=,args= 2>/dev/null | awk '{for (i = 4; i <= NF; i++) if ($i ~ /engine\.sh$/) {print; next}}')"
    # top-level loops (a loop whose parent is no loop), then each one's environment: a test run's loop
    # (HERDR_GRAPH_TEST_RUN or another state folder) is no live loop. procps takes e, BSD ps -E
    tops="$(awk '$NF == "loop" && $(NF-1) ~ /engine\.sh$/ {p[$1] = $2} END {for (k in p) if (!(p[k] in p)) print k}' <<<"$procs")"
    sh="${XDG_STATE_HOME:-$HOME/.local/state}"
    for lpd in $tops; do
        live="$(ps e -ww -o args= -p "$lpd" 2>/dev/null || ps -E -ww -o command= -p "$lpd" 2>/dev/null)"
        case " $live " in
        *" HERDR_GRAPH_TEST_RUN="[!\ ]*) tloops=$((tloops + 1)) ;;
        *" XDG_STATE_HOME="*) case " $live " in *" XDG_STATE_HOME=$sh "*) ;; *) tloops=$((tloops + 1)) ;; esac ;;
        esac
    done
    loops="$(awk '$NF == "loop" && $(NF-1) ~ /engine\.sh$/ {p[$1] = $2} END {for (k in p) if (!(p[k] in p)) n++; print n + 0}' <<<"$procs")"
    rss="$(awk '{s += $3} END {printf "%d", (s + 512) / 1024}' <<<"$procs")"
    nprocs="$(grep -c . <<<"$procs")"
    # the tick lock: a pid in <lane folder>/.tick, its age from the folder's time
    if [ -f "$d/.tick/pid" ]; then
        held=true
        lpid="$(head -c 20 "$d/.tick/pid" 2>/dev/null | tr -cd 0-9)"
        m="$(graph_mtime "$d/.tick")"
        [ -z "$m" ] || lage=$((now - m))
    fi
    # the engine loop's last tick (engine.sh loop_ticked writes it)
    { read -r tick <"${XDG_STATE_HOME:-$HOME/.local/state}/herdr-graph/loop.tick-at"; } 2>/dev/null
    case "$tick" in '' | *[!0-9]*) tick="" ;; *) tiso="$(graph_epoch_iso "$tick")" ;; esac
    m="$(graph_mtime "$d/view.json")"
    [ -z "$m" ] || vage=$((now - m))
    if [ -r /proc/loadavg ]; then ld="$(cut -d' ' -f1-3 /proc/loadavg)"
    else ld="$(uptime 2>/dev/null | sed -n 's/.*load averages*: *//p' | tr -d ',')"; fi
    read -r l1 l5 l15 _ <<<"$ld"
    cpus="$(getconf _NPROCESSORS_ONLN 2>/dev/null || sysctl -n hw.ncpu 2>/dev/null)"
    # the graph panel's newest crash record: the last "=== <UTC time> ..." entry of the crash log, from
    # the panel (panel/src/source/crash-log.ts, its time with ms) or panel-ink.sh, without its blank lines
    crash="$(awk '/^=== / {r = ""; b = ""} /^$/ {b = b "\n"; next} {r = r b $0 "\n"; b = ""} END {printf "%s", r}' "${XDG_STATE_HOME:-$HOME/.local/state}/herdr-graph/panel-crash.log" 2>/dev/null)"
    case "$crash" in "=== "*) ;; *) crash="" ;; esac
    supd="$(graph_mtime "$sh/herdr-graph/sessions/reload.want")"
    cepoch="$(sed -n '1s/^=== \([0-9-]*T[0-9:]*\)[.0-9]*Z .*/\1Z/p' <<<"$crash" | jq -Rr 'fromdateiso8601? // empty' 2>/dev/null)"
    # the last tick run's timings (src/ticktime.sh): the last line of ticktime.jsonl
    tt="$(tail -n 1 "$d/ticktime.jsonl" 2>/dev/null | jq -c 'objects' 2>/dev/null)" || tt=""
    [ -n "$tt" ] || tt=null
    jq -cn --argjson tt "$tt" --arg time "$(graph_epoch_iso "$now")" --arg loops "$loops" --argjson held "$held" --arg lpid "$lpid" \
        --arg lage "$lage" --arg tick "$tick" --arg tiso "$tiso" --arg vage "$vage" \
        --arg l1 "$l1" --arg l5 "$l5" --arg l15 "$l15" --arg cpus "$cpus" --arg rss "$rss" --arg np "$nprocs" \
        --arg crash "$crash" --arg cepoch "$cepoch" --arg tl "$tloops" --arg supd "$supd" '
        def num: tonumber? // null;
        {version: 1, time: $time, loops: ($loops | num), live_loops: (($loops | num) - ($tl | num)), test_loops: ($tl | num), tick_lock_held: $held, lock_pid: ($lpid | num),
         lock_age_s: ($lage | num), last_tick: (if $tiso == "" then null else $tiso end), last_tick_epoch: ($tick | num),
         view_age_s: ($vage | num), load1: ($l1 | num), load5: ($l5 | num), load15: ($l15 | num), cpus: ($cpus | num),
         engine_rss_mb: ($rss | num), engine_procs: ($np | num),
         panel_crash: (if $crash == "" then null else $crash end), panel_crash_epoch: ($cepoch | num), self_update_epoch: ($supd | num),
         tick_ms: ($tt.total_ms // null), tick_at: ($tt.end // null), tick_scope: ($tt.scope // null),
         tick_wait_ms: ($tt.wait_ms // null), tick_phases: ($tt.phases // null),
         tick_slowest: (($tt.phases // {}) | to_entries | max_by(.value) | if . == null then null else {phase: .key, ms: .value} end)}'
}
