#!/usr/bin/env bash
# shellcheck source-path=SCRIPTDIR
# commit-check.sh -- does the lane's quick command pass at each commit alone? (atomic lanes)
# Usage, with the lane checkout as the current folder:
#   commit-check.sh                                   the commits gate: GRAPH_LANE and GRAPH_REPO
#       (gate.sh sets them); every commit of <base>..HEAD, first parents only, no merges
#   commit-check.sh --lane L --repo R --commit SHA    one commit, before its push
# Why a script: a gate on the head cannot see a broken commit under a good one. The quick
# command (.inputs.quick, approved by the user) runs in a clean checkout: a temporary worktree,
# the only place that is ever checked out or cleaned. A commit with no file change is skipped.
# Only the gate form skips a commit that a lane note "accept-broken <sha>: <the user's words>"
# names. It only reads the lane file. quick=none: the check is off, and it says so.
# Prints ok|FAIL|SKIP|ACCEPTED-BROKEN <sha> per commit.
# Exit codes: 0 every checked commit passed, 1 a commit failed or an error, 2 usage or a missing input,
# 6 no such lane.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=src/common.sh
. "$HERE/src/common.sh"
# shellcheck source=src/proc.sh
. "$HERE/src/proc.sh"

USAGE="commit-check.sh [--lane L --repo R] [--commit SHA]"
lane="${GRAPH_LANE:-}" repo="${GRAPH_REPO:-}" one=""
while [ $# -gt 0 ]; do
    case "$1" in
        --lane) need_value "$1" $#; lane="$2"; shift 2 ;;
        --repo) need_value "$1" $#; repo="$2"; shift 2 ;;
        --commit) need_value "$1" $#; one="$2"; shift 2 ;;
        *) usage "$USAGE" ;;
    esac
done
[ -n "$lane" ] && [ -n "$repo" ] || usage "$USAGE"
require_tools jq yq git
# they would override git -C, and git clean could then delete files in another checkout
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR
top="$(git rev-parse --show-toplevel)" || die "not in a git checkout"
file="$(lane_file "$repo" "$lane")" || exit 1
[ -f "$file" ] || die "NO LANE: $lane" 6
l="$(read_json "$file")" || die "could not read $file"
quick="$(jq -r '.inputs.quick // ""' <<<"$l")" base="$(jq -r '.inputs.base // ""' <<<"$l")"
[ -n "$quick" ] && [ -n "$base" ] || die "NO INPUT: lane $lane needs the inputs quick and base" 2
if [ "$quick" = none ]; then
    echo "PER-COMMIT CHECK OFF"
    exit 0
fi
accepted=""
if [ -n "$one" ]; then
    list="$(git -C "$top" rev-parse --verify "$one^{commit}")" || die "no such commit: $one"
else
    list="$(git -C "$top" rev-list --reverse --first-parent --no-merges "$base..HEAD")" || die "could not list $base..HEAD"
    accepted="$(jq -r '.notes[]?.text | capture("^accept-broken (?<s>[0-9a-f]{7,40}):") | .s' <<<"$l")"
fi

tmp="$(mktemp -d)" || die "could not make a temporary folder"
wt="$tmp/wt" added=0
# shellcheck disable=SC2329  # run by the trap
cleanup() {
    [ "$added" = 0 ] || git_limit -C "$top" worktree remove --force "$wt" >/dev/null 2>&1
    rm -rf "$tmp"
}
trap cleanup EXIT
trap 'exit 130' HUP INT TERM
git_limit -C "$top" worktree add -q --detach "$wt" HEAD || die "NO TEMPORARY WORKTREE: nothing was checked or cleaned"
added=1
[ "$(cd "$wt" && git rev-parse --show-toplevel)" = "$(cd "$wt" && pwd -P)" ] || die "NOT A WORKTREE: $wt"

bad=0
for c in $list; do
    s="${c:0:7}"
    if git -C "$top" diff --quiet "$c^" "$c" 2>/dev/null; then
        echo "SKIP $s (no file changes)"
        continue
    fi
    hit=0
    for a in $accepted; do case "$c" in "$a"*) hit=1 ;; esac; done
    if [ "$hit" = 1 ]; then
        echo "ACCEPTED-BROKEN $s"
        continue
    fi
    if ! git -C "$wt" checkout -qf --detach "$c" || ! git -C "$wt" clean -qfdx; then
        die "could not check out $s in $wt"
    fi
    if (cd "$wt" && bash -c "$quick" </dev/null >/dev/null 2>&1); then
        echo "ok $s"
    else
        echo "FAIL $s"
        bad=1
    fi
done
exit "$bad"
