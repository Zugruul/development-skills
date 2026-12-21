#!/usr/bin/env bash
# src/lost.sh -- sourced by the scripts one level up; not run by itself.
# Removing a worktree deletes its ignored files too, and git calls such a checkout clean.
# This splits them: build output that is safe to lose (target/, node_modules/, build/, and generated
# test output: dist-test/ (the Ink panel's compiled tests), coverage/, .nyc_output/, test-results/,
# playwright-report/; plus the names or globs, one per line, in ~/.config/herdr-graph/safe-to-lose; a trailing / means a
# folder at any depth; plus the paths of the repository file key build_output) and everything else.
# The variables are read by the scripts that source this file.
# shellcheck disable=SC2034

safe_patterns() {
    printf '%s\n' target/ node_modules/ build/ dist-test/ coverage/ .nyc_output/ test-results/ playwright-report/
    cat "${XDG_CONFIG_HOME:-$HOME/.config}/herdr-graph/safe-to-lose" 2>/dev/null
}

# 0 when an ignored entry (a file, or a folder with a trailing /) matches a safe pattern.
safe_entry() { # entry, patterns
    local entry="$1" pat part rest
    while IFS= read -r pat; do
        case "$pat" in '' | '#'*) continue ;; esac
        case "$pat" in
            */)
                pat="${pat%/}"
                # the entry's folders: all parts of a folder entry, all but the last of a file
                rest="$entry"
                while [ "${rest#*/}" != "$rest" ]; do
                    part="${rest%%/*}" rest="${rest#*/}"
                    # shellcheck disable=SC2254  # the pattern is meant to glob
                    case "$part" in $pat) return 0 ;; esac
                done ;;
            *)
                # shellcheck disable=SC2254
                case "$entry" in $pat) return 0 ;; esac
                # shellcheck disable=SC2254
                case "${entry##*/}" in $pat) return 0 ;; esac ;;
        esac
    done <<<"$2"
    return 1
}

# The repository's own build output: the key build_output of its .herdr-graph/settings.yaml
# (repo_setting_list, src/common.sh), paths relative to the checkout's top. A listed path that
# exists counts only when it has no "..", is not absolute, has no symlink on its way inside the
# checkout and git ignores it; else REFUSED names it and why, and its files stay lost.
build_output_paths() { # checkout: sets OWN, the accepted paths one per line, and REFUSED
    local wt="$1" p q rest part why
    OWN="" REFUSED=""
    declare -F repo_setting_list >/dev/null || return 0
    while IFS= read -r p; do
        while [ "${p%/}" != "$p" ]; do p="${p%/}"; done
        while [ "${p#./}" != "$p" ]; do p="${p#./}"; done
        [ -n "$p" ] || continue
        why=""
        case "$p" in /*) why="an absolute path" ;; esac
        [ -n "$why" ] || case "/$p/" in */../* | */./* | *//*) why="not a plain path inside the checkout" ;; esac
        if [ -z "$why" ]; then
            [ -e "$wt/$p" ] || [ -L "$wt/$p" ] || continue
            q="" rest="$p"
            while [ -n "$rest" ]; do
                part="${rest%%/*}"
                if [ "$part" = "$rest" ]; then rest=""; else rest="${rest#*/}"; fi
                q="${q:+$q/}$part"
                [ ! -L "$wt/$q" ] || { why="a symlink on its path ($q)"; break; }
            done
        fi
        [ -n "$why" ] || git -C "$wt" check-ignore -q -- "$p" 2>/dev/null || why="not ignored by git"
        if [ -n "$why" ]; then REFUSED="$REFUSED${REFUSED:+, }$p ($why)"; else OWN="$OWN$p
"; fi
    done < <(build_output_sources "$wt" | awk '!seen[$0]++')
}

# The build_output items of three sources: the checkout itself, the repository's primary checkout
# (a worktree made from a branch without the file still sees it) and the default branch
# (origin/HEAD, else origin/main). Each path is still checked in the checkout by build_output_paths.
build_output_sources() { # checkout -> items, one per line
    local wt="$1" common main ref
    repo_setting_list build_output "$wt"
    common="$(git -C "$wt" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)" || return 0
    main="${common%/.git}"
    [ "$main" = "$common" ] || [ ! -d "$main" ] || repo_setting_list build_output "$main"
    ref="$(git -C "$wt" symbolic-ref -q --short refs/remotes/origin/HEAD 2>/dev/null)" || ref="origin/main"
    GIT_NO_LAZY_FETCH=1 git -C "$wt" show "$ref:.herdr-graph/settings.yaml" 2>/dev/null |
        yq -r '.build_output // [] | select(tag == "!!seq") // [.] | .[]' - 2>/dev/null
}

# Sets LOST and SAFE, each a comma list of a checkout's ignored files and folders, and REFUSED
# (build_output_paths).
ignored_split() { # checkout
    local entry e patterns p safe
    LOST="" SAFE="" REFUSED="" OWN=""
    [ -n "$1" ] || return 0
    patterns="$(safe_patterns)"
    build_output_paths "$1"
    while IFS= read -r entry; do
        [ -n "$entry" ] || continue
        safe=0 e="${entry%/}"
        if safe_entry "$entry" "$patterns"; then safe=1; else
            while IFS= read -r p; do
                [ -n "$p" ] || continue
                case "$e" in "$p" | "$p"/*) safe=1; break ;; esac
            done <<<"$OWN"
        fi
        if [ "$safe" -eq 1 ]; then SAFE="$SAFE${SAFE:+, }$entry"; else LOST="$LOST${LOST:+, }$entry"; fi
    done < <(git -C "$1" ls-files --others --ignored --exclude-standard --directory 2>/dev/null)
}

# The items of the build_output line that would let the close remove a kept checkout: the accepted
# paths (OWN) and the lost entries (LOST), without a trailing /, as "a, b" (after ignored_split).
build_output_line() {
    { printf '%s' "$OWN"; tr ',' '\n' <<<"$LOST"; } | sed 's/^ *//; s:/*$::' | awk 'NF && !seen[$0]++' | paste -sd, - | sed 's/,/, /g'
}
