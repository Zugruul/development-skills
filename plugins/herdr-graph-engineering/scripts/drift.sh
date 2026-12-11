#!/usr/bin/env bash
# shellcheck source-path=SCRIPTDIR
# drift.sh -- where the lane files and the live agents disagree, and the lane.sh command that fixes it.
# Usage: drift.sh [--repo DIR]... [--quiet] [--max-age S] [--gate-stall M]
# Why a script: a lane file changes only when the orchestrator records a node, and it records only
# what it is listening to; an agent that finished, asked or went away outside that leaves its lane
# stale. This reads the facts and says what to record; it never writes a lane file.
#
# 1. For every node recorded running whose agent Herdr shows idle or done, read the agent's
#    claim, in this order (src/result.sh): its hook's claim (scripts/hook.sh; the screen is then
#    not read), its result file <output>.result.json of this run (a printed RESULT line with another
#    word wins over it: source "screen (the result file said X)"), then its screen (herdr agent
#    read --source recent-unwrapped, so a long line is not wrapped), where only a line that is
#    `NODE <node> RESULT: pass|changes|fail|question|blocked|skipped <ref>` or `NODE <node> STEP: <name> <result> <ref>`
#    counts, never a quote or an example; with none in its last turn, a turn (or final message)
#    that ends asking in plain text (a `NEED <WHAT>:` line, a last line ending in "?";
#    askof in src/result.sh) is a question with the asked text. The reads are cached per repository in
#    <lane folder>/live.json ({"fetched": epoch seconds, "agents": {name: {status, seq, run,
#    kind, result, ref, line, source, seen_at}}}), which status.sh uses without
#    reading screens. A question line with a newer prompt under it counts no more. An
#    agent whose status line shows background work (shells, background terminals; its visible
#    screen is read for this) is not stopped: see judge_busy below. Each line ends with
#    "# source: ..." naming where the claim is from.
# 2. Print every mismatch status.sh then derives, one line each:
#      DRIFT <lane>/<node> <what>: <detail> | <suggested command>
#    what: question, finished pass|changes|fail|blocked|skipped (verify before recording; never record pass on the
#    agent's word; a claim that does not hold: lane.sh reject), step-fail, step-question,
#    agent-failed (the agent's own error), blocked, gone, stopped (idle without a RESULT line);
#    for a gate node, from
#    its heartbeat (src/gatefile.sh): gate-unrecorded (EXIT printed, never recorded: gate.sh
#    --collect), gate-lost (its process is gone without an EXIT line), gate-stalled (no output
#    for --gate-stall M minutes, default HERDR_GRAPH_GATE_STALL or 10, while its process tree
#    uses no CPU: a pager, a prompt?); and
#    or NO DRIFT.
#    A stopped of an agent whose screen shows background work is no mismatch yet (a finished
#    pass|changes|fail is one all the same: its RESULT line is said, so it is recorded) (judge_busy below; a "busy" ends after HERDR_GRAPH_BUSY_HOLD seconds,
#    default 600, of clear reads, or with the agent's next turn). Printed instead:
#      WORKING <lane>/<node> <agent>: working: background shell
#    and, for a stuck lane (status.sh):  STUCK <lane>: stuck: N rounds; last cause: ...
#   --quiet      refresh the cache, print nothing (the graph panel, in the background)
#   --max-age S  leave a repository whose cache is younger than S seconds (default 0: always read)
# Without --repo: the repositories status.sh reads (lane_repos in src/common.sh). Never fails its caller: without herdr nothing
# is read; while another drift.sh holds a repository's lock its cache stays as it was.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=src/common.sh
. "$HERE/src/common.sh"
# shellcheck source=src/copies.sh
. "$HERE/src/copies.sh"
# started from another copy of the plugin: run the copy the loop runs (src/copies.sh)
copy_handover drift.sh "$@"
# shellcheck source=src/result.sh
. "$HERE/src/result.sh"
# shellcheck source=src/gatefile.sh
. "$HERE/src/gatefile.sh"
# the storage epoch fence: act on nothing in a storage this release does not know (src/epoch.sh)
epoch_guard

USAGE="drift.sh [--repo DIR]... [--quiet] [--max-age S] [--gate-stall M]"
args=() quiet=0 max_age=0
while [ $# -gt 0 ]; do
    case "$1" in
        --repo) need_value "$1" $#; args+=(--repo "$2"); shift 2 ;;
        --quiet) quiet=1; shift ;;
        --max-age) need_value "$1" $#; max_age="$2"; shift 2 ;;
        --gate-stall) need_value "$1" $#; export HERDR_GRAPH_GATE_STALL="$2"; shift 2 ;;
        *) usage "$USAGE" ;;
    esac
done
require_tools jq yq git

# On the panel path (HERDR_GRAPH_PANEL) the view is view.json as it is (status.sh --cached): no tick
# is run or requested there; the loop keeps view.json current. An event (HERDR_GRAPH_EVENT alone:
# notify.sh, signal.sh) reads a current view: its events follow the agents' live state.
cached=()
[ -z "${HERDR_GRAPH_PANEL:-}" ] || cached=(--cached)
view() { bash "$HERE/status.sh" --json --no-gh ${cached[@]+"${cached[@]}"} ${args[@]+"${args[@]}"} 2>/dev/null || echo '[]'; }

# The text of `herdr agent read`: plain text, or the text field of a JSON answer.
screen_of() { # agent [source] [lines]
    local out
    out="$(hx agent read "$1" --source "${2:-recent-unwrapped}" --lines "${3:-120}" 2>/dev/null)" || return 0
    if jq -e 'type == "object"' >/dev/null 2>&1 <<<"$out"; then
        jq -r '((.result | objects) // {}) as $r | [$r.text, $r.content, $r.output] | map(strings) | .[0] // ""' <<<"$out"
    else
        printf '%s\n' "$out"
    fi
}

# What a settled agent finished with, in this order: its hook's claim (status.sh reads that
# itself, so the screen is not touched), its result file, then a strict screen line.
refresh() { # repo root, lane folder, its running nodes whose agents are idle or done (JSON)
    local d="$2" lock cache now fetched entries name node status seq run output hook found source lane words printed old
    lock="$d/live.lock" cache="$d/live.json"
    now="$(date +%s)"
    if [ "$max_age" -gt 0 ] && [ -f "$cache" ]; then
        fetched="$(jq -r '.fetched // 0' "$cache" 2>/dev/null)" || fetched=0
        [ $((now - ${fetched:-0})) -ge "$max_age" ] || return 0
    fi
    # one reader per repository at a time; a lock left by a reader that died is taken after a minute
    if ! lock_mkdir "$lock"; then
        [ -n "$(find "$lock" -maxdepth 0 -mmin +1 2>/dev/null)" ] || return 0
        rm -rf "$lock" && lock_mkdir "$lock" || return 0
    fi
    entries="{}"
    # a unit separator, not a tab: read would merge the tabs around an empty field
    while IFS=$'\x1f' read -r name node status seq run output hook lane; do
        [ -n "$name" ] || continue
        case "$hook" in '' | none | permission) ;; *) continue ;; esac
        found="$(file_claim "$node" "$run" "$output")" source=result-file
        # a result file with a word the node's role does not allow (a reviewer's fail, where its
        # brief says pass|changes|question) is not the node's result: the printed line is read instead
        if [ -n "$found" ]; then
            words="$(role_words "$(NODE="$node" yq -r '.graph[strenv(NODE)].agent // ""' "$d/$lane.yaml" 2>/dev/null)")"
            [ -z "$words" ] || case "|$words|" in *"|$(jq -r '.result // ""' <<<"$found")|"*) ;; *) found="" ;; esac
        fi
        # the printed RESULT line and the result file must agree: where they differ (a reviewer that
        # printed changes and wrote fail), the printed line is the node's result, and the source says so
        if [ -n "$found" ] && [ "$hook" != none ] && [ "$(jq -r .kind <<<"$found")" = result ]; then
            printed="$(screen_claim "$node" "$(screen_of "$name")")"
            if [ "$(jq -r .kind <<<"$printed")" = result ] && [ "$(jq -r .result <<<"$printed")" != "$(jq -r .result <<<"$found")" ]; then
                source="screen (the result file said $(jq -r .result <<<"$found"))" found="$printed"
            fi
        fi
        if [ -z "$found" ]; then
            if [ "$hook" = none ]; then
                found='{"kind":"none","result":"","ref":"","name":"","line":""}' source=stop-hook
            else
                found="$(screen_claim "$node" "$(screen_of "$name")")" source=screen
            fi
        fi
        entries="$(jq -c --arg n "$name" --arg s "$status" --argjson q "$seq" --argjson f "$found" --arg src "$source" --arg run "$run" --arg at "$(now)" \
            '. + {($n): ($f + {status: $s, seq: $q, run: $run, source: $src, seen_at: $at})}' <<<"$entries")"
    done < <(jq -r '.[] | [.agent, .node, .live, (.seq | tojson), .run, .output, (.claim.kind // ""), (.lane // "")] | map(gsub("[\u001f\n]"; " ")) | join("\u001f")' <<<"$3")
    # the view can change only when a claim is there now or was there at the last read (builtins)
    old=""
    { read -r old <"$cache"; } 2>/dev/null
    case "$entries/$old" in "{}/" | "{}/"*'"agents":{}}') ;; *) LIVE_CHANGED=1 ;; esac
    jq -cn --argjson t "$now" --argjson a "$entries" '{fetched: $t, agents: $a}' >"$cache.tmp" && mv "$cache.tmp" "$cache"
    lock_rmdir "$lock"
    return 0
}

# The one judge of "finished or stopped, but work of its own still runs in the background": every
# finished-* and stopped mismatch of a settled agent, whatever its claim came from. status.sh drops the stopped
# ones whose verdict in <lane folder>/busy.json is busy (a RESULT line is never dropped), so the events, the panel, resume.sh and this script
# agree. Verdicts are by agent state (status.sh's bgkey) and follow busy_verdict (src/result.sh).
# A reading that is not busy after a busy one is kept in <lane folder>/busy-miss-<agent>.txt.
judge_busy() { # lane folder, its finished nodes whose agents are idle or done (JSON)
    local file="$1/busy.json" hold="${HERDR_GRAPH_BUSY_HOLD:-600}" now old new="{}" name key prev screen reading hit
    now="${HERDR_GRAPH_CLOCK:-$(date +%s)}"
    old="$(jq -c 'objects' "$file" 2>/dev/null)" || old=""
    [ -n "$old" ] || old="{}"
    [ "$2" != "[]" ] || return 0
    judged=1
    while IFS=$'\x1f' read -r name key; do
        [ -n "$key" ] || continue
        prev="$(jq -c --arg k "$key" '.[$k] // empty' <<<"$old")"
        if [ -n "$prev" ] && [ "$max_age" -gt 0 ] && [ $((now - $(jq -r .at <<<"$prev"))) -lt "$max_age" ]; then
            hit="$prev"
        else
            screen="$(screen_of "$name" visible 40)"
            if [ -z "$screen" ]; then
                reading=unknown
            elif background_work "$(jq -r --arg n "$name" '[.result.agents[]? | select(.name == $n) | .agent][0] // ""' <<<"$AGENT_LIST")" "$screen"; then
                reading=busy
            else
                reading=clear
                if jq -e '.seen == true and .since == null' >/dev/null 2>&1 <<<"$prev"; then
                    printf '%s\n' "$screen" >"$1/busy-miss-${name//[^A-Za-z0-9._-]/_}.txt"
                fi
            fi
            hit="$(busy_verdict "$prev" "$reading" "$now" "$hold")"
        fi
        new="$(jq -c --arg k "$key" --argjson h "$hit" '.[$k] = $h' <<<"$new")"
    done < <(jq -r '.[] | [.agent, .bgkey] | map(gsub("[\u001f\n]"; " ")) | join("\u001f")' <<<"$2")
    # a verdict not looked at this time stays for as long as it could still hold
    jq -c --argjson new "$new" --argjson now "$now" --argjson h "$hold" 'with_entries(select($now - .value.at < $h)) + $new' <<<"$old" >"$file.$$" &&
        mv "$file.$$" "$file"
}

v="$(view)" judged=0 LIVE_CHANGED=0
if herdr_bin; then
    AGENT_LIST="$(hx agent list 2>/dev/null)" || AGENT_LIST='{}'
    while IFS="	" read -r root; do
        [ -n "$root" ] || continue
        d="$(lane_dir "$root" 2>/dev/null)" || continue
        [ -d "$d" ] || continue
        refresh "$root" "$d" "$(jq -c --arg r "$root" '[.[] | select(.root == $r and .section != "closed") | .lane as $l | .nodes[]
            | select(.status == "running" and .agent != "" and (.live == "idle" or .live == "done")) | . + {lane: $l}]' <<<"$v")"
    done < <(jq -r '[.[].root] | unique | .[]' <<<"$v")
    # read again only where a read can change: a cached read is view.json as it was, and a live cache
    # with no claim before or now changes nothing the view shows (one tick, not two, per event pass)
    [ ${#cached[@]} -gt 0 ] || [ "$LIVE_CHANGED" -eq 0 ] || v="$(view)"
    while IFS="	" read -r root; do
        [ -n "$root" ] || continue
        d="$(lane_dir "$root" 2>/dev/null)" || continue
        [ -d "$d" ] || continue
        judge_busy "$d" "$(jq -c --arg r "$root" '[.[] | select(.root == $r and .section != "closed") | .nodes[]
            | select(.bgkey != "" and (.live == "idle" or .live == "done"))]' <<<"$v")"
    done < <(jq -r '[.[].root] | unique | .[]' <<<"$v")
    # the last read rebuilds view.json with the busy verdicts (a stopped no one judged is not said);
    # with --quiet only that (the event path), and only when a verdict was judged; a cached read is unchanged
    [ ${#cached[@]} -gt 0 ] || { [ "$quiet" -eq 1 ] && [ "$judged" -eq 0 ]; } || v="$(view)"
fi
[ "$quiet" -eq 0 ] || exit 0

# shellcheck disable=SC2016  # $l, $n, $q and $c are jq variables
out="$(jq -r '
    def src: if (.source // "") != "" then "  # source: \(.source)" + (if (.rejected // 0) > 0 then ", after \(.rejected) rejected" else "" end) else "" end;
    def q: if test("^[A-Za-z0-9_./:@%+=,-]+$") then . else @sh end;
    .[] | select(.section != "closed") | . as $l | ("--repo \(.root | q) --lane \(.lane)") as $at
    | (.nodes[] | select(.drift != null) | . as $n | .drift as $d | "--node \($n.node)" as $at2
       | "DRIFT \($l.lane)/\($n.node) "
         + if $d.kind == "question" then
               "question: \($n.agent) asks: \($d.ask // $d.ref) | lane.sh ask \($at) \($at2) --text \("\($n.node) (\($n.agent)) asks: \($d.ask // $d.ref)" | q)"
           elif $d.kind == "pass" then
               "finished pass \($d.ref): verify it, then | lane.sh node \($at) \($at2) --status done --result pass --ref \($d.ref | q)"
           elif $d.kind == "fail" then
               "finished fail \($d.ref): verify it, then | lane.sh node \($at) \($at2) --status failed --result fail --ref \($d.ref | q)"
           elif $d.kind == "changes" then
               "finished changes \($d.ref): read the findings, then | lane.sh node \($at) \($at2) --status done --result changes --ref \($d.ref | q)"
           elif $d.kind == "result-blocked" then
               "finished blocked \($d.ref): read its reason (a client without a browser can run again with another kind), then | lane.sh node \($at) \($at2) --status skipped --by blocked --text REASON --ref \($d.ref | q)"
           elif $d.kind == "result-skipped" then
               "finished skipped \($d.ref): read its reason, then | lane.sh node \($at) \($at2) --status skipped --by agent --text REASON --ref \($d.ref | q)"
           elif $d.kind == "blocked" then
               "blocked: \($n.agent) " + (if ($d.ref // "") != "" then "waits for approval (\($d.ref))" else "waits on its screen" end)
               + " | herdr agent read \($n.agent) --source visible --lines 80, then lane.sh ask \($at) \($at2) --text QUESTION"
           elif $d.kind == "agent-failed" then
               "agent-failed: \($n.agent): \($d.ref) | herdr agent read \($n.agent) --source visible --lines 80, then tell the user"
           elif ($d.kind | startswith("step-")) then
               "\($d.kind): \($n.agent): \($d.ref) | verify it, then lane.sh step \($at) \($at2) --name \($d.name) --result \(if $d.result == "pass" then "pass" else "fail" end)"
               + (if $d.stepref != "" then " --ref \($d.stepref | q)" else "" end)
           elif $d.kind == "gate-unrecorded" then
               "gate-unrecorded: finished \($d.ref), never recorded | gate.sh --collect \($at) \($at2)"
           elif $d.kind == "gate-lost" then
               "gate-lost: gate process \($d.ref) is gone without an EXIT line | herdr pane read \($n.gate.pane) --source recent --lines 80, then gate.sh --collect \($at) \($at2) (reads its EXIT line), else lane.sh node \($at) \($at2) --status waiting (to run it again)"
           elif $d.kind == "gate-stalled" then
               "gate-stalled: no output for \($d.ref) | herdr pane read \($n.gate.pane) --source recent --lines 80 (a pager or a prompt?), then gate.sh --wait \($at) \($at2), or stop it"
           elif $d.kind == "gone" then
               "gone: agent \($n.agent) is gone | lane.sh node \($at) \($at2) --status waiting (to start it again), or ask the user"
           else
               "stopped: \($n.agent) is idle without a RESULT line | herdr agent read \($n.agent) --source visible --lines 80, then prompt it to finish or record what it did"
           end + ($d | src))' <<<"$v")"
if [ -n "$out" ]; then printf '%s\n' "$out"; else echo "NO DRIFT"; fi
jq -r '.[] | select(.section != "closed") | .lane as $l
    | (.nodes[] | select(.background) | "WORKING \($l)/\(.node) \(.agent): working: background shell"),
      (select(.stuck != "") | "STUCK \($l): \(.stuck)")' <<<"$v"
exit 0
