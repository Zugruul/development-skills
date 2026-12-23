#!/usr/bin/env bash
# shellcheck source-path=SCRIPTDIR
# decide.sh -- the record of what the orchestrator decided without the user, and the "decided
# while you were away" list. Kept in the session file.
# Usage:
#   decide.sh add --tier 1|2 --class C --lane L [--repo DIR] [--node N] --what T --why T
#                 [--source T] [--second-opinion FILE] --reversible yes|no|partly --undo T [--session S]
#       record a decision made while AFK, BEFORE acting on it. Refuses (exit 6) while AFK is off,
#       outside its scope, and every class that is not tier 1 or tier 2 (tier 3 always waits).
#       tier 1: start-node retry record-result answer prompt-finish close-tab push-branch draft-pr
#               rerun-stale-gate (a pass merge.sh calls stale, the same approved command) start-queued
#               withdraw-stale (a stale question, need or advice item) advice (the retry clock's advice:
#               the lane moves on) startup-answer (a startup dialog a standing answer covers) merge-main
#               (a merge-main follow-up for a pull request conflict) dismiss-duplicate (a duplicate monitor finding)
#               lane-type (the type of a new lane, chosen with the router table; never hotfix on its own:
#               lane.sh new refuses that without the user's words)
#                           (answer needs --source: the user's words it follows from)
#       tier 2: choice replace-agent rerun-gate human-node   (needs --second-opinion: a file with the
#               opinion of a fresh read-only agent that agrees; any kind, also the orchestrator's own)
#       no-post (tier 1) and human-node decide a human node (human-node without --node: a {human:}
#               done check). Both need auto-merge on for the lane and --reversible yes; no-post is
#               only for a node a poster needs, and human-node never is (posting is tier 3).
#               no-post also takes a post step itself (a poster that needs a reviewer: a lane's own review round).
#       merge, lane-close, auto-record and agent-dispose are recorded only by merge.sh, engine.sh (close,
#       and a finished RESULT it recorded on its evidence) and dispose.sh (--by), which check their own
#       conditions; recorded whether or not AFK is on. data-request is recorded only by data-rules.sh
#       and fetch.sh (--by data-rules): each data request, the user's allow or deny (with their words),
#       the fetch and the hand-off, ids only; it is an audit line, never a decision without the user.
#   decide.sh list [--unseen] [--json]     the decisions
#   decide.sh digest                       the unseen ones as a table, then what waits for the user
#   decide.sh seen                         mark them shown
# The session file keeps the newest HERDR_GRAPH_DECISIONS_KEEP (200) decisions and every unseen one.
# Each write moves the older seen ones to <session>.decisions-archive.jsonl beside it, one JSON line
# each, never rewritten; .decisions_archive_top keeps the highest id moved, so ids never repeat. list
# and the panel's audit read the archive too.
# A written rule, not a guard: it cannot stop a command that was never recorded.
# Exit codes: 0 ok, 1 error, 2 usage, 6 refused.
# shellcheck disable=SC2016
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=src/common.sh
. "$HERE/src/common.sh"
# shellcheck source=src/afk.sh
. "$HERE/src/afk.sh"
# the storage epoch fence: act on nothing in a storage this release does not know (src/epoch.sh)
epoch_guard

USAGE="decide.sh add|list|digest|seen [options] (see the header of decide.sh)"
cmd="${1:-}"
case "$cmd" in add | list | digest | seen) shift ;; *) usage "$USAGE" ;; esac
tier="" class="" lane="" repo="$(pwd)" node="" what="" why="" source="" opinion="" reversible="" undo="" session="" by="" unseen=0 as_json=0
while [ $# -gt 0 ]; do
    case "$1" in
        --tier) need_value "$1" $#; tier="$2"; shift 2 ;;
        --class) need_value "$1" $#; class="$2"; shift 2 ;;
        --lane) need_value "$1" $#; lane="$2"; shift 2 ;;
        --repo) need_value "$1" $#; repo="$2"; shift 2 ;;
        --node) need_value "$1" $#; node="$2"; shift 2 ;;
        --what) need_value "$1" $#; what="$2"; shift 2 ;;
        --why) need_value "$1" $#; why="$2"; shift 2 ;;
        --source) need_value "$1" $#; source="$2"; shift 2 ;;
        --second-opinion) need_value "$1" $#; opinion="$2"; shift 2 ;;
        --reversible) need_value "$1" $#; reversible="$2"; shift 2 ;;
        --undo) need_value "$1" $#; undo="$2"; shift 2 ;;
        --session) need_value "$1" $#; session="$2"; shift 2 ;;
        --by) need_value "$1" $#; by="$2"; shift 2 ;;
        --unseen) unseen=1; shift ;;
        --json) as_json=1; shift ;;
        *) usage "$USAGE" ;;
    esac
done
require_tools jq yq git
session="${session:-$(default_session)}"
[ "$(slug "$session")" = "$session" ] || die "SESSION NAME: '$session' must be a lowercase slug" 2
dir="$(session_dir)"
file="$dir/$session.yaml"
archive="$(decisions_archive "$file")"
keep="${HERDR_GRAPH_DECISIONS_KEEP:-200}"
case "$keep" in '' | *[!0-9]*) keep=200 ;; esac

# update PROG ARGS...: the change under the lock. The output's first line is the new state; each
# further line is a seen decision past the newest $keep, appended to the archive before the state is
# written (a stop between the two leaves a line twice in the archive, never a lost one). OUT: the state.
OUT=""
update() { # jq program, jq args...
    local prog="$1" rt cur='{}'
    shift
    lock_in "$dir"
    [ -f "$file" ] && cur="$(read_json "$file")"
    [ -n "$cur" ] && [ "$cur" != null ] || cur='{}'
    rt="$(mktemp "$file.rot.XXXXXX")" || die "could not create a temporary file next to $file"
    jq -c --arg now "$(now)" --arg s "$session" --arg pv "$(plugin_version)" --argjson keep "$keep" "$@" \
        '{session: $s} + . | '"$prog"' | .updated = $now | .plugin_version = $pv
        | ((.decisions // []) | length - $keep) as $cut
        | if $cut <= 0 then . else
            (.decisions[:$cut] | map(select(.seen == true))) as $mv
            | if ($mv | length) == 0 then . else
                .decisions = (.decisions[:$cut] | map(select(.seen != true))) + .decisions[$cut:]
                | .decisions_archive_top = ([.decisions_archive_top // 0, $mv[].id] | max)
                | ., $mv[] end end' <<<"$cur" >"$rt" || { rm -f "$rt"; die "could not update $file"; }
    # head and tail, not bash string work: that costs seconds on a long line
    OUT="$(head -n 1 "$rt")"
    if [ "$(wc -l <"$rt")" -gt 1 ]; then
        tail -n +2 "$rt" >>"$archive" || { rm -f "$rt"; die "could not append to $archive"; }
    fi
    rm -f "$rt"
    write_session "$file" "$OUT"
    unlock
}

case "$cmd" in
add)
    if [ -z "$class" ] || [ -z "$lane" ] || [ -z "$what" ] || [ -z "$why" ] || [ -z "$undo" ]; then usage "$USAGE"; fi
    case "$reversible" in yes | no | partly) ;; *) die "--reversible must be yes, no or partly" 2 ;; esac
    # a marked lane (data rules, phase 6): no decision on its questions without the user; they park
    case "$class" in answer | choice | human-node | no-post | startup-answer)
        mf="$( (lane_file "${repo:-$(pwd)}" "$lane") 2>/dev/null)" || mf=""
        if [ -n "$mf" ] && [ -f "$mf" ] && [ -n "$(yq -r '(.data.tags // []) | join(",")' "$mf" 2>/dev/null)" ]; then
            die "PROTECTED LANE: lane $lane has a data mark; its questions and choices wait for the user (no AFK decision)" 6
        fi ;;
    esac
    for t in "$what" "$why" "$source" "$undo"; do
        ! looks_secret "$t" || die "SECRET: that looks like a token, key or password; it is never stored" 2
    done
    case "$class" in
        start-node | retry | record-result | answer | prompt-finish | close-tab | push-branch | draft-pr | rerun-stale-gate | start-queued | no-post | \
            withdraw-stale | advice | startup-answer | merge-main | dismiss-duplicate | lane-type) need=1 ;;
        choice | replace-agent | rerun-gate | human-node) need=2 ;;
        merge | lane-close | agent-dispose | auto-record | data-request)
            want=merge
            [ "$class" != lane-close ] && [ "$class" != auto-record ] || want=engine
            [ "$class" != agent-dispose ] || want=dispose
            [ "$class" != data-request ] || want=data-rules
            [ "$by" = "$want" ] || die "TIER 3: $class always waits for the user; only $want.sh does it, after its own checks" 6
            need=0 ;;
        *) die "TIER 3: $class always waits for the user, in every mode" 6 ;;
    esac
    afk="$(afk_json "$session")"
    if [ "$need" -ne 0 ]; then
        [ "$(jq -r .state <<<"$afk")" = on ] || die "NOT DECIDED: AFK is off; ask the user" 6
        [ "$tier" = "$need" ] || die "NOT DECIDED: $class is tier $need, not tier ${tier:-?}" 6
        jq -e --argjson t "$need" '.tiers | index($t) != null' >/dev/null <<<"$afk" || die "NOT DECIDED: tier $need is not in the AFK scope; ask the user" 6
        jq -e --arg l "$lane" '(.lanes | length) == 0 or (.lanes | index($l)) != null' >/dev/null <<<"$afk" || die "NOT DECIDED: lane $lane is not in the AFK scope" 6
        [ "$class" != start-queued ] || [ "$(jq -r .queued <<<"$afk")" = true ] || die "NOT DECIDED: queued ideas are not in the AFK scope" 6
        [ "$class" != answer ] || [ -n "$source" ] || die "NOT DECIDED: an answer must follow from the user's recorded words or a standing answer: quote them with --source" 6
        [ "$need" -ne 2 ] || [ -s "$opinion" ] || die "NOT DECIDED: tier 2 needs the second opinion, from a fresh read-only agent (any kind that preferred-agents allows), as a file (--second-opinion)" 6
    else
        tier="$class"
    fi
    case "$class" in
        no-post | human-node)
            lfile="$(lane_file "$repo" "$lane")"
            [ -f "$lfile" ] || die "NO LANE: $lane" 6
            case "$(automerge_state "$session" "$repo" "$lane")" in on*) ;; *) die "NOT DECIDED: auto-merge is off for lane $lane; the human node waits for the user" 6 ;; esac
            [ "$reversible" = yes ] || die "NOT DECIDED: a human node is decided only when the decision can be undone or does no harm; it waits for the user" 6
            lj="$(read_json "$lfile")" || die "could not read $lfile"
            [ -z "$node" ] || jq -e --arg n "$node" "$HUMAN_JQ"' .graph[$n].human != null or ($c == "no-post" and post_step(.graph; $n))' --arg c "$class" >/dev/null <<<"$lj" || die "NOT DECIDED: $node is no human node (nor, for no-post, a post step) of lane $lane" 6
            posts=0
            ! jq -e --arg n "$node" "$HUMAN_JQ"' posting(.graph; $n)' >/dev/null <<<"$lj" || posts=1
            ! jq -e --arg n "$node" "$HUMAN_JQ"' post_step(.graph; $n)' >/dev/null <<<"$lj" || posts=1
            [ "$class" != human-node ] || [ "$posts" -eq 0 ] || die "TIER 3: a yes at $node posts; under AFK its only answer is not to post (--class no-post)" 6
            [ "$class" != no-post ] || [ "$posts" -eq 1 ] || die "NOT DECIDED: no poster needs ${node:-a done check}; decide it with --class human-node" 6 ;;
    esac
    entry="$(repo_entry "$repo")" && repo="${entry#*$'\t'}"
    update '.decisions = (.decisions // []) | .decisions += [{id: (([.decisions[].id, .decisions_archive_top // 0] | max) + 1), at: $now, tier: $tier, class: $c,
            lane: $l, repo: $r, node: $n, what: $w, why: $y, source: $src, second_opinion: $op, reversible: $rv, undo: $u, seen: false}]' \
        --arg tier "$tier" --arg c "$class" --arg l "$lane" --arg r "$repo" --arg n "$node" --arg w "$what" --arg y "$why" \
        --arg src "$source" --arg op "$opinion" --arg rv "$reversible" --arg u "$undo"
    printf 'DECIDED %s %s\n' "$(jq -r '.decisions[-1].id' <<<"$OUT")" "$class" ;;
list)
    # the archived ones first (all seen, older), then the session file's
    session_json "$session" | jq -r --argjson u "$unseen" --argjson j "$as_json" --slurpfile a <(cat "$archive" 2>/dev/null) \
        '[($a + (.decisions // []))[] | select($u == 0 or .seen != true)] | if $j == 1 then tojson else .[] | "#\(.id) \(.at) tier \(.tier) \(.class) \(.lane)\(if .node != "" then "/" + .node else "" end): \(.what)" end' ;;
digest)
    session_json "$session" | jq -r '
        def cell: gsub("[\r\n]+"; " ") | gsub("\\|"; "\\|");
        [(.decisions // [])[] | select(.seen != true)]
        | if length == 0 then "Nothing was decided while you were away." else
            "Decided while you were away:", "",
            "| # | Lane/node | Decision | Why, source | Tier | Undo |", "|---|---|---|---|---|---|",
            (.[] | "| \(.id) | \(.lane)\(if .node != "" then "/" + .node else "" end) | \(.what | cell) | \(.why | cell)"
                + (if .source != "" then "; " + (.source | cell) else "" end)
                + (if .second_opinion != "" then "; second opinion: " + (.second_opinion | cell) else "" end)
                + " | \(.tier) | " + (if .reversible == "yes" then "yes" elif .reversible == "partly" then "partly" else "**no**" end) + ": \(.undo | cell) |")
          end'
    # what waited: every open question of the open lanes
    waiting="$(bash "$HERE/status.sh" --json --wait 2>/dev/null | jq -r '.[] | select(.section != "closed" and .question != "") | "- \(.lane): \(.question | gsub("[\r\n]+"; " "))"')"
    [ -z "$waiting" ] || printf '\nWaiting for you:\n%s\n' "$waiting" ;;
seen)
    update '.decisions = [(.decisions // [])[] | .seen = true]'
    echo SEEN ;;
esac
