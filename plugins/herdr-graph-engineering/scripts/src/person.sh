#!/usr/bin/env bash
# src/person.sh -- sourced by the scripts one level up; not run by itself.
# The one list of the reasons that need a person (references/needs-person.md), for AFK on and off. Every
# other question is a decision that the orchestrator makes now and records (decide.sh add).
# shellcheck disable=SC2016

PERSON_REASONS="access money secret final limit"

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
