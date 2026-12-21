#!/usr/bin/env bash
# section-ownedworkspace.sh -- sourced by run-tests.sh; do not run standalone.
# Owned resources and the close, part 2 (tests/_owned.sh): a close after a crash or a stopped create, the
# workspace after the worktree removal, and the workspaces that closed lanes left open.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }
# shellcheck source=plugins/herdr-graph-engineering/tests/_owned.sh
. "$HERE/_owned.sh"

echo "== owned: test_crash_after_remove (E.8 step 3) =="
wtl cr
wst '{"workspaces": []}'
out="$(ow engine close --repo "$W_REPO" --lane cr --yes 2>&1)"
check "removed before the crash: found absent, closed" "CLOSED cr" "$out"
check "recorded as found absent" "found absent" "$(wl cr '.owned[] | select(.kind == "worktree") | .how')"
check_absent "no second remove" "worktree remove" "$(cat "$W_TMP/calls.log")"
wtl cg
git -C "$W_REPO" worktree add -q "$W_TMP/wt-cg" -b feat/cg-wt
wst '{"workspace_list": "fail"}'
out="$(ow engine close --repo "$W_REPO" --lane cg --yes 2>&1)"
check "a failed workspace list is UNKNOWN: no close" "READ FAILED" "$out"
check "and nothing is recorded" "owned" "$(wl cg '.owned[] | select(.kind == "worktree") | .status')"
wst '{"workspaces": []}'
out="$(ow engine close --repo "$W_REPO" --lane cg --yes 2>&1)"; rc=$?
check_rc "workspace gone, worktree still listed: the lane closes all the same" 0 "$rc"
check "and it says the checkout is kept, and why" "KEPT $W_TMP/wt-cg: still there without its workspace" "$out"
check "nothing removed" "1" "$([ -d "$W_TMP/wt-cg" ] && echo 1 || echo 0)"
check_absent "the checkout is never removed" "worktree remove" "$(cat "$W_TMP/calls.log")"
check "the kept checkout is the user's now" "transferred" "$(wl cg '.owned[] | select(.kind == "worktree") | .status')"

echo "== owned: close settles an entry a stopped create left creating (done-close) =="
# a tab whose workspace is gone, and a worktree intent a later entry superseded: both settle
wtl zc
yq -i '.owned += [{"n": 5, "kind": "tab", "status": "creating", "at": "2026-01-01T00:00:00Z", "workspace": "w-gone"},
    {"n": 6, "kind": "worktree", "status": "creating", "at": "2026-01-01T00:00:00Z"}] | .owned[0].n = 7' "$W_DIR/zc.yaml"
wst '{"workspaces": []}'
out="$(ow engine close --repo "$W_REPO" --lane zc --yes 2>&1)"; rc=$?
check_rc "stale creating entries no longer block the close" 0 "$rc"
check_absent "no creation-not-confirmed refusal" "creation not confirmed" "$out"
check "the tab whose workspace is gone is found absent" "found absent: its workspace w-gone is gone" "$(wl zc '.owned[] | select(.n == 5) | .error')"
check "the superseded worktree intent is failed" "superseded by entry 7" "$(wl zc '.owned[] | select(.n == 6) | .error')"
# a worktree intent whose checkout exists, with its workspace: adopted, then released
wdone za --branch feat/za
git -C "$W_REPO" worktree add -q "$W_TMP/wt-za" -b feat/za 2>/dev/null || git -C "$W_REPO" worktree add -q "$W_TMP/wt-za" feat/za
yq -i '.owned = [{"n": 1, "kind": "worktree", "status": "creating", "at": "2026-01-01T00:00:00Z"}]' "$W_DIR/za.yaml"
wst "{\"workspaces\": [{\"workspace_id\": \"w-za\", \"worktree\": {\"checkout_path\": \"$W_TMP/wt-za\"}}]}"
ow engine close --repo "$W_REPO" --lane za --yes >/dev/null 2>&1
check "the worktree intent is adopted from the lane's branch" "w-za" "$(wl za '.owned[0].workspace')"
check "and its path" "$W_TMP/wt-za" "$(wl za '.owned[0].path')"
# a worktree intent with no checkout of the branch: found absent
wdone zb --branch feat/zb
yq -i '.owned = [{"n": 1, "kind": "worktree", "status": "creating", "at": "2026-01-01T00:00:00Z"}]' "$W_DIR/zb.yaml"
wst '{"workspaces": []}'
out="$(ow engine close --repo "$W_REPO" --lane zb --yes 2>&1)"
check "no checkout of the branch: found absent, the lane closes" "CLOSED zb" "$out"
check "recorded with the reason" "found absent: no checkout of feat/zb" "$(wl zb '.owned[0].error')"
# a fresh intent (a create that may still run) still blocks, and so does an unknown read
wdone zd --branch feat/zd
owq lane own --repo "$W_REPO" --lane zd --kind tab --intent --workspace w1 >/dev/null
check "the tab intent records its workspace" "w1" "$(wl zd '.owned[0].workspace')"
check "a fresh creating entry still blocks the close" "creation not confirmed: tab" "$(ow engine close --repo "$W_REPO" --lane zd --yes 2>&1)"
wst '{"workspace_list": "fail"}'
check "a failed read settles nothing" "creation not confirmed: tab" "$(HERDR_GRAPH_CREATING_STALE=0 ow engine close --repo "$W_REPO" --lane zd --yes 2>&1)"

echo "== owned: the workspace after the worktree removal (E.8 step 3) =="
wrm() { # lane after-remove-json: a done lane whose real worktree herdr removes, then the state is after-remove
    wtl "$1"
    git -C "$W_REPO" worktree add -q "$W_TMP/wt-$1" -b "feat/$1-wt"
    wst "$(jq -cn --arg w "w-$1" --arg p "$W_TMP/wt-$1" --arg r "$W_REPO" --argjson a "$2" '{workspaces: [{workspace_id: $w, worktree: {checkout_path: $p, repo_root: $r}}], after_remove: $a}')"
}
wleft() { jq -cn --arg w "w-$1" --arg p "${2:-$W_TMP/wt-$1}" '[{workspace_id: $w, worktree: {checkout_path: $p}}]'; }
wrm rl '{"workspace_list": "fail"}'
out="$(ow engine close --repo "$W_REPO" --lane rl --yes 2>&1)"; rc=$?
check_rc "the list fails after the removal: no close" 6 "$rc"
check "it says the read failed" "READ FAILED" "$out"
check "the worktree is removed" "0" "$([ -d "$W_TMP/wt-rl" ] && echo 1 || echo 0)"
check "the entry is not recorded released" "owned" "$(wl rl '.owned[] | select(.kind == "worktree") | .status')"
check "the lane stays done" "done" "$(wl rl .state)"
wst "$(jq -cn --argjson ws "$(wleft rl)" '{workspaces: $ws}')"
out="$(ow engine close --repo "$W_REPO" --lane rl --yes 2>&1)"; rc=$?
check_rc "the retry: closed" 0 "$rc"
check "the workspace herdr left open is closed" "workspace close w-rl" "$(cat "$W_TMP/calls.log")"
check_absent "no second removal" "worktree remove" "$(cat "$W_TMP/calls.log")"
check "then the entry is released" "released" "$(wl rl '.owned[] | select(.kind == "worktree") | .status')"
wrm rc "$(jq -cn --argjson ws "$(wleft rc)" '{workspaces: $ws, workspace_close: "fail"}')"
out="$(ow engine close --repo "$W_REPO" --lane rc --yes 2>&1)"; rc=$?
check_rc "the workspace close fails after the removal: no close" 6 "$rc"
check "it says the close failed" "herdr workspace close failed" "$out"
check "the entry is not recorded released" "owned" "$(wl rc '.owned[] | select(.kind == "worktree") | .status')"
check "the lane stays done" "done" "$(wl rc .state)"
wst "$(jq -cn --argjson ws "$(wleft rc)" '{workspaces: $ws}')"
out="$(ow engine close --repo "$W_REPO" --lane rc --yes 2>&1)"; rc=$?
check_rc "the retry closes it" 0 "$rc"
check "with the workspace closed" "workspace close w-rc" "$(cat "$W_TMP/calls.log")"
wrm rp "$(jq -cn --argjson ws "$(wleft rp /elsewhere)" '{workspaces: $ws}')"
out="$(ow engine close --repo "$W_REPO" --lane rp --yes 2>&1)"; rc=$?
check_rc "the workspace shows another checkout after the removal: no close" 6 "$rc"
check "it says the workspace is not the lane's" "workspace w-rp is not the lane's any more" "$out"
check_absent "and never closes it" "workspace close w-rp" "$(cat "$W_TMP/calls.log")"
check "the entry is not recorded released" "owned" "$(wl rp '.owned[] | select(.kind == "worktree") | .status')"
check "the lane stays done" "done" "$(wl rp .state)"

echo "== owned: the close closes the lane's workspace only when it is empty =="
wsl() { # lane: a done lane that owns workspace w-<lane>
    wdone "$1"
    owq lane own --repo "$W_REPO" --lane "$1" --kind workspace --id x --workspace "w-$1" >/dev/null
}
wsp() { # workspace extra-jq: the workspace listed, with its root tab, then the extra state
    # the program in single quotes: bash 3.2 brace-expands a double-quoted "{a, b}" in a "$( )" argument
    wst "$(jq -cn --arg w "$1" '{workspaces: [{workspace_id: $w}], pane_list: [{pane_id: "\($w):p1", tab_id: "\($w):t1", workspace_id: $w}]} | '"${2:-.}")"
}
wsl es; wsp w-es
out="$(ow engine close --repo "$W_REPO" --lane es --yes 2>&1)"; rc=$?
check_rc "an empty workspace: closed" 0 "$rc"
check "the empty workspace is closed" "workspace close w-es" "$(cat "$W_TMP/calls.log")"
check "and the entry released" "workspace closed" "$(wl es '.owned[] | select(.kind == "workspace") | .how')"
wsl fa; wsp w-fa '.agents = {o: {name: "claude-other", pane_id: "w-fa:p2", tab_id: "w-fa:t1", workspace_id: "w-fa", agent_status: "working"}}'
out="$(ow engine close --repo "$W_REPO" --lane fa --yes 2>&1)"; rc=$?
check_rc "a foreign agent in the workspace: the lane still closes" 0 "$rc"
check_absent "the workspace with a foreign agent is kept" "workspace close w-fa" "$(cat "$W_TMP/calls.log")"
check "the entry says why" "kept open: agent claude-other works in it" "$(wl fa '.owned[] | select(.kind == "workspace") | .how')"
wsl ft; wsp w-ft '.pane_list += [{pane_id: "w-ft:p5", tab_id: "w-ft:t5", workspace_id: "w-ft"}]'
out="$(ow engine close --repo "$W_REPO" --lane ft --yes 2>&1)"; rc=$?
check_absent "a tab the lane does not own keeps the workspace" "workspace close w-ft" "$(cat "$W_TMP/calls.log")"
check "the entry names the tab" "tab w-ft:t5 is not the lane's" "$(wl ft '.owned[] | select(.kind == "workspace") | .how')"
wsl or; wsp w-or
mkdir -p "$W_TMP/xs/herdr-graph/sessions" && printf 'session: o\npane: "w-or:p1"\n' >"$W_TMP/xs/herdr-graph/sessions/o.yaml"
out="$(XDG_STATE_HOME="$W_TMP/xs" ow engine close --repo "$W_REPO" --lane or --yes 2>&1)"; rc=$?
check_rc "the orchestrator's workspace: the lane still closes" 0 "$rc"
check_absent "the orchestrator's own workspace is never closed" "workspace close w-or" "$(cat "$W_TMP/calls.log")"
check "the entry says why" "kept open: the orchestrator's own workspace" "$(wl or '.owned[] | select(.kind == "workspace") | .how')"
wrm wa "$(jq -cn --argjson ws "$(wleft wa)" '{workspaces: $ws, agents: {o: {name: "claude-other", pane_id: "w-wa:p2", workspace_id: "w-wa", agent_status: "idle"}}}')"
out="$(ow engine close --repo "$W_REPO" --lane wa --yes 2>&1)"; rc=$?
check_rc "worktree removed, a foreign agent in the workspace herdr left: closed" 0 "$rc"
check_absent "that workspace is kept" "workspace close w-wa" "$(cat "$W_TMP/calls.log")"
check "the entry says why" "worktree removed; workspace kept open: agent claude-other" "$(wl wa '.owned[] | select(.kind == "worktree") | .how')"

echo "== owned: a tick closes the empty workspaces that closed lanes left open =="
wclosed() { # lane: a lane closed by hand, its workspace entry still owned, with the close id a close writes
    # (without one, the engine's migration gives it one: a write this check is not about)
    wsl "$1"; owq lane node --repo "$W_REPO" --lane "$1" --node investigate --status "done" >/dev/null 2>&1
    yq -i '.state = "closed" | .close_id = "2026-01-01T00:00:00Z-00000000000000aa"' "$W_DIR/$1.yaml" && mv "$W_DIR/$1.yaml" "$W_DIR/closed/$1.yaml"
}
wclosed sw; wclosed sk
wst "$(jq -cn '{workspaces: [{workspace_id: "w-sw"}, {workspace_id: "w-sk"}],
    pane_list: [{pane_id: "w-sw:p1", tab_id: "w-sw:t1", workspace_id: "w-sw"}, {pane_id: "w-sk:p1", tab_id: "w-sk:t1", workspace_id: "w-sk"}],
    agents: {o: {name: "claude-other", pane_id: "w-sk:p1", workspace_id: "w-sk", agent_status: "idle"}}}')"
sum="$(cksum <"$W_DIR/closed/sw.yaml")"
out="$(ow engine tick --repo "$W_REPO" 2>&1)"
check "the sweep closes the empty workspace" "workspace close w-sw" "$(cat "$W_TMP/calls.log")"
check "and says so" "DID sw closed workspace w-sw left open by the closed lane" "$out"
check_absent "a workspace with a live agent stays" "workspace close w-sk" "$(cat "$W_TMP/calls.log")"
check "the closed lane file is unchanged" "$sum" "$(cksum <"$W_DIR/closed/sw.yaml")"
: >"$W_TMP/calls.log"; ow engine tick --repo "$W_REPO" >/dev/null 2>&1
check_absent "a second tick closes nothing more" "workspace close" "$(cat "$W_TMP/calls.log")"

ow_end
unset -f wrm wleft wsl wsp wclosed
