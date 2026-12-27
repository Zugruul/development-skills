#!/usr/bin/env bash
# src/person.sh -- sourced by the scripts one level up; not run by itself.
# The one list of the reasons that need a person (references/needs-person.md), for AFK on and off. Every
# other question is a decision that the orchestrator makes now and records (decide.sh add).
# shellcheck disable=SC2016

# person_ok REASON: 0 when REASON is one of the list
person_ok() {
    case "$1" in access | money | secret | final | limit) return 0 ;; *) return 1 ;; esac
}

# person_refusal: what a caller reads that asks the user with no reason of the list
person_refusal() {
    printf '%s\n' "DECIDE IT: this is no item for the user. Take the recommended option, record it" \
        "(decide.sh add), and go on. Only access, money, secret, final or limit needs a" \
        "person: then pass --person REASON (references/needs-person.md)."
}

# person_class CLASS: the reason that a decision class always has (decide.sh add refuses it), or nothing.
# A merge check, a gate, a review, a done criterion or a setting of the user is a limit: a decision never
# drops one.
person_class() {
    case "$1" in
        access | money | secret | final | limit) printf '%s' "$1" ;;
        login | sign-in | permission | permission-prompt | licence | license | terms) printf access ;;
        spend | buy | pay) printf money ;;
        secrets | token | protected-data) printf secret ;;
        delete | delete-* | discard | discard-* | cleanup-remove | clear | force-push | post-comment | post-review | approve | request-changes | send-message | message) printf final ;;
        drop-check | skip-gate | skip-review | done-criterion | merge-hold | settings | widen-scope | hotfix) printf limit ;;
    esac
}

# person_limit SESSION-JSON REPO LANE CLASS...: the user's own words that reserve one of the classes, or
# nothing: a standing answer recorded with session.sh add --list standing --limit CLASS[,CLASS]
person_limit() {
    local sj="$1" r="$2" l="$3"
    shift 3
    jq -r --arg r "$r" --arg l "$l" '[(.standing // [])[] | select(((.limit // []) | any(. as $c | $c == "all" or ($ARGS.positional | index($c)) != null))
            and ((.lane // "") == "" or .lane == $l) and ((.repo // "") == "" or $r == "" or .repo == $r)) | .text][0] // empty
        | gsub("[\r\n]+"; " ")' --args "$@" <<<"$sj" 2>/dev/null
}

# person_gate REASON SESSION LANE REPO WHAT WHY [NODE]: the one gate of every item for the user (session.sh add
# --list needs, lane.sh ask). 0: AFK is off and REASON is of the list, the caller adds its item. With AFK on it
# writes the digest line in place of the item, prints DIGEST <id> and exits 0. No reason: the refusal, exit 6.
person_gate() {
    local out
    person_ok "$1" || { person_refusal >&2; exit 6; }
    [ "$(afk_json "$2" | jq -r .state)" = on ] || return 0
    out="$(bash "$HERE/decide.sh" add --session "$2" --class needs-person --person "$1" --lane "${3:-session}" --repo "${4:-$(pwd)}" \
        --what "$5" --why "${6:-only the user can do it}" ${7:+--node "$7"} 2>&1)" || die "the digest line could not be written: $(head -1 <<<"$out")" 1
    printf '%s\n' "$out"
    exit 0
}

# HUMAN_JQ def node_person($n): the reason that holds the decision of node $n for a person, or "": the lane has a
# data mark, a yes would post on another person's pull request, or ($lim, from person_limits) the user reserved it.
# PERSON_JQ def question_person: the same for an open question; a question of an older release names no reason
# shellcheck disable=SC2034
PERSON_JQ='
    def node_person($n; $lim): . as $l
        | if ((.data.tags // []) | length) > 0 then "secret"
          elif .graph[$n].human != null and posting(.graph; $n) then "final"
          elif any($lim[]; . == "all" or . == "human-node" or (. == "plan-approval" and ($l | plan_approval_node($n)))) then "limit"
          else "" end;
    def question_person($q; $lim): if ($q.person // "") != "" then $q.person
        elif ((.data.tags // []) | length) > 0 or $q.kind == "data-request" then "secret"
        elif ($q.kind // "") | IN("merge", "proposal") then "limit"
        elif $q.kind == "ingest-error" or (($q.source // "") | startswith("step:")) then "access"
        elif ($q.node // "") != "" and .graph[$q.node].human != null then node_person($q.node; $lim)
        else "" end;'

# person_limits SESSION REPO LANE: the classes that the user reserved for this lane, a JSON array
person_limits() {
    session_json "$1" | jq -c --arg r "$2" --arg l "$3" '[(.standing // [])[] | select(((.lane // "") == "" or .lane == $l) and ((.repo // "") == "" or .repo == $r))
        | (.limit // [])[]] | unique' 2>/dev/null || echo '[]'
}
