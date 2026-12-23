#!/usr/bin/env bash
# shellcheck source-path=SCRIPTDIR
# session-monitor.sh -- the session monitor: one monitor lane per orchestrator session, named
# monitor-session-<session> (one that still has the old name session-monitor-<session> is found
# too), that watches every open lane (its watched set follows the lanes as they open and close)
# and the host health. The setting session-monitor (session.sh setting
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
#       every open lane but done and monitor lanes, plus the health target (it runs the copy herdr
#       serves now, when there is one); replaced only when it changed (SYNCED). The engine's tick
#       runs it for a repository with a session monitor.
#   session-monitor.sh targets [--repo DIR]   the watched set sync would write (read-only). A lane with
#       a data mark (lane.sh mark, references/data-rules.md) is never in it; health counts those lanes.
#   session-monitor.sh health [--repo DIR]    read-only host health: engine loop count (exactly 1),
#       the tick lock's age (warning past HERDR_GRAPH_SM_LOCK_MAX s, 600), the load, the memory of
#       the engine's processes, the process spawn rate over HERDR_GRAPH_SM_SPAWN_WINDOW s (2; from
#       /proc/stat, warning past HERDR_GRAPH_SM_SPAWN_MAX a second, 300; unknown without it), main's
#       last CI run (gh run list through gh_call, src/gh.sh: the user's budget and backoff). When the
#       call waits or fails, the last known state with its age, else unknown. First line:
#       HEALTH ok or HEALTH WARN. Writes only that last CI state (<state>/herdr-graph/gh/main-ci/),
#       nothing in a repository; takes no tick lock, runs no tick.
# Exit codes: 0 ok, 1 error, 2 usage, 6 not allowed.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=src/common.sh
. "$HERE/src/common.sh"
# shellcheck source=src/afk.sh
. "$HERE/src/afk.sh"
# shellcheck source=src/proc.sh
. "$HERE/src/proc.sh"
# shellcheck source=src/gh.sh
. "$HERE/src/gh.sh"
# the storage epoch fence: act on nothing in a storage this release does not know (src/epoch.sh)
epoch_guard

USAGE="session-monitor.sh name|ensure|status|stop|sync|targets|health [--session S] [--repo DIR]"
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
name="monitor-session-$session"
# the name before monitor lanes were named monitor-<slug>: a lane that still has it is the session's
# monitor, so no second one starts beside it (lane.sh rename gives it the new name)
old="session-monitor-$session"

# repo_root DIR: the top folder of the repository DIR is in, or nothing
repo_root() {
    local e
    e="$(repo_entry "$1" 2>/dev/null)" || return 1
    printf '%s' "${e#*$'\t'}"
}

# find_lane: "repo<TAB>state<TAB>lane" of the session's monitor lane in the open lane folders of
# every known repository (and --repo), or nothing. The lane has the name $name or the old name $old
find_lane() {
    local r d s n
    while IFS= read -r r; do
        [ -n "$r" ] || continue
        d="$(lane_dir "$r" 2>/dev/null)" || continue
        for n in "$name" "$old"; do
            [ -f "$d/$n.yaml" ] || continue
            s="$(yq -r '.state // ""' "$d/$n.yaml" 2>/dev/null)"
            printf '%s\t%s\t%s\n' "$r" "$s" "$n"
            return 0
        done
    done < <({ [ -z "$repo" ] || repo_root "$repo"; echo; lane_repos; } | awk 'NF && !seen[$0]++')
}

# found_lane: sets hit, and its repo r, state st and lane name m (m is $name when none is found)
found_lane() {
    local rest
    hit="$(find_lane)" r="" st="" m="$name"
    [ -n "$hit" ] || return 0
    r="${hit%%$'\t'*}" rest="${hit#*$'\t'}"
    st="${rest%%$'\t'*}" m="${rest#*$'\t'}"
}

# installed_script: the session-monitor.sh of the copy of this plugin that herdr serves now (its
# plugin_root in herdr plugin list), or nothing (no herdr, not installed: a checkout-only setup).
# Herdr keeps old copies after an update, and the read-only probe guard trusts only the current one.
# Sets INSTALLED_SCRIPT, asked once per run: call it in the shell that reads it (a command
# substitution keeps nothing).
INSTALLED_SCRIPT="" INSTALLED_ASKED=0
installed_script() {
    local id root
    if [ "$INSTALLED_ASKED" -eq 0 ]; then
        INSTALLED_ASKED=1
        id="$(sed -n 's/^id *= *"\(.*\)"/\1/p' "$HERE/../herdr-plugin.toml" 2>/dev/null | head -1)"
        if [ -n "$id" ]; then
            root="$(hx plugin list --json 2>/dev/null | jq -r --arg i "$id" '[.result.plugins[]? | select(.plugin_id == $i)][0].plugin_root // ""' 2>/dev/null)"
            [ -z "$root" ] || [ ! -f "$root/scripts/session-monitor.sh" ] || INSTALLED_SCRIPT="$root/scripts/session-monitor.sh"
        fi
    fi
    return 0
}

# targets_for REPO [SCRIPT]: every open lane of REPO but done, monitor and marked lanes (data rules), then the
# health target (a cmd target ends only by time, so the monitor never finishes by itself) that runs
# SCRIPT (default: the installed copy's session-monitor.sh, else this copy's)
targets_for() {
    local r="$1" s="${2:-}" d f lanes
    [ -n "$s" ] || { installed_script; s="$INSTALLED_SCRIPT"; }
    [ -n "$s" ] || s="$HERE/session-monitor.sh"
    d="$(lane_dir "$r")"
    lanes="$(for f in "$d"/*.yaml; do
        [ -f "$f" ] || continue
        read_json "$f" 2>/dev/null | jq -r 'select(.pattern != "monitor" and (((.data.tags // []) | length) == 0) and ((.state // "") | IN("done", "closed", "") | not)) | .lane' 2>/dev/null
    done | sort | paste -sd, - | sed 's/,/, /g')"
    printf '%s%scmd: bash "%s" health --repo "%s"' "$lanes" "${lanes:+; }" "$s" "$r"
}

sync_one() { # repo monitor-lane
    local r="$1" m="$2" want have s
    have="$(yq -r '.inputs.targets // ""' "$(lane_dir "$r")/$m.yaml" 2>/dev/null)"
    # one stable command path: the current installed copy's session-monitor.sh (the one the probe
    # guard trusts) when herdr serves one, whichever copy runs this; else the one the health target
    # already runs while that file exists, so two copies of the plugin never flip it
    installed_script; s="$INSTALLED_SCRIPT"
    if [ -z "$s" ]; then
        s="$(sed -n 's/.*cmd: bash "\([^"]*\/session-monitor\.sh\)" health --repo .*/\1/p' <<<"$have")"
        [ -n "$s" ] && [ -f "$s" ] || s=""
    fi
    want="$(targets_for "$r" "$s")"
    [ "$want" != "$have" ] || return 0
    bash "$HERE/lane.sh" set --repo "$r" --lane "$m" --key targets --value "$want" >/dev/null || return 1
    printf 'SYNCED %s: %s\n' "$m" "$want"
}

case "$cmd" in
name) printf '%s\n' "$name" ;;
targets)
    require_tools jq yq git
    r="$(repo_root "${repo:-$(pwd)}")" || die "not a git repository: ${repo:-$(pwd)}" 2
    targets_for "$r"; echo ;;
status)
    printf 'SESSION-MONITOR %s\n' "$(sessionmonitor_state "$session")"
    found_lane
    case "$st" in
        "") printf 'SESSION MONITOR NONE %s\n' "$name" ;;
        done) printf 'SESSION MONITOR DONE %s in %s\n' "$m" "$r" ;;
        *) printf 'SESSION MONITOR RUNNING %s (%s) in %s\n' "$m" "$st" "$r" ;;
    esac ;;
ensure)
    require_tools jq yq git
    case "$(sessionmonitor_state "$session")" in
        on*) ;;
        *) printf 'SESSION MONITOR off: nothing started (herdr-graph-engineering:session-monitor on starts it)\n'; exit 0 ;;
    esac
    # one per session: the check and the create under one lock
    lock_in "$(session_dir)/$name"
    found_lane
    if [ -n "$hit" ]; then
        if [ "$st" = "done" ]; then
            printf 'SESSION MONITOR DONE %s in %s: close it first (engine.sh close --lane %s --repo %s), then ensure again\n' "$m" "$r" "$m" "$r"
            exit 1
        fi
        sync_one "$r" "$m" >/dev/null
        printf 'SESSION MONITOR RUNNING %s (%s) in %s\n' "$m" "$st" "$r"
        exit 0
    fi
    r="$(repo_root "${repo:-$(pwd)}")" || die "SESSION MONITOR NOT STARTED: ${repo:-$(pwd)} is not in a git repository; run session-monitor.sh ensure --repo DIR" 2
    owner="$(session_json "$session" | jq -r '.orchestrator // ""')"
    largs=(new --repo "$r" --lane "$name" --pattern monitor --branch "look/$name" --reuse-branch --queued --after now --input epic=none
        --why "the session monitor is on"
        --idea "The session monitor of orchestrator session $session: watch every open lane (the watched set follows the lanes as they open and close; monitor.sh targets gives the current one) and the host health (its cmd target: engine loop count, exactly 1; tick lock age; load; memory of the engine processes; main's CI). Read-only: raise each symptom as a finding."
        --input "targets=$(targets_for "$r")" --input interval=5m --input "source=plugin:herdr-graph-engineering/scripts/session-monitor.sh")
    [ -z "$owner" ] || largs+=(--owner "$owner")
    out="$(bash "$HERE/lane.sh" ${largs[@]+"${largs[@]}"} 2>&1)" || die "SESSION MONITOR NOT STARTED: $(head -1 <<<"$out")" 1
    printf 'SESSION MONITOR STARTED %s in %s: queued, the engine starts it at its next tick\n' "$name" "$r" ;;
stop)
    require_tools jq yq git
    found_lane
    if [ -z "$hit" ] || [ "$st" = "done" ]; then printf 'SESSION MONITOR NONE %s: nothing to stop\n' "$m"; exit 0; fi
    out="$(bash "$HERE/engine.sh" "done" --repo "$r" --lane "$m" --yes --text "session monitor turned off" 2>&1)" || die "SESSION MONITOR NOT STOPPED: $(tail -1 <<<"$out")" 1
    if [ "$st" != queued ]; then
        out="$(bash "$HERE/dispose.sh" --repo "$r" --lane "$m" --yes --session "$session" 2>&1)" ||
            printf 'AGENT STAYS %s: %s (the lane close releases it)\n' "$m" "$(tail -1 <<<"$out")"
    fi
    printf 'SESSION MONITOR STOPPED %s in %s: DONE\n' "$m" "$r" ;;
sync)
    require_tools jq yq git
    r="$(repo_root "${repo:-$(pwd)}")" || die "not a git repository: ${repo:-$(pwd)}" 2
    d="$(lane_dir "$r")"
    for f in "$d"/monitor-session-*.yaml "$d"/session-monitor-*.yaml; do
        [ -f "$f" ] || continue
        [ "$(yq -r '.pattern // ""' "$f" 2>/dev/null)" = monitor ] || continue
        case "$(yq -r '.state // ""' "$f" 2>/dev/null)" in done | closed | "") continue ;; esac
        sync_one "$r" "$(basename "$f" .yaml)"
    done ;;
health)
    r="$(repo_root "${repo:-$(pwd)}")" || die "not a git repository: ${repo:-$(pwd)}" 2
    warn=0 lines=""
    add() { lines="$lines$1"$'\n'; }
    # engine processes: the loops (engine.sh loop, no flag) and their memory (resident KB);
    # only a process that runs engine.sh (its command, or a shell's script), never one that names it (shellcheck engine.sh)
    procs="$(ps -eo pid=,rss=,args= 2>/dev/null | awk '{ c = $3; sub(/.*\//, "", c); s = $4; sub(/.*\//, "", s) } c == "engine.sh" || (c ~ /^(ba|z|da|k)?sh$/ && s == "engine.sh")')"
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
    # the process spawn rate: the processes started over a short window, from the kernel's counter
    # (/proc/stat processes; Linux and WSL; unknown elsewhere). Many short processes a second (an
    # event path that scans in a loop) load a host without any process count growing
    ps1="$(awk '$1 == "processes" { print $2 }' "${HERDR_GRAPH_SM_PROC_STAT:-/proc/stat}" 2>/dev/null)"
    sw="${HERDR_GRAPH_SM_SPAWN_WINDOW:-2}" smax="${HERDR_GRAPH_SM_SPAWN_MAX:-300}"
    case "$sw" in '' | *[!0-9]* | 0) sw=2 ;; esac
    case "$smax" in '' | *[!0-9]*) smax=300 ;; esac
    case "$ps1" in
        '' | *[!0-9]*) add "spawn rate: unknown (no process counter)" ;;
        *)
            sleep "$sw"
            ps2="$(awk '$1 == "processes" { print $2 }' "${HERDR_GRAPH_SM_PROC_STAT:-/proc/stat}" 2>/dev/null)"
            case "$ps2" in
                '' | *[!0-9]*) add "spawn rate: unknown (no process counter)" ;;
                *)
                    rate=$(((ps2 - ps1) / sw))
                    if [ "$rate" -gt "$smax" ]; then warn=1; add "spawn rate: $rate/s (WARN: over $smax/s)"
                    else add "spawn rate: $rate/s (ok)"; fi ;;
            esac ;;
    esac
    # the data rules, phase 5: a marked lane (lane.sh mark) is never watched; only their count shows here
    np="$(for f in "$(lane_dir "$r")"/*.yaml; do [ -f "$f" ] && read_json "$f" 2>/dev/null | jq -r 'select(.pattern != "monitor" and ((.data.tags // []) | length) > 0 and ((.state // "") | IN("done", "closed", "") | not)) | .lane' 2>/dev/null; done | grep -c .)"
    [ "$np" -eq 0 ] || add "protected lanes not watched: $np"
    # main's CI: the newest run of each workflow on main (gh lists newest first), the worst of them;
    # read-only, one gh call through the limiter (src/gh.sh). Its last answer is kept for each
    # repository: a call that waits or fails shows it, with its age, never as the state of now
    main="$(git -C "$r" symbolic-ref --short refs/remotes/origin/HEAD 2>/dev/null)"
    main="${main#origin/}"
    main="${main:-main}"
    ci="" seen="" why="no gh answer"
    cf="$(gh_state_dir)/main-ci/$(printf '%s %s' "$r" "$main" | cksum | cut -d' ' -f1)"
    if gh_installed; then
        of="$(mktemp)" || die "no temporary file" 1
        main_runs() { gh_read "$r" run list --branch "$main" --limit 30 --json status,conclusion,headSha,workflowName; printf '%s' "$GH_OUT" >"$of"; printf '%s' "$GH_ERR" >"$of.err"; return "$GH_RC"; }
        run_limit 40 main_runs </dev/null; rc=$?
        if [ "$rc" -eq 0 ]; then
            ci="$(jq -r 'reduce .[] as $x ([]; if any(.[]; .workflowName == $x.workflowName) then . else . + [$x] end)
                | map(. + {rank: (if ((.conclusion // "") | IN("", "success", "skipped", "neutral")) | not then 0 elif (.conclusion // "") == "" then 1 else 2 end)})
                | (map(.rank) | min) as $m | map(select(.rank == $m)) | .[0] // empty | "\(if (.conclusion // "") != "" then .conclusion else .status end) (\(.workflowName // "?"), \((.headSha // "")[0:7]))"' "$of" 2>/dev/null)"
        elif [ "$rc" -eq 124 ]; then why="gh did not answer in 40 s"
        else why="$(cat "$of.err" 2>/dev/null)"; why="${why% (gh run list)}"; fi
        rm -f "$of" "$of.err"
    fi
    if [ -n "$ci" ]; then
        mkdir -p "${cf%/*}" 2>/dev/null && printf '%s\t%s\n' "$(date +%s)" "$ci" >"$cf.$$" 2>/dev/null && mv "$cf.$$" "$cf" 2>/dev/null
    elif { IFS=$'\t' read -r seen ci <"$cf"; } 2>/dev/null && [ -n "$ci" ]; then
        seen=", read $(($(date +%s) - $(gh_num "$seen" 0))) s ago (${why:-no gh answer})"
    fi
    case "$ci" in
        "") add "$main CI: unknown (${why:-no gh answer})" ;;
        success* | skipped* | neutral* | completed* | in_progress* | queued* | pending*) add "$main CI: $ci$seen" ;;
        *) warn=1; add "$main CI: $ci$seen WARN" ;;
    esac
    # the plugin copy: the loop's scripts folder (loop.code) and the one the last hook ran (hook.code,
    # src/copies.sh copy_handover); two folders mean two plugin versions run at once
    lc="" hc=""
    { read -r lc <"$(state_root)/loop.code"; } 2>/dev/null
    { read -r hc <"$(state_root)/hook.code"; } 2>/dev/null
    if [ -n "$lc" ] && [ -n "$hc" ]; then
        if [ "$lc" = "$hc" ]; then add "plugin copy: loop and hooks run $lc (ok)"
        else warn=1; add "plugin copy: the loop runs $lc, the hooks run $hc (WARN: two copies run)"; fi
    fi
    if [ "$warn" -eq 1 ]; then echo "HEALTH WARN"; else echo "HEALTH ok"; fi
    printf '%s' "$lines" ;;
*) usage "$USAGE" ;;
esac
