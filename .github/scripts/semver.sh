#!/usr/bin/env bash
# semver.sh [--repo CHECKOUT] -- the semver workflow's step on main: give the head commit
# the plugin versions it landed without. The engine bumps before the merge
# (bump-at-merge.sh), so this only fills a gap, with the same script and the same rule:
# a plugin counts when the head commit changed it (README.md and tests/ alone do not
# count); the step comes from the commit kind. A commit that already bumped gives
# BUMP UNCHANGED, one that changes no plugin BUMP NOTHING. A new bump is committed as
# "chore(release): <plugin> <version>[, ...]"; this script never pushes. Its own
# chore(release) commits, and the changelog's chore(changelog) commits, are skipped.
# BUMP_SCRIPT overrides the path of bump-at-merge.sh (tests).
set -euo pipefail

repo="$(pwd)"
while [ $# -gt 0 ]; do
    case "$1" in
        --repo) [ $# -ge 2 ] || { echo "usage: semver.sh [--repo CHECKOUT]" >&2; exit 2; }; repo="$2"; shift 2 ;;
        *) echo "usage: semver.sh [--repo CHECKOUT]" >&2; exit 2 ;;
    esac
done
repo="$(git -C "$repo" rev-parse --show-toplevel)"
bump="${BUMP_SCRIPT:-$repo/plugins/herdr-graph-engineering/scripts/bump-at-merge.sh}"

subject="$(git -C "$repo" log -1 --format=%s)"
case "$subject" in
    'chore(release):'* | 'chore(changelog):'*)
        echo "SKIPPED: the head commit is the workflows' own ($subject)"
        exit 0
        ;;
esac
git -C "$repo" rev-parse --verify -q 'HEAD^' >/dev/null || { echo "SKIPPED: the head commit has no parent"; exit 0; }

out="$(bash "$bump" --repo "$repo" --base 'HEAD^')"
echo "$out"
case "$out" in
    BUMPED\ *)
        list="${out#BUMPED }"
        list="${list%% at *}"
        git -C "$repo" commit -q --amend -m "chore(release): $list"
        echo "RELEASED chore(release): $list"
        ;;
esac
