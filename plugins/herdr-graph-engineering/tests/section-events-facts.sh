#!/usr/bin/env bash
# section-events-facts.sh -- sourced by run-tests.sh; do not run standalone.
# What wakes the orchestrator: a held lane, the lines of the sweep's cleanup check, a gate that
# waits for a lock (not stalled) and a finished agent with background work (not finished).
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

F_TMP="$(mktemp -d)"
F_REPO="$F_TMP/repo"
git init -q -b main "$F_REPO" && git -C "$F_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
fx() { local s="$1"; shift; (cd "$F_REPO" && env -u HERDR_PANE_ID -u HERDR_TAB_ID -u HERDR_WORKSPACE_ID -u HERDR_PLUGIN_ID PATH="$FIX/stub-herdr:$FIX/stub-gh:$PATH" HERDR_STUB_DIR="$F_TMP" GH_STUB_DIR="$F_TMP" HERDR_ENV=1 NO_COLOR=1 HERDR_GRAPH_CPU_SAMPLE=1 XDG_CONFIG_HOME="$F_TMP/config" bash "$PLUGIN/scripts/$s.sh" "$@"); }
flist() { fx notify list --session graph; }
printf '{}' >"$F_TMP/gh.json"
printf '{"agents":{"graph":{"name":"graph","pane_id":"w1:p1","agent":"claude","agent_status":"working"}}}' >"$F_TMP/state.json"
fx session set --key pane --value w1:p1 >/dev/null
fx session set --key orchestrator --value graph >/dev/null

echo "== events: a gate that waits for a lock is not stalled =="
fx lane new --repo "$F_REPO" --lane lk --pattern solo --idea x --gate true --owner graph >/dev/null
fx lane node --repo "$F_REPO" --lane lk --node tests --status running >/dev/null
F_DIR="$F_REPO/.git/herdr-graph/gates/lk"
mkdir -p "$F_DIR"
fgate() { # last log line
    printf '%s\n' "$1" >"$F_DIR/tests.log"
    touch -t 202001010000 "$F_DIR/tests.log"
    jq -cn --arg log "$F_DIR/tests.log" --argjson pid "$F_PID" --arg run "$(yq -r '.nodes.tests.run' "$F_REPO/.git/herdr-graph/lk.yaml")" \
        '{lane: "lk", node: "tests", run: $run, pane: "p", pid: $pid, log: $log, started: 1, finished: false}' >"$F_DIR/tests.json"
}
sleep 60 &
F_PID=$!
fgate "shared target: waiting for /tmp/shared/target pid=4242 since=2026-11-29T10:00:00Z"
fx notify reconcile --session graph >/dev/null 2>&1
check_absent "a lock wait raises no gate-stalled" "gate-stalled" "$(flist)"
check "its progress says it waits" "waiting for a lock" "$(fx status --text --repo "$F_REPO")"
fgate "compiling crate 3 of 9"
fx notify reconcile --session graph >/dev/null 2>&1
check "any other quiet last line still stalls" "lk/tests gate-stalled" "$(flist)"
kill "$F_PID" 2>/dev/null; wait "$F_PID" 2>/dev/null
fx lane close --repo "$F_REPO" --lane lk >/dev/null

echo "== events: an agent with background work has not finished =="
fx lane new --repo "$F_REPO" --lane bg --pattern investigate --idea x --owner graph >/dev/null
fx lane node --repo "$F_REPO" --lane bg --node investigate --status running --agent claude-bg >/dev/null
fbg() { # screen lines above and below the input box, [the agent's turn]
    jq -cn --argjson q "${3:-1}" --arg s "$(printf 'NODE investigate RESULT: pass abc1234\n%s\n────────────\n❯ \n────────────\n%s\n' "$1" "$2")" \
        '{agents: {graph: {name: "graph", pane_id: "w1:p1", agent: "claude", agent_status: "working"},
            "claude-bg": {name: "claude-bg", pane_id: "w2:p1", agent: "claude", agent_status: "idle", state_change_seq: $q, screen: $s}}}' >"$F_TMP/state.json"
    fx notify reconcile --session graph >/dev/null 2>&1
}
fbg "✻ Brewed for 2m · 1 shell still running" ""
check_absent "a shell still running: no finished-pass" "finished-pass" "$(flist)"
fbg "✻ Waiting on 1 shell" ""
check_absent "waiting on a shell: none" "finished-pass" "$(flist)"
fbg "✻ Waiting for 1 background agent to finish" ""
check_absent "a background agent: none" "finished-pass" "$(flist)"
fbg "" "  ? for shortcuts" 2 # the shell's end woke the agent: a new turn
check "with nothing in the background it finished" "bg/investigate finished-pass" "$(flist)"
fx lane close --repo "$F_REPO" --lane bg >/dev/null

echo "== events: a merged lane held by a criterion wakes the orchestrator =="
git -C "$F_REPO" worktree add -q -b feat/h "$F_TMP/wt-h" main
git -C "$F_TMP/wt-h" -c user.name=t -c user.email=t@t commit -q --allow-empty -m work
fx lane new --repo "$F_REPO" --lane h --pattern solo --idea x --gate true --branch feat/h --workspace w-h --owner graph >/dev/null
fx lane node --repo "$F_REPO" --lane h --node impl --status "done" --result pass >/dev/null
fx lane node --repo "$F_REPO" --lane h --node tests --status "done" --result pass >/dev/null
fx lane set --repo "$F_REPO" --lane h --key pr --value https://github.com/o/r/pull/7 >/dev/null
fx lane done-extra --repo "$F_REPO" --lane h --text "live check after a restart" >/dev/null
fpr="$(jq -cn --arg h "$(git -C "$F_TMP/wt-h" rev-parse HEAD)" '{number: 7, url: "https://github.com/o/r/pull/7", state: "MERGED", isDraft: false, reviewDecision: "", headRefName: "feat/h", headRefOid: $h, createdAt: "2999-01-01T00:00:00Z"}')"
jq -cn --argjson p "$fpr" '{($p.url): $p}' >"$F_TMP/gh.json"
jq -cn --argjson p "$fpr" '{fetched: 9999999999, lanes: {h: [$p]}}' >"$F_REPO/.git/herdr-graph/prs.json"
fx notify reconcile --session graph >/dev/null 2>&1
check "the held lane has an event with the criterion" "h/- held live check after a restart" "$(flist)"
check "the status shows why" "PR #7 merged, held: live check after a restart" "$(fx status --text --repo "$F_REPO")"
fx notify ack --session graph --lane h --reason held >/dev/null
fx notify reconcile --session graph >/dev/null 2>&1
check "acknowledged it stays quiet" "h/- held live check after a restart [acknowledged" "$(flist)"
fx lane done-extra --repo "$F_REPO" --lane h --text "the README" >/dev/null
fx notify reconcile --session graph >/dev/null 2>&1
check "a changed criterion is a new event" "h/- held live check after a restart; the README [not delivered" "$(flist)"
fx lane done-extra --repo "$F_REPO" --lane h --met 1 >/dev/null
fx lane done-extra --repo "$F_REPO" --lane h --met 2 >/dev/null
fx notify reconcile --session graph >/dev/null 2>&1
check_absent "met: the event ends" "h/- held" "$(flist)"

echo "== events: the sweep keeps the cleanup check's lines =="
# a copy of the plugin whose cleanup.sh prints what an auto-close removal prints
cp -R "$PLUGIN/scripts" "$F_TMP/scripts"
cat >"$F_TMP/scripts/cleanup.sh" <<'STUB'
cat "$HERDR_STUB_DIR/cleanup.out" 2>/dev/null
STUB
fsweep() { (cd "$F_REPO" && env -u HERDR_PANE_ID -u HERDR_PLUGIN_ID PATH="$FIX/stub-herdr:$FIX/stub-gh:$PATH" HERDR_STUB_DIR="$F_TMP" GH_STUB_DIR="$F_TMP" HERDR_ENV=1 XDG_CONFIG_HOME="$F_TMP/config" bash "$F_TMP/scripts/notify.sh" reconcile --session graph "$@" >/dev/null 2>&1); }
F_LEFT="LEFTOVER /x/.git/worktrees/h (holds: other-tool) git could not delete this record folder; nothing in it was deleted. To tidy it, after you check it: rm -r -- /x/.git/worktrees/h"
printf '%s\n' "$F_LEFT" "FEEDBACK h (the feedback loop is on)" "CLEANED h under auto-close (decision 3; worktree removed)" "WAIT h (noise)" >"$F_TMP/cleanup.out"
fsweep --full
out="$(flist)"
check "LEFTOVER is kept, whole" "h/- cleanup-leftover $F_LEFT" "$out"
check "CLEANED is kept" "h/- cleanup-cleaned CLEANED h under auto-close" "$out"
check "FEEDBACK is kept" "h/- feedback-due FEEDBACK h" "$out"
check_absent "other lines are not events" "noise" "$out"
: >"$F_TMP/cleanup.out"
fx lane close --repo "$F_REPO" --lane h >/dev/null
fsweep
check "between sweeps the report stays, the lane closed too" "h/- cleanup-cleaned" "$(flist)"
fsweep --full
out="$(flist)"
check "a later sweep keeps what is not handled" "h/- cleanup-leftover" "$out"
check_absent "feedback no longer due: it ends" "feedback-due" "$out"
fx notify ack --session graph --lane h >/dev/null
fsweep
check_absent "acknowledged, the reports leave" "cleanup-" "$(flist)"

rm -rf "$F_TMP"
