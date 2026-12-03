#!/usr/bin/env bash
# shellcheck source-path=SCRIPTDIR
# post-reply.sh -- post one reply in a review thread of a pull request, once.
# Usage: post-reply.sh --pr URL --comment ID --body-file FILE
# The poster's way to post a reply (roles/poster.md, references/review-brief.md "Posting"): it reads
# every page of the pull request's review comments first. When the thread of comment ID (its root,
# when ID is itself a reply) already holds a reply by the same account with the same text (the file,
# trimmed), that reply is the post: it prints REPLY EXISTS <id> <url> and posts nothing. Else it
# posts the file's text as a reply to ID and prints REPLY POSTED <id> <url>. A poster that runs
# twice (a retry, a resumed turn) so never posts the round's replies twice.
# Why a script: gh posts a reply each time it is called; the check for an earlier copy is the
# safety the CLI cannot do. It edits and deletes nothing. Every gh call goes through gh_call (src/gh.sh).
# Exit codes: 0 posted or found, 1 error (gh), 2 usage, 6 comment ID is not on the pull request.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=src/common.sh
. "$HERE/src/common.sh"
# shellcheck source=src/gh.sh
. "$HERE/src/gh.sh"
# the storage epoch fence: act on nothing in a storage this release does not know (src/epoch.sh)
epoch_guard

USAGE="post-reply.sh --pr URL --comment ID --body-file FILE"
pr="" comment="" body=""
while [ $# -gt 0 ]; do
    case "$1" in
        --pr) need_value "$1" $#; pr="$2"; shift 2 ;;
        --comment) need_value "$1" $#; comment="$2"; shift 2 ;;
        --body-file) need_value "$1" $#; body="$2"; shift 2 ;;
        *) usage "$USAGE" ;;
    esac
done
[ -n "$pr" ] && [ -n "$comment" ] && [ -n "$body" ] || usage "$USAGE"
case "$comment" in *[!0-9]*) die "--comment must be the review comment's numeric id" 2 ;; esac
[ -s "$body" ] || die "no such file, or it is empty: $body" 2
[[ "$pr" =~ ^https://[^/]+/([^/]+)/([^/]+)/pull/([0-9]+)$ ]] || die "--pr must be a pull request URL" 2
api="repos/${BASH_REMATCH[1]}/${BASH_REMATCH[2]}/pulls/${BASH_REMATCH[3]}"
require_tools jq

me="$(gh_call api user --jq .login 2>&1)" || die "gh: could not read the account: $(head -1 <<<"$me")" 1
[ -n "$me" ] || die "gh: the account has no login" 1
# every page, as one array (--paginate prints one array per page)
all="$(gh_call api "$api/comments" --paginate 2>&1)" || die "gh: could not read the review comments: $(head -1 <<<"$all")" 1
cf="$(mktemp)" || die "could not create a temporary file"
trap 'rm -f "$cf" "$cf.body"' EXIT
jq -cs 'add // []' <<<"$all" >"$cf" 2>/dev/null || die "gh: the review comments are no JSON: $(head -1 <<<"$all")" 1
# the earlier copy: the same account, the same thread (by its root), the same text
found="$(jq -r --rawfile b "$body" --arg me "$me" --argjson c "$comment" '
    def trim: sub("^\\s+"; "") | sub("\\s+$"; "");
    ([.[] | select(.id == $c)][0]) as $t
    | if $t == null then "NO COMMENT"
      else ($t.in_reply_to_id // $c) as $root
        | ([.[] | select((.user.login // "") == $me and .in_reply_to_id != null
              and (.in_reply_to_id == $root or .in_reply_to_id == $c) and ((.body // "") | trim) == ($b | trim))][0]) as $x
        | if $x == null then "" else "\($x.id) \($x.html_url // "")" end end' "$cf")" || die "could not read the review comments" 1
[ "$found" != "NO COMMENT" ] || die "NO COMMENT: $comment is no review comment of $pr" 6
if [ -n "$found" ]; then
    printf 'REPLY EXISTS %s\n' "$found"
    exit 0
fi
jq -n --rawfile b "$body" '{body: ($b | sub("\\s+$"; ""))}' >"$cf.body" || die "could not write the reply body"
out="$(gh_call api "$api/comments/$comment/replies" --method POST --input "$cf.body" 2>&1)" || die "gh: the reply was not posted: $(head -1 <<<"$out")" 1
printf 'REPLY POSTED %s\n' "$(jq -r '"\(.id) \(.html_url // "")"' <<<"$out" 2>/dev/null)"
