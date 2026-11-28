#!/usr/bin/env bash
# src/bumponly.sh -- sourced by merge.sh; not run by itself.
# After the gate, a lane's branch may gain only what bump-at-merge.sh makes: commits that
# change nothing but version lines, and clean merges of the pull request's base. Anything
# else is untested work, and the gate has to run again.

VERSION_FILE_RE='^(\.claude-plugin/marketplace\.json|plugins/[^/]+/(\.claude-plugin/plugin\.json|\.codex-plugin/plugin\.json|herdr-plugin\.toml))$'
VERSION_LINE_RE='^[+-][[:space:]]*"?version"?[[:space:]]*[:=][[:space:]]*"[0-9]+\.[0-9]+\.[0-9]+",?[[:space:]]*$'

version_only_commit() { # repo, commit with one parent
    local status path changes
    changes="$(git -C "$1" diff --no-renames --name-status "$2^" "$2")" || return 1
    [ -n "$changes" ] || return 1
    while IFS=$'\t' read -r status path; do
        [ "$status" = M ] && [[ "$path" =~ $VERSION_FILE_RE ]] || return 1
    done <<<"$changes"
    # every added or removed line is a version line, and no file mode changes
    ! git -C "$1" diff --no-renames --no-ext-diff --no-color -U0 "$2^" "$2" |
        awk '/^diff / {head = 1} /^@@/ {head = 0; next} head && /^(old|new) mode/ {print "-mode"} !head && /^[+-]/' |
        grep -qvE "$VERSION_LINE_RE"
}

# only_bump_since REPO GATED HEAD BASE
only_bump_since() {
    local repo="$1" from head="$3" base="$4" c p1 p2 extra tree
    from="$(git -C "$repo" rev-parse --verify -q "$2^{commit}")" || return 1
    c="$head"
    while [ "$c" != "$from" ]; do
        read -r p1 p2 extra <<<"$(git -C "$repo" log -1 --format=%P "$c")"
        [ -n "$p1" ] && [ -z "$extra" ] || return 1
        if [ -z "$p2" ]; then
            version_only_commit "$repo" "$c" || return 1
        else
            git -C "$repo" merge-base --is-ancestor "$p2" "$base" 2>/dev/null || return 1
            tree="$(git -C "$repo" merge-tree --write-tree "$p1" "$p2" 2>/dev/null)" || return 1
            [ "$tree" = "$(git -C "$repo" rev-parse "$c^{tree}")" ] || return 1
        fi
        c="$p1"
    done
}
