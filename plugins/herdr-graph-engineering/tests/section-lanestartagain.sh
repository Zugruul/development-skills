#!/usr/bin/env bash
# section-lanestartagain.sh -- sourced by run-tests.sh; do not run standalone.
# A lane start that goes on from what is there: a create that Herdr finishes after its caller was stopped, a checkout
# that git still makes, a lane that an older release left, a job that hangs.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }
# shellcheck source=plugins/herdr-graph-engineering/tests/_startresume.sh
. "$HERE/_startresume.sh"
# shellcheck source=plugins/herdr-graph-engineering/tests/_startjob.sh
. "$HERE/_startjob.sh"
# shellcheck source=plugins/herdr-graph-engineering/tests/_lanestart.sh
. "$HERE/_lanestart.sh"

echo "== lanestartagain: Herdr goes on with a create whose caller was stopped =="
qlane s1; qst '{"create_server": true, "create_delay": "hold"}'
ltick s1 >/dev/null
n=0; while [ "$(lcount "worktree create")" -lt 1 ] && [ "$n" -lt 300 ]; do sleep 0.1; n=$((n + 1)); done
kill9_tree "$(qpid s1)"
ltick s1 >/dev/null
jgo; qrun s1
check_eq "one workspace, and the lane owns it" "1 worktree w-new1" "$(jq '.workspaces | length' "$L_TMP/state.json") $(qowned s1)"

echo "== lanestartagain: git still makes the checkout =="
qlane s2; qst '{}'
L_CLAIM=.queue.claim.pid L_STOP="after --kind worktree --intent" L_FILE="$L_DIR/s2.yaml" ltick s2 >/dev/null; qstopped
git -C "$L_REPO" worktree add -q "$L_TMP/wt-s2" feat/s2
git -C "$L_REPO" worktree lock --reason initializing "$L_TMP/wt-s2"
ltick s2 >/dev/null
qwait '.lane_start.why | test("git still makes")' s2
check "the lane says so" "git still makes the checkout $L_TMP/wt-s2" "$(ll s2 .lane_start.why)"
check_eq "nothing is opened on a half-made checkout" "0 0" "$(qmade s2)"
git -C "$L_REPO" worktree unlock "$L_TMP/wt-s2"
qrun s2
check_eq "once it is whole, it is taken" "worktree w-open1 1 1 running" "$(qowned s2) $(qmade s2) $(ll s2 .nodes.impl.status)"

echo "== lanestartagain: a lane an older release left with no workspace =="
qlane s3; qst '{}'
L_CLAIM=.queue.claim.pid L_STOP="before --kind worktree --entry" L_FILE="$L_DIR/s3.yaml" ltick s3 >/dev/null; qstopped
yq -i 'del(.queue.claim, .lane_start) | .workspace = "w-new1" | .owned[].at = "2026-01-01T00:00:00Z"' "$L_DIR/s3.yaml"
ltick s3 >/dev/null; qrun s3
check_eq "the next tick takes its worktree and goes on" "worktree w-new1 1 1 running" "$(qowned s3) $(qmade s3) $(ll s3 .nodes.impl.status)"
# somebody makes the worktree by hand right now: its intent is new
qlane s4; qst '{}'
yq -i '.state = "working" | .owned = [{"n": 1, "kind": "worktree", "status": "creating", "at": "2099-01-01T00:00:00Z"}]' "$L_DIR/s4.yaml"
ltick s4 >/dev/null; jidle
check_eq "a create by hand is left alone" "0 0" "$(qmade s4)"

echo "== lanestartagain: a start that hangs is stopped at its limit =="
qlane s5; qst '{"create_delay": "hold"}'
ltick s5 >/dev/null; p="$(qpid s5)"
out="$(L_SKEW=700 ltick s5)"
check "it is said" "DO s5 look; why: the job that makes its worktree ran past 600 s and was stopped" "$out"
check_eq "its process is gone, and another one goes on" "gone alive" "$(jalive "$p") $(jalive "$(qpid s5)")"
jgo; qrun s5
check_eq "the lane starts" "1 running" "$(jq '.workspaces | length' "$L_TMP/state.json") $(ll s5 .nodes.impl.status)"

qend
stop_loops
rm -rf "${L_TMP:?}"
