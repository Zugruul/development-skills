#!/usr/bin/env bash
# shellcheck source-path=SCRIPTDIR
# post-copy.sh -- write the posting copy of one posted review round from what GitHub stored, read-only.
# Usage: post-copy.sh --lane L --node N --review ID --out FILE [--repo DIR]
# The poster's last step (roles/poster.md): N is the post step, ID the review it posted, FILE its
# posting copy (<report>.posting.md). It reads the review, every page of the pull request's review
# comments, and writes FILE in the draft format post-check.sh reads (references/review-brief.md):
#   - "Reviewed at <commit>." with the reviewed head (the review node's head, else the review's commit);
#   - ## Replies: one "### <URL of the comment replied to>" item for each reply by the review's author
#     since the post step started (its run), its body as stored;
#   - ## Findings: one "### Inline comment <id>" item for each inline comment of review ID, with its
#     "- Where: `<path>`, lines <start>-<end>" line and its body as stored.
# An empty section says "none". Then one REPLY <id> <url> line each and COPY OK <file> (<n> inline, <n> replies).
# Why a script: a copy typed by hand from the draft drifts from the post (a paraphrase, a dropped
# comment, a missing line); post-check.sh compares the copy with GitHub byte for byte.
# It posts, edits and deletes nothing: only GET calls, through gh_call (src/gh.sh).
# Exit codes: 0 ok, 1 error, 2 usage, 6 no such lane, post step or pull request.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=src/common.sh
. "$HERE/src/common.sh"
# shellcheck source=src/gh.sh
. "$HERE/src/gh.sh"
# shellcheck source=src/state.sh
. "$HERE/src/state.sh"
# the storage epoch fence: act on nothing in a storage this release does not know (src/epoch.sh)
epoch_guard

USAGE="post-copy.sh --lane L --node N --review ID --out FILE [--repo DIR]"
repo="$(pwd)" lane="" node="" review="" outf=""
while [ $# -gt 0 ]; do
    case "$1" in
        --repo) need_value "$1" $#; repo="$2"; shift 2 ;;
        --lane) need_value "$1" $#; lane="$2"; shift 2 ;;
        --node) need_value "$1" $#; node="$2"; shift 2 ;;
        --review) need_value "$1" $#; review="$2"; shift 2 ;;
        --out) need_value "$1" $#; outf="$2"; shift 2 ;;
        *) usage "$USAGE" ;;
    esac
done
[ -n "$lane" ] && [ -n "$node" ] && [ -n "$review" ] && [ -n "$outf" ] || usage "$USAGE"
case "$review" in *[!0-9]*) die "--review must be the review's numeric id" 2 ;; esac
require_tools jq yq git
file="$(lane_file "$repo" "$lane")"
[ -f "$file" ] || die "NO LANE: $lane" 6
lj="$(read_json "$file")" || die "could not read $file"
# shellcheck disable=SC2016
rnode="$(jq -r --arg n "$node" "$STATE_JQ"' post_of($n) // ""' <<<"$lj")"
[ -n "$rnode" ] || die "NOT A POST STEP: $node is no poster node that needs a reviewer node" 6
pr="$(jq -r "$STATE_JQ"' lane_pr' <<<"$lj")"
[[ "$pr" =~ ^https://[^/]+/([^/]+)/([^/]+)/pull/([0-9]+) ]] || die "NO PR: lane $lane has no pull request URL" 6
api="repos/${BASH_REMATCH[1]}/${BASH_REMATCH[2]}/pulls/${BASH_REMATCH[3]}"
head="$(jq -r --arg r "$rnode" '.nodes[$r].head // ""' <<<"$lj")"
# the post step's run began at <epoch>-<pid>: the same window post-check.sh reads
since="$(jq -r --arg n "$node" '(.nodes[$n].run // "") | split("-")[0] | tonumber? // 0' <<<"$lj")"

cf="$(mktemp)" || die "could not create a temporary file"
trap 'rm -f "$cf" "$cf.out" "$cf.err"' EXIT
# stdout alone is the JSON (gh_call keeps only the JSON); stderr only for a failure's message
rv="$(gh_call api "$api/reviews/$review" 2>"$cf.err")" || die "gh: could not read review $review: $(head -1 "$cf.err")" 1
jq -e 'type == "object"' >/dev/null 2>&1 <<<"$rv" || die "gh: review $review is no JSON object: $(head -1 <<<"$rv")" 1
cm="$(gh_call api "$api/comments" --paginate 2>"$cf.err")" || die "gh: could not read the review comments: $(head -1 "$cf.err")" 1
jq -cs 'add // []' <<<"$cm" >"$cf" 2>/dev/null || die "gh: the review comments are no JSON: $(head -1 <<<"$cm")" 1

# shellcheck disable=SC2016
jq -r --argjson r "$rv" --argjson id "$review" --argjson since "$since" --arg head "$head" --arg pr "$pr" '
    def epoch: (. // "") | (sub("\\.[0-9]+Z$"; "Z") | fromdateiso8601?) // 0;
    def rng: (.start_line // .line) as $a | if $a != .line then "lines \($a)-\(.line)" else "line \(.line)" end;
    . as $c | ($r.user.login // "") as $me
    | [$c[] | select(.pull_request_review_id == $id and .in_reply_to_id == null)] as $inline
    | [$c[] | select((.user.login // "") == $me and .in_reply_to_id != null and (.created_at | epoch) >= $since)] as $replies
    | "# Posting copy: review \($id) - \($pr)", "",
      "Reviewed at \(if $head != "" then $head else ($r.commit_id // "") end).", "",
      "## Replies",
      (if ($replies | length) == 0 then "none" else empty end),
      ($replies[] | .in_reply_to_id as $t
        | "### \(([$c[] | select(.id == $t)][0].html_url // "") as $u | if ($u | test("discussion_r")) then $u else "\($pr)#discussion_r\($t)" end)",
          (.body // ""), ""),
      "", "## Findings",
      (if ($inline | length) == 0 then "none" else empty end),
      ($inline[] | "### Inline comment \(.id)", "- Where: `\(.path)`, \(rng)", "", (.body // ""), ""),
      ($inline[] | "INLINE\t\(.id)"), ($replies[] | "REPLY\t\(.id) \(.html_url // "")")
    ' "$cf" >"$cf.out" || die "could not build the posting copy from the API answers" 1
grep -v -E $'^(INLINE|REPLY)\t' "$cf.out" >"$outf" || die "could not write $outf" 1
sed -n $'s/^REPLY\t/REPLY /p' "$cf.out"
printf 'COPY OK %s (%s inline, %s replies)\n' "$outf" "$(grep -c $'^INLINE\t' "$cf.out")" "$(grep -c $'^REPLY\t' "$cf.out")"
