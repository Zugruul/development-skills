#!/usr/bin/env bash
# section-land.sh -- sourced by run-tests.sh; do not run standalone.
# The engine lands a landable lane (plan E.6): with auto-merge on, a version that is not above the
# base is bumped by bump-at-merge.sh in the lane's worktree and pushed (never forced; no agent, M6),
# then merge.sh run merges it (the only merge path); with auto-merge off the lane waits for the
# user and stays landable (M4: it never sits unmerged without saying who acts).
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

L_TMP="$(mktemp -d)"
export GIT_CONFIG_GLOBAL=/dev/null GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
git init -q --bare -b main "$L_TMP/origin.git"
git clone -q "$L_TMP/origin.git" "$L_TMP/repo" 2>/dev/null
L_REPO="$L_TMP/repo"
mkdir -p "$L_REPO/.claude-plugin" "$L_REPO/plugins/demo/.claude-plugin" "$L_REPO/plugins/demo/.codex-plugin"
printf '{"name": "mkt", "plugins": [{"name": "demo", "version": "0.3.0"}]}\n' | jq . >"$L_REPO/.claude-plugin/marketplace.json"
for f in .claude-plugin .codex-plugin; do printf '{"name": "demo", "version": "0.3.0"}\n' | jq . >"$L_REPO/plugins/demo/$f/plugin.json"; done
git -C "$L_REPO" add -A && git -C "$L_REPO" commit -qm init && git -C "$L_REPO" push -q origin main 2>/dev/null
git -C "$L_REPO" remote set-head origin main >/dev/null 2>&1
L_DIR="$L_REPO/.git/herdr-graph"
ld() { local s="$1"; shift; (cd "$L_REPO" && unset HERDR_PANE_ID HERDR_GRAPH_IN_TICK && export XDG_CONFIG_HOME="$L_TMP/config" PATH="$FIX/stub-herdr:$FIX/stub-gh:$PATH" GRAPH_GH="$FIX/stub-gh/gh" HERDR_STUB_DIR="$L_TMP" GH_STUB_DIR="$L_TMP" NO_COLOR=1 && gh_run "$s" "$@"); }
ll() { yq -r "$2" "$L_DIR/$1.yaml"; }
printf '{}' >"$L_TMP/state.json"
lpr() { # lane number: the stub answers the lane's open PR at the branch head as it is now
    jq -cn --arg b "feat/$1" --argjson n "$2" --arg h "$(git -C "$L_TMP/wt-$1" rev-parse HEAD)" \
        '{("https://github.com/o/r/pull/\($n)"): {number: $n, url: "https://github.com/o/r/pull/\($n)", state: "OPEN", isDraft: false, isCrossRepository: false, headRefName: $b, headRefOid: $h, baseRefName: "main", reviewDecision: "", mergeable: "MERGEABLE", statusCheckRollup: [{__typename: "CheckRun", status: "COMPLETED", conclusion: "SUCCESS"}], createdAt: "2999-01-01T00:00:00Z"}}' >"$L_TMP/gh.json"
}
llane() { # lane number: a solo lane, its change pushed, every node passed, its PR open
    git -C "$L_REPO" worktree add -q -b "feat/$1" "$L_TMP/wt-$1" main
    echo "$1" >"$L_TMP/wt-$1/plugins/demo/$1.sh" && git -C "$L_TMP/wt-$1" add -A && git -C "$L_TMP/wt-$1" commit -qm "fix: $1"
    git -C "$L_TMP/wt-$1" push -q origin "feat/$1" 2>/dev/null
    ld lane new --repo "$L_REPO" --lane "$1" --pattern solo --idea x --gate true --branch "feat/$1" >/dev/null
    (cd "$L_REPO" && HERDR_GRAPH_IN_TICK=1 bash "$PLUGIN/scripts/lane.sh" own --repo "$L_REPO" --lane "$1" --kind worktree --id x --workspace "w-$1" --path "$L_TMP/wt-$1" >/dev/null)
    ld lane set --repo "$L_REPO" --lane "$1" --key pr --value "https://github.com/o/r/pull/$2" >/dev/null
    for n in impl tests review; do ld lane node --repo "$L_REPO" --lane "$1" --node "$n" --status "done" --result pass >/dev/null 2>&1; done
    lpr "$1" "$2"
}

echo "== land: auto-merge off: the lane waits for the user =="
llane off 5
out="$(ld engine tick --repo "$L_REPO" 2>&1)"
check "landable" "landable" "$(ll off .state)"
check "its line says the user merges" "WAIT off waits for the user to merge" "$out"
check_absent "nothing is merged" "pr merge" "$(cat "$L_TMP/gh.log")"
lane_close_fixture ld "$L_REPO" off >/dev/null 2>&1

echo "== land: a version not above the base is bumped by the engine, then merged (M6) =="
llane on 6
ld session automerge on --repo "$L_REPO" --lane on >/dev/null 2>&1
: >"$L_TMP/gh.log"
out="$(ld engine tick --repo "$L_REPO" 2>&1)"
# merge.sh run (the sweep's merge path) bumps in the lane's worktree itself since flow hotfix 2:
# no engine DID bump line; the tick waits until GitHub has the bumped head
check "the engine bumps in the lane's worktree" "0.3.1" "$(jq -r .version "$L_TMP/wt-on/plugins/demo/.claude-plugin/plugin.json")"
check "and waits for GitHub to have the bumped head" "is not the checked branch head $(git -C "$L_TMP/wt-on" rev-parse --short=7 HEAD)" "$out"
check "and pushes it, never forced" "0.3.1" "$(git -C "$L_REPO" show "origin/feat/on:plugins/demo/.claude-plugin/plugin.json" 2>/dev/null | jq -r .version)"
check_absent "no merge on that head" "pr merge" "$(cat "$L_TMP/gh.log")"
check_absent "no force push anywhere in the engine" "push --force" "$(grep -n 'push' "$PLUGIN/scripts/engine.sh")"
lpr on 6
out="$(ld engine tick --repo "$L_REPO" 2>&1)"
check "on the bumped head merge.sh merges it" "pr merge https://github.com/o/r/pull/6" "$(cat "$L_TMP/gh.log")"
check "the line says so" "DID on merged" "$out"
ld engine tick --repo "$L_REPO" >/dev/null 2>&1
check "the lane is merged" "merged" "$(ll on .state)"

for w in "$L_TMP"/wt-*; do git -C "$L_REPO" worktree remove --force "$w" 2>/dev/null; done
rm -rf "$L_TMP"
unset GIT_CONFIG_GLOBAL GIT_AUTHOR_NAME GIT_AUTHOR_EMAIL GIT_COMMITTER_NAME GIT_COMMITTER_EMAIL
unset -f ld ll lpr llane
