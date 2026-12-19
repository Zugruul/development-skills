#!/usr/bin/env bash
# section-branchreuse.sh -- sourced by run-tests.sh; do not run standalone.
# A new lane never starts on an old branch of the same name by chance: lane.sh new refuses a branch
# that exists (locally, or as the push remote's tracking ref) and is not its base, with the next free
# name; --branch-new takes that name, --reuse-branch keeps the branch, and a branch equal to the base
# is still taken. The engine starts the new branch from the base.
# test_branch_remote_only, test_branch_local_only, test_branch_equal_base, test_branch_new,
# test_branch_reuse.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

BR_TMP="$(mktemp -d)"
BR_REPO="$BR_TMP/repo"
brg() { git -C "$BR_REPO" -c user.name=t -c user.email=t@t "$@"; }
git init -q --bare -b main "$BR_TMP/origin.git"
git init -q -b main "$BR_REPO" && brg commit -q --allow-empty -m init
brg remote add origin "$BR_TMP/origin.git"
# an old pull request branch: one commit of its own, then main moves on by two commits
brg checkout -q -b fix/old && brg commit -q --allow-empty -m old && brg checkout -q main
brg commit -q --allow-empty -m m1 && brg commit -q --allow-empty -m m2
brg push -q origin main fix/old 2>/dev/null
brg branch -q fix/local fix/old
brg branch -q -D fix/old
brg fetch -q origin
brg branch -q fix/same origin/main
BR_DIR="$BR_REPO/.git/herdr-graph"
BR_BIN="$BR_TMP/bin" && mkdir -p "$BR_BIN"
for k in claude codex; do printf '#!/bin/sh\nexit 0\n' >"$BR_BIN/$k"; chmod +x "$BR_BIN/$k"; done
brs() { local s="$1"; shift; (cd "$BR_REPO" && env -u HERDR_PANE_ID -u HERDR_TAB_ID -u HERDR_WORKSPACE_ID -u HERDR_GRAPH_IN_TICK XDG_CONFIG_HOME="$BR_TMP/config" PATH="$FIX/stub-herdr:$BR_BIN:$PATH" HERDR_STUB_DIR="$BR_TMP" HERDR_STUB_KINDS="claude, codex" GRAPH_GH=/nonexistent NO_COLOR=1 bash "$PLUGIN/scripts/$s.sh" "$@"); }
brl() { yq -r "$2" "$BR_DIR/$1.yaml"; }
printf '{}' >"$BR_TMP/state.json"; : >"$BR_TMP/calls.log"

echo "== branchreuse: test_branch_remote_only =="
out="$(brs lane new --repo "$BR_REPO" --lane r1 --pattern solo --idea x --gate true --branch fix/old --queued --after user --base origin/main 2>&1)"; rc=$?
check_rc "a branch only on the remote is refused" 6 "$rc"
check "it says where, how far behind and the next free name" "BRANCH EXISTS: fix/old (on origin, 2 commits behind origin/main); pass another --branch, for example fix/old-2" "$out"
check_absent "no lane is written" "r1" "$(ls "$BR_DIR" 2>/dev/null)"

echo "== branchreuse: test_branch_local_only =="
out="$(brs lane new --repo "$BR_REPO" --lane l1 --pattern solo --idea x --gate true --branch fix/local 2>&1)"; rc=$?
check_rc "a branch only in the local repository is refused" 6 "$rc"
check "with the remote's primary branch as the base" "BRANCH EXISTS: fix/local (local, 2 commits behind origin/main)" "$out"
brg branch -q fix/local-2 main
out="$(brs lane new --repo "$BR_REPO" --lane l1 --pattern solo --idea x --gate true --branch fix/local 2>&1)"
check "a taken free name is skipped" "for example fix/local-3" "$out"

echo "== branchreuse: test_branch_equal_base =="
out="$(brs lane new --repo "$BR_REPO" --lane e1 --pattern solo --idea x --gate true --branch fix/same --queued --after user --base origin/main 2>&1)"; rc=$?
check_rc "a branch equal to the base is taken" 0 "$rc"
check "on its own name" "fix/same" "$(brl e1 .branch)"

echo "== branchreuse: test_branch_new =="
out="$(brs lane new --repo "$BR_REPO" --lane n1 --pattern solo --idea x --gate true --branch fix/old --branch-new --queued --after user --base origin/main 2>&1)"; rc=$?
check_rc "--branch-new makes the lane" 0 "$rc"
check "it says which name it took" "BRANCH NEW: fix/old exists (on origin, 2 commits behind origin/main); the lane takes fix/old-2" "$out"
check "the lane records the free name" "fix/old-2" "$(brl n1 .branch)"
brs lane set --repo "$BR_REPO" --lane n1 --key after --value now >/dev/null 2>&1
check "the engine makes the new branch from the base" "worktree create --cwd $BR_REPO --branch fix/old-2 --base origin/main" "$(cat "$BR_TMP/calls.log")"

echo "== branchreuse: test_branch_reuse =="
out="$(brs lane new --repo "$BR_REPO" --lane u1 --pattern solo --idea x --gate true --branch fix/local --reuse-branch 2>&1)"; rc=$?
check_rc "--reuse-branch takes the branch on purpose" 0 "$rc"
check "on its own name" "fix/local" "$(brl u1 .branch)"

stop_loops "$BR_REPO" 2>/dev/null || true
rm -rf "${BR_TMP:?}"
