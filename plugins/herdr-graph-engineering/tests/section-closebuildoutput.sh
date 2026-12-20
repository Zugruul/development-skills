#!/usr/bin/env bash
# section-closebuildoutput.sh -- sourced by run-tests.sh; do not run standalone.
# engine.sh close: a repository names its own build output (build_output in .herdr-graph/settings.yaml,
# src/lost.sh). Listed git-ignored paths do not keep the worktree; an unlisted ignored folder still
# does; a listed path with a symlink on its way, an absolute path or ".." is refused with a clear line.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

B_TMP="$(mktemp -d)"
B_GIT() { git -c user.name=t -c user.email=t@t "$@"; }
bk() { # checkout [settings line]: worktree_kept on a fresh repository with that settings file
    local wt="$B_TMP/$1"
    git init -q -b main "$wt"
    mkdir -p "$wt/.herdr-graph"
    printf 'dist/\ndist-improve/\nsrc/x/core/\nother/\nlinked\n' >"$wt/.gitignore"
    printf '%s\n' "$2" >"$wt/.herdr-graph/settings.yaml"
    mkdir -p "$wt/src/x"; : >"$wt/src/x/main.ts"
    B_GIT -C "$wt" add -A && B_GIT -C "$wt" commit -q -m init
    mkdir -p "$wt/dist" "$wt/dist-improve" "$wt/src/x/core"
    : >"$wt/dist/index.js"; : >"$wt/dist-improve/index.js"; : >"$wt/src/x/core/core.wasm"
    (
        export GIT_CONFIG_NOSYSTEM=1
        # shellcheck disable=SC2034  # HERE is used by the sourced files
        HERE="$PLUGIN/scripts"
        # shellcheck source=/dev/null
        . "$PLUGIN/scripts/src/common.sh"
        # shellcheck source=/dev/null
        . "$PLUGIN/scripts/src/lost.sh"
        # shellcheck source=/dev/null
        . "$PLUGIN/scripts/src/proc.sh"
        eval "$(awk '/^worktree_kept\(\) \{/,/^}/' "$PLUGIN/scripts/engine.sh")"
        [ -z "${3:-}" ] || eval "$3"
        worktree_kept "$wt" '{"branch": ""}' "$wt"
        echo "kept-end"
    ) 2>&1
}

echo "== close: a repository names its build output =="
out="$(bk listed 'build_output: [dist, dist-improve/, src/x/core]')"
check "the listed ignored folders do not keep the worktree" "[kept-end]" "[$out]"
check_absent "no ignored-files reason" "not build output" "$out"
check_absent "no refused line" "refused" "$out"

out="$(bk unlisted 'build_output: [dist]')"
check "an unlisted ignored folder still keeps the worktree" "ignored files that are not build output: dist-improve/, src/x/core/" "$out"

out="$(bk nokey '')"
check "without the key the folders keep the worktree" "ignored files that are not build output: dist-improve/, dist/, src/x/core/" "$out"

# shellcheck disable=SC2016  # the setup runs in bk, where $wt is set
out="$(bk symlink 'build_output: [dist, dist-improve, linked/core]' 'mkdir -p "$B_TMP/elsewhere/core"; ln -s "$B_TMP/elsewhere" "$wt/linked"')"
check "a symlinked parent is refused with a clear line" "build_output paths refused: linked/core (a symlink on its path (linked))" "$out"

out="$(bk bad 'build_output: [dist, dist-improve, src/x/core, /etc, ../up, src/../dist]')"
check "an absolute path is refused" "/etc (an absolute path)" "$out"
check "a .. path is refused" "../up (not a plain path inside the checkout)" "$out"
check "a .. inside the path is refused" "src/../dist (not a plain path inside the checkout)" "$out"

out="$(bk tracked 'build_output: [dist, dist-improve, src/x/core, .herdr-graph]')"
check "a listed path git does not ignore is refused" ".herdr-graph (not ignored by git)" "$out"

rm -rf "${B_TMP:?}"
