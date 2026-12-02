#!/usr/bin/env bash
# semver.sh [--repo CHECKOUT] [--base REF] -- the semver workflow's step on main: give the
# plugins of one push the versions they landed without. The engine bumps before the merge
# (bump-at-merge.sh), so this only fills a gap, with the same script, and never bumps twice.
#
# The range is BASE..HEAD, BASE the push's base (github.event.before); without --base it is
# HEAD^..HEAD. An all-zeros BASE (a first push) is SKIPPED. A BASE that is not in the clone,
# unrelated to HEAD or not an ancestor of HEAD (a force push) is refused: nothing is committed.
# Content decides, never a commit subject:
# - a plugin counts when the range changed one of its paths (README.md and tests/ alone do not);
# - L, the newest commit of the range that set the version HEAD has, different from every
#   parent's and from BASE's (a merge that only inherits a version, also one from BASE, sets
#   none): the plugin is bumped only when a commit after L that BASE does not have changes it
#   (plugin_log), so a version an earlier commit set is kept (BUMP UNCHANGED), and a later
#   change gets its own step; without L every change since BASE counts;
# - a merge changes a plugin only by its own change (own_paths: what differs from every parent
#   and from git's own merge), never by what it inherits: a clean merge changes nothing, an edit
#   made in the merge after L is a later change, in every merge shape;
# - the step comes from the subjects of the commits that change the plugin and that BASE does
#   not have, such merges too (bump-at-merge.sh --plugin --exclude BASE); without a feat or
#   breaking subject it is patch.
# The bumps are one commit, "chore(release): <plugin> <version>[, ...]". This script never
# pushes. It refuses a checkout with any change or a git operation in progress, and on a failure
# after that it puts the checkout back as it found it (untracked files are named, never removed).
# Exit codes: 0 ok, 1 error, 2 usage, 6 refused. BUMP_SCRIPT overrides bump-at-merge.sh (tests).
set -euo pipefail

USAGE="usage: semver.sh [--repo CHECKOUT] [--base REF]"
SELF_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
# shellcheck source=plugins/herdr-graph-engineering/scripts/src/owndiff.sh
. "$SELF_ROOT/plugins/herdr-graph-engineering/scripts/src/owndiff.sh"

die() { printf '%s\n' "$1" >&2; exit "${2:-1}"; }

repo="$(pwd)" base="" has_base=""
while [ $# -gt 0 ]; do
    case "$1" in
        --repo) [ $# -ge 2 ] || die "$USAGE" 2; repo="$2"; shift 2 ;;
        --base) [ $# -ge 2 ] && [ -n "$2" ] || die "$USAGE" 2; base="$2"; has_base=1; shift 2 ;;
        *) die "$USAGE" 2 ;;
    esac
done
repo="$(git -C "$repo" rev-parse --show-toplevel)" || die "SEMVER REFUSED: not a git checkout: $repo" 2
bump="${BUMP_SCRIPT:-$repo/plugins/herdr-graph-engineering/scripts/bump-at-merge.sh}"
g() { git -C "$repo" "$@"; }

# Preflight: nothing of anyone's is in the way, so a rollback below only undoes this run's work.
status="$(g status --porcelain)" || die "SEMVER REFUSED: could not read the status" 6
[ -z "$status" ] || die "SEMVER REFUSED: the checkout has staged, unstaged or untracked changes" 6
g symbolic-ref -q HEAD >/dev/null || die "SEMVER REFUSED: the checkout is on no branch" 6
shallow="$(g rev-parse --is-shallow-repository)" || die "SEMVER REFUSED: could not read the clone" 6
[ "$shallow" = false ] || die "SEMVER REFUSED: the clone is shallow: fetch the full history (fetch-depth: 0)" 6
op="$(active_operation "$repo")" || die "SEMVER REFUSED: could not read the git state" 6
[ -z "$op" ] || die "SEMVER REFUSED: a git operation is in progress ($op)" 6

# The range
if [ -n "$has_base" ]; then
    if [[ "$base" =~ ^0+$ ]]; then echo "SKIPPED: first push (base is all zeros)"; exit 0; fi
    from="$(g rev-parse --verify -q "$base^{commit}")" || die "SEMVER REFUSED: base $base is not in this clone" 6
    rc=0; g merge-base "$from" HEAD >/dev/null || rc=$?
    [ "$rc" -ne 1 ] || die "SEMVER REFUSED: base $base is unrelated to HEAD" 6
    [ "$rc" -eq 0 ] || die "SEMVER REFUSED: could not compare base $base with HEAD" 6
    rc=0; g merge-base --is-ancestor "$from" HEAD || rc=$?
    [ "$rc" -ne 1 ] || die "SEMVER REFUSED: base $base is not an ancestor of HEAD (force push): set the versions by hand" 6
    [ "$rc" -eq 0 ] || die "SEMVER REFUSED: could not compare base $base with HEAD" 6
else
    from="$(g rev-parse --verify -q 'HEAD^')" || { echo "SKIPPED: no parent"; exit 0; }
fi

# From here on, a failure puts the checkout back at start.
start="$(g rev-parse HEAD)"
rollback() {
    local rc=$? left="" untracked o
    set +e
    trap - EXIT INT TERM
    o="$(active_operation "$repo")"
    if [ "$(g rev-parse HEAD)" != "$start" ] || [ -n "$(g status --porcelain --untracked-files=no)" ] || [ -n "$o" ]; then
        case " $o " in *" MERGE_HEAD "*) g merge --abort >/dev/null 2>&1 ;; esac
        case " $o " in *" CHERRY_PICK_HEAD "*) g cherry-pick --abort >/dev/null 2>&1 ;; esac
        case " $o " in *" REVERT_HEAD "*) g revert --abort >/dev/null 2>&1 ;; esac
        case " $o " in *" rebase-"*) g rebase --abort >/dev/null 2>&1 ;; esac
        case " $o " in *" BISECT_LOG "*) g bisect reset >/dev/null 2>&1 ;; esac
        g reset -q --hard "$start"
    fi
    untracked="$(g ls-files --others --exclude-standard)"
    [ -z "$untracked" ] || echo "left untracked: $(tr '\n' ' ' <<<"$untracked")" >&2
    [ "$(g rev-parse HEAD)" = "$start" ] || left="$left HEAD"
    [ -z "$(g status --porcelain --untracked-files=no)" ] || left="$left tracked-changes"
    o="$(active_operation "$repo")"
    [ -z "$o" ] || left="$left $o"
    if [ -n "$left" ]; then echo "SEMVER ROLLBACK INCOMPLETE:$left" >&2; exit 1; fi
    [ "$rc" -ne 0 ] || rc=1
    exit "$rc"
}
trap rollback EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

plugins="$(changed_plugins "$repo" "$from" HEAD)" || die "SEMVER REFUSED: could not compare $from with HEAD" 6
if [ -z "$plugins" ]; then
    echo "BUMP NOTHING: the range changes no versioned plugin"
    echo "no release commit"
    trap - EXIT
    exit 0
fi
commits="$(g rev-list --topo-order --parents "$from..HEAD")" || die "SEMVER REFUSED: could not list $from..HEAD" 6

released=""
for name in $plugins; do
    # The bumps the push brings: commits that set the version HEAD has, different from every
    # parent's (a merge that only inherits a version brings none, even one from the push base).
    # A version equal to the base's is no bump of this push. The newest such commit is the
    # bump's base; the others, and the push base, are left out of what is still unreleased.
    now="$(version_in "$repo" HEAD "$name")"
    pfrom="$from" also=()
    if [ "$now" != "$(version_in "$repo" "$from" "$name")" ]; then
        while read -r c parents; do
            [ -n "$c" ] && [ "$(version_in "$repo" "$c" "$name")" = "$now" ] || continue
            new=1
            for p in $parents; do
                if [ "$(version_in "$repo" "$p" "$name")" = "$now" ]; then new=""; break; fi
            done
            [ -n "$new" ] || continue
            if [ "$pfrom" = "$from" ]; then pfrom="$c"; else also+=("$c"); fi
        done <<<"$commits"
    fi
    excl=(--exclude "$from")
    for c in "${also[@]+"${also[@]}"}"; do excl+=(--exclude "$c"); done
    if [ "$pfrom" != "$from" ]; then
        rest="$(plugin_log "$repo" "$pfrom" HEAD "$name" "$from" "${also[@]+"${also[@]}"}")" || die "SEMVER REFUSED: could not read the commits of $name" 6
        if [ -z "$rest" ]; then
            echo "BUMP UNCHANGED $name $now"
            continue
        fi
    fi
    rc=0; out="$(bash "$bump" --repo "$repo" --base "$pfrom" --plugin "$name" "${excl[@]}")" || rc=$?
    printf '%s\n' "$out"
    [ "$rc" -eq 0 ] || exit "$rc"
    case "$out" in
        BUMPED\ *) list="${out#BUMPED }"; released="$released ${list%% at *}," ;;
    esac
done

released="${released# }"
released="${released%,}"
if [ -z "$released" ]; then
    [ "$(g rev-parse HEAD)" = "$start" ] || die "SEMVER: the bump script committed without saying BUMPED" 1
    echo "no release commit"
    trap - EXIT
    exit 0
fi
g reset -q --soft "$start"
g commit -q -m "chore(release): $released"
trap - EXIT
echo "RELEASED chore(release): $released"
