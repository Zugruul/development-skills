#!/usr/bin/env bash
# shellcheck source-path=SCRIPTDIR
# pr-threads.sh -- read a pull request's reviews and review comments once, into a file every
# reviewer of it reads instead of calling gh itself.
# Usage: pr-threads.sh --pr URL --out FILE
# Writes FILE as JSON: {pr, fetched, reviews: [...], comments: [...]} (the REST objects, every page),
# the text goes to jq through files: one argument of a command holds at most 128 KiB on Linux;
# then prints THREADS <url> <file> (<n> reviews, <n> comments). Two GET calls through gh_call
# (src/gh.sh, so they take the shared budget); it posts nothing.
# Why a script: a review lane starts several reviewers of the same pull request; each one read
# the same reviews and comments with its own gh calls (gh usage audit, F5). The engine calls this
# once per pull request and review round (engine.sh threads_inputs) and names the file in each
# reviewer's brief.
# Exit codes: 0 ok, 1 gh failed, 2 usage.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=src/common.sh
. "$HERE/src/common.sh"
# shellcheck source=src/gh.sh
. "$HERE/src/gh.sh"
# the storage epoch fence: act on nothing in a storage this release does not know (src/epoch.sh)
epoch_guard

USAGE="pr-threads.sh --pr URL --out FILE"
pr="" out=""
while [ $# -gt 0 ]; do
    case "$1" in
        --pr) need_value "$1" $#; pr="$2"; shift 2 ;;
        --out) need_value "$1" $#; out="$2"; shift 2 ;;
        *) usage "$USAGE" ;;
    esac
done
[ -n "$pr" ] && [ -n "$out" ] || usage "$USAGE"
[[ "$pr" =~ ^https://[^/]+/([^/]+)/([^/]+)/pull/([0-9]+) ]] || die "--pr must be a pull request URL" 2
require_tools jq
api="repos/${BASH_REMATCH[1]}/${BASH_REMATCH[2]}/pulls/${BASH_REMATCH[3]}"
# --paginate prints one array per page: jq -s add joins them
rv="$(gh_call api "$api/reviews" --paginate 2>&1)" || die "gh: could not read the reviews of $pr: $(head -1 <<<"$rv")" 1
cm="$(gh_call api "$api/comments" --paginate 2>&1)" || die "gh: could not read the review comments of $pr: $(head -1 <<<"$cm")" 1
mkdir -p "$(dirname "$out")"
trap 'rm -f "${out:?}.rv" "${out:?}.cm" "${out:?}.tmp"' EXIT
jq -cs 'add // []' <<<"$rv" >"$out.rv" 2>/dev/null || die "gh: the reviews of $pr are no JSON" 1
jq -cs 'add // []' <<<"$cm" >"$out.cm" 2>/dev/null || die "gh: the review comments of $pr are no JSON" 1
jq -n --arg pr "$pr" --arg at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" --slurpfile r "$out.rv" --slurpfile c "$out.cm" \
    '{pr: $pr, fetched: $at, reviews: $r[0], comments: $c[0]}' >"$out.tmp" || die "could not write $out" 1
mv "$out.tmp" "$out" || die "could not write $out" 1
printf 'THREADS %s %s (%s reviews, %s comments)\n' "$pr" "$out" "$(jq length "$out.rv")" "$(jq length "$out.cm")"
