#!/usr/bin/env bash
# shellcheck source-path=SCRIPTDIR
# post-check.sh -- verify one posted review round through the API, read-only, then record its URLs.
# Usage: post-check.sh --lane L --node N --review ID --summary FILE [--reply COMMENT-ID]... [--repo DIR]
# N is a post step (src/state.sh post_of: a poster that needs a reviewer). The checks of
# references/reviews.md, step 5 and 6, for the lane's own pull request (lane.sh: .pr, else the facts):
#   - review ID is COMMENTED (never APPROVED or CHANGES_REQUESTED), at the head the review node ran on,
#     and its body equals FILE (the summary, references/review-summary.md);
#   - no review at that head is APPROVED or CHANGES_REQUESTED;
#   - the pull request is still OPEN, and its draft flag is the one the facts cache holds;
#   - each --reply is a reply (in_reply_to_id set).
# All hold: lane.sh posted --review <its html_url> --url <each inline comment, then each reply>
# --head <its commit>, then POST OK <lane> <node> <url> (<n> inline, <n> replies). Else one
# POST BAD: <what> line each, nothing recorded, exit 6.
# Why a script: the post must be checked against the reviewed head and the summary file, field by
# field, before the node can be done (lane.sh refuses a post step's pass without this record).
# It posts, edits and deletes nothing: only GET calls, through gh_call (src/gh.sh).
# Exit codes: 0 ok, 1 error, 2 usage, 6 the post does not hold.
# shellcheck disable=SC2016
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=src/common.sh
. "$HERE/src/common.sh"
# shellcheck source=src/gh.sh
. "$HERE/src/gh.sh"
# shellcheck source=src/state.sh
. "$HERE/src/state.sh"

USAGE="post-check.sh --lane L --node N --review ID --summary FILE [--reply COMMENT-ID]... [--repo DIR]"
repo="$(pwd)" lane="" node="" review="" summary="" replies=()
while [ $# -gt 0 ]; do
    case "$1" in
        --repo) need_value "$1" $#; repo="$2"; shift 2 ;;
        --lane) need_value "$1" $#; lane="$2"; shift 2 ;;
        --node) need_value "$1" $#; node="$2"; shift 2 ;;
        --review) need_value "$1" $#; review="$2"; shift 2 ;;
        --summary) need_value "$1" $#; summary="$2"; shift 2 ;;
        --reply) need_value "$1" $#; replies+=("$2"); shift 2 ;;
        *) usage "$USAGE" ;;
    esac
done
[ -n "$lane" ] && [ -n "$node" ] && [ -n "$review" ] && [ -n "$summary" ] || usage "$USAGE"
case "$review" in *[!0-9]*) die "--review must be the review's numeric id" 2 ;; esac
for c in ${replies[@]+"${replies[@]}"}; do case "$c" in '' | *[!0-9]*) die "--reply must be a comment's numeric id" 2 ;; esac; done
[ -f "$summary" ] || die "no such file: $summary" 2
require_tools jq yq git
file="$(lane_file "$repo" "$lane")"
[ -f "$file" ] || die "NO LANE: $lane" 6
lj="$(read_json "$file")" || die "could not read $file"
rnode="$(jq -r --arg n "$node" "$STATE_JQ"' post_of($n) // ""' <<<"$lj")"
[ -n "$rnode" ] || die "NOT A POST STEP: $node is no poster node that needs a reviewer node" 6
pr="$(jq -r "$STATE_JQ"' lane_pr' <<<"$lj")"
[[ "$pr" =~ ^https://[^/]+/([^/]+)/([^/]+)/pull/([0-9]+) ]] || die "NO PR: lane $lane has no pull request URL" 6
api="repos/${BASH_REMATCH[1]}/${BASH_REMATCH[2]}/pulls"
num="${BASH_REMATCH[3]}"
head="$(jq -r --arg r "$rnode" '.nodes[$r].head // ""' <<<"$lj")"
draft="$(jq -r '.facts.pr.isDraft // "" | tostring' <<<"$lj")"

get() { gh_call "$@" 2>&1; }
bad=""
fail() { bad="$bad$1"$'\n'; }
rv="$(get api "$api/$num/reviews/$review")" || die "gh: could not read review $review: $(head -1 <<<"$rv")" 1
jq -e 'type == "object"' >/dev/null 2>&1 <<<"$rv" || die "gh: review $review is no JSON object: $(head -1 <<<"$rv")" 1
state="$(jq -r '.state // ""' <<<"$rv")" commit="$(jq -r '.commit_id // ""' <<<"$rv")" url="$(jq -r '.html_url // ""' <<<"$rv")"
[ "$state" = COMMENTED ] || fail "review $review is ${state:-without a state}, not COMMENTED"
[ -z "$head" ] || [ "$commit" = "$head" ] || fail "review $review is at ${commit:-no commit}, not the reviewed head $head"
# the body as the summary file holds it, one trailing newline aside
[ "$(jq -r '.body // ""' <<<"$rv")" = "$(cat "$summary")" ] || fail "the body of review $review is not the summary ($summary)"
all="$(get api "$api/$num/reviews")" || die "gh: could not read the reviews: $(head -1 <<<"$all")" 1
while IFS=$'\t' read -r id st; do
    [ -n "$id" ] && fail "review $id at the reviewed head is $st"
done < <(jq -r --arg h "${head:-$commit}" '.[]? | select(.commit_id == $h and (.state | IN("APPROVED", "CHANGES_REQUESTED"))) | "\(.id)\t\(.state)"' <<<"$all")
pv="$(get pr view "$pr" --json state,isDraft)" || die "gh: could not read $pr: $(head -1 <<<"$pv")" 1
[ "$(jq -r '.state // ""' <<<"$pv")" = OPEN ] || fail "the pull request is $(jq -r '.state // "unknown"' <<<"$pv"), not OPEN"
[ -z "$draft" ] || [ "$(jq -r '.isDraft | tostring' <<<"$pv")" = "$draft" ] || fail "the pull request's draft flag changed (was $draft)"
cm="$(get api "$api/$num/reviews/$review/comments")" || die "gh: could not read the comments of review $review: $(head -1 <<<"$cm")" 1
links=()
while IFS= read -r l; do [ -z "$l" ] || links+=(--url "$l"); done < <(jq -r '.[]? | .html_url // empty' <<<"$cm")
inline=$((${#links[@]} / 2))
for c in ${replies[@]+"${replies[@]}"}; do
    rp="$(get api "$api/comments/$c")" || { fail "reply $c could not be read"; continue; }
    [ "$(jq -r '.in_reply_to_id // "" | tostring' <<<"$rp")" != "" ] || { fail "comment $c is no reply in a thread"; continue; }
    links+=(--url "$(jq -r '.html_url' <<<"$rp")")
done
[ -n "$url" ] || fail "review $review has no html_url"
if [ -n "$bad" ]; then
    printf 'POST BAD: %s\n' "${bad%$'\n'}" | sed '2,$s/^/POST BAD: /'
    exit 6
fi
out="$(bash "$HERE/lane.sh" posted --repo "$repo" --lane "$lane" --node "$node" --review "$url" ${links[@]+"${links[@]}"} --head "$commit" 2>&1)" ||
    die "lane.sh posted: $out" 1
printf 'POST OK %s %s %s (%s inline, %s replies)\n' "$lane" "$node" "$url" "$inline" "${#replies[@]}"
