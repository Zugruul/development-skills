#!/usr/bin/env bash
# shellcheck source-path=SCRIPTDIR
# bump-at-merge.sh -- give a lane's branch its plugin versions once, right before the merge.
# Lanes never bump in their branches: parallel pull requests would fight over one line.
# Usage:
#   bump-at-merge.sh [--repo CHECKOUT] [--base REF] [--level patch|minor|major] [--plugin NAME]
#                    [--exclude REF]...
# Run it in the lane's checkout (clean, on its branch). The base is origin/HEAD, else
# origin/main, else main; a remote base is fetched first. For each plugins/<name> the branch
# changed (README.md and tests/ alone do not count), the version is the base's version plus
# one step: --level, else minor for a feat or breaking commit, else patch. It is set in both
# plugin.json files, the marketplace entry and herdr-plugin.toml, where they exist, and
# committed. When the base moved a version since the branch left it, the branch's version
# lines are first put back and the base is merged in; so a conflict in the version lines only
# resolves here. Without --level, a larger step the branch's earlier bump took is kept. Safe to run again: with nothing new it
# says BUMP UNCHANGED and commits nothing. It never pushes. On a failure the branch is left
# as it was. With --plugin NAME (once), only that plugin is bumped, and its step comes only from
# the commits that change a path that counts for it: a feat of another plugin is not its step.
# With --exclude REF (repeatable), the commits REF has are left out of the step too (semver.sh
# passes the push base, which a merge after the base can bring in again). A merge's subject
# counts for the step only when the merge changes something itself (own_paths), never when it
# only brings in its parents' changes.
# Exit codes: 0 ok, 1 error, 2 usage, 6 refused (dirty checkout, a git operation in progress,
# conflict with the base).
# shellcheck disable=SC2016
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=src/common.sh
. "$HERE/src/common.sh"
# shellcheck source=src/proc.sh
. "$HERE/src/proc.sh"
# shellcheck source=src/owndiff.sh
. "$HERE/src/owndiff.sh"

USAGE="bump-at-merge.sh [--repo CHECKOUT] [--base REF] [--level patch|minor|major] [--plugin NAME] [--exclude REF]..."
repo="$(pwd)" base="" level="" only="" excludes=()
while [ $# -gt 0 ]; do
    case "$1" in
        --repo) need_value "$1" $#; repo="$2"; shift 2 ;;
        --base) need_value "$1" $#; base="$2"; shift 2 ;;
        --level) need_value "$1" $#; level="$2"; shift 2 ;;
        --plugin) need_value "$1" $#; [ -z "$only" ] && [ -n "$2" ] || usage "$USAGE"; only="$2"; shift 2 ;;
        --exclude) need_value "$1" $#; [ -n "$2" ] || usage "$USAGE"; excludes+=("$2"); shift 2 ;;
        *) usage "$USAGE" ;;
    esac
done
case "$level" in "" | patch | minor | major) ;; *) die "--level must be patch, minor or major" 2 ;; esac
require_tools jq git
repo="$(git -C "$repo" rev-parse --show-toplevel 2>/dev/null)" || die "not a git checkout" 2
cd "$repo" || die "no such directory: $repo" 2
git symbolic-ref -q HEAD >/dev/null || die "BUMP REFUSED: the checkout is on no branch" 6
[ -z "$(git status --porcelain)" ] || die "BUMP REFUSED: the checkout has uncommitted changes" 6
op="$(active_operation "$repo")" || die "BUMP REFUSED: could not read the git state" 6
[ -z "$op" ] || die "BUMP REFUSED: a git operation is in progress ($op): finish or abort it first" 6

if [ -z "$base" ]; then
    base="$(git symbolic-ref -q --short refs/remotes/origin/HEAD)" || base=origin/main
    git rev-parse --verify -q "$base^{commit}" >/dev/null || base=main
fi
if git rev-parse --verify -q "refs/remotes/$base" >/dev/null; then
    git_limit fetch -q "${base%%/*}" "${base#*/}" || die "BUMP REFUSED: could not fetch $base" 6
fi
tip="$(git rev-parse --verify -q "$base^{commit}")" || die "BUMP REFUSED: no such base: $base" 6
fork="$(git merge-base "$tip" HEAD)" || die "BUMP REFUSED: no common history with $base" 6
not=() nots=() # the excluded commits, and the same as ^commit for git log
for x in "${excludes[@]+"${excludes[@]}"}"; do
    c="$(git rev-parse --verify -q "$x^{commit}")" || die "BUMP REFUSED: --exclude is no commit: $x" 6
    not+=("$c") nots+=("^$c")
done

# rewrite FILE AWK-ARGS...: replace a file's content in place (its mode stays)
rewrite() {
    local f="$1" out
    shift
    out="$(awk "$@" "$f" && printf x)" || die "could not rewrite $f"
    printf '%s' "${out%x}" >"$f"
}

set_version() { # plugin, version
    local f
    for f in "plugins/$1/.claude-plugin/plugin.json" "plugins/$1/.codex-plugin/plugin.json" "plugins/$1/.antigravity-plugin/plugin.json"; do
        [ -f "$f" ] || continue
        rewrite "$f" -v v="$2" '!done && /^[[:space:]]*"version"[[:space:]]*:/ { sub(/:[[:space:]]*"[^"]*"/, ": \"" v "\""); done = 1 } { print }'
        [ "$(jq -r .version "$f")" = "$2" ] || die "could not set the version in $f"
    done
    f="plugins/$1/herdr-plugin.toml"
    if [ -f "$f" ]; then
        rewrite "$f" -v v="$2" '!done && /^version[[:space:]]*=/ { $0 = "version = \"" v "\""; done = 1 } { print }'
    fi
    f=.claude-plugin/marketplace.json
    if [ -f "$f" ] && jq -e --arg n "$1" 'any(.plugins[]?; .name == $n and has("version"))' "$f" >/dev/null; then
        rewrite "$f" -v v="$2" -v n="\"$1\"" '/"name"[[:space:]]*:/ { on = index($0, n) > 0 }
            on && /"version"[[:space:]]*:/ { sub(/"version"[[:space:]]*:[[:space:]]*"[^"]*"/, "\"version\": \"" v "\""); on = 0 } { print }'
        [ "$(jq -r --arg n "$1" '.plugins[] | select(.name == $n) | .version' "$f")" = "$2" ] || die "could not set the version of $1 in $f"
    fi
}

plugins="$(changed_plugins "$repo" "$tip" HEAD)" || die "BUMP REFUSED: could not compare the branch with $base" 6
if [ -n "$only" ]; then
    if grep -qxF -- "$only" <<<"$plugins"; then plugins="$only"; else plugins=""; fi
fi
if [ -z "$plugins" ]; then
    echo "BUMP NOTHING: the branch changes no versioned plugin"
    exit 0
fi

# the subjects that set the step: every commit of the branch, or with --plugin only its own
if [ -n "$only" ]; then
    subjects="$(plugin_subjects "$repo" "$tip" HEAD "$only" "${not[@]+"${not[@]}"}")" || die "BUMP REFUSED: could not read the commits of $only" 6
else
    # a merge counts only by its own change (own_paths): a clean merge's subject is no step
    list="$(git log --format='%H %s' "$tip..HEAD" "${nots[@]+"${nots[@]}"}" --)" || die "BUMP REFUSED: could not read the commits" 6
    subjects=""
    while read -r c s; do
        [ -n "$c" ] || continue
        if [ "$(git rev-list --parents -n 1 "$c" | wc -w)" -gt 2 ]; then
            paths="$(own_paths "$repo" "$c")" || die "BUMP REFUSED: could not read the commits" 6
            [ -n "$paths" ] || continue
        fi
        subjects="$subjects$s"$'\n'
    done <<<"$list"
fi
asked="$level"
if [ -z "$level" ]; then
    level="patch"
    if grep -qE '^(feat(\([^)]*\))?!?:|[a-z]+(\([^)]*\))?!:)' <<<"$subjects"; then level=minor; fi
fi

start="$(git rev-parse HEAD)"
undo() { # message: leave the branch as it was
    git merge --abort >/dev/null 2>&1
    git reset -q --hard "$start"
    die "$1" 6
}
commit() { # message
    git diff --cached --quiet && return 0
    git commit -q -m "$1" || undo "BUMP REFUSED: git commit failed"
}

moved=""
for name in $plugins; do
    [ "$(version_in "$repo" "$tip" "$name")" = "$(version_in "$repo" "$fork" "$name")" ] || moved="$moved $name"
done
if [ -n "$moved" ]; then
    # the branch's own numbers would conflict with the base's: put them back, then merge
    for name in $moved; do
        old="$(version_in "$repo" "$fork" "$name")"
        [ -z "$old" ] || [ "$(version_in "$repo" HEAD "$name")" = "$old" ] || (set_version "$name" "$old") || undo "BUMP REFUSED: could not reset the version of $name"
    done
    git add -u
    commit "chore(version): drop the branch's versions before merging $base"
    git merge -q --no-edit "$tip" >/dev/null 2>&1 || undo "BUMP REFUSED: $base does not merge cleanly: merge it on the lane branch, run the gate, then run this again"
fi

done_list=""
for name in $plugins; do
    IFS=. read -r major minor patch <<<"$(version_in "$repo" "$tip" "$name")"
    case "$major.$minor.$patch" in *[!0-9.]* | .* | *. | *..*) undo "BUMP REFUSED: $name: $base has no x.y.z version" ;; esac
    step="$level"
    # no --level: a re-bump keeps a larger step that the branch's earlier bump took
    if [ -z "$asked" ]; then
        IFS=. read -r was_major was_minor _ <<<"$(version_in "$repo" "$fork" "$name")"
        mine="$(version_in "$repo" "$start" "$name")"
        if version_above "$mine" "$was_major.$was_minor.0"; then
            if [ "${mine%%.*}" != "$was_major" ]; then step=major
            elif [[ "$mine" != "$was_major.$was_minor."* ]] && [ "$step" = patch ]; then step=minor; fi
        fi
    fi
    # a breaking change takes a major step only once the plugin is past 0.x
    if [ "$step" = minor ] && [ "$major" -gt 0 ] && grep -qE '^[a-z]+(\([^)]*\))?!:' <<<"$subjects"; then step=major; fi
    case "$step" in
        major) next="$((major + 1)).0.0" ;;
        minor) next="$major.$((minor + 1)).0" ;;
        patch) next="$major.$minor.$((patch + 1))" ;;
    esac
    (set_version "$name" "$next") || undo "BUMP REFUSED: could not set the version of $name"
    git add -u
    done_list="$done_list $name $next,"
done
done_list="${done_list# }"
done_list="${done_list%,}"
if git diff --cached --quiet; then
    echo "BUMP UNCHANGED $done_list"
else
    commit "chore(version): $done_list"
    echo "BUMPED $done_list at $(git rev-parse --short HEAD): push the branch, then merge"
fi
