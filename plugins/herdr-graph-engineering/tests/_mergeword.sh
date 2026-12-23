#!/usr/bin/env bash
# _mergeword.sh -- the fixtures of section-mergeword.sh and section-mergeanswer.sh (sourced by them):
# hotfix lanes with merge=off, DONE at their open pull request. mw_end removes them.
# shellcheck disable=SC2034
export GIT_CONFIG_GLOBAL=/dev/null GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
MW_TMP="$(mktemp -d)"
git init -q --bare -b main "$MW_TMP/origin.git"
git clone -q "$MW_TMP/origin.git" "$MW_TMP/repo" 2>/dev/null
MW_REPO="$MW_TMP/repo"
echo base >"$MW_REPO/file" && git -C "$MW_REPO" add -A && git -C "$MW_REPO" commit -qm init
git -C "$MW_REPO" push -q origin main main:release 2>/dev/null
git -C "$MW_REPO" fetch -q origin && git -C "$MW_REPO" remote set-head origin main >/dev/null 2>&1
MW_DIR="$MW_REPO/.git/herdr-graph"
printf '{}' >"$MW_TMP/state.json"
printf '{}' >"$MW_TMP/gh.json"
mw() { local s="$1"; shift; (cd "$MW_REPO" && unset HERDR_PANE_ID HERDR_GRAPH_IN_TICK HERDR_GRAPH_VERIFY_FILE && { [ -z "${MW_QUIET:-}" ] || export HERDR_GRAPH_IN_TICK=1; } && export HERDR_GRAPH_LANE_AGENT="${MW_AGENT:-}" HERDR_GRAPH_MERGE_POLL=0 HERDR_GRAPH_MERGE_TRIES=2 XDG_CONFIG_HOME="$MW_TMP/config" PATH="$FIX/stub-herdr:$FIX/stub-gh:$PATH" GRAPH_GH="$FIX/stub-gh/gh" HERDR_STUB_DIR="$MW_TMP" GH_STUB_DIR="$MW_TMP" NO_COLOR=1 && gh_run "$s" "$@"); }
# a lane write with no tick of its own: the test ticks once after its writes
mwn() { MW_QUIET=1 mw lane "$@" >/dev/null 2>&1; }
mwl() { local f="$MW_DIR/$1.yaml"; [ -f "$f" ] || f="$MW_DIR/closed/$1.yaml"; yq -r "$2" "$f"; }
mwv() { jq -r --arg l "$1" ".[] | select(.lane == \$l) | $2" "$MW_DIR/view.json"; }
mwtick() { mw engine tick --repo "$MW_REPO" 2>&1; }
mwpr() { # lane number state mergeable base
    jq --arg b "fix/$1" --argjson n "$2" --arg s "$3" --arg m "$4" --arg base "${5:-main}" --arg h "$(git -C "$MW_TMP/wt-$1" rev-parse HEAD)" \
        '.["https://github.com/o/r/pull/\($n)"] = {number: $n, url: "https://github.com/o/r/pull/\($n)", state: $s, isDraft: true, isCrossRepository: false, headRefName: $b, headRefOid: $h, baseRefName: $base, reviewDecision: "", mergeable: $m, statusCheckRollup: [{name: "ci", status: "COMPLETED", conclusion: "SUCCESS"}], mergedAt: "", createdAt: "2999-01-01T00:00:00Z"}' \
        "$MW_TMP/gh.json" >"$MW_TMP/gh.tmp" && mv "$MW_TMP/gh.tmp" "$MW_TMP/gh.json"
}
mwlane() { # lane number base: a hotfix lane with merge=off, its fix pushed, its pull request open; DONE after a tick
    mwn new --repo "$MW_REPO" --lane "$1" --pattern hotfix --words "a hotfix" --idea x --branch "fix/$1" --input merge=off
    git -C "$MW_REPO" worktree add -q -b "fix/$1" "$MW_TMP/wt-$1" "origin/${3:-main}" 2>/dev/null
    echo "$1" >"$MW_TMP/wt-$1/file" && git -C "$MW_TMP/wt-$1" commit -qam "fix: $1" && git -C "$MW_TMP/wt-$1" push -q origin "fix/$1" 2>/dev/null
    mwn own --repo "$MW_REPO" --lane "$1" --kind worktree --id x --workspace "w-$1" --path "$MW_TMP/wt-$1"
    mwn node --repo "$MW_REPO" --lane "$1" --node impl --status "done" --result pass
    mwn node --repo "$MW_REPO" --lane "$1" --node pr --status "done" --result pass --ref "https://github.com/o/r/pull/$2"
    mwpr "$1" "$2" OPEN MERGEABLE "${3:-main}"
}
mwq() { mwl "$1" "[.questions[] | select(.kind == \"$2\" and .answer == null)] | length"; }
mwword() { mw merge run --repo "$MW_REPO" --lane "$1" --words "Yes, merge it" 2>&1; }
mw_end() {
    stop_loops
    local w
    for w in "$MW_TMP"/wt-*; do git -C "$MW_REPO" worktree remove --force "$w" 2>/dev/null; done
    rm -rf "${MW_TMP:?}"
    unset GIT_CONFIG_GLOBAL GIT_AUTHOR_NAME GIT_AUTHOR_EMAIL GIT_COMMITTER_NAME GIT_COMMITTER_EMAIL
}
