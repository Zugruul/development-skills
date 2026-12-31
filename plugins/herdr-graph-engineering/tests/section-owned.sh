#!/usr/bin/env bash
# section-owned.sh -- sourced by run-tests.sh; do not run standalone.
# Owned resources (plan G.6, E.8) and the close: a direct lane.sh close releases what the lane
# created or refuses; restore.sh records each create (intent, then ids); a done review lane offers
# its findings to the reviewed PR's owner before it closes; a DONE lane keeps reading its open PR
# (test_done_pr_refresh, test_pr_closed_not_final) and repeated ticks after CLOSED do nothing.
# Part 1 (tests/_owned.sh); an unfinished lane ends only on the user's word (--abandon, --force).
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }
# shellcheck source=plugins/herdr-graph-engineering/tests/_owned.sh
. "$HERE/_owned.sh"

echo "== owned: a lane.sh close with the user's yes releases what the lane created =="
wdone dc
owq lane own --repo "$W_REPO" --lane dc --kind tab --id t-dc --workspace w1 >/dev/null
wst '{"tabs": {"t-dc": {"tab_id": "t-dc", "workspace_id": "w1"}}}'
out="$(HERDR_GRAPH_ENGINE_CLOSE=1 ow lane close --repo "$W_REPO" --lane dc --permission "the user said yes" 2>&1)"; rc=$?
check_rc "the direct close succeeds" 0 "$rc"
check "its owned tab is closed" "tab close t-dc" "$(cat "$W_TMP/calls.log")"
check "and recorded released" "released" "$(wl dc '.owned[0].status')"
check_absent "nothing is left unreleased" "left" "$(wl dc '[.owned[].status] | join(" ")')"
wdone df
owq lane own --repo "$W_REPO" --lane df --kind tab --id t-df --workspace w1 >/dev/null
wst '{"tabs": {"t-df": {"tab_id": "t-df", "workspace_id": "w1"}}, "tab_close": "fail"}'
out="$(HERDR_GRAPH_ENGINE_CLOSE=1 ow lane close --repo "$W_REPO" --lane df --permission "the user said yes" 2>&1)"; rc=$?
check_rc "a failed release refuses the direct close" 6 "$rc"
check "and names the resource" "tab t-df" "$out"
check "the lane stays open" "1" "$([ -f "$W_DIR/df.yaml" ] && echo 1 || echo 0)"
check "the entry stays owned" "owned" "$(wl df '.owned[0].status')"
wdone du
# a live old agent: the tick keeps its entry unconfirmed and asks the J.5 question
wst '{"agents": {"a": {"name": "claude-old", "pane_id": "w9:p1", "agent": "claude", "agent_status": "idle", "cwd": "/x"}}}'
ow lane own --repo "$W_REPO" --lane du --kind agent --id claude-old --unconfirmed >/dev/null
out="$(HERDR_GRAPH_ENGINE_CLOSE=1 ow lane close --repo "$W_REPO" --lane du --permission "the user said yes" 2>&1)"; rc=$?
check_rc "an unconfirmed entry refuses the direct close" 6 "$rc"
check "and says to ask the user" "ask the user" "$out"

echo "== owned: restore.sh records each create, intent first (G.6) =="
git -C "$W_REPO" branch feat/rs
owq lane new --repo "$W_REPO" --lane rs --pattern investigate --idea x --branch feat/rs >/dev/null
with_live "$W_TMP" claude-rs owq lane node --repo "$W_REPO" --lane rs --node investigate --status running --agent claude-rs >/dev/null 2>&1
yq -i '.agents."claude-rs" = {"node": "investigate", "kind": "claude", "session": "s-1", "cwd": "'"$W_TMP/wt-rs"'"}' "$W_DIR/rs.yaml"
wst '{}'
lane_close_fixture ow "$W_REPO" rs >/dev/null 2>&1
out="$(ow restore --repo "$W_REPO" --lane rs 2>&1)"
check "the worktree is made again" "WORKTREE $W_TMP/wt-rs w-new1" "$out"
check "made: its workspace and worktree are owned together" "worktree owned w-new1 $W_TMP/wt-rs" "$(wl rs '.owned[] | select(.kind == "worktree") | [.kind, .status, .workspace, .path] | join(" ")')"
check "the intent was written before the create" "own worktree creating" "$(wl rs '.history[]')"
check "the restored agent is owned with its new pane" "agent owned claude-rs w-new1:p1" "$(wl rs '[.owned[] | select(.kind == "agent" and .status == "owned")][-1] | [.kind, .status, .name, .pane] | join(" ")')"
lane_close_fixture ow "$W_REPO" rs >/dev/null 2>&1
check "a close releases the restored agent and the made worktree" "released released" "$(wl rs '[.owned[] | select(.status != "left" and (.kind == "agent" or .kind == "worktree")) | .status] | .[-2:] | join(" ")')"
git -C "$W_REPO" worktree add -q "$W_TMP/wt-ro" -b feat/ro 2>/dev/null
owq lane new --repo "$W_REPO" --lane ro --pattern investigate --idea x --branch feat/ro >/dev/null
lane_close_fixture ow "$W_REPO" ro >/dev/null 2>&1
wst '{}'
ow restore --repo "$W_REPO" --lane ro >/dev/null 2>&1
check "opened, not made: only its workspace is owned" "workspace owned w-open1" "$(wl ro '[.owned[] | select(.kind == "workspace" or .kind == "worktree")] | .[] | [.kind, .status, .workspace] | join(" ")')"
lane_close_fixture ow "$W_REPO" ro >/dev/null 2>&1
check "its close keeps the user's worktree" "1" "$([ -d "$W_TMP/wt-ro" ] && echo 1 || echo 0)"
git -C "$W_REPO" branch feat/rf
owq lane new --repo "$W_REPO" --lane rf --pattern investigate --idea x --branch feat/rf >/dev/null
lane_close_fixture ow "$W_REPO" rf >/dev/null 2>&1
wst '{"worktree_create": "fail"}'
ow restore --repo "$W_REPO" --lane rf >/dev/null 2>&1
check "a failed create is recorded failed, nothing owned" "worktree failed" "$(wl rf '.owned[] | [.kind, .status] | join(" ")')"

echo "== owned: a done review lane offers its findings to the owner first =="
U9="https://github.com/o/r/pull/9"
owq lane new --repo "$W_REPO" --lane fx --pattern solo --idea x --gate true --branch feat/x >/dev/null
owq lane new --repo "$W_REPO" --lane rev --pattern review --idea "review 9" --input pr="$U9" >/dev/null
for n in $(wl rev '.graph | keys | .[]'); do owq lane node --repo "$W_REPO" --lane rev --node "$n" --status "done" --result pass --ref "https://github.com/o/r/pull/9#review-$n" >/dev/null 2>&1; done
wgh "{\"$U9\": $(wpr 9 feat/x OPEN)}"
out="$(ow engine tick --repo "$W_REPO" 2>&1)"
check "the tick prints the FORWARD line" "FORWARD rev $U9 $W_REPO fx" "$out"
out="$(ow engine close --repo "$W_REPO" --lane rev --yes 2>&1)"; rc=$?
check_rc "no close while the findings are neither forwarded nor declined" 6 "$rc"
check "and it says why" "findings" "$out"
owq lane set --repo "$W_REPO" --lane rev --key forwarded --value declined >/dev/null
check "declined: the close goes on" "CLOSED rev" "$(ow engine close --repo "$W_REPO" --lane rev --yes 2>&1)"

echo "== owned: test_done_pr_refresh (E.1, E.8) =="
dlane() { # lane pr: a pr: draft lane, done with its draft open, close permission recorded
    owq lane new --repo "$W_REPO" --lane "$1" --pattern solo --idea x --gate true --branch "feat/$1" >/dev/null
    yq -i '.definition = {"pr": "draft"}' "$W_DIR/$1.yaml"
    owq lane set --repo "$W_REPO" --lane "$1" --key pr --value "https://github.com/o/r/pull/$2" >/dev/null
    for n in impl tests; do owq lane node --repo "$W_REPO" --lane "$1" --node "$n" --status "done" --result pass >/dev/null 2>&1; done
    ow session autoclose on --repo "$W_REPO" --lane "$1" >/dev/null 2>&1
}
dlane da 21
wgh "{\"https://github.com/o/r/pull/21\": $(wpr 21 feat/da OPEN true)}"
ow engine tick --repo "$W_REPO" >/dev/null 2>&1
check "a pr: draft lane is done with its PR open" "done" "$(wl da .state)"
check "an open PR keeps it from closing" "1" "$([ -f "$W_DIR/da.yaml" ] && echo 1 || echo 0)"
wgh "{\"https://github.com/o/r/pull/21\": $(wpr 21 feat/da CLOSED true)}"
ow engine tick --repo "$W_REPO" >/dev/null 2>&1
check "case a: the PR closed on GitHub: the next tick closes the lane" "closed" "$(wl da .state)"
: >"$W_TMP/gh.log"
ow engine tick --repo "$W_REPO" >/dev/null 2>&1
check "after the close no more gh reads for it" "" "$(grep 'pull/21' "$W_TMP/gh.log")"
dlane db 22
wgh "{\"https://github.com/o/r/pull/22\": $(wpr 22 feat/db OPEN true)}"
ow engine tick --repo "$W_REPO" >/dev/null 2>&1
wgh "{\"https://github.com/o/r/pull/22\": $(wpr 22 feat/db MERGED)}"
ow engine tick --repo "$W_REPO" >/dev/null 2>&1
check "case b: merged: recorded and closed" "closed MERGED" "$(wl db '.state + " " + .facts.pr.state')"
dlane dc2 23
wgh "{\"https://github.com/o/r/pull/23\": $(wpr 23 feat/dc2 OPEN true)}"
ow engine tick --repo "$W_REPO" >/dev/null 2>&1
touch "$W_TMP/gh-fail"
ow engine tick --repo "$W_REPO" >/dev/null 2>&1
rm -f "$W_TMP/gh-fail"
check "case c: gh fails: PR facts unknown, the lane stays done" "done unknown" "$(wl dc2 '.state + " " + (if .facts.pr.error then "unknown" else "known" end)')"

echo "== owned: test_pr_closed_not_final (E.1, E.8) =="
wgh "{\"https://github.com/o/r/pull/23\": $(wpr 23 feat/dc2 OPEN true)}"
ow engine tick --repo "$W_REPO" >/dev/null 2>&1
check "case a: closed, then reopened: the line names the open PR" "PR #23 is open" "$(ow engine close --repo "$W_REPO" --lane dc2 --yes 2>&1)"
owq lane new --repo "$W_REPO" --lane nw --pattern pair --idea x --gate true --branch feat/nw >/dev/null
owq lane set --repo "$W_REPO" --lane nw --key pr --value https://github.com/o/r/pull/31 >/dev/null
wgh "{\"https://github.com/o/r/pull/31\": $(wpr 31 feat/nw CLOSED)}"
printf '[%s]' "$(wpr 32 feat/nw OPEN)" >"$W_TMP/head-feat_nw.json"
ow engine tick --repo "$W_REPO" >/dev/null 2>&1
# the fetcher asks for the branch once the recorded PR is known CLOSED: the next cycle finds the newer one
ow engine tick --repo "$W_REPO" >/dev/null 2>&1
check "case c: recorded PR closed, a newer own PR on the branch becomes the recorded one" "https://github.com/o/r/pull/32" "$(wl nw .pr)"
wgh "{\"https://github.com/o/r/pull/32\": $(wpr 32 feat/nw MERGED)}"
ow engine tick --repo "$W_REPO" >/dev/null 2>&1
check "case b: that PR merged: merged" "merged" "$(wl nw .state)"

echo "== owned: repeated ticks after CLOSED change nothing =="
sum="$(cksum <"$W_DIR/closed/db.yaml")"
ow engine tick --repo "$W_REPO" >/dev/null 2>&1; ow engine tick --repo "$W_REPO" >/dev/null 2>&1
check "the closed lane file is unchanged" "$sum" "$(cksum <"$W_DIR/closed/db.yaml")"

echo "== owned: an unfinished lane ends only on the user's word (close --abandon) =="
git -C "$W_REPO" branch feat/ab
ow lane new --repo "$W_REPO" --lane ab --pattern solo --idea x --gate true --branch feat/ab >/dev/null
out="$(ow engine close --repo "$W_REPO" --lane ab --yes 2>&1)"
check "a working lane: a plain close is refused" "only a done lane closes" "$out"
check "the refusal names the way to end it" "--abandon" "$out"
out="$(ow engine close --repo "$W_REPO" --lane ab --abandon 2>&1)"; rc=$?
check_rc "--abandon without the user's yes is refused" 6 "$rc"
check "it asks for the user's word" "ask the user" "$out"
check "the lane stays open" "1" "$([ -f "$W_DIR/ab.yaml" ] && echo 1 || echo 0)"
ow engine pause --repo "$W_REPO" --lane ab --text "obsolete" >/dev/null 2>&1
owq lane own --repo "$W_REPO" --lane ab --kind tab --id t-ab --workspace w1 >/dev/null
wst '{"tabs": {"t-ab": {"tab_id": "t-ab", "workspace_id": "w1"}}}'
out="$(ow engine close --repo "$W_REPO" --lane ab --abandon --yes --text "obsolete after the new panel" 2>&1)"; rc=$?
check_rc "a paused working lane ends with --abandon --yes" 0 "$rc"
check "it says the lane was abandoned" "CLOSED ab (abandoned)" "$out"
check "its owned tab is released" "tab close t-ab" "$(cat "$W_TMP/calls.log")"
check "the user's word is recorded as the permission" "abandoned on the user's word" "$(wl ab '.close_permission.text')"
check "with the reason" "obsolete after the new panel" "$(wl ab '.close_permission.text')"
check "and as the user's" "user" "$(wl ab '.close_permission.by')"
ow engine tick --repo "$W_REPO" --no-gh >/dev/null 2>&1
check "the tick records it closed" "closed" "$(wl ab .state)"
check "the branch stays" "feat/ab" "$(git -C "$W_REPO" branch --list feat/ab | tr -d ' *+')"
owq lane new --repo "$W_REPO" --lane ad --pattern solo --idea x --gate true --branch feat/ad >/dev/null
ow lane own --repo "$W_REPO" --lane ad --kind worktree --id x --workspace w-ad --path "$W_TMP/wt-ad" >/dev/null
git -C "$W_REPO" worktree add -q "$W_TMP/wt-ad" -b feat/ad
wst "$(jq -cn --arg p "$W_TMP/wt-ad" '{workspaces: [{workspace_id: "w-ad", worktree: {checkout_path: $p}}]}')"
echo x >"$W_TMP/wt-ad/new.txt"; git -C "$W_TMP/wt-ad" add new.txt
out="$(ow engine close --repo "$W_REPO" --lane ad --abandon --yes 2>&1)"; rc=$?
check_rc "--abandon never removes a checkout with changes" 6 "$rc"
check "it says why" "worktree kept: the checkout has uncommitted changes" "$out"
check "the checkout is still there" "1" "$([ -f "$W_TMP/wt-ad/new.txt" ] && echo 1 || echo 0)"
check "the lane stays open" "1" "$([ -f "$W_DIR/ad.yaml" ] && echo 1 || echo 0)"

echo "== owned: force close ends a lane from any state on the user's explicit word (close --force) =="
owq lane new --repo "$W_REPO" --lane fc --pattern solo --idea x --gate true --branch feat/fc >/dev/null
owq lane own --repo "$W_REPO" --lane fc --kind agent --id claude-fc-impl --pane w-fc:p2 >/dev/null
owq lane own --repo "$W_REPO" --lane fc --kind tab --id t-fc --workspace w-fc >/dev/null
owq lane own --repo "$W_REPO" --lane fc --kind tab --intent >/dev/null
owq lane own --repo "$W_REPO" --lane fc --kind worktree --id x --workspace w-fc --path "$W_TMP/wt-fc" >/dev/null
ow lane ask --person access --repo "$W_REPO" --lane fc --text "which colour?" >/dev/null
git -C "$W_REPO" worktree add -q "$W_TMP/wt-fc" -b feat/fc
echo x >"$W_TMP/wt-fc/new.txt"
fcst() { wst "$(jq -cn --arg p "$W_TMP/wt-fc" '{agents: {a: {name: "claude-fc-impl", pane_id: "w-fc:p2", tab_id: "w-fc:t2", agent_status: "working"}},
    tabs: {"t-fc": {tab_id: "t-fc", workspace_id: "w-fc"}}, workspaces: [{workspace_id: "w-fc", worktree: {checkout_path: $p}}]}')"; }
fcst
out="$(ow engine close --repo "$W_REPO" --lane fc --force 2>&1)"; rc=$?
check_rc "--force without the user's yes is refused" 6 "$rc"
check "it asks for the user's explicit word" "only on the user's explicit word" "$out"
check "the lane stays open" "1" "$([ -f "$W_DIR/fc.yaml" ] && echo 1 || echo 0)"
check_absent "nothing is released" "pane close" "$(cat "$W_TMP/calls.log")"
out="$(ow engine close --repo "$W_REPO" --lane fc --abandon --yes 2>&1)"; rc=$?
check_rc "--abandon still refuses a working agent and an entry not confirmed" 6 "$rc"
fcst
out="$(ow engine close --repo "$W_REPO" --lane fc --force --yes --text "stop it, we dropped this" 2>&1)"; rc=$?
check_rc "a working lane with a working agent, a question and a dirty checkout: force-closed" 0 "$rc"
check "it says the lane was force-closed" "CLOSED fc (force-closed)" "$out"
check "the working agent's pane is closed" "pane close w-fc:p2" "$(cat "$W_TMP/calls.log")"
check "the agent entry is released" "released" "$(wl fc '.owned[] | select(.kind == "agent") | .status')"
check "its tab is closed" "tab close t-fc" "$(cat "$W_TMP/calls.log")"
check "it says the checkout is kept, and why" "KEPT $W_TMP/wt-fc: the checkout has uncommitted changes" "$out"
check "it says the entry not confirmed is left as it is" "KEPT entries not confirmed" "$out"
check "the checkout with changes is still there" "1" "$([ -f "$W_TMP/wt-fc/new.txt" ] && echo 1 || echo 0)"
check_absent "the checkout is never removed" "worktree remove" "$(cat "$W_TMP/calls.log")"
check "the kept checkout is the user's now" "transferred" "$(wl fc '.owned[] | select(.kind == "worktree") | .status')"
check "the open question is withdrawn" "true" "$(wl fc '[.questions[] | select(.answer == null)] | length == 0')"
check "the user's words are recorded as the permission" "force-closed on the user's word while" "$(wl fc '.close_permission.text')"
check "with their words" "stop it, we dropped this" "$(wl fc '.close_permission.text')"
check "the branch is kept" "feat/fc" "$(git -C "$W_REPO" branch --list feat/fc | tr -d ' *+')"
check "the lane file is in closed/" "1" "$([ -f "$W_DIR/closed/fc.yaml" ] && echo 1 || echo 0)"
for fs in merged "done"; do
    wdone "f$fs"
    ow engine pause --repo "$W_REPO" --lane "f$fs" --text "hold" >/dev/null 2>&1
    yq -i ".state = \"$fs\"" "$W_DIR/f$fs.yaml"
    wst '{}'
    out="$(ow engine close --repo "$W_REPO" --lane "f$fs" --force --yes 2>&1)"; rc=$?
    check_rc "a paused $fs lane is force-closed too" 0 "$rc"
    check "its permission names the state it was in" "while $fs" "$(wl "f$fs" '.close_permission.text')"
done
dsp="$(cat "$PLUGIN/scripts/dispose.sh")"
out="$(ow dispose --repo "$W_REPO" --lane fc --force 2>&1)"; rc=$?
check_rc "dispose.sh --force needs --yes and --entry" 2 "$rc"
check "dispose.sh documents --force" "--force  with --yes and --entry" "$dsp"

ow_end
unset -f dlane fcst
