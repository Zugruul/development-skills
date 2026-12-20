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
    bkrun "$wt" "${3:-}"
}
bkrun() { # checkout [setup]: worktree_kept on that checkout
    local wt="$1"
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
        [ -z "${2:-}" ] || eval "$2"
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

# A lane worktree made from a branch without the settings file: the primary checkout or the
# default branch (origin/main) names the paths, and each path is still checked in the worktree.
bw() { # name primary-settings origin-settings [setup]: worktree_kept on a lane worktree of a new repository
    local o="$B_TMP/$1-origin.git" p="$B_TMP/$1-primary" wt="$B_TMP/$1-lane"
    git init -q --bare -b main "$o"
    git clone -q "$o" "$p" 2>/dev/null
    printf 'dist/\ndist-improve/\nsrc/x/core/\nlinked\n' >"$p/.gitignore"
    mkdir -p "$p/src/x"; : >"$p/src/x/main.ts"
    B_GIT -C "$p" add -A && B_GIT -C "$p" commit -q -m init && git -C "$p" push -q origin main 2>/dev/null
    git -C "$p" remote set-head origin main 2>/dev/null
    git -C "$p" worktree add -q -b lane "$wt" 2>/dev/null
    if [ -n "$3" ]; then
        mkdir -p "$p/.herdr-graph"
        printf '%s\n' "$3" >"$p/.herdr-graph/settings.yaml"
        B_GIT -C "$p" add -A && B_GIT -C "$p" commit -q -m settings && git -C "$p" push -q origin main 2>/dev/null
        git -C "$p" fetch -q origin 2>/dev/null
        B_GIT -C "$p" reset -q --hard HEAD~1
    fi
    mkdir -p "$p/.herdr-graph"
    [ -z "$2" ] || printf '%s\n' "$2" >"$p/.herdr-graph/settings.yaml"
    mkdir -p "$wt/dist" "$wt/dist-improve" "$wt/src/x/core"
    : >"$wt/dist/index.js"; : >"$wt/dist-improve/index.js"; : >"$wt/src/x/core/core.wasm"
    bkrun "$wt" "${4:-}"
}

echo "== close: build_output from the primary checkout and the default branch =="
out="$(bw prim 'build_output: [dist, dist-improve, src/x/core]' '')"
check "the primary checkout lists the paths: the lane worktree closes" "[kept-end]" "[$out]"
out="$(bw orig '' 'build_output: [dist, dist-improve, src/x/core]')"
check "origin/main lists the paths: the lane worktree closes" "[kept-end]" "[$out]"
out="$(bw both 'build_output: [dist]' 'build_output: [dist-improve]')"
check "a path from either source counts" "ignored files that are not build output: src/x/core/;" "$out"
check "the kept message names the one-line fix" "put this line in .herdr-graph/settings.yaml on the default branch: build_output: [dist, dist-improve, src/x/core]" "$out"
check_absent "the kept message asks for no rm" "rm " "$out"
out="$(bw bad 'build_output: [dist, dist-improve, src/x/core, /etc, ../up]' 'build_output: [src/../dist]')"
check "an absolute path from the primary checkout is refused" "/etc (an absolute path)" "$out"
check "a .. path from the primary checkout is refused" "../up (not a plain path inside the checkout)" "$out"
check "a .. path from origin/main is refused" "src/../dist (not a plain path inside the checkout)" "$out"
# shellcheck disable=SC2016  # the setup runs in bkrun, where $wt is set
out="$(bw link 'build_output: [dist, dist-improve, src/x/core, linked/core]' '' 'mkdir -p "$B_TMP/elsewhere2/core"; ln -s "$B_TMP/elsewhere2" "$wt/linked"')"
check "a symlinked path from the primary checkout is refused" "build_output paths refused: linked/core (a symlink on its path (linked))" "$out"

rm -rf "${B_TMP:?}"
