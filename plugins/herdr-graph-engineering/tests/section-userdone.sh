#!/usr/bin/env bash
# section-userdone.sh -- sourced by run-tests.sh; do not run standalone.
# The user moves a lane to DONE when its definition of done can never be met (engine.sh done,
# only with --yes and the user's reason), and a lane gets a real new name (lane.sh rename).
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

U_TMP="$(mktemp -d)"
U_REPO="$U_TMP/repo"
git init -q -b main "$U_REPO" && git -C "$U_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
U_DIR="$U_REPO/.git/herdr-graph"
printf '{}' >"$U_TMP/state.json"
us() { local s="$1"; shift; (cd "$U_REPO" && env -u HERDR_PANE_ID -u HERDR_TAB_ID -u HERDR_WORKSPACE_ID -u HERDR_GRAPH_IN_TICK XDG_CONFIG_HOME="$U_TMP/config" \
    PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$U_TMP" GRAPH_GH=/nonexistent NO_COLOR=1 bash "$PLUGIN/scripts/$s.sh" "$@"); }
ul() { yq -r "$2" "$U_DIR/$1.yaml"; }

echo "== userdone: the user marks a lane done (engine.sh done) =="
us lane new --repo "$U_REPO" --lane u1 --pattern solo --idea "plan only" --gate true --branch feat/u1 >/dev/null
out="$(us engine "done" --repo "$U_REPO" --lane u1 --text "plan only, no pull request" 2>&1)"; rc=$?
check_rc "without --yes it is refused" 6 "$rc"
check "and says it waits for the user's word" "only on the user's word" "$out"
check "the lane is still working" "working" "$(ul u1 .state)"
out="$(us engine "done" --repo "$U_REPO" --lane u1 --yes 2>&1)"; rc=$?
check_rc "without a reason it is refused" 2 "$rc"
out="$(us engine "done" --repo "$U_REPO" --lane u1 --yes --text "plan only, no pull request" 2>&1)"; rc=$?
check_rc "with --yes and the reason it is done" 0 "$rc"
check "it says so" "DONE u1 (done on the user's word while working: plan only, no pull request)" "$out"
check "the lane is DONE" "done" "$(ul u1 .state)"
check "the reason is recorded" "done on the user's word while working: plan only, no pull request" "$(ul u1 .user_done)"
check "and in the history" "state working -> done: done on the user's word" "$(ul u1 '.history | join("\n")')"
us engine tick --repo "$U_REPO" >/dev/null 2>&1
check "a tick keeps it DONE" "done" "$(ul u1 .state)"
check "again: nothing to do" "SAME u1 done" "$(us engine "done" --repo "$U_REPO" --lane u1 --yes --text again 2>&1)"
check "the usual close follows" "CLOSED u1" "$(us engine close --repo "$U_REPO" --lane u1 --yes 2>&1)"
us lane new --repo "$U_REPO" --lane u2 --pattern solo --idea x --gate true >/dev/null
us engine pause --repo "$U_REPO" --lane u2 --text hold >/dev/null 2>&1
check "a paused lane can be done too" "DONE u2" "$(us engine "done" --repo "$U_REPO" --lane u2 --yes --text "not needed" 2>&1)"
out="$(cd "$U_REPO" && HERDR_GRAPH_IN_TICK=1 bash "$PLUGIN/scripts/lane.sh" transition --repo "$U_REPO" --lane u2 --to working --reason x 2>&1)"; rc=$?
check_rc "done does not go back by a move" 6 "$rc"
out="$(us lane set --repo "$U_REPO" --lane u2 --key user_done --value x 2>&1)"; rc=$?
check_rc "only engine.sh done records the user's word" 6 "$rc"
out="$(us engine "done" --repo "$U_REPO" --lane nope --yes --text x 2>&1)"; rc=$?
check_rc "no such lane" 6 "$rc"

echo "== userdone: lane.sh rename gives a lane a new name =="
us lane new --repo "$U_REPO" --lane r1 --pattern solo --idea x --gate true --branch feat/r1 >/dev/null
us lane new --repo "$U_REPO" --lane r2 --pattern solo --idea x --gate true >/dev/null
us engine pause --repo "$U_REPO" --lane r2 --until r1 >/dev/null 2>&1
us lane new --repo "$U_REPO" --lane r3 --pattern solo --idea x --gate true --queued --after done:r1 --branch feat/r3 >/dev/null
mkdir -p "$U_DIR/merge" "$U_DIR/claims/r1"
printf '{"head":"x"}' >"$U_DIR/merge/r1.json"; printf '{}' >"$U_DIR/claims/r1/impl.json"
us session automerge on --repo "$U_REPO" --lane r1 --session graph >/dev/null
out="$(us lane rename --repo "$U_REPO" --lane r1 --to r9 2>&1)"; rc=$?
check_rc "rename works" 0 "$rc"
check "it says so" "RENAMED r1 r9" "$out"
check "the file has the new name" "yes no" "$([ -f "$U_DIR/r9.yaml" ] && echo yes || echo no) $([ -f "$U_DIR/r1.yaml" ] && echo yes || echo no)"
check "the lane field too" "r9" "$(ul r9 .lane)"
check "the history says it" "renamed from r1 to r9" "$(ul r9 '.history | join("\n")')"
check "the branch keeps its name" "feat/r1" "$(ul r9 .branch)"
check "its merge verdict and claims move" "yes yes" "$([ -f "$U_DIR/merge/r9.json" ] && echo yes || echo no) $([ -f "$U_DIR/claims/r9/impl.json" ] && echo yes || echo no)"
check "a lane paused until it names the new name" "r9" "$(ul r2 .paused.until.lane)"
check "a queued lane waiting for it too" "done:r9" "$(ul r3 .queue.after)"
check "its session setting moves" "AUTOMERGE on" "$(us session automerge status --repo "$U_REPO" --lane r9 --session graph 2>&1)"
check "status shows the new name" "r9" "$(us status --json --repo "$U_REPO" | jq -r '[.[].lane] | join(" ")')"
out="$(us lane rename --repo "$U_REPO" --lane r9 --to r2 2>&1)"; rc=$?
check_rc "a name another lane has is refused" 6 "$rc"
out="$(us lane rename --repo "$U_REPO" --lane r9 --to 'Bad Name' 2>&1)"; rc=$?
check_rc "a name that is no slug is refused" 2 "$rc"
check "a closed lane's name is taken too" "a lane named u1 exists" "$(us lane rename --repo "$U_REPO" --lane r9 --to u1 2>&1)"

rm -rf "${U_TMP:?}"
unset -f us ul
