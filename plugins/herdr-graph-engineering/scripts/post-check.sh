#!/usr/bin/env bash
# shellcheck source-path=SCRIPTDIR
# post-check.sh -- verify one posted review round through the API, read-only, then record its URLs.
# Usage: post-check.sh --lane L --node N --review ID --summary FILE --posting FILE [--reply COMMENT-ID]... [--repo DIR]
# N is a post step (src/state.sh post_of: a poster that needs a reviewer). FILE after --posting is the
# posting file the post was made from (references/review-brief.md, draft format: the reviewer's output,
# or the poster's corrected copy when it reported deviations). The checks of references/reviews.md,
# step 5 and 6, for the lane's own pull request (lane.sh: .pr, else the facts):
#   - the posting file is whole before anything is compared: its ## Findings and ## Replies sections
#     (each empty, "none" or "none (<reason>)" outside its ### items), every finding with a Where line (file and lines)
#     and a comment body, every reply with a #discussion_r<id> URL and its text (the lines after its
#     "Verdict: <word>" line; a one-line "Verdict: <text>" alone, more than a verdict word: that
#     text), and a "Reviewed at
#     <commit>" line equal to the reviewed head; the summary holds its "Prompt for AI Agents" block, unless
#     it is a round of no findings ("**0 findings.**" alone, references/review-summary.md) or of
#     non-blocking findings only ("(0 blocking, <M> non-blocking)" in its count line);
#   - the pull request is still at the reviewed head (headRefOid): a moved head means a new round;
#   - review ID is COMMENTED (never APPROVED or CHANGES_REQUESTED), at the head the review node ran on,
#     and its body equals the summary file (references/review-summary.md);
#   - this post made no other review: no review by its author since the post step started (its run)
#     approves or requests changes at that head, and none is a second review (a reply's own review
#     aside). An earlier review of the same account, or another reviewer's approval, is no event of
#     this post: the latter is named in a NOTE line, neither is refused;
#   - the pull request is still OPEN, and its draft flag is the one the facts cache holds (true or false);
#   - the inline comments of review ID are exactly the posting file's findings: each on its file and
#     line range, with its comment body; none missing, none extra;
#   - the --reply comments are exactly the posting file's replies: each in the thread of the comment
#     its "### <URL>" names, with its text; none missing, none extra, and no reply by the post's
#     author since the post step started left unreported. Without --reply, the replies are those
#     replies by the post's author since the post step started (the ones post-copy.sh writes).
# Lists are read on every page (gh api --paginate). All hold: lane.sh posted --review <its html_url>
# --url <each inline comment, then each reply> --head <its commit> --path <the summary file>, then
# POST OK <lane> <node> <url> (<n> inline, <n> replies). Else one POST BAD: <what> line each, nothing
# recorded, exit 6.
# Why a script: the post must be checked against the reviewed head, the summary and the posting file,
# item by item, before the node can be done (lane.sh refuses a post step's pass without this record).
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
# the storage epoch fence: act on nothing in a storage this release does not know (src/epoch.sh)
epoch_guard

USAGE="post-check.sh --lane L --node N --review ID --summary FILE --posting FILE [--reply COMMENT-ID]... [--repo DIR]"
repo="$(pwd)" lane="" node="" review="" summary="" posting="" replies=()
while [ $# -gt 0 ]; do
    case "$1" in
        --repo) need_value "$1" $#; repo="$2"; shift 2 ;;
        --lane) need_value "$1" $#; lane="$2"; shift 2 ;;
        --node) need_value "$1" $#; node="$2"; shift 2 ;;
        --review) need_value "$1" $#; review="$2"; shift 2 ;;
        --summary) need_value "$1" $#; summary="$2"; shift 2 ;;
        --posting) need_value "$1" $#; posting="$2"; shift 2 ;;
        --reply) need_value "$1" $#; replies+=("$2"); shift 2 ;;
        *) usage "$USAGE" ;;
    esac
done
[ -n "$lane" ] && [ -n "$node" ] && [ -n "$review" ] && [ -n "$summary" ] && [ -n "$posting" ] || usage "$USAGE"
case "$review" in *[!0-9]*) die "--review must be the review's numeric id" 2 ;; esac
for c in ${replies[@]+"${replies[@]}"}; do case "$c" in '' | *[!0-9]*) die "--reply must be a comment's numeric id" 2 ;; esac; done
[ -f "$summary" ] || die "no such file: $summary" 2
[ -f "$posting" ] || die "no such file: $posting" 2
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
# true and false both kept; empty only when the cache holds no draft flag
draft="$(jq -r '.facts.pr | if type == "object" and has("isDraft") then .isDraft | tostring else "" end' <<<"$lj")"
# the post step's run began at <epoch>-<pid> (lane.sh node --status running)
since="$(jq -r --arg n "$node" '(.nodes[$n].run // "") | split("-")[0] | tonumber? // 0' <<<"$lj")"

# stdout alone is the JSON (gh_call keeps only the JSON before a text block such as gh's hint);
# stderr is printed only with a failure, for its message
get() {
    local o e rc
    e="$(mktemp "${TMPDIR:-/tmp}/herdr-post-check.XXXXXX")" || return 1
    o="$(gh_call "$@" 2>"$e")"; rc=$?
    [ "$rc" -eq 0 ] || cat "$e"
    rm -f "$e"
    printf "%s\n" "$o"
    return "$rc"
}
# every page of a list, as one array (--paginate prints one array per page)
list() {
    local o
    o="$(get api "$1" --paginate)" || { printf "%s\n" "$o"; return 1; }
    jq -cs 'add // []' <<<"$o" 2>/dev/null || { printf '%s\n' "$o"; return 1; }
}
bad=""
fail() { bad="$bad$1"$'\n'; }
rv="$(get api "$api/$num/reviews/$review")" || die "gh: could not read review $review: $(head -1 <<<"$rv")" 1
jq -e 'type == "object"' >/dev/null 2>&1 <<<"$rv" || die "gh: review $review is no JSON object: $(head -1 <<<"$rv")" 1
state="$(jq -r '.state // ""' <<<"$rv")" commit="$(jq -r '.commit_id // ""' <<<"$rv")" url="$(jq -r '.html_url // ""' <<<"$rv")"
author="$(jq -r '.user.login // ""' <<<"$rv")"
[ "$state" = COMMENTED ] || fail "review $review is ${state:-without a state}, not COMMENTED"
[ -z "$head" ] || [ "$commit" = "$head" ] || fail "review $review is at ${commit:-no commit}, not the reviewed head $head"
# the body as the summary file holds it, one trailing newline aside
[ "$(jq -r '.body // ""' <<<"$rv")" = "$(cat "$summary")" ] || fail "the body of review $review is not the summary ($summary)"
[ -n "$url" ] || fail "review $review has no html_url"
all="$(list "$api/$num/reviews")" || die "gh: could not read the reviews: $(head -1 <<<"$all")" 1
pv="$(get pr view "$pr" --json state,isDraft,headRefOid)" || die "gh: could not read $pr: $(head -1 <<<"$pv")" 1
[ "$(jq -r '.state // ""' <<<"$pv")" = OPEN ] || fail "the pull request is $(jq -r '.state // "unknown"' <<<"$pv"), not OPEN"
[ -z "$draft" ] || [ "$(jq -r '.isDraft | tostring' <<<"$pv")" = "$draft" ] || fail "the pull request's draft flag changed (was $draft)"
# the pull request still at the reviewed head: a moved head means a new review round
ph="$(jq -r '.headRefOid // ""' <<<"$pv")"
if [ -z "$ph" ]; then fail "the pull request head is unknown"
elif [ "$ph" != "${head:-$commit}" ]; then fail "the pull request head is at $ph, not the reviewed head ${head:-$commit}: a new review round must run"; fi
# the summary holds the fix prompt the retry gives the implementer (references/review-summary.md);
# a round of no findings has none: its count line is "**0 findings.**" alone; for a round of
# non-blocking findings only (the count line "**<N> findings (0 blocking, <M> non-blocking):**")
# it is optional: such a round sends nothing back
grep -qE '^\*\*0 findings\.\*\*[[:space:]]*$' "$summary" ||
    grep -qE '^\*\*[0-9]+ findings? \(0 blocking, [0-9]+ non-blocking\):\*\*' "$summary" ||
    grep -q 'Prompt for AI Agents' "$summary" || fail 'the summary has no "Prompt for AI Agents" block'

cm="$(list "$api/$num/comments")" || die "gh: could not read the review comments: $(head -1 <<<"$cm")" 1
rep="$(printf '%s\n' ${replies[@]+"${replies[@]}"} | jq -Rsc 'split("\n") | map(select(. != "") | tonumber)')"
# no --reply list: the replies by the post's author since the post step started (its run), as post-copy.sh
# writes them in the posting copy
auto=false; [ ${#replies[@]} -gt 0 ] || auto=true

# One jq pass: the posting file (raw) against the comments and reviews. Prints BAD, NOTE and URL lines.
# the comments and reviews through files: a long review history can be larger than one argument
# may be (128 KiB on Linux)
out="$(jq -Rrs --slurpfile c <(printf '%s' "$cm") --slurpfile rv <(printf '%s' "$all") --argjson rep "$rep" --argjson auto "$auto" --argjson id "$review" \
    --arg me "$author" --argjson since "$since" --arg head "${head:-$commit}" --arg pr "$pr" '
    def trim: sub("^\\s+"; "") | sub("\\s+$"; "");
    def epoch: (. // "") | (sub("\\.[0-9]+Z$"; "Z") | fromdateiso8601?) // 0;
    # the "## <name>" sections, then the "### <head>" items of one
    def section($n): ("\n" + .) | [splits("\n## ")] | .[1:] | map(select((split("\n")[0] | trim) == $n))[0] // "" | split("\n")[1:] | join("\n");
    def items: ("\n" + .) | [splits("\n### ")] | .[1:] | map({head: (split("\n")[0] | trim), lines: split("\n")[1:]});
    def has_section($n): ("\n" + .) | [splits("\n## ")] | .[1:] | any(.[]; (split("\n")[0] | trim) == $n);
    # the text of a section before its first item: nothing, "none", or "none (<a short reason>)"
    def stray: ("\n" + .) | [splits("\n### ")][0] | trim | ascii_downcase | . != "" and (test("^none(\\s*\\(.*\\))?\\.?$"; "s") | not);
    # a regex capture kept as null when it fails, so the item stays and is refused
    def cap($re): [capture($re)?][0] // null;
    def rng($p; $a; $b): "\($p):\($a)" + (if $a != $b then "-\($b)" else "" end);
    def crng: rng(.path; (.start_line // .line); .line);
    $c[0] as $c | $rv[0] as $rv |
    (if $auto then [$c[] | select((.user.login // "") == $me and .in_reply_to_id != null and (.created_at | epoch) >= $since) | .id] else $rep end) as $rep |
    . as $text
    | ($text | section("Findings") | items | map(
        (.lines | length) as $len
        | (.lines | to_entries | map(select(.value | (test("^\\s*$") or test("^- ") or test("^\\s+\\S")) | not)) | .[0].key // $len) as $k
        | (.lines[:$k] | map(select(test("^- Where: "))) | .[0] // "") as $w
        | ($w | cap("`(?<path>[^`]+)`, lines? (?<a>[0-9]+)(-(?<b>[0-9]+))?")) as $m
        | (.lines[:$k] | map(select(test("^- Pull request that should change: "))) | .[0] // "" | sub("^- Pull request that should change: "; "") | trim) as $fpr
        | {title: .head, pr: $fpr, where: ($m != null), path: ($m.path // ""), start: (($m.a // "0") | tonumber),
           end: (($m.b // $m.a // "0") | tonumber), body: (.lines[$k:] | join("\n") | trim)})) as $want
    # a reply: "Verdict: <word>" on its own line, its text on the lines after (references/review-brief.md);
    # a one-line "Verdict: <text>" with nothing after it: that text is the reply (a verdict word alone
    # is no text). A posted reply that holds the verdict line too is the same reply.
    | ($text | section("Replies") | items | map(
        (.lines | map(select(test("^Verdict:") | not)) | join("\n") | trim) as $rest
        | (.lines | map(select(test("^Verdict:")) | sub("^Verdict:\\s*"; "")) | join("\n") | trim) as $verdict
        | {url: .head, target: ((.head | cap("discussion_r(?<i>[0-9]+)") | .i? // "0") | tonumber),
           body: (if $rest != "" then $rest
                  elif ($verdict | ascii_downcase | sub("[.!]$"; "") | IN("wrong", "already fixed", "changed by another pull request", "contradiction resolved",
                      "fixed", "partly fixed", "not fixed", "conceded", "disputed")) then ""
                  else $verdict end),
           also: [(.lines | join("\n") | trim)]})) as $wantr
    # the shape first: both sections there, no text outside an item, every item whole, the head named
    | ($text | cap("(?m)^Reviewed at (?<sha>[0-9a-f]{7,40})")) as $rat
    | ([if ($text | has_section("Findings") | not) then "the posting file has no ## Findings section" else empty end,
        if ($text | has_section("Replies") | not) then "the posting file has no ## Replies section" else empty end,
        if ($text | section("Findings") | stray) then "the ## Findings section holds text outside a ### item" else empty end,
        if ($text | section("Replies") | stray) then "the ## Replies section holds text outside a ### item" else empty end,
        if $rat == null then "the posting file has no \"Reviewed at <commit>\" line"
        elif ($head | startswith($rat.sha) | not) then "the posting file was reviewed at \($rat.sha), not the reviewed head \($head)" else empty end,
        ($wantr[] | if .target == 0 then "reply \"\(.url)\" names no review comment URL"
                    elif .body == "" then "the reply to \(.url) has no text" else empty end)]) as $shape
    | [$wantr[] | select(.target != 0 and .body != "")] as $wantr
    | [$c[] | select(.pull_request_review_id == $id and .in_reply_to_id == null)] as $inline
    # the findings: by body first, then by place
    | (reduce $want[] as $f ({used: [], bad: []};
        if ($f.where | not) then .bad += ["finding \"\($f.title)\" has no Where line with a file and lines in the posting file"]
        elif $f.body == "" then .bad += ["finding \"\($f.title)\" has no comment body"]
        elif $f.pr != "" and $f.pr != $pr then .bad += ["finding \"\($f.title)\" is for \($f.pr), not this pull request"]
        else . as $s
          | ([$inline[] | select((.id | IN($s.used[])) | not) | select((.body // "" | trim) == $f.body)][0]) as $byb
          | ([$inline[] | select((.id | IN($s.used[])) | not) | select(.path == $f.path and (.start_line // .line) == $f.start and .line == $f.end)][0]) as $byp
          | if $byb != null then .used += [$byb.id]
              | if ($byb.path != $f.path or ($byb.start_line // $byb.line) != $f.start or $byb.line != $f.end)
                then .bad += ["finding \"\($f.title)\" is at \($byb | crng), not \(rng($f.path; $f.start; $f.end))"] else . end
            elif $byp != null then .used += [$byp.id] | .bad += ["the body of inline comment \($byp.id) (\($byp | crng)) is not the one of finding \"\($f.title)\""]
            else .bad += ["finding \"\($f.title)\" (\(rng($f.path; $f.start; $f.end))) is not posted"] end
        end)) as $fs
    | ([$inline[] | select((.id | IN($fs.used[])) | not) | "inline comment \(.id) (\(crng)) is not in the posting file"]) as $extra
    # the replies: each reported one in the thread of its "### <URL>"
    | (def root($t): ([$c[] | select(.id == $t)][0].in_reply_to_id // $t);
       [$wantr[] | . + {root: root(.target)}]) as $wr
    | ([$rep[] as $r | ([$c[] | select(.id == $r)][0]) as $x | {id: $r, c: $x}]) as $got
    | (reduce $got[] as $g ({used: [], bad: [], left: []};
        if $g.c == null then .bad += ["reply \($g.id) is not on the pull request"]
        elif ($g.c.in_reply_to_id // null) == null then .bad += ["comment \($g.id) is no reply in a thread"]
        else . as $s | ([$wr | to_entries[] | select((.key | IN($s.used[])) | not) | select(.value.root == $g.c.in_reply_to_id)][0]) as $w
          | if $w == null then .left += [$g]
            else .used += [$w.key]
              | ($g.c.body // "" | trim) as $pb
              | if $pb != $w.value.body and (($w.value.also // []) | index($pb)) == null then .bad += ["the body of reply \($g.id) is not the posting file'"'"'s reply to \($w.value.url)"] else . end
            end
        end)) as $rs0
    | (reduce $rs0.left[] as $g ($rs0;
        . as $s | ([$wr | to_entries[] | select((.key | IN($s.used[])) | not)][0]) as $w
        | if $w == null then .bad += ["reply \($g.id) is not in the posting file"]
          else .used += [$w.key] | .bad += ["reply \($g.id) is in the thread of comment \($g.c.in_reply_to_id), not of \($w.value.url)"] end)) as $rs
    | ([$wr | to_entries[] | select((.key | IN($rs.used[])) | not) | "the reply to \(.value.url) is not posted"]) as $missr
    # what this post did besides: replies left unreported, a second review, an approval or change request
    | ([$c[] | select((.user.login // "") == $me and .in_reply_to_id != null and (.created_at | epoch) >= $since
          and .pull_request_review_id != $id and ((.id | IN($rep[])) | not))]) as $unrep
    | ([$c[] | select((.user.login // "") == $me and .in_reply_to_id != null and (.created_at | epoch) >= $since) | .pull_request_review_id]) as $replyreviews
    | ([$rv[] | select((.user.login // "") == $me and .commit_id == $head and (.state | IN("APPROVED", "CHANGES_REQUESTED"))
          and (.submitted_at | epoch) >= $since)
          | "review \(.id) by \($me) at the reviewed head is \(.state)"]) as $own
    | ([$rv[] | select((.user.login // "") == $me and .id != $id and (.submitted_at | epoch) >= $since and ((.id | IN($replyreviews[])) | not)
          and ((.state // "") | IN("APPROVED", "CHANGES_REQUESTED") | not))
          | "review \(.id) by \($me) is a second review of this post"]) as $second
    | ((($shape + $fs.bad + $extra + $rs.bad + $missr + [$unrep[] | "reply \(.id) by \($me) was posted but is not reported (--reply)"] + $own + $second)[] | "BAD\t\(.)"),
      ([$rv[] | select((.user.login // "") != $me and .commit_id == $head and (.state | IN("APPROVED", "CHANGES_REQUESTED")))][]
          | "NOTE\treview \(.id) by \(.user.login // "unknown") at the reviewed head is \(.state) (not this post)"),
      ($inline[] | "URL\t\(.html_url // "")"),
      ($got[] | select(.c != null) | "URL\t\(.c.html_url // "")"),
      "INLINE\t\($inline | length)", "REPLIES\t\($rep | length)")
    ' "$posting")" || die "could not check $posting against the API answers" 1
while IFS=$'\t' read -r k v; do [ "$k" != BAD ] || fail "$v"; done <<<"$out"
notes="$(sed -n 's/^NOTE\t/NOTE: /p' <<<"$out")"
links=()
while IFS=$'\t' read -r k v; do [ "$k" != URL ] || [ -z "$v" ] || links+=(--url "$v"); done <<<"$out"
inline="$(sed -n 's/^INLINE\t//p' <<<"$out")"
nrep="$(sed -n 's/^REPLIES\t//p' <<<"$out")"
[ -z "$notes" ] || printf '%s\n' "$notes"
if [ -n "$bad" ]; then
    printf 'POST BAD: %s\n' "${bad%$'\n'}" | sed '2,$s/^/POST BAD: /'
    exit 6
fi
out="$(bash "$HERE/lane.sh" posted --repo "$repo" --lane "$lane" --node "$node" --review "$url" ${links[@]+"${links[@]}"} --head "$commit" --path "$summary" 2>&1)" ||
    die "lane.sh posted: $out" 1
printf 'POST OK %s %s %s (%s inline, %s replies)\n' "$lane" "$node" "$url" "${inline:-0}" "${nrep:-0}"
