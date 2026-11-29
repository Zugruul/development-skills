#!/usr/bin/env bash
# shellcheck source-path=SCRIPTDIR
# findings-check.sh -- one review finding, one commit (atomic lanes). A fix commit has one
# trailer, "Review-Finding: R1-F2". Run it with the lane checkout as the current folder.
# Usage:
#   findings-check.sh --commit SHA --open "IDS" [--gate-fix]
#       the implementer, before a push: only that commit. Its one id is in --open; a commit
#       with no trailer needs --gate-fix, which the orchestrator still has to confirm.
#   findings-check.sh --lane L --repo R --require "IDS" [--gate-fix SHA]...
#       the orchestrator, before it records impl: every commit since the head the last review
#       saw (without the base's commits and merges). Each required id has exactly one commit;
#       a commit with no trailer is named by --gate-fix SHA (matched to a failed gate log).
#       From the lane file: .nodes.review.head, .inputs.base and the notes "waive ID: WORDS",
#       "duplicate ID=ID" and "accept-trailer SHA: WORDS" (skips that commit, covers its ids).
# Why a script: a missing, doubled or wrong trailer is easy to miss and cannot be repaired
# once pushed. It only reads.
# Prints FINDINGS OK, or one PROBLEM line each. Exit codes: 0 ok, 1 error, 2 usage, 6 problems.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=src/common.sh
. "$HERE/src/common.sh"

USAGE='findings-check.sh (--commit SHA --open IDS [--gate-fix] | --lane L --repo R --require IDS [--gate-fix SHA]...)'
lane="" repo="" one="" open="" require="" gatefix=0 fixes=""
while [ $# -gt 0 ]; do
    case "$1" in
        --lane) need_value "$1" $#; lane="$2"; shift 2 ;;
        --repo) need_value "$1" $#; repo="$2"; shift 2 ;;
        --commit) need_value "$1" $#; one="$2"; shift 2 ;;
        --open) need_value "$1" $#; open="$2"; shift 2 ;;
        --require) need_value "$1" $#; require="$2"; shift 2 ;;
        --gate-fix)
            case "${2:-}" in
                '' | --*) gatefix=1; shift ;;
                *) fixes="$fixes $2"; shift 2 ;;
            esac ;;
        *) usage "$USAGE" ;;
    esac
done
[ -n "$one" ] || { [ -n "$lane" ] && [ -n "$repo" ]; } || usage "$USAGE"
require_tools git

ids_of() { git log -1 --format='%(trailers:key=Review-Finding,valueonly,separator=%x2C)' "$1" | tr ',' ' ' | xargs; }
bad=0
problem() {
    echo "PROBLEM: $*"
    bad=1
}
finish() {
    [ "$bad" = 0 ] || exit 6
    echo "FINDINGS OK"
    exit 0
}

if [ -n "$one" ]; then
    c="$(git rev-parse --verify "$one^{commit}")" || die "no such commit: $one"
    ids="$(ids_of "$c")" s="${c:0:7}"
    if [ -z "$ids" ]; then
        if [ "$gatefix" = 1 ]; then
            echo "GATE FIX $s: the orchestrator confirms it"
        else
            problem "$s has no Review-Finding trailer (a gate fix needs --gate-fix)"
        fi
    elif [ "$gatefix" = 1 ]; then
        problem "$s is called a gate fix but names $ids"
    elif [ "$(wc -w <<<"$ids")" -ne 1 ]; then
        problem "$s names more than one finding: $ids"
    else
        case " $open " in *" $ids "*) ;; *) problem "$s names $ids, which is not open" ;; esac
    fi
    finish
fi

require_tools jq yq
file="$(lane_file "$repo" "$lane")" || exit 1
[ -f "$file" ] || die "NO LANE: $lane" 6
l="$(read_json "$file")" || die "could not read $file"
since="$(jq -r '.nodes.review.head // ""' <<<"$l")" base="$(jq -r '.inputs.base // ""' <<<"$l")"
[ -n "$since" ] || die "NO REVIEW HEAD: lane $lane has no reviewed commit yet" 6
[ -n "$base" ] || die "NO INPUT: lane $lane needs the input base" 2
note() { jq -r --arg re "$1" '.notes[]?.text | capture($re) | .v' <<<"$l" | tr '\n' ' '; }
waived=" $(note '^waive (?<v>R[0-9]+-F[0-9]+):') "
dups=" $(note '^duplicate (?<v>R[0-9]+-F[0-9]+=R[0-9]+-F[0-9]+)') "
accepted="$(note '^accept-trailer (?<v>[0-9a-f]{7,40}):')"
seen=" "
list="$(git rev-list --reverse --first-parent --no-merges "$since..HEAD" "^$base")" || die "could not list the commits since $since"
for c in $list; do
    ids="$(ids_of "$c")" s="${c:0:7}"
    hit=0
    for a in $accepted; do case "$c" in "$a"*) hit=1 ;; esac; done
    if [ "$hit" = 1 ]; then
        for i in $ids; do seen="$seen$i "; done
        continue
    fi
    if [ -z "$ids" ]; then
        ok=0
        for g in $fixes; do case "$c" in "$g"*) ok=1 ;; esac; done
        [ "$ok" = 1 ] || problem "$s has no Review-Finding trailer and is not a named gate fix"
        continue
    fi
    if [ "$(wc -w <<<"$ids")" -ne 1 ]; then
        problem "$s names more than one finding: $ids"
        continue
    fi
    case "$dups" in *" $ids="*) problem "$s names $ids, a duplicate"; continue ;; esac
    case "$waived" in *" $ids "*) problem "$s names $ids, which is waived"; continue ;; esac
    case " $require " in *" $ids "*) ;; *) problem "$s names the unknown id $ids"; continue ;; esac
    case "$seen" in *" $ids "*) problem "$ids has more than one commit ($s)" ;; esac
    seen="$seen$ids "
done
for i in $require; do
    case "$waived" in *" $i "*) continue ;; esac
    case "$dups" in *" $i="*) continue ;; esac
    case "$seen" in *" $i "*) ;; *) problem "$i has no commit" ;; esac
done
finish
