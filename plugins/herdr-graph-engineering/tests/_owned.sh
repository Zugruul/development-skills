#!/usr/bin/env bash
# _owned.sh -- shared setup of the section-owned*.sh files; each sources it. Not runnable standalone.
# Each section gets its own scratch repository: a tick and its view read every lane of the repository, so
# one repository for all of them made these tests run into the section time limit on a loaded host.
#   ow_end    removes the scratch folder and the helpers
W_TMP="$(mktemp -d)"
W_REPO="$W_TMP/repo"
git init -q -b main "$W_REPO" && git -C "$W_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
W_DIR="$W_REPO/.git/herdr-graph"
export XDG_CONFIG_HOME="$W_TMP/config"
# shellcheck disable=SC2030  # PATH is set for this subshell only
ow() { local s="$1"; shift; (cd "$W_REPO" && unset HERDR_PANE_ID HERDR_TAB_ID HERDR_WORKSPACE_ID HERDR_GRAPH_IN_TICK && export PATH="$FIX/stub-herdr:$FIX/stub-gh:$PATH" GRAPH_GH="$FIX/stub-gh/gh" HERDR_STUB_DIR="$W_TMP" GH_STUB_DIR="$W_TMP" HERDR_GRAPH_RESTORE_WAIT=1 NO_COLOR=1 && { [ -z "${OW_QUIET:-}" ] || export HERDR_GRAPH_IN_TICK=1; } && gh_run "$s" "$@"); }
# a fixture's write with no tick after it: each lane.sh write runs a whole engine tick, most of the time of
# these tests. Only for a write whose state no check reads before a later write, tick or close of the lane
owq() { OW_QUIET=1 ow "$@"; }
wl() { if [ -f "$W_DIR/$1.yaml" ]; then yq -r "$2" "$W_DIR/$1.yaml"; else yq -r "$2" "$W_DIR/closed/$1.yaml"; fi; }
wst() { printf '%s' "$1" >"$W_TMP/state.json"; : >"$W_TMP/calls.log"; }
wpr() { # number branch state [draft]
    jq -cn --argjson n "$1" --arg b "$2" --arg s "$3" --argjson d "${4:-false}" \
        '{number: $n, url: "https://github.com/o/r/pull/\($n)", state: $s, isDraft: $d, isCrossRepository: false, headRefName: $b, headRefOid: "abc", baseRefName: "main", mergedAt: "", createdAt: "2999-01-01T00:00:00Z"}'; }
wgh() { printf '%s' "$1" >"$W_TMP/gh.json"; : >"$W_TMP/gh.log"; }
wst '{}'; wgh '{}'
wdone() { # lane: a finished investigate lane, done by its report check
    owq lane new --repo "$W_REPO" --lane "$1" --pattern investigate --idea x "${@:2}" >/dev/null
    ow lane node --repo "$W_REPO" --lane "$1" --node investigate --status "done" --result pass --ref report.md >/dev/null 2>&1
}
wtl() { # lane: a done lane that owns a worktree entry {workspace w-<lane>, path wt-<lane>}
    wdone "$1" --branch "feat/$1"
    owq lane own --repo "$W_REPO" --lane "$1" --kind worktree --id x --workspace "w-$1" --path "$W_TMP/wt-$1" >/dev/null
}
ow_end() {
    scratch_prune "$W_REPO" 2>/dev/null
    rm -rf "${W_TMP:?}"
    unset XDG_CONFIG_HOME
    unset -f ow owq wl wst wpr wgh wdone wtl
}
