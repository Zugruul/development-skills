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
#   monitor.sh until --monitor M
#       per target MET or OPEN with its condition; exit 0 when every target met its until, else 1.
#       until input: one COND for all, or TARGET=COND pairs separated by ";". COND: merged, closed,
#       merged-or-closed (the default; a done lane counts), "node NAME passed", "time ISO-8601".
#   monitor.sh targets --monitor M [--set LIST]
#       the watched set, one line each (lane, pr or cmd); --set replaces it (lane.sh set --key targets)
#   monitor.sh finding raise --monitor M --id ID --text TEXT
#       one finding, raised once (lane.sh ask --kind finding --source ID: NEEDS YOU) and appended to
#       the findings file <lane folder>/reports/M-findings.md, which a fix lane can take as its brief
#   monitor.sh finding clear --monitor M --id ID --reason WHY
#       the monitor withdraws its own finding (it no longer holds), with the reason, in both places
#   monitor.sh report-now --monitor M [--final]
#       asks M's agent for a report at once (brief.sh send --steer); --final: for its final report
#       (the engine, once every target met its until; once per run, never while the agent works)
# targets: lane names, pull request URLs, or "cmd: <read command>", separated by ";" or ",".
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=src/common.sh
. "$HERE/src/common.sh"
# the storage epoch fence: act on nothing in a storage this release does not know (src/epoch.sh)
epoch_guard

USAGE="monitor.sh check|sweep|until|targets|finding raise|finding clear|report-now [--repo DIR] [--monitor M] ..."
cmd="${1:-}"
[ -n "$cmd" ] || usage "$USAGE"
shift
sub=""
if [ "$cmd" = finding ]; then sub="${1:-}"; shift || true; fi
repo="$(pwd)" mon="" limit=60 set_to="" id="" text="" reason="" final=0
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
    command -v herdr >/dev/null 2>&1 || return 0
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
    if [ "$final" -eq 1 ]; then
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
until) do_until ;;
targets)
    mon_file
    if [ -n "$set_to" ]; then bash "$HERE/lane.sh" set --repo "$repo" --lane "$mon" --key targets --value "$set_to"; exit $?; fi
    mon_targets | sed 's/\t/ /' ;;
finding) do_finding ;;
report-now) do_report_now ;;
*) usage "$USAGE" ;;
esac
