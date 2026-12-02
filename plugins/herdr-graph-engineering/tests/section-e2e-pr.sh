#!/usr/bin/env bash
# section-e2e-pr.sh -- sourced by run-tests.sh; do not run standalone.
# End to end, the pull request's own paths, through the real engine tick (tests/_e2e.sh): a
# landable lane whose PR turns CONFLICTING leaves landable with a DO line and comes back once main
# is merged in; a merge done outside merge.sh (on GitHub) settles the lane; a merged lane refuses
# node writes and names the follow-up lane, which runs to closed on a new pull request.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }
# shellcheck source=plugins/herdr-graph-engineering/tests/_e2e.sh
. "$HERE/_e2e.sh"
e2e_init
e2e_land() { # lane: a solo lane taken to landable (auto-merge off)
    e2e_lane "$1" solo >/dev/null; e2e_tick "$1" >/dev/null
    e2e_finish "$1" impl pass >/dev/null; e2e_gate_wait "$1" tests; e2e_tick "$1" >/dev/null
}

echo "== e2e pr: auto-merge off: landable waits for the user, and says so at every tick =="
e2e_land y-con
check "landable" "landable" "$(e2e_l y-con .state)"
check "every tick says it waits for the user to merge" "WAIT y-con waits for the user to merge" "$(e2e_tick y-con)"
check "never still" "moving" "$(e2e_still y-con)"

echo "== e2e pr: a PR that turns CONFLICTING =="
e2e_pr y-con OPEN CONFLICTING >/dev/null
out="$(e2e_tick y-con)"
check "conflicting: back to working" "working" "$(e2e_l y-con .state)"
check "conflicting: the tick says what to do" "DO y-con merge-base: PR #" "$out"
check "conflicting: one pr-conflicts event" "y-con/- pr-conflicts" "$(e2e notify reconcile --session graph >/dev/null 2>&1; e2e notify list --session graph 2>&1)"
check_absent "and no second event for its DO line (double events)" "do-merge-base" "$(e2e notify list --session graph 2>&1)"
e2e_pr y-con OPEN MERGEABLE >/dev/null
e2e_tick y-con >/dev/null
check "main merged in: landable again" "landable" "$(e2e_l y-con .state)"

echo "== e2e pr: a merge done outside merge.sh =="
e2e session autodone on >/dev/null; e2e session autoclose on >/dev/null
e2e_pr y-con MERGED >/dev/null
for _ in 1 2 3; do e2e_tick y-con >/dev/null; [ "$(e2e_l y-con .state)" != closed ] || break; done
check "outside merge: settled to closed under auto-done and auto-close" "closed" "$(e2e_l y-con .state)"
check_absent "outside merge: merge.sh did not merge it" "pr merge" "$(cat "$E_TMP/gh.log")"
e2e session autodone off >/dev/null; e2e session autoclose off >/dev/null

echo "== e2e pr: a merged lane refuses node writes; the follow-up is a new lane =="
e2e_land y-mg
e2e_pr y-mg MERGED >/dev/null
e2e_tick y-mg >/dev/null
check "merged" "merged" "$(e2e_l y-mg .state)"
# a lane merged outside merge.sh with auto-done and close-on-merge off stays merged with its agent
# live: every tick says that it waits for the user (a WAIT line), never unseen
out="$(e2e_tick y-mg)"
check "merged, auto-done off: the tick says what waits" "WAIT y-mg merged; its agents stay until the user marks it done" "$out"
out="$(e2e lane node --repo "$E_REPO" --lane y-mg --node impl --status running 2>&1)"
check "a node write on a merged lane is refused" "LANE MERGED: lane y-mg is merged" "$out"
check "and names the follow-up lane" "lane.sh new --lane y-mg-2" "$out"
e2e session automerge on >/dev/null; e2e session autodone on >/dev/null; e2e session autoclose on >/dev/null
git -C "$E_TMP/wt-y-mg" checkout -q -b feat/y-mg-2 2>/dev/null
git -C "$E_REPO" worktree move "$E_TMP/wt-y-mg" "$E_TMP/wt-y-mg-2" 2>/dev/null
e2e lane new --repo "$E_REPO" --lane y-mg-2 --pattern solo --idea "the follow-up" --gate "bash $E_TMP/gate.sh y-mg-2" --branch feat/y-mg-2 --owner graph >/dev/null 2>&1
(cd "$E_REPO" && HERDR_GRAPH_IN_TICK=1 bash "$PLUGIN/scripts/lane.sh" own --repo "$E_REPO" --lane y-mg-2 --kind worktree --id wt-y-mg-2 \
    --workspace w-y-mg-2 --path "$E_TMP/wt-y-mg-2" >/dev/null 2>&1)
jq -c --arg r "$E_REPO" --arg c "$E_TMP/wt-y-mg-2" '.workspaces += [{workspace_id: "w-y-mg-2", worktree: {repo_root: $r, checkout_path: $c}}]' \
    "$E_TMP/state.json" >"$E_TMP/s.json" && mv "$E_TMP/s.json" "$E_TMP/state.json"
e2e_tick y-mg-2 >/dev/null
t="$(e2e_drive y-mg-2)"
check "follow-up: a new pull request" "https://github.com/o/r/pull/103" "$(e2e_l y-mg-2 .pr)"
e2e_happy y-mg-2 "$t" squash

e2e_done
unset t out
unset -f e2e_land
