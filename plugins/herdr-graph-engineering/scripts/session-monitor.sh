#!/usr/bin/env bash
# shellcheck source-path=SCRIPTDIR
# session-monitor.sh -- the session monitor: one monitor lane per orchestrator session, named
# session-monitor-<session>, that watches every open lane (its watched set follows the lanes as
# they open and close) and the host health. The setting session-monitor (session.sh setting
# session-monitor on|off|status|clear; off by default) says whether it runs; only the user's
# command (the session-monitor skill, or a yes to the orchestrator's startup offer) sets it.
#
# Usage:
#   session-monitor.sh name [--session S]     the lane name of the session's monitor
#   session-monitor.sh ensure [--session S] [--repo DIR]
#       with the setting on: the session's monitor lane exists, once. An open one in any known
#       repository is kept (RUNNING; its watched set is synced). Else a queued monitor lane is made
#       in DIR (default: the repository of the current folder): lane.sh new --pattern monitor
#       --queued --after now, branch look/<name>, owned by the session's orchestrator; the engine
#       starts it at its next tick (STARTED). With the setting off: nothing (off). start.sh and
#       resume.sh call it, and the skill's on.
#   session-monitor.sh status [--session S]   RUNNING, DONE or NONE, and the setting
#   session-monitor.sh stop [--session S]     STOP -> DONE: the open lane is marked done on the
#       user's word (engine.sh done --yes), then its agents are released (dispose.sh --yes); an agent
#       that is busy stays, said. The skill's off.
#   session-monitor.sh sync --repo DIR        the watched set of each open session monitor of DIR:
#       every open lane but done and monitor lanes, plus the health target; replaced only when it
#       changed (SYNCED). The engine's tick runs it for a repository with a session monitor.
#   session-monitor.sh health [--repo DIR]    read-only host health: engine loop count (exactly 1),
#       the tick lock's age (warning past HERDR_GRAPH_SM_LOCK_MAX s, 600), the load, the memory of
#       the engine's processes, main's last CI run (gh run list; unknown without gh). First line:
#       HEALTH ok or HEALTH WARN. Writes nothing, takes no lock, runs no tick.
# Exit codes: 0 ok, 1 error, 2 usage, 6 not allowed.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=src/common.sh
. "$HERE/src/common.sh"
# shellcheck source=src/afk.sh
. "$HERE/src/afk.sh"

USAGE="session-monitor.sh name|ensure|status|stop|sync|health [--session S] [--repo DIR]"
cmd="${1:-}"
[ -n "$cmd" ] || usage "$USAGE"
shift
session="graph" repo=""
while [ $# -gt 0 ]; do
    case "$1" in
        --session) need_value "$1" $#; session="$2"; shift 2 ;;
        --repo) need_value "$1" $#; repo="$2"; shift 2 ;;
        *) usage "$USAGE" ;;
    esac
done
name="session-monitor-$session"

# repo_root DIR: the top folder of the repository DIR is in, or nothing
repo_root() {
    local e
    e="$(repo_entry "$1" 2>/dev/null)" || return 1
    printf '%s' "${e#*$'\t'}"
}

# find_lane: "repo<TAB>state" of the session's monitor lane in the open lane folders of every
# known repository (and --repo), or nothing
find_lane() {
    local r d s
    while IFS= read -r r; do
        [ -n "$r" ] || continue
        d="$(lane_dir "$r" 2>/dev/null)" || continue
        [ -f "$d/$name.yaml" ] || continue
        s="$(yq -r '.state // ""' "$d/$name.yaml" 2>/dev/null)"
        printf '%s\t%s\n' "$r" "$s"
        return 0
    done < <({ [ -z "$repo" ] || repo_root "$repo"; echo; lane_repos; } | awk 'NF && !seen[$0]++')
}

# targets_for REPO MONITOR: every open lane of REPO but done lanes and monitor lanes, then the
# health target (a cmd target ends only by time, so the monitor never finishes by itself)
targets_for() {
    local r="$1" d f lanes
    d="$(lane_dir "$r")"
    lanes="$(for f in "$d"/*.yaml; do
        [ -f "$f" ] || continue
        read_json "$f" 2>/dev/null | jq -r 'select(.pattern != "monitor" and ((.state // "") | IN("done", "closed", "") | not)) | .lane' 2>/dev/null
    done | sort | paste -sd, - | sed 's/,/, /g')"
    printf '%s%scmd: bash "%s/session-monitor.sh" health --repo "%s"' "$lanes" "${lanes:+; }" "$HERE" "$r"
}

sync_one() { # repo monitor-lane
    local r="$1" m="$2" want have
    want="$(targets_for "$r")"
    have="$(yq -r '.inputs.targets // ""' "$(lane_dir "$r")/$m.yaml" 2>/dev/null)"
    [ "$want" != "$have" ] || return 0
    bash "$HERE/lane.sh" set --repo "$r" --lane "$m" --key targets --value "$want" >/dev/null || return 1
    printf 'SYNCED %s: %s\n' "$m" "$want"
}

case "$cmd" in
name) printf '%s\n' "$name" ;;
status)
    printf 'SESSION-MONITOR %s\n' "$(sessionmonitor_state "$session")"
    hit="$(find_lane)"
    case "${hit#*$'\t'}" in
        "") printf 'SESSION MONITOR NONE %s\n' "$name" ;;
        done) printf 'SESSION MONITOR DONE %s in %s\n' "$name" "${hit%%$'\t'*}" ;;
        *) printf 'SESSION MONITOR RUNNING %s (%s) in %s\n' "$name" "${hit#*$'\t'}" "${hit%%$'\t'*}" ;;
    esac ;;
ensure)
    require_tools jq yq git
    case "$(sessionmonitor_state "$session")" in
        on*) ;;
        *) printf 'SESSION MONITOR off: nothing started (herdr-graph-engineering:session-monitor on starts it)\n'; exit 0 ;;
    esac
    # one per session: the check and the create under one lock
    lock_in "$(session_dir)/$name"
    hit="$(find_lane)"
    if [ -n "$hit" ]; then
        r="${hit%%$'\t'*}" st="${hit#*$'\t'}"
        if [ "$st" = "done" ]; then
            printf 'SESSION MONITOR DONE %s in %s: close it first (engine.sh close --lane %s --repo %s), then ensure again\n' "$name" "$r" "$name" "$r"
            exit 1
        fi
        sync_one "$r" "$name" >/dev/null
        printf 'SESSION MONITOR RUNNING %s (%s) in %s\n' "$name" "$st" "$r"
        exit 0
    fi
    r="$(repo_root "${repo:-$(pwd)}")" || die "SESSION MONITOR NOT STARTED: ${repo:-$(pwd)} is not in a git repository; run session-monitor.sh ensure --repo DIR" 2
    owner="$(session_json "$session" | jq -r '.orchestrator // ""')"
    largs=(new --repo "$r" --lane "$name" --pattern monitor --branch "look/$name" --queued --after now
        --idea "The session monitor of orchestrator session $session: watch every open lane (the watched set follows the lanes as they open and close; monitor.sh targets gives the current one) and the host health (its cmd target: engine loop count, exactly 1; tick lock age; load; memory of the engine processes; main's CI). Read-only: raise each symptom as a finding."
        --input "targets=$(targets_for "$r")" --input interval=5m)
    [ -z "$owner" ] || largs+=(--owner "$owner")
    out="$(bash "$HERE/lane.sh" ${largs[@]+"${largs[@]}"} 2>&1)" || die "SESSION MONITOR NOT STARTED: $(head -1 <<<"$out")" 1
    printf 'SESSION MONITOR STARTED %s in %s: queued, the engine starts it at its next tick\n' "$name" "$r" ;;
stop)
    require_tools jq yq git
    hit="$(find_lane)"
    st="${hit#*$'\t'}"
    if [ -z "$hit" ] || [ "$st" = "done" ]; then printf 'SESSION MONITOR NONE %s: nothing to stop\n' "$name"; exit 0; fi
    r="${hit%%$'\t'*}"
    out="$(bash "$HERE/engine.sh" "done" --repo "$r" --lane "$name" --yes --text "session monitor turned off" 2>&1)" || die "SESSION MONITOR NOT STOPPED: $(tail -1 <<<"$out")" 1
    if [ "$st" != queued ]; then
        out="$(bash "$HERE/dispose.sh" --repo "$r" --lane "$name" --yes --session "$session" 2>&1)" ||
            printf 'AGENT STAYS %s: %s (the lane close releases it)\n' "$name" "$(tail -1 <<<"$out")"
    fi
    printf 'SESSION MONITOR STOPPED %s in %s: DONE\n' "$name" "$r" ;;
sync)
    require_tools jq yq git
    r="$(repo_root "${repo:-$(pwd)}")" || die "not a git repository: ${repo:-$(pwd)}" 2
    d="$(lane_dir "$r")"
    for f in "$d"/session-monitor-*.yaml; do
        [ -f "$f" ] || continue
        [ "$(yq -r '.pattern // ""' "$f" 2>/dev/null)" = monitor ] || continue
        case "$(yq -r '.state // ""' "$f" 2>/dev/null)" in done | closed | "") continue ;; esac
        sync_one "$r" "$(basename "$f" .yaml)"
    done ;;
health)
    r="$(repo_root "${repo:-$(pwd)}")" || die "not a git repository: ${repo:-$(pwd)}" 2
    warn=0 lines=""
    add() { lines="$lines$1"$'\n'; }
    # engine processes: the loops (engine.sh loop, no flag) and their memory (resident KB)
    procs="$(ps -eo pid=,rss=,args= 2>/dev/null | awk '$0 ~ /engine\.sh( |$)/')"
    loops="$(awk '$NF == "loop" && $(NF-1) ~ /engine\.sh$/' <<<"$procs" | grep -c .)"
    if [ "$loops" -eq 1 ]; then add "engine loops: 1 (ok)"; else warn=1; add "engine loops: $loops (WARN: exactly 1 expected)"; fi
    add "engine memory: $(awk '{s += $2; n++} END {printf "%d KB in %d processes", s, n}' <<<"$procs")"
    # the tick lock of this repository's lane folder: free, or held by a pid for an age
    t="$(lane_dir "$r")/.tick"
    max="${HERDR_GRAPH_SM_LOCK_MAX:-600}"
    case "$max" in '' | *[!0-9]*) max=600 ;; esac
    if [ -f "$t/pid" ]; then
        m="$(stat -c %Y "$t" 2>/dev/null || stat -f %m "$t" 2>/dev/null || echo 0)"
        age=$(($(date +%s) - m))
        if [ "$age" -gt "$max" ]; then warn=1; add "tick lock: held by $(cat "$t/pid" 2>/dev/null) for $age s (WARN: over $max s)"
        else add "tick lock: held by $(cat "$t/pid" 2>/dev/null) for $age s (ok)"; fi
    else
        add "tick lock: free"
    fi
    # the load (1, 5, 15 min) and the CPU count
    if [ -r /proc/loadavg ]; then ld="$(cut -d' ' -f1-3 /proc/loadavg)"
    else ld="$(uptime 2>/dev/null | sed 's/.*load averages*: *//; s/,//g')"; fi
    cpus="$(getconf _NPROCESSORS_ONLN 2>/dev/null || sysctl -n hw.ncpu 2>/dev/null || echo '?')"
    add "load: ${ld:-unknown} (1, 5, 15 min), $cpus CPUs"
    # main's last CI run: read-only, one gh call; unknown without gh or an answer
    main="$(git -C "$r" symbolic-ref --short refs/remotes/origin/HEAD 2>/dev/null)"
    main="${main#origin/}"
    main="${main:-main}"
    ci=""
    if command -v gh >/dev/null 2>&1; then
        ci="$(cd "$r" && { if command -v timeout >/dev/null 2>&1; then timeout 20 gh run list --branch "$main" --limit 1 --json status,conclusion,headSha,workflowName; else gh run list --branch "$main" --limit 1 --json status,conclusion,headSha,workflowName; fi; } 2>/dev/null |
            jq -r '.[0] // empty | "\(if (.conclusion // "") != "" then .conclusion else .status end) (\(.workflowName // "?"), \((.headSha // "")[0:7]))"' 2>/dev/null)"
    fi
    case "$ci" in
        "") add "$main CI: unknown (no gh answer)" ;;
        success* | completed* | in_progress* | queued* | pending*) add "$main CI: $ci" ;;
        *) warn=1; add "$main CI: $ci WARN" ;;
    esac
    if [ "$warn" -eq 1 ]; then echo "HEALTH WARN"; else echo "HEALTH ok"; fi
    printf '%s' "$lines" ;;
*) usage "$USAGE" ;;
esac
