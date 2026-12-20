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
    ld lane new --repo "$L_REPO" --lane "$1" --pattern solo --idea x --gate true --branch "feat/$1" >/dev/null
    git -C "$L_REPO" worktree add -q -b "feat/$1" "$L_TMP/wt-$1" main
    echo "$1" >"$L_TMP/wt-$1/plugins/demo/$1.sh" && git -C "$L_TMP/wt-$1" add -A && git -C "$L_TMP/wt-$1" commit -qm "fix: $1"
    git -C "$L_TMP/wt-$1" push -q origin "feat/$1" 2>/dev/null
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

echo "== land: the merge runs as a job outside the tick lock; the tick only starts it and reads its result =="
# the tick does not wait for its land job; the stub gh holds pr merge while merge-hold is there, so
# the job outlives the tick
L_LW="${HERDR_GRAPH_LAND_WAIT:-}"; export HERDR_GRAPH_LAND_WAIT=0
lbumped() { # lane number: its change carries a version above the base, so merge.sh merges it at once
    for f in .claude-plugin .codex-plugin; do printf '{"name": "demo", "version": "0.9.0"}\n' | jq . >"$L_TMP/wt-$1/plugins/demo/$f/plugin.json"; done
    jq '.plugins[0].version = "0.9.0"' "$L_REPO/.claude-plugin/marketplace.json" >"$L_TMP/wt-$1/.claude-plugin/marketplace.json"
    git -C "$L_TMP/wt-$1" add -A && git -C "$L_TMP/wt-$1" commit -qm "chore: 0.9.0" && git -C "$L_TMP/wt-$1" push -q origin "feat/$1" 2>/dev/null
    lpr "$1" "$2"
}
lout() { ls "$L_DIR"/land.out.* >/dev/null 2>&1 && echo yes || echo no; }
lwait_out() { local i=0; while [ "$i" -lt 300 ] && { [ -d "$L_DIR/.land" ] || [ "$(lout)" = no ]; }; do sleep 0.1; i=$((i + 1)); done; }
llane bg 7
lbumped bg 7
: >"$L_TMP/gh.log"; : >"$L_TMP/merge-hold"
ld session automerge on --repo "$L_REPO" --lane bg >/dev/null 2>&1
out="$(ld engine tick --repo "$L_REPO" 2>&1)"
check "the tick returns while the merge still runs: the job holds its lock" "yes" "$([ -d "$L_DIR/.land" ] && echo yes || echo no)"
check_absent "and its output has no merge line yet" "DID bg merged" "$out"
ld engine tick --repo "$L_REPO" >/dev/null 2>&1
rm -f "$L_TMP/merge-hold"
lwait_out
check "the job ends and leaves its result" "no yes" "$([ -d "$L_DIR/.land" ] && echo yes || echo no) $(lout)"
out="$(ld engine tick --repo "$L_REPO" 2>&1)"
check "the next tick prints the job's line" "DID bg merged" "$out"
check "the result is read once" "no" "$(lout)"
check "a second tick while the job ran started no second merge: the pull request is merged once" "1" "$(grep -c 'pr merge https://github.com/o/r/pull/7' "$L_TMP/gh.log")"
check "the lane is merged" "merged" "$(ll bg .state)"

echo "== land: a merge the job could not make is reported by the tick =="
llane bad 8
lbumped bad 8
echo "merge refused by the test" >"$L_TMP/merge-fail"
ld session automerge on --repo "$L_REPO" --lane bad >/dev/null 2>&1
ld engine tick --repo "$L_REPO" >/dev/null 2>&1
lwait_out
out="$(ld engine tick --repo "$L_REPO" 2>&1)"
check "the failed merge is in the next tick's output" "merge refused by the test" "$out"
check "the lane stays landable" "landable" "$(ll bad .state)"
lwait_out
rm -f "$L_TMP/merge-fail" "$L_DIR"/land.out.*
if [ -n "$L_LW" ]; then export HERDR_GRAPH_LAND_WAIT="$L_LW"; else unset HERDR_GRAPH_LAND_WAIT; fi

for w in "$L_TMP"/wt-*; do git -C "$L_REPO" worktree remove --force "$w" 2>/dev/null; done
rm -rf "$L_TMP"
unset GIT_CONFIG_GLOBAL GIT_AUTHOR_NAME GIT_AUTHOR_EMAIL GIT_COMMITTER_NAME GIT_COMMITTER_EMAIL
unset -f ld ll lpr llane lbumped lout lwait_out
