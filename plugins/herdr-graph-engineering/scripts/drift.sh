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
#    agent-failed (the agent's own error), blocked, gone, stopped (idle without a RESULT line),
#    refused (it stopped after the client's check refused an action: the user goes on with it, nobody prompts it);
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
#   --max-age S  an agent read in the same state (status, seq, run) less than S seconds ago is not
#                read again (default 0: always read; an agent whose state changed is always read)
# One tick per run: the screens are read first (view.json as it is, each agent's state from the
# agent list), then the tick runs (on the event path only for the repositories whose inputs changed since
# their view.json: event_tick below), then a read or busy verdict that changes the view rewrites
# view.json without a lane step (engine.sh view).
# Without --repo: the repositories status.sh reads (lane_repos in src/common.sh). Never fails its caller: without herdr nothing
# is read, and the run still ticks once (view.json follows the lane files); while another drift.sh holds a repository's lock its cache stays as it was.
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
# shellcheck source=src/tickskip.sh
. "$HERE/src/tickskip.sh"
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
# Every read is of the open lanes only (status.sh --open): no step here is about a closed lane, and a
# repository keeps hundreds of them.
cached=()
[ -z "${HERDR_GRAPH_PANEL:-}" ] || cached=(--cached)
view() { bash "$HERE/status.sh" --json --open --no-gh ${cached[@]+"${cached[@]}"} ${args[@]+"${args[@]}"} 2>/dev/null || echo '[]'; }

# What a settled agent finished with, in this order: its hook's claim (status.sh reads that
# itself, so the screen is not touched), its result file, then a strict screen line.
refresh() { # repo root, lane folder, its running nodes whose agents are idle or done (JSON)
    local d="$2" lock cache now fetched entries name node status seq run output hook found source lane words printed old
    local oldagents oldkeys oldn=0 young=0 keep="" kept=0 reads=0 key rf
    lock="$d/live.lock" cache="$d/live.json"
    now="$(date +%s)"
    # one reader per repository at a time; a lock left by a reader that died is taken after a minute
    if ! lock_mkdir "$lock"; then
        [ -n "$(find "$lock" -maxdepth 0 -mmin +1 2>/dev/null)" ] || return 0
        rm -rf "$lock" && lock_mkdir "$lock" || return 0
    fi
    # the last read, one jq: its time and, per agent, the state it was read in (status, seq, run)
    oldagents="{}" oldkeys="" fetched=0
    if [ -s "$cache" ]; then
        { IFS= read -r fetched; IFS= read -r oldn; IFS= read -r oldagents; IFS= read -r oldkeys; } < <(jq -r '(.fetched // 0), (.agents // {} | length), ((.agents // {}) | tojson),
            ([(.agents // {}) | to_entries[] | "|\(.key)|\(.value.status // "")|\(.value.seq | tojson)|\(.value.run // "")|\(.value.rf // "")|"] | join(""))' "$cache" 2>/dev/null)
        case "$fetched/$oldn" in *[!0-9/]* | /* | */) fetched=0 oldn=0 oldagents="{}" oldkeys="" ;; esac
        [ -n "$oldagents" ] || oldagents="{}"
    fi
    # an agent read in the same state (status, seq, run, result file stamp) is not read again: in this run (REFRESHED,
    # drift.sh reads twice around its one tick), or within --max-age seconds of the last read
    [ "$max_age" -le 0 ] || [ $((now - fetched)) -ge "$max_age" ] || young=1
    entries="{}"
    # a unit separator, not a tab: read would merge the tabs around an empty field
    while IFS=$'\x1f' read -r name node status seq run output hook lane; do
        [ -n "$name" ] || continue
        # the hook's claim as it is now (a view read before the tick may be older than the claim):
        # the claim of this run counts, as the view counts it
        hook=""
        [ ! -f "$d/claims/$lane/$node.json" ] || hook="$(jq -r --arg r "$run" 'if $r != "" and ((.run // "") | tostring) == $r then (.kind // "") else "" end' "$d/claims/$lane/$node.json" 2>/dev/null)"
        case "$hook" in '' | none | permission) ;; *) continue ;; esac
        # and its result file as it is now: a file written again is new evidence (rf, its stamp)
        rf=""
        [ -z "$output" ] || [ ! -f "$output.result.json" ] || rf="$(mtime_of "$output.result.json")"
        key="|$name|$status|$seq|$run|$rf|"
        case "$oldkeys" in *"$key"*)
            case "$REFRESHED" in *"$key"*) keep="$keep$name"$'\n' kept=$((kept + 1)); continue ;; esac
            [ "$young" -eq 0 ] || { keep="$keep$name"$'\n' kept=$((kept + 1)); continue; } ;;
        esac
        reads=$((reads + 1)) REFRESHED="$REFRESHED$key"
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
        found="$(claim_words "$found" "$(read_json "$d/$lane.yaml" 2>/dev/null)")"
        entries="$(jq -c --arg n "$name" --arg s "$status" --argjson q "$seq" --argjson f "$found" --arg src "$source" --arg run "$run" --arg rf "$rf" --arg at "$(now)" \
            '. + {($n): ($f + {status: $s, seq: $q, run: $run, rf: $rf, source: $src, seen_at: $at})}' <<<"$entries")"
    done < <(jq -r '.[] | [.agent, .node, .live, (.seq | tojson), .run, .output, (.claim.kind // ""), (.lane // "")] | map(gsub("[\u001f\n]"; " ")) | join("\u001f")' <<<"$3")
    # nothing read and the same agents kept: the cache and the view built from it stand
    if [ "$reads" -eq 0 ] && [ -s "$cache" ] && [ "$kept" -eq "$oldn" ]; then
        lock_rmdir "$lock"
        return 0
    fi
    # the view can change only when a claim is there now or was there at the last read
    old="$(jq -rcn --argjson o "$oldagents" --argjson a "$entries" --arg keep "$keep" --argjson t "$now" \
        '($keep | split("\n") | map(select(. != ""))) as $k | ($o | with_entries(select(.key | IN($k[])))) + $a
         | (if . == {} and $o == {} then "same" else "changed" end)
           + (if map_values(del(.seen_at)) == ($o | map_values(del(.seen_at?))) then "" else " new" end), ({fetched: $t, agents: .} | tojson)')" || old=""
    case "$old" in changed*) LIVE_CHANGED=1 ;; esac
    # the same claims read again (only seen_at differs) keep the file's time: live.json newer than
    # view.json means new claims the view does not show yet (event_tick, resume.sh)
    [ -z "$old" ] || { printf '%s\n' "${old#*$'\n'}" >"$cache.tmp" &&
        { case "${old%%$'\n'*}" in *" new") ;; *)
            # a first file with no claims: the view, built without one, shows the same
            if [ -f "$cache" ]; then touch -r "$cache" "$cache.tmp"; elif [ -f "$d/view.json" ]; then touch -r "$d/view.json" "$cache.tmp"; fi ;; esac; } &&
        mv "$cache.tmp" "$cache"; }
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
    # a verdict not looked at this time stays for as long as it could still hold; a verdict that
    # changes (not only its time) changes the view
    new="$(jq -rc --argjson new "$new" --argjson now "$now" --argjson h "$hold" 'with_entries(select($now - .value.at < $h)) + $new
        | ., (if (map_values(del(.at)) | tojson) == ($old | map_values(del(.at?)) | tojson) then "same" else "changed" end)' --argjson old "$old" <<<"$old")" || return 0
    case "$new" in *changed) judged=1 ;; esac
    # the same verdicts (only their times differ) keep the file's time, as live.json does
    printf '%s\n' "${new%$'\n'*}" >"$file.$$" && { case "$new" in *changed) ;; *)
        if [ -f "$file" ]; then touch -r "$file" "$file.$$"; elif [ -f "$1/view.json" ]; then touch -r "$1/view.json" "$file.$$"; fi ;; esac; } && mv "$file.$$" "$file"
}

# The running nodes of a repository whose agents are idle or done, for refresh: from the view, with
# each agent's status and seq from the agent list when one is given (a view read before the tick)
settled_nodes() { # view, root, [agent list]
    jq -c --arg r "$2" --argjson al "${3:-null}" '
        (if $al == null then null else [($al.result.agents // [])[]? | {key: (.name // ""), value: {live: (.agent_status // ""), seq: (.state_change_seq // null)}}] | from_entries end) as $m
        | [.[] | select(.root == $r and .section != "closed") | .lane as $l | .nodes[]
           | select(.status == "running" and .agent != "")
           | if $m == null then . elif $m[.agent] == null then empty else . + $m[.agent] end
           | select(.live == "idle" or .live == "done") | . + {lane: $l}]' <<<"$1"
}
# each repository of a view, with its lane folder: "root<TAB>dir"
view_roots() {
    local root d
    while IFS= read -r root; do
        [ -n "$root" ] || continue
        d="$(lane_dir "$root" 2>/dev/null)" || continue
        [ ! -d "$d" ] || printf '%s\t%s\n' "$root" "$d"
    done < <(jq -r '[.[].root] | unique | .[]' <<<"$1")
}

# The event path ticks only the repositories whose inputs changed since their view.json (a full tick
# of every repository on each signal and look took 2 s per repository, 280 ms per running lane).
# A repository's tick is due when: its view.json is missing or older than HERDR_GRAPH_EVENT_TICK_AGE
# seconds (120: two intervals of the loop); a file of its lane folder (lane files, claims, gates, live.json
# and busy.json when their claims or verdicts changed, ... not the files the tick itself writes), of
# the state folder or of the config folder is newer than its view.json; or an agent of its open
# lanes is not in the state (status, seq) its view shows. The state folder's notes that change many times
# a minute (repos.map, hook.code, each waiter's .beat and .waiter) do not count, as in src/tickskip.sh: else
# every pass ticked every repository. The engine loop ticks every repository with an open lane anyway. An idle
# repository (no open, no queued lane) is due only by src/tickskip.sh idle_due. HERDR_GRAPH_EVENT_TICK_ALL=1: every repository, as before.
EVENT_TICK_AGE="${HERDR_GRAPH_EVENT_TICK_AGE:-120}"
case "$EVENT_TICK_AGE" in '' | *[!0-9]*) EVENT_TICK_AGE=120 ;; esac
tick_newer() { # lane folder, view.json: the first watched file newer than view.json, if any
    local d="$1" vf="$2" st cfg
    st="${XDG_STATE_HOME:-$HOME/.local/state}/herdr-graph" cfg="${XDG_CONFIG_HOME:-$HOME/.config}/herdr-graph"
    {
        find "$d" -mindepth 1 \( -name '.tick*' -o -name '.lane-tick*' -o -name 'view.json*' -o -name 'view-panel.json*' -o -name 'view-repos.json*' -o -name 'view-closed*' \
            -o -name 'view-standup*' -o -name 'view-epics*' -o -name 'view.d' -o -name 'view.seq*' -o -name 'gh-facts.json' -o -name '*.log' -o -name 'events.jsonl' \
            -o -name 'ticktime.jsonl*' -o -name '.lock' -o -name '*.lock' -o -name '*.reap' -o -name 'reports' -o -path "$d/live.json.*" -o -path "$d/busy.json.*" -o -path "$d/busy-miss-*" \
            -o -path "$d/streams" -o -path "$d/costs" -o -path "$d/calls" -o -path "$d/feeders" -o -path "$d/closed" \) -prune -o -newer "$vf" -print 2>/dev/null | head -1
        [ ! -d "$st" ] || find "$st" -mindepth 1 \( -name '*.log' -o -name '*.jsonl' -o -name '*.events.json*' -o -name '*.scanned' -o -name '*.rescan' -o -name '*.scan' -o -name 'loop.*' \
            -o -name 'coalesce' -o -name 'gh' -o -name 'costs*' -o -name '*.stamp' -o -name 'panel-*' -o -name 'copies*' -o -name 'view-cache' -o -name 'repos.map*' -o -name 'hook.code' -o -name '*.beat' -o -name '*.waiter' -o -path "$st/epics" -o -path "$st/panes" \) -prune -o -type f -newer "$vf" -print 2>/dev/null | head -1
        [ ! -d "$cfg" ] || find "$cfg" -type f -newer "$vf" -print 2>/dev/null | head -1
    } | head -1
}
due_roots() { # view, agent list: the roots (one a line) of lane_repos whose tick is due; exit 1: all of them
    local r d vf now stale vm
    now="$(date +%s)"
    # the roots whose agents are not in the state their view shows; and a node whose agent is not
    # live while an agent with no name is: a resumed agent, whose name the tick gives back (src/view.sh
    # names_back); and a running node whose agent is not in the list while its view does not say gone: a
    # view built from an empty list says nothing about its agents (src/view.sh), so it does not show it
    stale="$(jq -r --slurpfile al <(printf '%s' "$2") '(reduce ($al[0].result.agents // [])[]? as $a ({};
            .[$a.name // ""] //= {status: ($a.agent_status // "unknown"), seq: ($a.state_change_seq // null)})) as $m
        | ($m | has("")) as $unnamed
        | [.[] | select(.section != "closed") | .root as $r | .nodes[] | select((.agent // "") != "") | $m[.agent] as $a
           | select(if $a == null then (.live // "") != "" or ($unnamed and (.status == "running" or .status == "blocked"))
                 or ($m != {} and .status == "running" and .drift == null and .gate == null and (.claim.kind // "") != "result") else (.live // "") != $a.status or .seq != $a.seq end) | $r] | unique[]' <<<"$1" 2>/dev/null)" || return 1
    while IFS= read -r r; do
        [ -n "$r" ] || continue
        d="$(lane_dir "$r" 2>/dev/null)" || continue
        [ -d "$d" ] || continue
        # an idle repository (no open, no queued lane) only on a change in it, else after 10 min
        # (src/tickskip.sh idle_due): the state folder and the age of its view do not count
        if ! grep -qxF -- "$r" <<<"$stale" && ! idle_due "$d"; then continue; fi
        vf="$d/view.json" vm="$(mtime_of "$vf" 2>/dev/null)"
        case "$vm" in "" | *[!0-9]*) vm=0 ;; esac
        if [ ! -f "$vf" ] || [ $((now - vm)) -ge "$EVENT_TICK_AGE" ] || grep -qxF -- "$r" <<<"$stale" ||
            [ -n "$(tick_newer "$d" "$vf")" ]; then
            printf '%s\n' "$r"
        fi
    done < <(lane_repos)
}
# the event path's one tick: the due repositories only (no --repo given, not the panel), else all
event_tick() {
    local due rargs=() r t0="" n=""
    [ -z "${EPOCHREALTIME:-}" ] || t0="${EPOCHREALTIME/[.,]/}"
    if [ ${#args[@]} -eq 0 ] && [ "${HERDR_GRAPH_EVENT_TICK_ALL:-0}" != 1 ] && due="$(due_roots "$v" "$AGENT_LIST")"; then
        while IFS= read -r r; do [ -z "$r" ] || rargs+=(--repo "$r"); done <<<"$due"
        [ ${#rargs[@]} -eq 0 ] || bash "$HERE/engine.sh" tick --wait --no-gh ${rargs[@]+"${rargs[@]}"} >/dev/null 2>&1 || true
        v="$(bash "$HERE/status.sh" --json --open --no-gh --cached 2>/dev/null)" || v='[]'
        n=$((${#rargs[@]} / 2))
    else
        v="$(view)" n=all
    fi
    # the time log: the tick of the event path, and how many repositories it ticked (src/optime.sh)
    [ -z "$t0" ] || ot_add "event-tick:$n" $(((${EPOCHREALTIME/[.,]/} - t0) / 1000))
}

# One tick per run, never more: the screens are read first, from view.json as it is (a cached read)
# with each agent's state from the agent list, so the one tick that follows sees the reads (its lane
# steps record a RESULT line in the same pass). After it, an agent the cached view did not show
# settled is read too; a read or a busy verdict that changes the view rebuilds view.json without a
# lane step (engine.sh view). A cached run (the panel path) reads view.json only.
REFRESHED="" judged=0 LIVE_CHANGED=0 ticked=0
if [ ${#cached[@]} -gt 0 ]; then v="$(view)"; else
    v="$(bash "$HERE/status.sh" --json --open --no-gh --cached ${args[@]+"${args[@]}"} 2>/dev/null)" || v='[]'
    # no view.json yet, or no open lane: the tick first
    [ "${v:-[]}" != "[]" ] || { v="$(view)"; ticked=1; }
fi
if herdr_bin; then
    AGENT_LIST="$(hx agent list 2>/dev/null)" || AGENT_LIST='{}'
    jq -e '.result.agents | arrays' >/dev/null 2>&1 <<<"$AGENT_LIST" || AGENT_LIST='{}'
    if [ ${#cached[@]} -eq 0 ] && [ "$ticked" -eq 0 ]; then
        while IFS="	" read -r root d; do
            refresh "$root" "$d" "$(settled_nodes "$v" "$root" "$AGENT_LIST")"
        done < <(view_roots "$v")
        event_tick
        ticked=1 LIVE_CHANGED=0
    fi
    # the view the tick wrote: an agent it shows settled that was not read above is read now
    # (REFRESHED: one read per agent state per run)
    while IFS="	" read -r root d; do
        refresh "$root" "$d" "$(settled_nodes "$v" "$root")"
    done < <(view_roots "$v")
    # the reads go into view.json without a second tick (its bgkeys follow them); a cached read is unchanged
    rebuild() {
        bash "$HERE/engine.sh" view ${args[@]+"${args[@]}"} >/dev/null 2>&1
        v="$(bash "$HERE/status.sh" --json --open --no-gh --cached ${args[@]+"${args[@]}"} 2>/dev/null)" || v='[]'
    }
    [ ${#cached[@]} -gt 0 ] || [ "$LIVE_CHANGED" -eq 0 ] || rebuild
    while IFS="	" read -r root d; do
        judge_busy "$d" "$(jq -c --arg r "$root" '[.[] | select(.root == $r and .section != "closed") | .nodes[]
            | select(.bgkey != "" and (.live == "idle" or .live == "done"))]' <<<"$v")"
    done < <(view_roots "$v")
    # and the verdicts
    [ ${#cached[@]} -gt 0 ] || [ "$judged" -eq 0 ] || rebuild
fi
# no herdr: nothing was read, and a run that did not tick yet ticks once all the same
[ ${#cached[@]} -gt 0 ] || [ "$ticked" -eq 1 ] || { v="$(view)"; ticked=1; }
[ "$quiet" -eq 0 ] || exit 0

# shellcheck disable=SC2016  # $l, $n, $q and $c are jq variables
out="$(jq -r --arg none "$NO_WORDS" "$ASK_WORDS_JQ"'
    def src: if (.source // "") != "" then "  # source: \(.source)" + (if (.rejected // 0) > 0 then ", after \(.rejected) rejected" else "" end) else "" end;
    def q: if test("^[A-Za-z0-9_./:@%+=,-]+$") then . else @sh end;
    .[] | select(.section != "closed") | . as $l | ("--repo \(.root | q) --lane \(.lane)") as $at
    | (.nodes[] | select(.drift != null) | . as $n | .drift as $d | "--node \($n.node)" as $at2
       | "DRIFT \($l.lane)/\($n.node) "
         + if $d.kind == "question" and ($d | ask_words) == "" then
               "question: \($n.agent) asks with no words | \($none): read \($d.ref | q), then decide it (decide.sh add --lane \($l.lane) --node \($n.node)) and answer the agent (brief.sh send); only access, money, secret, final or limit: lane.sh ask \($at) \($at2) --person REASON --text \"<the question in words>\" --file \($d.ref | q)"
           elif $d.kind == "question" then
               "question: \($n.agent) asks: \($d | ask_words) | decide it now: decide.sh add --lane \($l.lane) --node \($n.node), then answer the agent (brief.sh send); only access, money, secret, final or limit: lane.sh ask \($at) \($at2) --person REASON --text \("\($n.node) (\($n.agent)) asks: \($d | ask_words)" | q)"
               + ([($d.files // [])[] | " --file " + ((if (.label // "") != "" then "\(.label) | " else "" end) + .path | q)] | join(""))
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
           elif $d.kind == "refused" then
               "refused: \($n.agent) stopped after an action was refused (\($d.ref)) | the engine tells it once to leave that action out and do the rest; never try the action in another way"
           elif $d.kind == "blocked" and ($d.source // "") == "permission-hook" then
               "blocked: \($n.agent) waits for approval (\($d.ref)) | tell the user: only the user answers it, in its pane (herdr agent focus \($n.agent))"
           elif $d.kind == "blocked" then
               "blocked: \($n.agent) " + (if ($d.ref // "") != "" then "waits for approval (\($d.ref))" else "waits on its screen" end)
               + " | herdr agent read \($n.agent) --source visible --lines 80; a permission prompt: only the user answers it, in its pane; with AFK on start a fresh agent for the rest, that action left out; a question: decide it and answer the agent"
           elif $d.kind == "agent-failed" then
               "agent-failed: \($n.agent): \($d.ref) | herdr agent read \($n.agent) --source visible --lines 80, then start a fresh agent (decide.sh add --class replace-agent)"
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
