#!/usr/bin/env bash
# shellcheck source-path=SCRIPTDIR
# monitor.sh -- the facts a monitor lane (patterns/monitor.yaml, roles/monitor.md) reads, and its
# few writes: its findings, its watched set and its report prompts. Read commands never take the
# tick lock and never run a tick: they read the lane files, view.json (the last tick's picture),
# gh-facts.json (the facts cache) and Herdr.
#
# Usage (every command takes --repo DIR, default: the current directory):
#   monitor.sh check [--monitor M] [--lane L]... [--pr URL]... [--cmd CMD]... [--limit SEC]
#       one block per target: state, nodes, who works now, last history lines, the engine's why,
#       each agent's status and last pane lines, gate progress, PR facts and CI per check, the panel
#       line. --monitor M: the targets of monitor lane M (its current watched set). The whole run
#       stops at --limit seconds (default 60): TIMEOUT, exit 124; the last block printed may be cut.
#   monitor.sh sweep [--monitor M]
#       every open lane of the repository with a panel symptom (stopped without a RESULT line, a gone
#       agent or gate, manual intervention, stuck), outside M's watched set: OUTSIDE <lane> ...
#   monitor.sh until --monitor M [--set COND]
#       per target MET or OPEN with its condition; exit 0 when every target met its until, else 1.
#       until input: one COND for all, or TARGET=COND pairs separated by ";". COND: merged, closed,
#       merged-or-closed (the default; a done lane counts), "node NAME passed", "time ISO-8601".
#       --set replaces it (lane.sh set --key until); on a DONE lane it restarts the lane (restart)
#   monitor.sh targets --monitor M [--set LIST]
#       the watched set, one line each (lane, pr or cmd); --set replaces it (lane.sh set --key targets);
#       on a DONE lane it restarts the lane with the new set (restart)
#   monitor.sh finding raise --monitor M --id ID --text TEXT
#       one finding, raised once (lane.sh ask --kind finding --source ID: NEEDS YOU) and appended to
#       the findings file <lane folder>/reports/M-findings.md, which a fix lane can take as its brief
#   monitor.sh finding clear --monitor M --id ID --reason WHY
#       the monitor withdraws its own finding (it no longer holds), with the reason, in both places
#   monitor.sh report-now --monitor M [--final]
#       asks M's agent for a report at once (brief.sh send --steer); --final: for its final report
#       (the engine, once every target met its until or the user stopped it; once per run, never while
#       the agent works). On a DONE lane it restarts the lane: the new run's first check is the report
#   monitor.sh findings --monitor M --count
#       the open findings: the ids the findings file raised and did not clear (the row count of the
#       panel, view.json monitor.findings_open). It reads the file, never the lane's questions
#   monitor.sh stop --monitor M
#       the user's STOP of a MONITORING lane: .stop (lane.sh set --key stop, NOT WATCHING on any other
#       state), then the final report prompt; the engine moves the lane to DONE once the report is
#       recorded. With no live agent it writes the final report itself and records the node pass.
#       Open user questions stay open (under NEEDS YOU); a stuck question is withdrawn at DONE
#   monitor.sh restart --monitor M [--targets LIST] [--until COND]
#       a DONE lane back to MONITORING (lane.sh restart, one locked update), then a tick starts a new
#       run. UNTIL MET when every target still meets its until: it reports once and is DONE again
#   monitor.sh close --monitor M --yes
#       the user's CLOSE, from MONITORING or DONE. From MONITORING: a final report written by this
#       script when the agent wrote none (the check output and a copy of the findings file), then
#       lane.sh stop-close (DONE in one locked update); then engine.sh close --yes, which withdraws the
#       open questions. The findings file stays. Without --prepare it runs engine.sh close --yes, which
#       checks the pause first and runs this script with --prepare: a refused close restarts the
#       monitor, so it never stops it. --prepare (engine.sh close only): no close, only the move
# targets: lane names, pull request URLs, or "cmd: <read command>", separated by ";" or ",".
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=src/common.sh
. "$HERE/src/common.sh"
# shellcheck source=src/state.sh
. "$HERE/src/state.sh"
# the storage epoch fence: act on nothing in a storage this release does not know (src/epoch.sh)
epoch_guard

USAGE="monitor.sh check|sweep|until|targets|finding raise|finding clear|report-now|findings|stop|restart|close [--repo DIR] [--monitor M] ..."
cmd="${1:-}"
[ -n "$cmd" ] || usage "$USAGE"
shift
sub=""
if [ "$cmd" = finding ]; then sub="${1:-}"; shift || true; fi
repo="$(pwd)" mon="" limit=60 set_to="" id="" text="" reason="" final=0 count=0 yes=0 prepare=0 new_targets="" new_until=""
lanes=() prs=() cmds=()
while [ $# -gt 0 ]; do
    case "$1" in
        --repo) need_value "$1" $#; repo="$2"; shift 2 ;;
        --monitor) need_value "$1" $#; mon="$2"; shift 2 ;;
        --lane) need_value "$1" $#; lanes+=("$2"); shift 2 ;;
        --pr) need_value "$1" $#; prs+=("$2"); shift 2 ;;
        --cmd) need_value "$1" $#; cmds+=("$2"); shift 2 ;;
        --limit) need_value "$1" $#; limit="$2"; shift 2 ;;
        --set) need_value "$1" $#; set_to="$2"; shift 2 ;;
        --id) need_value "$1" $#; id="$2"; shift 2 ;;
        --text) need_value "$1" $#; text="$2"; shift 2 ;;
        --reason) need_value "$1" $#; reason="$2"; shift 2 ;;
        --final) final=1; shift ;;
        --count) count=1; shift ;;
        --yes) yes=1; shift ;;
        --prepare) prepare=1; shift ;;
        --targets) need_value "$1" $#; new_targets="$2"; shift 2 ;;
        --until) need_value "$1" $#; new_until="$2"; shift 2 ;;
        *) usage "$USAGE" ;;
    esac
done
require_tools jq yq git
case "$limit" in '' | *[!0-9]* | 0) die "--limit must be a number of seconds" 2 ;; esac
repo="$(cd "$repo" 2>/dev/null && pwd)" || die "no such directory: $repo" 2
dir="$(lane_dir "$repo")" || die "not a git repository: $repo" 2

lane_path() { # lane -> its file, open or closed, or nothing
    if [ -f "$dir/$1.yaml" ]; then printf '%s' "$dir/$1.yaml"
    elif [ -f "$dir/closed/$1.yaml" ]; then printf '%s' "$dir/closed/$1.yaml"; fi
}
mon_file() {
    [ -n "$mon" ] || usage "monitor.sh $cmd --monitor M [--repo DIR]"
    mf="$(lane_path "$mon")"
    [ -n "$mf" ] || die "NO LANE: $mon" 6
    [ "$(yq -r '.pattern // ""' "$mf")" = monitor ] || die "NOT A MONITOR: lane $mon is no monitor lane" 6
}

# targets_of LIST: one "kind<TAB>value" line per target (lane, pr, cmd)
targets_of() {
    local piece p
    printf '%s\n' "$1" | tr ';' '\n' | while IFS= read -r piece; do
        piece="$(printf '%s' "$piece" | sed 's/^[[:space:]]*//; s/[[:space:]]*$//')"
        [ -n "$piece" ] || continue
        case "$piece" in
            cmd:*) printf 'cmd\t%s\n' "$(printf '%s' "${piece#cmd:}" | sed 's/^[[:space:]]*//')" ;;
            *) for p in $(printf '%s' "$piece" | tr ',' ' '); do
                   case "$p" in http://* | https://*) printf 'pr\t%s\n' "$p" ;; *) printf 'lane\t%s\n' "$p" ;; esac
               done ;;
        esac
    done
}
mon_targets() { mon_file; targets_of "$(yq -r '.inputs.targets // ""' "$mf")"; }

# the facts cache entry of a pull request URL (this repository's by number, another's by URL)
cache_pr() {
    jq -c --arg u "$1" '($u | capture("github\\.com/(?<o>[^/]+/[^/]+)/pull/(?<k>[0-9]+)")) as $m
        | (if ($m.o | ascii_downcase) == ((.repo // "") | ascii_downcase) then (.prs // {})[$m.k] else (.foreign // {})[$u] end) // empty' \
        "$dir/gh-facts.json" 2>/dev/null
}
checks_line() { # PR json -> "name: result, ..."
    jq -r '[(.statusCheckRollup // [])[] | "\(.name // .context // "?"): \((.conclusion // "") | if . == "" then null else . end // .state // .status // "?")"]
        | if length == 0 then "none known" else join(", ") end' <<<"$1" 2>/dev/null
}

AGENTS="[]"
agents_load() {
    herdr_bin || return 0
    AGENTS="$(hx agent list 2>/dev/null | jq -c '[(.result.agents // [])[]? | {name: (.name // ""), status: (.agent_status // "?"), pane: (.pane_id // "")}]' 2>/dev/null)" || AGENTS="[]"
    [ -n "$AGENTS" ] || AGENTS="[]"
}

lane_block() { # lane
    local l="$1" f lj v a st pane
    f="$(lane_path "$l")"
    printf '== lane %s ==\n' "$l"
    [ -n "$f" ] || { printf 'no lane file (open or closed)\n\n'; return 0; }
    lj="$(read_json "$f" 2>/dev/null)" || { printf 'lane file unreadable: %s\n\n' "$f"; return 0; }
    v="$(jq -c --arg l "$l" '[.[]? | select(.lane == $l)][0] // {}' "$dir/view.json" 2>/dev/null)" || v="{}"
    [ -n "$v" ] || v="{}"
    jq -r --argjson v "$v" --argjson ag "$AGENTS" '
        "pattern: \(.pattern // "?")  state: \(.state // "?") since \(.state_since // "?"): \(.state_reason // "")",
        "nodes: " + ([. as $l | (.graph // {}) | keys_unsorted[] | . as $n
            | "\($n) \($l.nodes[$n].status // "waiting")\(if ($l.nodes[$n].result // "") != "" then "/" + $l.nodes[$n].result else "" end)\(if ($l.nodes[$n].agent // "") != "" then " (" + $l.nodes[$n].agent + ")" else "" end)"] | join(", ")),
        # who works now: a running gate, a working agent, else nobody
        ([($v.nodes // [])[] | select(.status == "running")] as $run
         | [$run[] | select(.gate != null and ((.gate.finished // false) | not)) | "gate \(.node) (\(.progress // "running"))"]
           + [$run[] | (.agent // "") as $a | select($a != "") | ([$ag[] | select(.name == $a)][0].status // .live // "?") as $s
              | select($s == "working") | "agent \($a) (\(.node))"]
         | "works now: " + (if length == 0 then "nobody" else join("; ") end)),
        ([($v.nodes // [])[] | select((.progress // "") != "") | "\(.node): \(.progress)"] | if length > 0 then "progress: " + join("; ") else empty end),
        "history:", ((.history // [])[-5:][] | "  " + .),
        "panel: \($v.section // "?")" + (if ($v.question // "") != "" then " · asks: \($v.question)" else "" end)
            + (if ($v.stuck // "") != "" then " · stuck: \($v.stuck)" else "" end),
        (($v.attention // [])[] | "  ! " + .)' <<<"$lj"
    printf 'why: %s\n' "$(bash "$HERE/engine.sh" why --lane "$l" --repo "$repo" 2>&1 | tr '\n' ' ')"
    # each agent of the lane: its Herdr status and its last pane lines
    while IFS= read -r a; do
        [ -n "$a" ] || continue
        st="$(jq -r --arg a "$a" '[.[] | select(.name == $a)][0].status // "not in herdr agent list"' <<<"$AGENTS")"
        pane="$(jq -r --arg a "$a" '[.[] | select(.name == $a)][0].pane // ""' <<<"$AGENTS")"
        printf 'agent %s: %s%s\n' "$a" "$st" "${pane:+ (pane $pane)}"
        [ -z "$pane" ] || hx pane read "$pane" --source recent --lines 6 2>/dev/null | sed 's/^/  | /'
    done < <(jq -r '[(.nodes // {})[] | .agent // empty | select(. != "")] | unique[]' <<<"$lj")
    if [ -n "$(jq -r '.facts.pr.url // .pr // ""' <<<"$lj")" ]; then pr_line "$(jq -r '.facts.pr.url // .pr' <<<"$lj")" "$(jq -c '.facts.pr // {}' <<<"$lj")"; fi
    printf '\n'
}
pr_line() { # url [lane facts json]
    local c
    c="$(cache_pr "$1")"
    [ -n "$c" ] || c="${2:-}"
    [ -n "$c" ] && [ "$c" != "{}" ] || { printf 'pr %s: no facts cached\n' "$1"; return 0; }
    printf 'pr %s: %s%s mergeable %s; checks: %s\n' "$1" "$(jq -r '.state // "?"' <<<"$c")" \
        "$(jq -r 'if .isDraft == true then " draft" else "" end' <<<"$c")" "$(jq -r '.mergeable // "?"' <<<"$c")" "$(checks_line "$c")"
}

do_check() {
    local k v
    agents_load
    while IFS=$'\t' read -r k v; do
        case "$k" in
            lane) lane_block "$v" ;;
            pr) printf '== pr %s ==\n' "$v"; pr_line "$v"; printf '\n' ;;
            cmd) printf '== cmd %s ==\n' "$v"; bash -c "$v" 2>&1 | tail -n 20 | sed 's/^/  | /'; printf '\n' ;;
        esac
    done < <(
        [ -z "$mon" ] || mon_targets
        for v in ${lanes[@]+"${lanes[@]}"}; do printf 'lane\t%s\n' "$v"; done
        for v in ${prs[@]+"${prs[@]}"}; do printf 'pr\t%s\n' "$v"; done
        for v in ${cmds[@]+"${cmds[@]}"}; do printf 'cmd\t%s\n' "$v"; done)
}

# run_limited SECONDS FUNCTION: the function in the background, stopped (with its children) at the limit
run_limited() {
    local lim="$1" fn="$2" pid w rc
    "$fn" &
    pid=$!
    # the marker is written before the kill: written after it, the caller (woken by the kill) could
    # stop this watchdog between the two, and a run stopped at its limit looked like one that ended
    ( sleep "$lim" & s=$!; trap 'kill "$s" 2>/dev/null; exit 0' TERM; wait "$s"
      : >"$TMPF"; pkill -TERM -P "$pid" 2>/dev/null; kill -TERM "$pid" 2>/dev/null ) &
    w=$!
    wait "$pid"; rc=$?
    kill -TERM "$w" 2>/dev/null; wait "$w" 2>/dev/null
    return "$rc"
}

until_cond() { # target -> its condition
    local u="$1" t="$2" def="merged-or-closed" piece k c
    case "$u" in '' | none) printf '%s' "$def"; return ;; esac
    while IFS= read -r piece; do
        piece="$(printf '%s' "$piece" | sed 's/^[[:space:]]*//; s/[[:space:]]*$//')"
        [ -n "$piece" ] || continue
        case "$piece" in
            *=*) k="${piece%%=*}" c="${piece#*=}"
                 k="$(printf '%s' "$k" | sed 's/[[:space:]]*$//')"
                 [ "$k" != "$t" ] || { printf '%s' "$(printf '%s' "$c" | sed 's/^[[:space:]]*//')"; return; } ;;
            *) def="$piece" ;;
        esac
    done < <(printf '%s\n' "$u" | tr ';' '\n')
    printf '%s' "$def"
}

do_until() {
    local u k v c f lj st prs node all=0 any=0 ev met
    mon_file
    u="$(yq -r '.inputs.until // ""' "$mf")"
    while IFS=$'\t' read -r k v; do
        [ -n "$k" ] || continue
        any=1 met=0 ev=""
        c="$(until_cond "$u" "$v")"
        case "$c" in
            time\ *)
                if jq -en --arg t "${c#time }" 'now >= ($t | fromdate)' >/dev/null 2>&1; then met=1 ev="it is past ${c#time }"; else ev="not yet ${c#time }"; fi ;;
            *)
                case "$k" in
                    lane)
                        f="$(lane_path "$v")"
                        if [ -z "$f" ]; then ev="no lane file"
                        else
                            lj="$(read_json "$f" 2>/dev/null)" || lj="{}"
                            st="$(jq -r '.state // ""' <<<"$lj")" prs="$(jq -r '.facts.pr.state // ""' <<<"$lj")"
                            case "$f" in */closed/*) st=closed ;; esac
                            ev="state $st${prs:+, PR $prs}"
                            case "$c" in
                                merged) { [ "$prs" = MERGED ] || [ "$st" = merged ]; } && met=1 ;;
                                closed) { [ "$st" = closed ] || [ "$prs" = CLOSED ]; } && met=1 ;;
                                merged-or-closed) case "$st:$prs" in merged:* | done:* | closed:* | *:MERGED | *:CLOSED) met=1 ;; esac ;;
                                node\ *\ passed)
                                    node="${c#node }" node="${node% passed}"
                                    jq -e --arg n "$node" '(.nodes[$n].status // "") == "skipped" or ((.nodes[$n].status // "") == "done" and (.nodes[$n].result // "") == "pass")' >/dev/null <<<"$lj" && met=1
                                    ev="$ev, node $node $(jq -r --arg n "$node" '"\(.nodes[$n].status // "absent")/\(.nodes[$n].result // "")"' <<<"$lj")" ;;
                                *) ev="unknown condition" ;;
                            esac
                        fi ;;
                    pr)
                        prs="$(cache_pr "$v" | jq -r '.state // ""' 2>/dev/null)"
                        ev="PR ${prs:-facts not cached}"
                        case "$c:$prs" in merged:MERGED | closed:CLOSED | merged-or-closed:MERGED | merged-or-closed:CLOSED) met=1 ;; esac ;;
                    cmd) ev="a cmd target ends only by time" ;;
                esac ;;
        esac
        if [ "$met" -eq 1 ]; then printf 'MET %s %s: %s\n' "$v" "$c" "$ev"; else printf 'OPEN %s %s: %s\n' "$v" "$c" "$ev"; all=1; fi
    done < <(mon_targets)
    [ "$any" -eq 1 ] && [ "$all" -eq 0 ]
}

do_sweep() {
    local watched="" k v
    if [ -n "$mon" ]; then
        watched=" $mon "
        while IFS=$'\t' read -r k v; do [ "$k" != lane ] || watched="$watched$v "; done < <(mon_targets)
    fi
    [ -f "$dir/view.json" ] || { printf 'SWEEP no view.json yet (no tick has run)\n'; return 0; }
    jq -r --arg w "$watched" '[.[]? | select((.status // "open") == "open" and ((.section // "") | IN("done", "closed") | not))] as $open
        | [$open[] | .lane as $n | select(($w | contains(" \($n) ")) | not)
            | ([(.attention // [])[] | select(test("stopped without a RESULT line|is gone|gate process|no gate output|needs manual intervention"))]
               + (if (.stuck // "") != "" then ["stuck: \(.stuck)"] else [] end)) as $s
            | select(($s | length) > 0) | "OUTSIDE \(.lane) (\(.section // "?")): \($s | join("; "))"] as $hits
        | if ($hits | length) == 0 then "SWEEP clean (\($open | length) open lanes)" else $hits[] end' "$dir/view.json"
}

findings_file() { printf '%s' "$dir/reports/$mon-findings.md"; }
finding_append() { # line
    local ff
    ff="$(findings_file)"
    mkdir -p "$dir/reports"
    [ -f "$ff" ] || printf '# Findings of monitor lane %s\n\nAppend-only. Each finding: symptom | evidence | suspected step. A fix lane may take this file as its brief.\n\n' "$mon" >"$ff"
    printf '%s\n' "$1" >>"$ff"
}

do_finding() {
    local out q
    mon_file
    case "$id" in '' | *[!A-Za-z0-9_-]*) die "--id must be a short id (letters, digits, - or _)" 2 ;; esac
    case "$sub" in
    raise)
        [ -n "$text" ] || usage "monitor.sh finding raise --monitor M --id ID --text TEXT"
        out="$(bash "$HERE/lane.sh" ask --repo "$repo" --lane "$mon" --kind finding --source "$id" \
            --title "finding $id" --text "Finding $id (monitor $mon): $text" 2>&1)" || die "$out" 6
        q="$(sed -n 's/^QUESTION \([0-9]*\).*/\1/p' <<<"$out" | head -1)"
        case "$out" in *"already raised"*) printf 'ALREADY %s question %s\n' "$id" "$q"; return 0 ;; esac
        finding_append "- $(now) RAISED $id (question $q): $(printf '%s' "$text" | tr '\n' ' ')"
        printf 'RAISED %s question %s %s\n' "$id" "$q" "$(findings_file)" ;;
    clear)
        [ -n "$reason" ] || usage "monitor.sh finding clear --monitor M --id ID --reason WHY"
        q="$(read_json "$mf" | jq -r --arg s "$id" '[(.questions // [])[] | select(.kind == "finding" and .source == $s and .answer == null) | .id][0] // ""')"
        [ -n "$q" ] || die "NOT OPEN: finding $id has no open question in lane $mon" 6
        out="$(bash "$HERE/lane.sh" withdraw --repo "$repo" --lane "$mon" --id "$q" --reason "cleared by the monitor: $reason" 2>&1)" || die "$out" 6
        finding_append "- $(now) CLEARED $id (question $q): $(printf '%s' "$reason" | tr '\n' ' ')"
        printf 'CLEARED %s question %s\n' "$id" "$q" ;;
    *) usage "monitor.sh finding raise|clear --monitor M --id ID ..." ;;
    esac
}

do_report_now() {
    local lj node agent run pane tf out note rc
    mon_file
    lj="$(read_json "$mf")"
    # a DONE lane: report now restarts it; the new run's first check is the report
    if [ "$final" -eq 0 ] && [ "$(jq -r '.state // ""' <<<"$lj")" = "done" ]; then
        do_restart "report asked now (monitor.sh report-now)"
        return $?
    fi
    node="$(jq -r '. as $l | [(.graph // {}) | to_entries[] | select(.value.agent == "monitor" and ($l.nodes[.key].status // "") == "running") | .key][0] // ""' <<<"$lj")"
    [ -n "$node" ] || die "NOT WATCHING: lane $mon has no running monitor node" 6
    agent="$(jq -r --arg n "$node" '.nodes[$n].agent // ""' <<<"$lj")" run="$(jq -r --arg n "$node" '.nodes[$n].run // ""' <<<"$lj")"
    [ -n "$agent" ] || die "NO AGENT: node $node of lane $mon has no agent" 6
    note="final report asked $node run $run"
    if [ "$final" -eq 1 ] && jq -e --arg t "$note" 'any((.notes // [])[]; .text == $t)' >/dev/null <<<"$lj"; then
        printf 'ALREADY %s\n' "$note"; return 0
    fi
    agents_load
    pane="$(jq -r --arg a "$agent" '[.[] | select(.name == $a)][0].pane // ""' <<<"$AGENTS")"
    [ -n "$pane" ] || die "NO AGENT: $agent is not in herdr agent list" 6
    mkdir -p "$dir/reports"
    tf="$dir/reports/$mon-report-now-$(date +%s).txt"
    if [ "$final" -eq 1 ] && [ "$(jq -r '.stop // null' <<<"$lj")" != null ]; then
        # the user's STOP: sent at once, also while the agent works (it watches)
        { printf 'The user stopped this monitor. Its targets now:\n'; do_until 2>/dev/null
          printf '\nWrite your final report to your output file now: what happened to each target. Then end as your brief says: report.sh, then the RESULT line.\n'; } >"$tf"
        out="$(bash "$HERE/brief.sh" send --agent "$agent" --pane "$pane" --file "$tf" --steer 2>&1)"; rc=$?
    elif [ "$final" -eq 1 ]; then
        { printf 'Every target of this monitor lane met its until:\n'; do_until 2>/dev/null
          printf '\nWrite your final report to your output file now: what happened to each target. Then end as your brief says: report.sh, then the RESULT line.\n'; } >"$tf"
        out="$(bash "$HERE/brief.sh" send --agent "$agent" --pane "$pane" --file "$tf" 2>&1)"; rc=$?
    else
        printf 'Report now: run one check at once (monitor.sh check), write it to your output file, then go on watching.\n' >"$tf"
        out="$(bash "$HERE/brief.sh" send --agent "$agent" --pane "$pane" --file "$tf" --steer 2>&1)"; rc=$?
    fi
    [ "$rc" -eq 0 ] || die "NOT SENT to $agent: $(head -1 <<<"$out")" 1
    if [ "$final" -eq 1 ]; then bash "$HERE/lane.sh" note --repo "$repo" --lane "$mon" --node "$node" --text "$note" >/dev/null 2>&1
    else bash "$HERE/lane.sh" note --repo "$repo" --lane "$mon" --node "$node" --text "report asked now" >/dev/null 2>&1; fi
    printf 'ASKED %s %s\n' "$agent" "$([ "$final" -eq 1 ] && echo "for the final report" || echo "for a report now")"
}

# findings_open: the ids the findings file raised and did not clear since (one number)
findings_open() {
    local ff
    ff="$(findings_file)"
    [ -f "$ff" ] || { printf '0\n'; return 0; }
    awk '$1 == "-" && ($3 == "RAISED" || $3 == "CLEARED") { last[$4] = $3 }
         END { n = 0; for (k in last) if (last[k] == "RAISED") n++; print n }' "$ff"
}

# tick_lane: one engine tick for the monitor lane, as a user's write requests it
tick_lane() { env -u HERDR_GRAPH_IN_TICK bash "$HERE/engine.sh" tick --lane "$mon" --repo "$repo" --no-gh --wait >/dev/null 2>&1 || true; }

# do_restart WHY: a DONE lane back to MONITORING in one locked update (lane.sh restart), then a tick
do_restart() {
    local out
    out="$(HERDR_GRAPH_IN_TICK=1 bash "$HERE/lane.sh" restart --repo "$repo" --lane "$mon" --reason "$1" \
        ${new_targets:+--targets "$new_targets"} ${new_until:+--until "$new_until"} 2>&1)" || die "$out" 6
    printf '%s\n' "$out"
    if do_until >/dev/null 2>&1; then
        printf 'UNTIL MET: every target of %s still meets its until; the monitor reports once and is DONE again; give --targets or --until\n' "$mon"
    fi
    tick_lane
}

# monitor_node LANE-JSON: the monitor node of the lane (the first agent: monitor node)
monitor_node() { jq -r '[(.graph // {}) | to_entries[] | select(.value.agent == "monitor") | .key][0] // ""' <<<"$1"; }

# write_final_report BY: the final report this script writes when the agent wrote none: the check
# output and a copy of the findings file. Prints its path
write_final_report() {
    local rf ff
    mkdir -p "$dir/reports"
    rf="$dir/reports/$mon-final-$1-$(date +%s).md"
    ff="$(findings_file)"
    { printf '# Final report of monitor lane %s\n\nfinal report written by monitor.sh %s: the agent wrote none.\n\n## Check\n\n```\n' "$mon" "$1"
      bash "$HERE/monitor.sh" check --repo "$repo" --monitor "$mon" --limit 20 2>&1 | tail -n 200
      printf '```\n\n## Findings\n\n'
      if [ -f "$ff" ]; then cat "$ff"; else printf 'none\n'; fi; } >"$rf"
    printf '%s' "$rf"
}

do_stop() {
    local lj node agent st out rf qn live=0
    mon_file
    lj="$(read_json "$mf")"
    st="$(jq -r '.state // ""' <<<"$lj")"
    [ "$st" = monitoring ] || die "NOT WATCHING: lane $mon is $st, not monitoring" 6
    out="$(HERDR_GRAPH_IN_TICK=1 bash "$HERE/lane.sh" set --repo "$repo" --lane "$mon" --key stop --value "" 2>&1)" || die "$out" 6
    lj="$(read_json "$mf")"
    node="$(monitor_node "$lj")"
    agent="$(jq -r --arg n "$node" 'if (.nodes[$n].status // "") == "running" then .nodes[$n].agent // "" else "" end' <<<"$lj")"
    if [ -n "$agent" ]; then
        agents_load
        [ -z "$(jq -r --arg a "$agent" '[.[] | select(.name == $a)][0].pane // ""' <<<"$AGENTS")" ] || live=1
    fi
    if [ "$live" -eq 1 ]; then
        final=1
        out="$(do_report_now 2>&1)" || printf 'WARNING: the final report prompt failed: %s\n' "$(head -1 <<<"$out")" >&2
    else
        # no live agent: this script writes the final report and records the node pass
        rf="$(write_final_report stop)"
        [ -z "$node" ] || HERDR_GRAPH_IN_TICK=1 bash "$HERE/lane.sh" node --repo "$repo" --lane "$mon" --node "$node" --status "done" --result pass --ref "$rf" >/dev/null 2>&1 ||
            die "NOT RECORDED: the final report $rf of lane $mon" 1
    fi
    # the questions that stay: every open user question but a stuck one (withdrawn at DONE)
    qn="$(jq -r "$STATE_JQ"' [open_user_qs[] | select((.kind // "") != "stuck")] | length' <<<"$lj")"
    printf 'STOPPED %s (%s open questions stay under NEEDS YOU)\n' "$mon" "$qn"
    tick_lane
}

do_close() {
    local lj st node ref out
    mon_file
    [ "$yes" -eq 1 ] || die "NOT CLOSED: closing monitor lane $mon needs the user's yes: monitor.sh close --monitor $mon --yes" 6
    case "$mf" in */closed/*) die "NOT OPEN: lane $mon is closed already" 6 ;; esac
    lj="$(read_json "$mf")"
    st="$(jq -r '.state // ""' <<<"$lj")"
    if [ "$st" = monitoring ] && [ "$prepare" -eq 0 ]; then
        # engine.sh close prepares it (--prepare), after its checks, and restarts it when it refuses
        :
    elif [ "$st" = monitoring ]; then
        node="$(monitor_node "$lj")"
        ref="$(jq -r --arg n "$node" 'if (.nodes[$n].status // "") == "done" then .nodes[$n].ref // "" else "" end' <<<"$lj")"
        [ -n "$ref" ] && [ -f "$ref" ] || ref="$(write_final_report close)"
        out="$(HERDR_GRAPH_IN_TICK=1 bash "$HERE/lane.sh" stop-close --repo "$repo" --lane "$mon" --ref "$ref" 2>&1)" || die "$out" 6
        printf '%s\n' "$out"
    elif [ "$st" != "done" ]; then
        die "NOT CLOSED: lane $mon is $st; a monitor lane closes from monitoring or done" 6
    fi
    [ "$prepare" -eq 0 ] || return 0
    env -u HERDR_GRAPH_IN_TICK bash "$HERE/engine.sh" close --repo "$repo" --lane "$mon" --yes
}

case "$cmd" in
check)
    [ -n "$mon" ] || [ "${#lanes[@]}" -gt 0 ] || [ "${#prs[@]}" -gt 0 ] || [ "${#cmds[@]}" -gt 0 ] ||
        usage "monitor.sh check [--monitor M] [--lane L]... [--pr URL]... [--cmd CMD]... [--limit SEC] [--repo DIR]"
    [ -z "$mon" ] || mon_file
    TMPF="$(mktemp "${TMPDIR:-/tmp}/monitor-check.XXXXXX")" || die "no temporary file"
    rm -f "$TMPF"
    run_limited "$limit" do_check
    if [ -e "$TMPF" ]; then
        rm -f "$TMPF"
        printf 'TIMEOUT: monitor.sh check stopped after %ss; the last block above may be cut\n' "$limit"
        exit 124
    fi ;;
sweep) do_sweep ;;
until)
    if [ -n "$set_to" ]; then
        mon_file
        if [ "$(yq -r '.state // ""' "$mf")" = "done" ]; then new_until="$set_to" new_targets=""; do_restart "until = $set_to (monitor.sh until --set)"; printf 'UNTIL %s %s\n' "$mon" "$set_to"; exit $?; fi
        bash "$HERE/lane.sh" set --repo "$repo" --lane "$mon" --key until --value "$set_to"; exit $?
    fi
    do_until ;;
targets)
    mon_file
    if [ -n "$set_to" ]; then
        if [ "$(yq -r '.state // ""' "$mf")" = "done" ]; then new_targets="$set_to" new_until=""; do_restart "targets = $set_to (monitor.sh targets --set)"; exit $?; fi
        bash "$HERE/lane.sh" set --repo "$repo" --lane "$mon" --key targets --value "$set_to"; exit $?
    fi
    mon_targets | sed 's/\t/ /' ;;
findings)
    mon_file
    [ "$count" -eq 1 ] || usage "monitor.sh findings --monitor M --count [--repo DIR]"
    findings_open ;;
stop) do_stop ;;
restart) mon_file; do_restart "restarted by the user (monitor.sh restart)" ;;
close) do_close ;;
finding) do_finding ;;
report-now) do_report_now ;;
*) usage "$USAGE" ;;
esac
