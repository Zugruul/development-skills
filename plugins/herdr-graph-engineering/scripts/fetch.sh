#!/usr/bin/env bash
# shellcheck source-path=SCRIPTDIR
# fetch.sh -- the agent side of data requests (references/data-rules.md, "Data requests"): the fetch
# agent's start on an allowed profile, the hand-off of its anonymized result, and what the requesting
# agent is told. data-rules.sh holds every data rule (request, allow, deny, fetch-write, handoff);
# this script only starts, prompts and stops agents. Why a script: the start waits for the agent's
# own verify file, and the hand-off must stop the fetch agent at once.
# Usage:
#   fetch.sh start --lane L --id ID [--repo DIR]
#       an allowed request: a fetch agent (role fetcher) in the lane's workspace, in a tab of its own,
#       on the request's profile (herdr tab create --env, the profile's env, HERDR_GRAPH_PROFILE and
#       HERDR_GRAPH_VERIFY_FILE). Its brief goes only after its own check says VERIFIED for that
#       profile; else it is stopped and the request fails. Prints STARTED FETCH <id> <agent>.
#   fetch.sh handoff --lane L --id ID [--repo DIR]
#       a written request: data-rules.sh handoff checks the inbox file; then the lane is told (deliver)
#       and the fetch agent is stopped at once. A failed check: the user gets one NEEDS YOU item.
#   fetch.sh deliver --lane L [--repo DIR]
#       each request with a text for the requesting agent (.tell) not sent yet: one prompt to the
#       agent of the request's node (brief.sh send), then .told_at
#   fetch.sh tick --lane L [--repo DIR]
#       engine.sh, each tick of a lane with data requests: start allowed ones, fail a fetch whose agent
#       is gone or ended with a fail, hand written ones over, deliver the texts
# Exit codes: 0 ok, 1 error, 2 usage, 6 refused or failed (the request records why).
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=src/common.sh
. "$HERE/src/common.sh"
# shellcheck source=src/afk.sh
. "$HERE/src/afk.sh"
# shellcheck source=src/herdr.sh
. "$HERE/src/herdr.sh"
# shellcheck source=src/result.sh
. "$HERE/src/result.sh"
# the storage epoch fence: act on nothing in a storage this release does not know (src/epoch.sh)
epoch_guard

USAGE="fetch.sh start|handoff --lane L --id ID [--repo DIR] | deliver|tick --lane L [--repo DIR]"
cmd="${1:-}"
case "$cmd" in start | handoff | deliver | tick) shift ;; *) usage "$USAGE" ;; esac
# a lane agent (the mark HERDR_GRAPH_LANE_AGENT, or a verify file) never runs a fetch step: the engine does
if [ -n "${HERDR_GRAPH_VERIFY_FILE:-}" ] || [ "${HERDR_GRAPH_LANE_AGENT:-}" = 1 ]; then
    printf 'LANE AGENT: a lane agent never runs fetch.sh %s: the engine runs the fetch of an allowed data request.\n' "$cmd"; exit 6
fi
repo="$(pwd)" lane="" id=""
while [ $# -gt 0 ]; do
    case "$1" in
        --repo) need_value "$1" $#; repo="$2"; shift 2 ;;
        --lane) need_value "$1" $#; lane="$2"; shift 2 ;;
        --id) need_value "$1" $#; id="$2"; shift 2 ;;
        *) usage "$USAGE" ;;
    esac
done
require_tools jq yq git
[ -n "$lane" ] || usage "$USAGE"
case "$cmd" in start | handoff) [[ "$id" =~ ^[a-z0-9][a-z0-9-]*-dr[0-9]+$ ]] || usage "$USAGE (--id is a data request id)" ;; esac
repo="$(repo_or_home "$repo")"
LDIR="$(lane_dir "$repo")"
LFILE="$LDIR/$lane.yaml"
[ -f "$LFILE" ] || die "NO LANE: $lane" 6

lj() { read_json "$LFILE"; }
req() { lj | jq -r --arg i "$1" --arg f "$2" '[(.data_requests // [])[] | select(.id == $i) | .[$f] // ""][0] // "" | if type == "string" then . else tojson end'; }
reqw() { bash "$HERE/lane.sh" data-request --repo "$repo" --lane "$lane" --request "$1" --text "$2" >/dev/null; }
session_of() { lane_session "" "$(lj | jq -r '.owner // ""')"; }
need() { # title text: one NEEDS YOU item, once
    session_json "$(session_of)" | jq -e --arg t "$1" 'any((.needs // [])[]; .title == $t)' >/dev/null 2>&1 && return 0
    bash "$HERE/session.sh" add --session "$(session_of)" --list needs --person secret --title "$1" --lane "$lane" --repo "$repo" --text "$2" >/dev/null 2>&1 || true
}
# fail_fetch ID WHY: the request failed (the lane is told, the user gets one item), its agent stopped
fail_fetch() {
    reqw "$(jq -cn --arg id "$1" --arg w "$2" --arg at "$(now)" '{id: $id, state: "failed", reason: $w, failed_at: $at,
        tell: "Data request \($id) failed: \($w). Nothing was handed over; the user is told."}')" "data request $1 failed: $2"
    need "Data request failed: $1" "Data request $1 of lane $lane failed: $2. Nothing was handed over. Ask the lane again, or decide what it does without that data."
    stop_fetcher "$1"
}
# stop_fetcher ID: the fetch agent of the request goes (dispose.sh --data-rules: also a working one)
stop_fetcher() {
    local e
    e="$(req "$1" entry)"
    [ -n "$e" ] || return 0
    bash "$HERE/dispose.sh" --repo "$repo" --lane "$lane" --data-rules --entry "$e" >/dev/null 2>&1 || true
    reqw "$(jq -cn --arg id "$1" --arg at "$(now)" '{id: $id, fetcher_stopped_at: $at}')" "data request $1: its fetch agent is stopped"
}

cmd_start() {
    local st prof kind src out ws co name vfile tenv=() kv tab pane entry err aargs=() bf d brief
    st="$(req "$id" state)" prof="$(req "$id" profile)" kind="$(req "$id" kind)" src="$(req "$id" source)"
    [ -n "$st" ] || die "NO REQUEST: $id is no data request of lane $lane" 6
    case "$st" in starting | fetching | written | handed-over) printf 'STARTED FETCH %s %s (already: %s)\n' "$id" "$(req "$id" agent)" "$st"; return 0 ;; esac
    [ "$st" = allowed ] || { printf 'NOT ALLOWED: data request %s is %s; no fetch starts.\n' "$id" "$st"; exit 6; }
    # the claim, under the lane lock: of two starters (the orchestrator, a tick) only one goes on
    bash "$HERE/lane.sh" data-request --repo "$repo" --lane "$lane" --from-state allowed \
        --request "$(jq -cn --arg id "$id" --arg at "$(now)" '{id: $id, state: "starting", start_at: $at}')" --text "data request $id: its fetch starts" >/dev/null 2>&1 ||
        { printf 'STARTED FETCH %s (already: another start holds it)\n' "$id"; return 0; }
    # the profile again: the rules may have changed since the allow
    if [ -z "$prof" ] || ! out="$(bash "$HERE/data-rules.sh" pick --kind "$kind" --tags "$(req "$id" tags | jq -r 'join(",")' 2>/dev/null)" 2>&1)" ||
        [ "$(awk '$1 == "PROFILE" {print $2; exit}' <<<"$out")" != "$prof" ]; then
        fail_fetch "$id" "NO PROFILE: profile ${prof:-none} may no longer read $src"
        printf 'NO PROFILE %s: no allowed profile may read %s; nothing is fetched\n' "$id" "$src"; exit 6
    fi
    ws="$(lj | jq -r '[(.owned // [])[] | select(.status == "owned" and (.kind == "worktree" or .kind == "workspace") and (.workspace // "") != "")][-1].workspace // .workspace // ""')"
    co="$(lj | jq -r '[(.owned // [])[] | select(.status == "owned" and (.kind == "worktree" or .kind == "workspace") and (.path // "") != "" and (.extra | not))][-1].path // ""')"
    [ -n "$ws" ] || { printf 'NO WORKSPACE: lane %s has no workspace; the fetch waits\n' "$lane"; exit 6; }
    name="$(agent_name "$kind" "$id" fetch)"
    vfile="$LDIR/protected/verify/$name.json"
    while IFS= read -r kv; do [ -z "$kv" ] || tenv+=(--env "$kv"); done < <(sed -n 's/^ENV //p' <<<"$out")
    while IFS= read -r kv; do [ -z "$kv" ] || aargs+=("$kv"); done < <(sed -n 's/^ARG //p' <<<"$out")
    tenv+=(--env "HERDR_GRAPH_PROFILE=$prof" --env "HERDR_GRAPH_VERIFY_FILE=$vfile" --env "HERDR_GRAPH_LANE_AGENT=1" --env "XDG_CONFIG_HOME=${XDG_CONFIG_HOME:-$HOME/.config}" --env "HOME=$HOME")
    (umask 077 && mkdir -p "${vfile%/*}" "$LDIR/protected/tmp/$id" && chmod 700 "$LDIR/protected" "${vfile%/*}" "$LDIR/protected/tmp" "$LDIR/protected/tmp/$id") ||
        die "could not make the protected folders" 1
    rm -f "${vfile:?}"
    entry="$(bash "$HERE/lane.sh" own --repo "$repo" --lane "$lane" --kind tab --intent --workspace "$ws" | awk '/^ENTRY/ {print $2}')"
    if ! out="$(hx tab create --workspace "$ws" ${co:+--cwd "$co"} --label "fetch-$id" --no-focus ${tenv[@]+"${tenv[@]}"} 2>&1)"; then
        bash "$HERE/lane.sh" own --repo "$repo" --lane "$lane" --kind tab --entry "$entry" --failed "$(head -1 <<<"$out")" >/dev/null
        fail_fetch "$id" "the fetch tab could not be made"; exit 6
    fi
    pane="$(jq -r '.result.root_pane.pane_id // ""' <<<"$out")" tab="$(jq -r '.result.tab.tab_id // ""' <<<"$out")"
    bash "$HERE/lane.sh" own --repo "$repo" --lane "$lane" --kind tab --entry "$entry" --id "$tab" --workspace "$ws" >/dev/null
    entry="$(bash "$HERE/lane.sh" own --repo "$repo" --lane "$lane" --kind agent --intent --id "$name" | awk '/^ENTRY/ {print $2}')"
    if ! err="$(hx -u HERDR_GRAPH_IN_TICK -u CLAUDE_AUTOCOMPACT_PCT_OVERRIDE agent start "$name" --kind "$kind" --pane "$pane" ${aargs[@]+-- ${aargs[@]+"${aargs[@]}"}} 2>&1 >/dev/null)"; then
        bash "$HERE/lane.sh" own --repo "$repo" --lane "$lane" --kind agent --entry "$entry" --failed "$(head -1 <<<"$err")" >/dev/null
        fail_fetch "$id" "the fetch agent did not start"; exit 6
    fi
    bash "$HERE/lane.sh" own --repo "$repo" --lane "$lane" --kind agent --entry "$entry" --id "$name" --pane "$pane" --profile "$prof" >/dev/null
    reqw "$(jq -cn --arg id "$id" --arg a "$name" --arg p "$pane" --arg t "$tab" --arg e "$entry" '{id: $id, agent: $a, pane: $p, tab: $t, entry: $e}')" \
        "data request $id: fetch agent $name started on profile $prof"
    # the brief only after the agent's own check says VERIFIED for this profile
    [ -f "$vfile" ] || bash "$HERE/wait.sh" --timeout "${HERDR_GRAPH_VERIFY_WAIT:-30}" --every 1 --file "$vfile" >/dev/null 2>&1
    if [ "$(jq -r '.result // ""' "$vfile" 2>/dev/null)" != VERIFIED ] || [ "$(jq -r '.profile // ""' "$vfile" 2>/dev/null)" != "$prof" ]; then
        fail_fetch "$id" "the fetch agent did not verify profile $prof"
        printf 'NOT VERIFIED %s: agent %s did not verify profile %s; it is stopped\n' "$id" "$name" "$prof"; exit 6
    fi
    bash "$HERE/lane.sh" own --repo "$repo" --lane "$lane" --kind agent --entry "$entry" --verified >/dev/null
    mkdir -p "$LDIR/reports"
    bf="$LDIR/reports/$id-fetch"
    brief="$HERE/../roles/fetcher.md"
    d="$(lj | jq -c --arg i "$id" '.data_requests[] | select(.id == $i)')"
    {
        awk 'NR == 1 && /^---$/ {fm = 1; next} fm && /^---$/ {fm = 0; next} !fm' "$brief" |
            sed -e "s|{node}|fetch|g" -e "s|{lane}|$lane|g" -e "s|{repo}|$repo|g" -e "s|{run}||g" -e "s|{output_path}|$bf.md|g" \
                -e "s|{scripts}|$(newest_scripts)|g" -e "s|{id}|$id|g" -e "s|{protected_tmp}|$LDIR/protected/tmp/$id|g" |
            awk -v s="$src" -v w="$(jq -r '.what' <<<"$d")" -v y="$(jq -r '.why' <<<"$d")" '{gsub(/\{source\}/, s); gsub(/\{what\}/, w); gsub(/\{why\}/, y); print}'
        printf '\n## Request\nRequest id: %s. Profile: %s. Tags: %s.\nAnonymizer: %s.\n' "$id" "$prof" "$(jq -r '.tags | join(",")' <<<"$d")" "$(jq -r '.rules // ""' <<<"$d")"
        # a write upstream (references/data-rules.md, "Protected writes"): this one change, nothing else
        jq -r 'select(.action != null) | .action | "\n## The write\nThe user allowed this one change upstream, and nothing else: \(.kind) on item \(.item): \(.value)\nMake it with the source'"'"'s own write tool (the connector'"'"'s update or comment tool; for a label, add that label only). Read the item first and keep its old \(.kind) in memory. Do not change any other field or item. Then pipe one JSON line into fetch-write: {\"id\": \"\(.item)\", \"action\": \"\(.kind)\", \"ok\": true or false, \"before\": <the old status, or null>, \"after\": <the new status, or null>}. Never the item'"'"'s text."' <<<"$d"
    } >"$bf.brief.md"
    if ! out="$(bash "$HERE/brief.sh" send --agent "$name" --pane "$pane" --file "$bf.brief.md" 2>&1)"; then
        fail_fetch "$id" "the brief could not be sent to the fetch agent"
        printf 'NOT STARTED %s: brief.sh: %s\n' "$id" "$(head -1 <<<"$out")"; exit 6
    fi
    reqw "$(jq -cn --arg id "$id" --arg at "$(now)" '{id: $id, state: "fetching", fetch_started_at: $at}')" "data request $id: fetching"
    bash "$HERE/decide.sh" add --class data-request --by data-rules --repo "$repo" --lane "$lane" --session "$(session_of)" \
        --what "data request $id: fetch started (agent $name, profile $prof)" --why "data rules: data request" --reversible no --undo "none: an audit line" >/dev/null 2>&1 || true
    printf 'STARTED FETCH %s %s\n' "$id" "$name"
}

cmd_handoff() {
    local out rc
    out="$(bash "$HERE/data-rules.sh" handoff --repo "$repo" --lane "$lane" --id "$id" 2>&1)"; rc=$?
    if [ "$rc" -ne 0 ]; then
        need "Data request failed: $id" "Data request $id of lane $lane: $(head -1 <<<"$out"). Nothing was handed over."
        stop_fetcher "$id"
        cmd_deliver
        printf '%s\n' "$out"; exit 6
    fi
    cmd_deliver
    stop_fetcher "$id"
    printf '%s\n' "$out"
}

cmd_deliver() {
    local rid node tell agent pane f out
    while IFS=$'\t' read -r rid node; do
        [ -n "$rid" ] || continue
        tell="$(req "$rid" tell)"
        # a protected lane (references/data-rules.md, "Protected requests") has no requesting agent: its
        # node ends with the outcome, the checked inbox file as its ref, which is all the orchestrator reads
        if [ "$(lj | jq -r '.pattern // ""')" = protected ]; then
            local st ib
            st="$(req "$rid" state)" ib="$(req "$rid" inbox)"
            case "$st" in
                handed-over) bash "$HERE/lane.sh" node --repo "$repo" --lane "$lane" --node "$node" --status "done" --result pass --ref "$ib" >/dev/null ;;
                denied | failed) bash "$HERE/lane.sh" node --repo "$repo" --lane "$lane" --node "$node" --status "done" --result fail \
                    --ref "data request $rid: $(if [ "$st" = denied ]; then echo "denied by the user"; else req "$rid" reason; fi)" >/dev/null ;;
                *) continue ;;
            esac
            reqw "$(jq -cn --arg id "$rid" --arg at "$(now)" '{id: $id, told_at: $at}')" "data request $rid: protected lane $lane finished ($st)"
            printf 'TOLD %s %s\n' "$rid" "$lane"
            continue
        fi
        agent="$(lj | jq -r --arg n "$node" '.nodes[$n].agent // ""')"
        [ -n "$agent" ] || continue
        pane="$(lj | jq -r --arg a "$agent" '[(.owned // [])[] | select(.kind == "agent" and .status == "owned" and .name == $a) | .pane // empty][-1] // ""')"
        mkdir -p "$LDIR/reports"
        f="$LDIR/reports/$rid-tell-$(date -u +%Y%m%dT%H%M%S).md"
        printf '%s\n' "$tell" >"$f"
        if out="$(bash "$HERE/brief.sh" send --agent "$agent" ${pane:+--pane "$pane"} --file "$f" 2>&1)"; then
            reqw "$(jq -cn --arg id "$rid" --arg at "$(now)" '{id: $id, told_at: $at}')" "data request $rid: the requesting agent $agent is told"
            printf 'TOLD %s %s\n' "$rid" "$agent"
        else
            printf 'NOT TOLD %s %s: %s\n' "$rid" "$agent" "$(head -1 <<<"$out")"
        fi
    done < <(lj | jq -r '(.data_requests // [])[] | select((.tell // "") != "" and (.told_at // "") == "" and (.node // "") != "") | [.id, .node] | @tsv')
}

# screen_of AGENT: the agent's recent screen text (as drift.sh reads it)
screen_of() {
    local out
    out="$(hx agent read "$1" --source recent-unwrapped --lines 120 2>/dev/null)" || return 0
    if jq -e 'type == "object"' >/dev/null 2>&1 <<<"$out"; then
        jq -r '((.result | objects) // {}) as $r | [$r.text, $r.content, $r.output] | map(strings) | .[0] // ""' <<<"$out"
    else
        printf '%s\n' "$out"
    fi
}

cmd_tick() {
    local rid st agent live claim stopped
    while IFS=$'\t' read -r rid st agent stopped; do
        [ -n "$rid" ] || continue
        [ "$agent" != - ] || agent="" ; [ "$stopped" != - ] || stopped="" # "-": an empty field (read joins tabs)
        case "$st" in
            # a request that failed while its fetch agent ran (fetch-write refused the result): the user
            # gets the item and the agent goes, once (fetcher_stopped_at)
            failed) [ -n "$agent" ] && [ -z "$stopped" ] || continue
                need "Data request failed: $rid" "Data request $rid of lane $lane failed: $(req "$rid" reason). Nothing was handed over. Ask the lane again, or decide what it does without that data."
                stop_fetcher "$rid"
                [ -n "$(req "$rid" fetcher_stopped_at)" ] || reqw "$(jq -cn --arg id "$rid" --arg at "$(now)" '{id: $id, fetcher_stopped_at: $at}')" "data request $rid: no fetch agent to stop" ;;
            allowed) [ -n "$agent" ] || (id="$rid"; cmd_start) || true ;;
            written) (id="$rid"; cmd_handoff) || true ;;
            fetching)
                live="$(hx agent list 2>/dev/null | jq -r --arg a "$agent" '[(.result.agents // [])[] | select(.name == $a)][0].agent_status // "gone"' 2>/dev/null)"
                case "$live" in
                    gone) fail_fetch "$rid" "its fetch agent is gone" ;;
                    idle | done)
                        claim="$(screen_claim fetch "$(screen_of "$agent")")"
                        [ "$(jq -r '.result // ""' <<<"$claim")" != fail ] || fail_fetch "$rid" "the fetch agent ended with a fail" ;;
                esac ;;
        esac
    done < <(lj | jq -r '(.data_requests // [])[] | select(.state | IN("allowed", "written", "fetching", "failed")) | [.id, .state, (.agent // "" | if . == "" then "-" else . end), (.fetcher_stopped_at // "" | if . == "" then "-" else . end)] | @tsv')
    cmd_deliver
}

case "$cmd" in
    start) cmd_start ;;
    handoff) cmd_handoff ;;
    deliver) cmd_deliver ;;
    tick) cmd_tick ;;
esac
