#!/usr/bin/env bash
# shellcheck source-path=SCRIPTDIR
# decide.sh -- the record of what the orchestrator decided, and the digest of it. Kept in the session file.
# Usage:
#   decide.sh add --class C --lane L [--repo DIR] [--node N] --what T --why T [--source T]
#                 --reversible yes|no|partly --undo T [--second-opinion FILE --opinion agrees|disagrees
#                 [--safer "<option>"]] [--session S]
#       record a decision of the orchestrator BEFORE it acts, with AFK on and off (references/needs-person.md).
#       Any class: start-node retry answer choice human-node retry-limit lane-type stuck ... --source: what
#       settles it (the user's words, a document); without it the record says "recommended option".
#       --reversible yes: --undo names the undo, never none. --reversible no: a fresh agent's opinion in a
#       file (--second-opinion), and what it says (--opinion); one that disagrees needs --safer, the option
#       that is taken then. Refused (exit 6), in both modes: a class that needs a person (NEEDS A PERSON:
#       src/person.sh person_class), a class that a standing answer reserves (session.sh add --list standing
#       --limit), a question of a lane with a data mark, startup-answer with no --source, and, with every
#       class, a human node held for a person (src/person.sh node_person); one whose yes posts on a pull
#       request that the lane does not own is decided only with --class no-post. A split of a lane (class split)
#       needs --source "the user: <their words>"; "one lane, not split" does not.
#   decide.sh add --class needs-person --person access|money|secret|final|limit --lane L --what T --why T
#       only the engine (--by engine): one digest line for a note about something that only the user can change (a kept
#       folder, a suggested split): DIGEST <id>; the same open line again prints its id and adds nothing. What the
#       user must do is a NEEDS YOU item, with AFK on and off: lane.sh ask, session.sh add --list needs
#       merge, lane-close, auto-record, agent-dispose and ready-to-merge are recorded only by merge.sh, engine.sh
#       and dispose.sh (--by), which check their own conditions. data-request only by data-rules.sh and
#       fetch.sh (--by data-rules): an audit line, ids only, never a decision without the user.
#   decide.sh list [--unseen] [--json]     the decisions
#   decide.sh over --by engine --lane L [--repo DIR]   (engine.sh) the unseen "ready to merge" line of a lane that is
#       not ready any more, or merged, goes: the digest never says what no longer holds
#   decide.sh over --by item --person P --lane L [--repo DIR] --what T   (session.sh, lane.sh ask) the unseen line of an
#       older release for the item that was added now is marked shown
#   decide.sh digest                       the unseen ones: "Decided" (hard to undo first), then "Needs you"
#   decide.sh seen                         mark them shown
#   --tier N of an older call is accepted and does nothing.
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
# shellcheck source=src/state.sh
. "$HERE/src/state.sh"
# shellcheck source=src/person.sh
. "$HERE/src/person.sh"
# the storage epoch fence: act on nothing in a storage this release does not know (src/epoch.sh)
epoch_guard

USAGE="decide.sh add|over|list|digest|seen [options] (see the header of decide.sh)"
cmd="${1:-}"
case "$cmd" in add | over | list | digest | seen) shift ;; *) usage "$USAGE" ;; esac
class="" person="" says="" safer="" lane="" repo="$(pwd)" node="" what="" why="" source="" opinion="" reversible="" undo="" session="" by="" unseen=0 as_json=0
while [ $# -gt 0 ]; do
    case "$1" in
        --tier) need_value "$1" $#; echo "NOTE: --tier is gone and does nothing" >&2; shift 2 ;;
        --person) need_value "$1" $#; person="$2"; shift 2 ;;
        --opinion) need_value "$1" $#; says="$2"; shift 2 ;;
        --safer) need_value "$1" $#; safer="$2"; shift 2 ;;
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
    if [ -z "$class" ] || [ -z "$lane" ] || [ -z "$what" ] || [ -z "$why" ]; then usage "$USAGE"; fi
    for t in "$what" "$why" "$source" "$undo" "$safer"; do
        ! looks_secret "$t" || die "SECRET: that looks like a token, key or password; it is never stored" 2
    done
    entry="$(repo_entry "$repo")" && root="${entry#*$'\t'}" || root="$repo"
    tier=orchestrator
    case "$class" in
    needs-person | ready-to-merge)
        if [ "$class" = needs-person ]; then
            person_ok "$person" || { person_refusal >&2; exit 6; }
            [ "$by" = engine ] || die "NOT RECORDED: what only the user can do is an item under NEEDS YOU, with AFK on too: lane.sh ask --lane L --person $person (the lane waits for it), or session.sh add --list needs --person $person --lane L (the rest of the lane goes on)" 6
        else [ "$by" = engine ] || die "NOT RECORDED: $class is written only by engine.sh" 6; fi
        tier="$class" reversible="${reversible:-no}" undo="${undo:-none}"
        # the same line again (not shown yet, or of this AFK period): one line, one id
        since="$(afk_json "$session" | jq -r '.since // ""')"
        had="$(session_json "$session" | jq -r --arg c "$class" --arg p "$person" --arg l "$lane" --arg r "$root" --arg w "$what" --arg s "$since" '[(.decisions // [])[]
            | select(.class == $c and (.person // "") == $p and .lane == $l and .repo == $r and .what == $w and (.seen != true or ($s != "" and .at >= $s))) | .id][-1] // empty')"
        [ -z "$had" ] || { printf 'DIGEST %s\n' "$had"; exit 0; } ;;
    merge | lane-close | agent-dispose | auto-record | data-request)
        want=merge
        [ "$class" != lane-close ] && [ "$class" != auto-record ] || want=engine
        [ "$class" != agent-dispose ] || want=dispose
        [ "$class" != data-request ] || want=data-rules
        [ "$by" = "$want" ] || die "NOT DECIDED: only $want.sh does $class, after its own checks" 6
        [ -n "$undo" ] || usage "$USAGE"
        tier="$class" ;;
    *)
        [ -n "$undo" ] || usage "$USAGE"
        case "$reversible" in yes | no | partly) ;; *) die "--reversible must be yes, no or partly" 2 ;; esac
        needs_person() { die "NEEDS A PERSON ($1): $2; it is never decided, with AFK on or off: --person $1 (references/needs-person.md)" 6; }
        r="$(person_class "$class")"
        [ -z "$r" ] || needs_person "$r" "$class"
        # one idea is one lane: only the user splits it; what is decided here is "one lane, not split"
        if [ "$class" = split ]; then
            case "$what" in "one lane"*) ;; *)
                case "$source" in "the user: "?*) ;; *) needs_person limit "only the user splits a lane (--source \"the user: <their words>\"); without their yes record \"one lane, not split\" and go on in one lane" ;; esac ;;
            esac
        fi
        lfile="$(lane_file "$repo" "$lane" 2>/dev/null)" lj='{}'
        [ -z "$lfile" ] || [ ! -f "$lfile" ] || lj="$(read_json "$lfile")" || die "could not read $lfile"
        # what holds a human node (src/person.sh node_person) holds it for every class, not for the class word alone
        also=()
        if [ -n "$node" ] && jq -e --arg n "$node" '.graph[$n].human != null' >/dev/null 2>&1 <<<"$lj"; then
            also=(human-node)
            ! jq -e --arg n "$node" "$STATE_JQ"' plan_approval_node($n)' >/dev/null 2>&1 <<<"$lj" || also+=(plan-approval)
        fi
        # a marked lane (data rules, phase 6): no decision on its questions without the user
        case "$class${also[0]:+ human}" in answer | choice | human-node | no-post | startup-answer | plan-approval | *" human")
            [ -z "$(jq -r '(.data.tags // []) | join(",")' <<<"$lj")" ] || needs_person secret "lane $lane has a data mark" ;;
        esac
        # the user's own limit wins over every rule here
        r="$(person_limit "$(session_json "$session")" "$root" "$lane" "$class" ${also[@]+"${also[@]}"})"
        [ -z "$r" ] || needs_person limit "the user said \"$r\""
        # a yes that posts for another person: only not to post is a decision
        [ -z "${also[0]:-}" ] || [ "$class" = no-post ] ||
            [ -z "$(jq -r --arg n "$node" "$STATE_JQ$HUMAN_JQ$PERSON_JQ"' node_person($n; [])' <<<"$lj")" ] ||
            needs_person final "a yes at $node posts on a pull request; decide not to post (--class no-post)"
        [ "$class" != startup-answer ] || [ -n "$source" ] || needs_person access "a startup dialog with no standing answer (--source)"
        if [ "$reversible" = yes ]; then
            case "$undo" in none | no | -) die "NOT DECIDED: --reversible yes needs the command that undoes it (--undo)" 6 ;; esac
        elif [ "$reversible" = no ] && [ "$by" != engine ]; then
            [ -s "$opinion" ] || die "NOT DECIDED: it cannot be undone, so it needs the opinion of a fresh read-only agent, as a file (--second-opinion FILE --opinion agrees|disagrees)" 6
            case "$says" in
                agrees) ;;
                disagrees) [ -n "$safer" ] || die "NOT DECIDED: the second opinion disagrees: take the option that can be undone, else the one that changes the least (--safer \"<option>\"), and go on" 6
                    why="$why (the second opinion disagrees with: $what)" what="$safer" ;;
                *) die "NOT DECIDED: say what the second opinion says: --opinion agrees or disagrees" 6 ;;
            esac
        fi
        case "$class" in no-post | human-node)
            [ "$lj" != '{}' ] || die "NO LANE: $lane" 6
            [ -z "$node" ] || jq -e --arg n "$node" "$HUMAN_JQ"' .graph[$n].human != null or ($c == "no-post" and post_step(.graph; $n))' --arg c "$class" >/dev/null <<<"$lj" || die "NOT DECIDED: $node is no human node (nor, for no-post, a post step) of lane $lane" 6
            posts=0
            ! jq -e --arg n "$node" "$HUMAN_JQ"' posting(.graph; $n) or post_step(.graph; $n)' >/dev/null <<<"$lj" || posts=1
            [ "$class" != human-node ] || [ "$posts" -eq 0 ] || needs_person final "a yes at $node posts on a pull request; decide not to post (--class no-post)"
            [ "$class" != no-post ] || [ "$posts" -eq 1 ] || die "NOT DECIDED: no poster needs ${node:-a done check}; decide it with --class human-node" 6 ;;
        esac
        source="${source:-recommended option}" ;;
    esac
    [ "$class" = needs-person ] || person=""
    update '.decisions = (.decisions // []) | .decisions += [{id: (([.decisions[].id, .decisions_archive_top // 0] | max) + 1), at: $now, tier: $tier, class: $c,
            lane: $l, repo: $r, node: $n, what: $w, why: $y, source: $src, second_opinion: $op, reversible: $rv, undo: $u, seen: false}
            + (if $p != "" then {person: $p} else {} end)]' \
        --arg tier "$tier" --arg c "$class" --arg l "$lane" --arg r "$root" --arg n "$node" --arg w "$what" --arg y "$why" --arg p "$person" \
        --arg src "$source" --arg op "$opinion" --arg rv "$reversible" --arg u "$undo"
    id="$(jq -r '.decisions[-1].id' <<<"$OUT")"
    case "$class" in needs-person | ready-to-merge) printf 'DIGEST %s\n' "$id" ;; *) printf 'DECIDED %s %s\n' "$id" "$class" ;; esac ;;
over)
    [ "$by" = engine ] || [ "$by" = item ] && [ -n "$lane" ] || die "NOT REMOVED: over is run only by engine.sh, session.sh and lane.sh" 6
    entry="$(repo_entry "$repo")" && root="${entry#*$'\t'}" || root="$repo"
    if [ "$by" = item ]; then
        update '.decisions = [(.decisions // [])[] | if .class == "needs-person" and .seen != true and (.person // "") == $p and .lane == $l and .repo == $r and .what == $w then .seen = true else . end]' \
            --arg p "$person" --arg l "$lane" --arg r "$root" --arg w "$what"
        echo OVER; exit 0
    fi
    update '.decisions = [(.decisions // [])[] | select((.class == "ready-to-merge" and .lane == $l and .repo == $r and .seen != true) | not)]' --arg l "$lane" --arg r "$root"
    echo OVER ;;
list)
    # the archived ones first (all seen, older), then the session file's
    session_json "$session" | jq -r --argjson u "$unseen" --argjson j "$as_json" --slurpfile a <(cat "$archive" 2>/dev/null) \
        '[($a + (.decisions // []))[] | select($u == 0 or .seen != true)] | if $j == 1 then tojson else .[] | "#\(.id) \(.at) \(.class) \(.lane)\(if .node != "" then "/" + .node else "" end): \(.what)" end' ;;
digest)
    session_json "$session" | jq -r '
        def cell: gsub("[\r\n]+"; " ");
        def at: .lane + (if .node != "" then "/" + .node else "" end);
        def person: .class | IN("needs-person", "ready-to-merge");
        [(.decisions // [])[] | select(.seen != true)] as $d
        | [$d[] | select(person | not)] as $done | [$d[] | select(person)] as $you
        | if ($d | length) == 0 then "Nothing was decided. What only you can do waits under NEEDS YOU." else
            (if ($done | length) > 0 then "Decided", ($done | sort_by(if .reversible == "no" then 0 elif .reversible == "partly" then 1 else 2 end)[]
                | "- #\(.id) \(at): \(.what | cell). Why: \(.why | cell) (\(.source | cell)). Undo: \(if .reversible == "no" then "**not possible**" else (.undo | cell) end)") else empty end),
            (if ($you | length) > 0 then "Needs you", ($you[] | if .class == "ready-to-merge" then "- #\(.id) ready to merge: \(.lane): \(.what | cell)"
                else "- #\(.id) (\(.person)) \(at): \(.what | cell)" end) else empty end) end' ;;
seen)
    update '.decisions = [(.decisions // [])[] | .seen = true]'
    echo SEEN ;;
esac
