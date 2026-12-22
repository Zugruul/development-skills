#!/usr/bin/env bash
# src/owndiff.sh -- sourced by merge.sh, bump-at-merge.sh and the repository's semver.sh; not run
# by itself.
# Whether a gate or review pass on one commit still holds for a later one: it does while the
# lane's own diff against the base is the same on both. So merges of the base keep a pass, and
# so do the version lines a bump script writes (bump-at-merge.sh) and changelog files.
# Also the plugin versions of a commit, which both scripts read.

VERSION_FILE_RE='^(\.claude-plugin/marketplace\.json|plugins/[^/]+/(\.claude-plugin/plugin\.json|\.codex-plugin/plugin\.json|herdr-plugin\.toml))$'
VERSION_LINE_RE='^[+-][[:space:]]*"?version"?[[:space:]]*[:=][[:space:]]*"[0-9]+\.[0-9]+\.[0-9]+",?[[:space:]]*$'
CHANGELOG_RE='^(plugins/[^/]+/)?CHANGELOG\.md$'

version_in() { # repo, commit, plugin
    local v
    v="$(git -C "$1" show "$2:plugins/$3/.claude-plugin/plugin.json" 2>/dev/null | jq -r '.version // empty')"
    [ -n "$v" ] || v="$(git -C "$1" show "$2:plugins/$3/.codex-plugin/plugin.json" 2>/dev/null | jq -r '.version // empty')"
    printf '%s' "$v"
}

# counting_paths: the paths on stdin that count for their plugin: under plugins/<name>/, but not
# plugins/<name>/README.md or plugins/<name>/tests/. One rule for every bump decision.
counting_paths() {
    awk -F/ '$1 == "plugins" && NF > 2 && $3 != "tests" && !(NF == 3 && $3 == "README.md")'
}

# The plugins the branch changed (README.md and tests/ alone do not count), that the base
# already versions (a new one keeps its own).
changed_plugins() { # repo, base, head
    local fork paths name
    fork="$(git -C "$1" merge-base "$2" "$3")" || return 1
    paths="$(git -C "$1" diff --name-only "$fork" "$3" -- plugins)" || return 1
    while IFS= read -r name; do
        if [ -n "$name" ] && [ -n "$(version_in "$1" "$2" "$name")" ] && [ -n "$(version_in "$1" "$3" "$name")" ]; then printf '%s\n' "$name"; fi
    done <<<"$(counting_paths <<<"$paths" | cut -d/ -f2 | sort -u)"
}

# own_paths REPO COMMIT [PATHSPEC...]: the paths COMMIT changes by itself, never what a merge only
# inherits. A commit with one parent or none: its diff. A merge: the paths whose content differs
# from every parent's (--cc); for two parents, also from git's own merge of them (--remerge-diff),
# so neither a clean merge nor a conflict resolved to one side's content counts, while an edit
# made in the merge does. An octopus has no conflicts (git makes none), so --cc alone.
own_paths() {
    local repo="$1" c="$2" n cc
    shift 2
    n="$(git -C "$repo" rev-list --parents -n 1 "$c" | wc -w)" || return 1
    if [ "$n" -le 2 ]; then
        git -C "$repo" -c core.quotePath=false diff-tree --root --no-commit-id --no-renames --name-only -r "$c" -- "$@"
        return
    fi
    cc="$(git -C "$repo" -c core.quotePath=false show --cc --no-renames --no-ext-diff --name-only --format= "$c" -- "$@")" || return 1
    if [ "$n" -gt 3 ] || [ -z "$cc" ]; then
        [ -z "$cc" ] || printf '%s\n' "$cc"
        return 0
    fi
    git -C "$repo" -c core.quotePath=false show --remerge-diff --no-renames --no-ext-diff --name-only --format= "$c" -- "$@" |
        grep -xF -f <(printf '%s\n' "$cc") || [ "${PIPESTATUS[0]}" -eq 0 ]
}

# plugin_log REPO FROM HEAD PLUGIN [EXCLUDE...]: "<hash> <subject>" of the commits in FROM..HEAD,
# less the commits each EXCLUDE has, whose own change (own_paths) touches a path that counts for
# PLUGIN (counting_paths), newest first. A merge counts only by its own change, so a clean merge
# never does. semver.sh excludes the push base: a commit the base already had is released, even
# when the merge that brought it sits after FROM.
plugin_log() {
    local repo="$1" plugin="$4" revs=("$2..$3") x list c s paths
    shift 4
    for x in "$@"; do revs+=("^$x"); done
    list="$(git -C "$repo" log --format='%H %s' ${revs[@]+"${revs[@]}"} --)" || return 1
    while read -r c s; do
        [ -n "$c" ] || continue
        paths="$(own_paths "$repo" "$c" "plugins/$plugin")" || return 1
        [ -z "$(counting_paths <<<"$paths")" ] || printf '%s %s\n' "$c" "$s"
    done <<<"$list"
}

# plugin_subjects REPO FROM HEAD PLUGIN [EXCLUDE...]: the subjects of plugin_log, newest first.
# The step of a one-plugin bump comes from these alone: a feat of another plugin, or of
# README.md, is not this plugin's.
plugin_subjects() {
    local out
    out="$(plugin_log "$@")" || return 1
    [ -z "$out" ] || cut -d' ' -f2- <<<"$out"
}

# active_operation REPO: the names of the git operations in progress (a merge, a rebase, a
# cherry-pick, a revert, a bisect), space-separated; empty when none. A rebase stopped at "edit"
# or a merge with nothing staged has a clean status, so a dirty check alone misses them.
active_operation() {
    local n p out=""
    for n in MERGE_HEAD CHERRY_PICK_HEAD REVERT_HEAD rebase-merge rebase-apply BISECT_LOG; do
        p="$(git -C "$1" rev-parse --git-path "$n")" || return 1
        case "$p" in /*) ;; *) p="$1/$p" ;; esac
        [ ! -e "$p" ] || out="$out $n"
    done
    printf '%s' "${out# }"
}

# The lane's own diff, comparable across base merges: blob ids and line numbers are left out;
# a version file counts only by its other changed lines and its mode.
own_diff() { # repo, base, commit, context lines of other files
    local repo="$1" fork files path body
    local opts=(--no-renames --no-ext-diff --no-textconv --no-color)
    fork="$(git -C "$repo" merge-base "$2" "$3")" || return 1
    files="$(git -C "$repo" -c core.quotePath=false diff ${opts[@]+"${opts[@]}"} --name-only "$fork" "$3")" || return 1
    while IFS= read -r path; do
        [ -n "$path" ] || continue
        [[ ! "$path" =~ $CHANGELOG_RE ]] || continue
        if [[ "$path" =~ $VERSION_FILE_RE ]]; then
            body="$(git -C "$repo" --literal-pathspecs diff ${opts[@]+"${opts[@]}"} -U0 "$fork" "$3" -- "$path")" || return 1
            body="$(awk '/^diff / {head = 1} /^@@/ {head = 0; next} head && /^(old mode|new mode|new file|deleted file)/ {print} !head && /^[+-]/' <<<"$body" |
                grep -vE "$VERSION_LINE_RE")"
        else
            body="$(git -C "$repo" --literal-pathspecs diff ${opts[@]+"${opts[@]}"} "-U$4" --binary --full-index "$fork" "$3" -- "$path")" || return 1
            body="$(sed -e '/^index /d' -e 's/^@@ .*/@@/' <<<"$body")"
        fi
        [ -z "$body" ] || printf '== %s\n%s\n' "$path" "$body"
    done <<<"$files"
}

# Whether the commits since PASSED that the base does not have touch only version and changelog
# files. A merge counts by what differs from git's own merge (--remerge-diff): nothing, when clean.
only_base_since() { # repo, passed, head, base
    local commits c parents files path
    commits="$(git -C "$1" rev-list --parents "$2..$3" "^$4")" || return 1
    while read -r c parents; do
        [ -n "$c" ] || continue
        [ "$(wc -w <<<"$parents")" -le 2 ] || return 1
        files="$(git -C "$1" -c core.quotePath=false show --remerge-diff --no-renames --no-ext-diff --name-only --format= "$c")" || return 1
        while IFS= read -r path; do
            [ -z "$path" ] || [[ "$path" =~ $VERSION_FILE_RE ]] || [[ "$path" =~ $CHANGELOG_RE ]] || return 1
        done <<<"$files"
    done <<<"$commits"
}

same_own_diff() { # repo, passed, head, base, context lines
    local before after
    before="$(own_diff "$1" "$4" "$2" "$5")" || return 1
    after="$(own_diff "$1" "$4" "$3" "$5")" || return 1
    [ "$before" = "$after" ]
}

# pass_holds REPO PASSED HEAD BASE
# With context, a base edit next to the lane's lines changes the diff. Without it, moved lines
# look the same; so context is dropped only while the lane itself changed no other file since.
pass_holds() {
    [ -n "$2" ] || return 1
    git -C "$1" merge-base --is-ancestor "$2" "$3" 2>/dev/null || return 1
    [ "$2" != "$3" ] || return 0
    same_own_diff "$1" "$2" "$3" "$4" 3 && return 0
    only_base_since "$1" "$2" "$3" "$4" && same_own_diff "$1" "$2" "$3" "$4" 0
}

# version_above A B: both x.y.z, and A is greater, number by number
version_above() {
    local re='^[0-9]+\.[0-9]+\.[0-9]+$' a b i
    [[ "$1" =~ $re && "$2" =~ $re ]] || return 1
    IFS=. read -r -a a <<<"$1"
    IFS=. read -r -a b <<<"$2"
    for i in 0 1 2; do
        [ "$((10#${a[$i]}))" -eq "$((10#${b[$i]}))" ] || { [ "$((10#${a[$i]}))" -gt "$((10#${b[$i]}))" ]; return; }
    done
    return 1
}

# stale_passes REPO LANE-JSON HEAD BASE: "<node>\t<kind>" (kind gate, review or implementer) for
# each pass that does not hold on HEAD (pass_holds): a done gate or review after the lane's last
# implementer node, and in a hotfix lane that last implementer node itself. Its commit is its
# recorded head, else its start_head. One rule for merge.sh (its refusal), lane.sh (an implementer's
# new head sends them back to waiting) and engine.sh (no landable while one is stale).
# A review that does not need the last implementer node reviewed something else (a plan): its pass
# does not hang on the head. A skipped implementer node changed nothing.
stale_passes() {
    local n kind passed
    while IFS=$'\t' read -r n kind passed; do
        [ -n "$n" ] || continue
        ! pass_holds "$1" "${passed#-}" "$3" "$4" || continue
        printf '%s\t%s\n' "$n" "$kind"
    done <<<"$(jq -r '. as $l
    | def before($n): ($l.graph[$n].needs // [])[] | ., before(.);
      [$l.graph | to_entries[] | select((.value.access == "write" or ((.value.agent // "") | test("implementer")))
          and $l.nodes[.key].status != "skipped") | .key] as $impls
    | ($impls - [$impls[] | before(.)]) as $last
    | .nodes | to_entries[] | .key as $n | .value as $s | $l.graph[$n] as $g
    | select($s.status == "done" and (($g.gate // "") != "" or (($g.agent // "") | test("review"))
          and (($last | length) == 0 or any(before($n); IN($last[])))
          # a hotfix lane has no gate: its last implementer node is the one record of the head it checked
          or ($l.pattern == "hotfix" and IN($n; $last[]))))
    | [$n, (if ($g.gate // "") != "" then "gate" elif (($g.agent // "") | test("review")) then "review" else "implementer" end), ($s.head // $s.start_head // "-")] | @tsv' <<<"$2")"
}

# lane_base REPO LANE-JSON: the base a lane's own diff is compared with: its pull request's base
# (else main), origin/<base> when the clone has it. No fetch.
lane_base() {
    local b
    b="$(jq -r 'if (.facts.pr.baseRefName // "") != "" then .facts.pr.baseRefName else "main" end' <<<"$2")"
    if git -C "$1" rev-parse --verify -q "refs/remotes/origin/$b" >/dev/null; then printf 'origin/%s' "$b"; else printf '%s' "$b"; fi
}
