#!/usr/bin/env bash
# src/owndiff.sh -- sourced by merge.sh; not run by itself.
# Whether a gate or review pass on one commit still holds for a later one: it does while the
# lane's own diff against the base is the same on both. So merges of the base keep a pass, and
# so do the version lines a bump script writes (bump-at-merge.sh) and changelog files.

VERSION_FILE_RE='^(\.claude-plugin/marketplace\.json|plugins/[^/]+/(\.claude-plugin/plugin\.json|\.codex-plugin/plugin\.json|herdr-plugin\.toml))$'
VERSION_LINE_RE='^[+-][[:space:]]*"?version"?[[:space:]]*[:=][[:space:]]*"[0-9]+\.[0-9]+\.[0-9]+",?[[:space:]]*$'
CHANGELOG_RE='^(plugins/[^/]+/)?CHANGELOG\.md$'

# The lane's own diff, comparable across base merges: blob ids and line numbers are left out;
# a version file counts only by its other changed lines and its mode.
own_diff() { # repo, base, commit
    local repo="$1" fork files path body
    local opts=(--no-renames --no-ext-diff --no-textconv --no-color)
    fork="$(git -C "$repo" merge-base "$2" "$3")" || return 1
    files="$(git -C "$repo" -c core.quotePath=false diff "${opts[@]}" --name-only "$fork" "$3")" || return 1
    while IFS= read -r path; do
        [ -n "$path" ] || continue
        [[ ! "$path" =~ $CHANGELOG_RE ]] || continue
        if [[ "$path" =~ $VERSION_FILE_RE ]]; then
            body="$(git -C "$repo" --literal-pathspecs diff "${opts[@]}" -U0 "$fork" "$3" -- "$path")" || return 1
            body="$(awk '/^diff / {head = 1} /^@@/ {head = 0; next} head && /^(old mode|new mode|new file|deleted file)/ {print} !head && /^[+-]/' <<<"$body" |
                grep -vE "$VERSION_LINE_RE")"
        else
            body="$(git -C "$repo" --literal-pathspecs diff "${opts[@]}" --binary --full-index "$fork" "$3" -- "$path")" || return 1
            body="$(sed -e '/^index /d' -e 's/^@@ .*/@@/' <<<"$body")"
        fi
        [ -z "$body" ] || printf '== %s\n%s\n' "$path" "$body"
    done <<<"$files"
}

# pass_holds REPO PASSED HEAD BASE
pass_holds() {
    local before after
    [ -n "$2" ] || return 1
    git -C "$1" merge-base --is-ancestor "$2" "$3" 2>/dev/null || return 1
    [ "$2" != "$3" ] || return 0
    before="$(own_diff "$1" "$4" "$2")" || return 1
    after="$(own_diff "$1" "$4" "$3")" || return 1
    [ "$before" = "$after" ]
}
