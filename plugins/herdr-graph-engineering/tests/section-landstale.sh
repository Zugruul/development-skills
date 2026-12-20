#!/usr/bin/env bash
# section-landstale.sh -- sourced by run-tests.sh; do not run standalone.
# A pass on an older head never makes a lane landable (src/owndiff.sh stale_passes, the rule of
# merge.sh): when the implementer records a new head whose own diff changed, each gate and review
# after it goes back to waiting (lane.sh node); a branch head that moved without a record is caught
# by the engine before it sets the lane landable. No approve-merge item while merge.sh would refuse.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

S_TMP="$(mktemp -d)"
export GIT_CONFIG_GLOBAL=/dev/null GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
git init -q --bare -b main "$S_TMP/origin.git"
git clone -q "$S_TMP/origin.git" "$S_TMP/repo" 2>/dev/null
S_REPO="$S_TMP/repo"
mkdir -p "$S_REPO/plugins/demo/.claude-plugin"
printf '{"name": "demo", "version": "0.3.0"}\n' >"$S_REPO/plugins/demo/.claude-plugin/plugin.json"
git -C "$S_REPO" add -A && git -C "$S_REPO" commit -qm init && git -C "$S_REPO" push -q origin main 2>/dev/null
git -C "$S_REPO" remote set-head origin main >/dev/null 2>&1
S_DIR="$S_REPO/.git/herdr-graph"
sd() { local s="$1"; shift; (cd "$S_REPO" && unset HERDR_PANE_ID HERDR_GRAPH_IN_TICK && export XDG_CONFIG_HOME="$S_TMP/config" PATH="$FIX/stub-herdr:$FIX/stub-gh:$PATH" GRAPH_GH="$FIX/stub-gh/gh" HERDR_STUB_DIR="$S_TMP" GH_STUB_DIR="$S_TMP" NO_COLOR=1 && gh_run "$s" "$@"); }
sl() { yq -r "$2" "$S_DIR/$1.yaml"; }
printf '{}' >"$S_TMP/state.json"
spr() { # lane number: the stub answers the lane's open PR at the branch head as it is now
    jq -cn --arg b "feat/$1" --argjson n "$2" --arg h "$(git -C "$S_TMP/wt-$1" rev-parse HEAD)" \
        '{("https://github.com/o/r/pull/\($n)"): {number: $n, url: "https://github.com/o/r/pull/\($n)", state: "OPEN", isDraft: false, isCrossRepository: false, headRefName: $b, headRefOid: $h, baseRefName: "main", reviewDecision: "", mergeable: "MERGEABLE", statusCheckRollup: [{__typename: "CheckRun", status: "COMPLETED", conclusion: "SUCCESS"}], createdAt: "2999-01-01T00:00:00Z"}}' >"$S_TMP/gh.json"
}
slane() { # lane number: a pair lane, its change pushed, every node passed on that head, its PR open
    git -C "$S_REPO" worktree add -q -b "feat/$1" "$S_TMP/wt-$1" main
    echo "$1" >"$S_TMP/wt-$1/plugins/demo/$1.sh" && git -C "$S_TMP/wt-$1" add -A && git -C "$S_TMP/wt-$1" commit -qm "fix: $1"
    git -C "$S_TMP/wt-$1" push -q origin "feat/$1" 2>/dev/null
    sd lane new --repo "$S_REPO" --lane "$1" --pattern pair --idea x --gate true --branch "feat/$1" --reuse-branch >/dev/null
    (cd "$S_REPO" && HERDR_GRAPH_IN_TICK=1 bash "$PLUGIN/scripts/lane.sh" own --repo "$S_REPO" --lane "$1" --kind worktree --id x --workspace "w-$1" --path "$S_TMP/wt-$1" >/dev/null)
    sd lane set --repo "$S_REPO" --lane "$1" --key pr --value "https://github.com/o/r/pull/$2" >/dev/null
    for n in impl tests review; do sd lane node --repo "$S_REPO" --lane "$1" --node "$n" --status "done" --result pass >/dev/null 2>&1; done
    for n in review-post browser; do sd lane node --repo "$S_REPO" --lane "$1" --node "$n" --status skipped --by agent --text "not in this test" >/dev/null 2>&1; done
    spr "$1" "$2"
}
smove() { # lane: a new commit that changes the lane's own diff, pushed
    echo "more" >>"$S_TMP/wt-$1/plugins/demo/$1.sh" && git -C "$S_TMP/wt-$1" commit -qam "fix: $1 more"
    git -C "$S_TMP/wt-$1" push -q origin "feat/$1" 2>/dev/null
}

echo "== landstale: impl records a new head: the gate and review of the old head go back to waiting =="
slane rec 5
old="$(git -C "$S_TMP/wt-rec" rev-parse HEAD)"
check "both passed on the old head" "$old $old" "$(sl rec .nodes.tests.head) $(sl rec .nodes.review.head)"
smove rec
spr rec 5
new="$(git -C "$S_TMP/wt-rec" rev-parse HEAD)"
sd lane node --repo "$S_REPO" --lane rec --node impl --status "done" --result pass --head "$new" >/dev/null 2>&1
h="$(sl rec '.history | join("\n")')"
check "tests went back to waiting" "tests waiting - rerun: its pass is on an older commit" "$h"
check "review went back to waiting" "review waiting - rerun: its pass is on an older commit" "$h"
check_absent "no pass of the old head is left" "$old" "$(sl rec '[.nodes.tests, .nodes.review] | map(select(.status == "done") | .head) | join(" ")')"
sd engine tick --repo "$S_REPO" >/dev/null 2>&1
check_absent "the lane is not landable" "landable" "$(sl rec .state)"
check_absent "no approve-merge item" "auto-merge is off" "$(jq -c 'tostring' "$S_DIR/view.json" 2>/dev/null)"
lane_close_fixture sd "$S_REPO" rec >/dev/null 2>&1

echo "== landstale: impl records a head whose own diff is the same: the passes hold =="
slane same 6
git -C "$S_TMP/wt-same" commit -q --allow-empty -m "chore: empty" && git -C "$S_TMP/wt-same" push -q origin feat/same 2>/dev/null
sd lane node --repo "$S_REPO" --lane same --node impl --status "done" --result pass --head "$(git -C "$S_TMP/wt-same" rev-parse HEAD)" >/dev/null 2>&1
check "tests and review stay done" "done done" "$(sl same .nodes.tests.status) $(sl same .nodes.review.status)"
lane_close_fixture sd "$S_REPO" same >/dev/null 2>&1

echo "== landstale: the branch head moved without a record: the engine does not set the lane landable =="
slane mv 7
smove mv
spr mv 7
out="$(sd engine tick --repo "$S_REPO" 2>&1)"
check_absent "the lane is not landable" "landable" "$(sl mv .state)"
check "the engine reruns the old passes" "DID mv rerun gate tests" "$out"
check_absent "no approve-merge item" "auto-merge is off" "$(jq -c 'tostring' "$S_DIR/view.json" 2>/dev/null)"
lane_close_fixture sd "$S_REPO" mv >/dev/null 2>&1

for w in "$S_TMP"/wt-*; do git -C "$S_REPO" worktree remove --force "$w" 2>/dev/null; done
rm -rf "${S_TMP:?}"
unset GIT_CONFIG_GLOBAL GIT_AUTHOR_NAME GIT_AUTHOR_EMAIL GIT_COMMITTER_NAME GIT_COMMITTER_EMAIL
unset -f sd sl spr slane smove
