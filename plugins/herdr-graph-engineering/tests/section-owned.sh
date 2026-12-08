#!/usr/bin/env bash
# section-owned.sh -- sourced by run-tests.sh; do not run standalone.
# Owned resources (plan G.6, E.8) and the close: a direct lane.sh close releases what the lane
# created or refuses; restore.sh records each create (intent, then ids); a done review lane offers
# its findings to the reviewed PR's owner before it closes; a DONE lane keeps reading its open PR
# (test_done_pr_refresh, test_pr_closed_not_final) and repeated ticks after CLOSED do nothing.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

W_TMP="$(mktemp -d)"
W_REPO="$W_TMP/repo"
git init -q -b main "$W_REPO" && git -C "$W_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
W_DIR="$W_REPO/.git/herdr-graph"
export XDG_CONFIG_HOME="$W_TMP/config"
# shellcheck disable=SC2030  # PATH is set for this subshell only
ow() { local s="$1"; shift; (cd "$W_REPO" && unset HERDR_PANE_ID HERDR_TAB_ID HERDR_WORKSPACE_ID HERDR_GRAPH_IN_TICK && export PATH="$FIX/stub-herdr:$FIX/stub-gh:$PATH" GRAPH_GH="$FIX/stub-gh/gh" HERDR_STUB_DIR="$W_TMP" GH_STUB_DIR="$W_TMP" HERDR_GRAPH_RESTORE_WAIT=1 NO_COLOR=1 && gh_run "$s" "$@"); }
wl() { if [ -f "$W_DIR/$1.yaml" ]; then yq -r "$2" "$W_DIR/$1.yaml"; else yq -r "$2" "$W_DIR/closed/$1.yaml"; fi; }
wst() { printf '%s' "$1" >"$W_TMP/state.json"; : >"$W_TMP/calls.log"; }
wpr() { # number branch state [draft]
    jq -cn --argjson n "$1" --arg b "$2" --arg s "$3" --argjson d "${4:-false}" \
        '{number: $n, url: "https://github.com/o/r/pull/\($n)", state: $s, isDraft: $d, isCrossRepository: false, headRefName: $b, headRefOid: "abc", baseRefName: "main", mergedAt: "", createdAt: "2999-01-01T00:00:00Z"}'; }
wgh() { printf '%s' "$1" >"$W_TMP/gh.json"; : >"$W_TMP/gh.log"; }
wst '{}'; wgh '{}'
wdone() { # lane: a finished investigate lane, done by its report check
    ow lane new --repo "$W_REPO" --lane "$1" --pattern investigate --idea x "${@:2}" >/dev/null
    ow lane node --repo "$W_REPO" --lane "$1" --node investigate --status "done" --result pass --ref report.md >/dev/null 2>&1
}

echo "== owned: a lane.sh close with the user's yes releases what the lane created =="
wdone dc
ow lane own --repo "$W_REPO" --lane dc --kind tab --id t-dc --workspace w1 >/dev/null
wst '{"tabs": {"t-dc": {"tab_id": "t-dc", "workspace_id": "w1"}}}'
out="$(HERDR_GRAPH_ENGINE_CLOSE=1 ow lane close --repo "$W_REPO" --lane dc --permission "the user said yes" 2>&1)"; rc=$?
check_rc "the direct close succeeds" 0 "$rc"
check "its owned tab is closed" "tab close t-dc" "$(cat "$W_TMP/calls.log")"
check "and recorded released" "released" "$(wl dc '.owned[0].status')"
check_absent "nothing is left unreleased" "left" "$(wl dc '[.owned[].status] | join(" ")')"
wdone df
ow lane own --repo "$W_REPO" --lane df --kind tab --id t-df --workspace w1 >/dev/null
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
ow lane new --repo "$W_REPO" --lane rs --pattern investigate --idea x --branch feat/rs >/dev/null
ow lane node --repo "$W_REPO" --lane rs --node investigate --status running --agent claude-rs >/dev/null 2>&1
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
ow lane new --repo "$W_REPO" --lane ro --pattern investigate --idea x --branch feat/ro >/dev/null
lane_close_fixture ow "$W_REPO" ro >/dev/null 2>&1
wst '{}'
ow restore --repo "$W_REPO" --lane ro >/dev/null 2>&1
check "opened, not made: only its workspace is owned" "workspace owned w-open1" "$(wl ro '[.owned[] | select(.kind == "workspace" or .kind == "worktree")] | .[] | [.kind, .status, .workspace] | join(" ")')"
lane_close_fixture ow "$W_REPO" ro >/dev/null 2>&1
check "its close keeps the user's worktree" "1" "$([ -d "$W_TMP/wt-ro" ] && echo 1 || echo 0)"
git -C "$W_REPO" branch feat/rf
ow lane new --repo "$W_REPO" --lane rf --pattern investigate --idea x --branch feat/rf >/dev/null
lane_close_fixture ow "$W_REPO" rf >/dev/null 2>&1
wst '{"worktree_create": "fail"}'
ow restore --repo "$W_REPO" --lane rf >/dev/null 2>&1
check "a failed create is recorded failed, nothing owned" "worktree failed" "$(wl rf '.owned[] | [.kind, .status] | join(" ")')"

echo "== owned: a done review lane offers its findings to the owner first =="
U9="https://github.com/o/r/pull/9"
ow lane new --repo "$W_REPO" --lane fx --pattern solo --idea x --gate true --branch feat/x >/dev/null
ow lane new --repo "$W_REPO" --lane rev --pattern review --idea "review 9" --input pr="$U9" >/dev/null
for n in $(wl rev '.graph | keys | .[]'); do ow lane node --repo "$W_REPO" --lane rev --node "$n" --status "done" --result pass --ref "https://github.com/o/r/pull/9#review-$n" >/dev/null 2>&1; done
wgh "{\"$U9\": $(wpr 9 feat/x OPEN)}"
out="$(ow engine tick --repo "$W_REPO" 2>&1)"
check "the tick prints the FORWARD line" "FORWARD rev $U9 $W_REPO fx" "$out"
out="$(ow engine close --repo "$W_REPO" --lane rev --yes 2>&1)"; rc=$?
check_rc "no close while the findings are neither forwarded nor declined" 6 "$rc"
check "and it says why" "findings" "$out"
ow lane set --repo "$W_REPO" --lane rev --key forwarded --value declined >/dev/null
check "declined: the close goes on" "CLOSED rev" "$(ow engine close --repo "$W_REPO" --lane rev --yes 2>&1)"

echo "== owned: test_done_pr_refresh (E.1, E.8) =="
dlane() { # lane pr: a pr: draft lane, done with its draft open, close permission recorded
    ow lane new --repo "$W_REPO" --lane "$1" --pattern solo --idea x --gate true --branch "feat/$1" >/dev/null
    yq -i '.definition = {"pr": "draft"}' "$W_DIR/$1.yaml"
    ow lane set --repo "$W_REPO" --lane "$1" --key pr --value "https://github.com/o/r/pull/$2" >/dev/null
    for n in impl tests; do ow lane node --repo "$W_REPO" --lane "$1" --node "$n" --status "done" --result pass >/dev/null 2>&1; done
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
ow lane new --repo "$W_REPO" --lane nw --pattern pair --idea x --gate true --branch feat/nw >/dev/null
ow lane set --repo "$W_REPO" --lane nw --key pr --value https://github.com/o/r/pull/31 >/dev/null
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

echo "== owned: test_crash_after_remove (E.8 step 3) =="
wtl() { # lane: a done lane that owns a worktree entry {workspace w-<lane>, path wt-<lane>}
    wdone "$1" --branch "feat/$1"
    ow lane own --repo "$W_REPO" --lane "$1" --kind worktree --id x --workspace "w-$1" --path "$W_TMP/wt-$1" >/dev/null
}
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
ow lane own --repo "$W_REPO" --lane zd --kind tab --intent --workspace w1 >/dev/null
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
    ow lane own --repo "$W_REPO" --lane "$1" --kind workspace --id x --workspace "w-$1" >/dev/null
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
    wsl "$1"; ow lane node --repo "$W_REPO" --lane "$1" --node investigate --status "done" >/dev/null 2>&1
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

echo "== owned: git cannot delete its record folder because another tool left a folder there =="
wlo() { # lane mode: a done lane whose real worktree herdr removes, but git keeps .git/worktrees/<name>
    wtl "$1"
    git -C "$W_REPO" worktree add -q "$W_TMP/wt-$1" -b "feat/$1-wt"
    wst "$(jq -cn --arg w "w-$1" --arg p "$W_TMP/wt-$1" --arg r "$W_REPO" --arg m "$2" \
        '{workspaces: [{workspace_id: $w, worktree: {checkout_path: $p, repo_root: $r}}], checkouts: {($w): $p}, worktree_remove: $m}')"
}
wlo lo leftover
out="$(ow engine close --repo "$W_REPO" --lane lo --yes 2>&1)"; rc=$?
check_rc "the checkout is gone, only the record folder is left: the first close finishes" 0 "$rc"
check "it says closed" "CLOSED lo" "$out"
check "the checkout is gone" "0" "$([ -e "$W_TMP/wt-lo" ] && echo 1 || echo 0)"
check "the other tool's folder is kept" "1" "$([ -d "$W_REPO/.git/worktrees/wt-lo/reviewr/index-1" ] && echo 1 || echo 0)"
check "the workspace is closed" "workspace close w-lo" "$(cat "$W_TMP/calls.log")"
check "the entry is released" "released" "$(wl lo '.owned[] | select(.kind == "worktree") | .status')"
check "the kept record folder is noted" "git kept its record folder" "$(wl lo '.history | join("\n")')"
wlo gl gone_listed
out="$(ow engine close --repo "$W_REPO" --lane gl --yes 2>&1)"; rc=$?
check_rc "the checkout is gone and git still lists it: the first close finishes" 0 "$rc"
check "the other tool's folder is kept there too" "1" "$([ -d "$W_REPO/.git/worktrees/wt-gl/reviewr/index-1" ] && echo 1 || echo 0)"
wtl g2
git -C "$W_REPO" worktree add -q "$W_TMP/wt-g2" -b feat/g2-wt
rm -rf "${W_TMP:?}/wt-g2"
wst "$(jq -cn --arg p "$W_TMP/wt-g2" '{workspaces: [{workspace_id: "w-g2", worktree: {checkout_path: $p}}]}')"
out="$(ow engine close --repo "$W_REPO" --lane g2 --yes 2>&1)"
check "a retry after such a removal: no second removal of a checkout that is gone" "CLOSED g2" "$out"
check_absent "no worktree remove call" "worktree remove" "$(cat "$W_TMP/calls.log")"
wlo uk unlisted_kept
out="$(ow engine close --repo "$W_REPO" --lane uk --yes 2>&1)"; rc=$?
check_rc "the checkout is still there after the failure: no close" 6 "$rc"
check "it says the removal failed" "Directory not empty" "$out"
check "the lane stays done" "done" "$(wl uk .state)"

echo "== owned: the close deletes reviewr/ in the lane's own record before the removal, nothing else =="
# reviewr (the Herdr plugin persiyanov.reviewr) writes .git/worktrees/<name>/reviewr/; git then fails
# with "Directory not empty" (stub mode reviewr_busy)
git -C "$W_REPO" worktree add -q "$W_TMP/wt-rvo" -b feat/rvo-wt
RVO="$(git -C "$W_TMP/wt-rvo" rev-parse --path-format=absolute --git-dir)"
mkdir -p "$RVO/reviewr/index-1"
wtl rv
git -C "$W_REPO" worktree add -q "$W_TMP/wt-rv" -b feat/rv-wt
RVR="$(git -C "$W_TMP/wt-rv" rev-parse --path-format=absolute --git-dir)"
mkdir -p "$RVR/reviewr/index-1"
wst "$(jq -cn --arg p "$W_TMP/wt-rv" --arg r "$W_REPO" '{workspaces: [{workspace_id: "w-rv", worktree: {checkout_path: $p, repo_root: $r}}], worktree_remove: "reviewr_busy"}')"
out="$(ow engine close --repo "$W_REPO" --lane rv --yes 2>&1)"
check "a close whose own record holds reviewr/ finishes" "CLOSED rv" "$out"
check "the checkout and its record are gone" "0" "$([ -e "$W_TMP/wt-rv" ] || [ -d "$RVR" ] && echo 1 || echo 0)"
check "another worktree's reviewr/ stays" "1" "$([ -d "$RVO/reviewr/index-1" ] && echo 1 || echo 0)"
check "and that worktree keeps git's files" "ok" "$(git -C "$W_TMP/wt-rvo" status --porcelain >/dev/null 2>&1 && echo ok)"

echo "== owned: a close never harms another worktree's git record, and says when one was harmed =="
# another live worktree whose record also holds another tool's folder (as reviewr leaves)
git -C "$W_REPO" worktree add -q "$W_TMP/wt-by" -b feat/by-wt
BYR="$(git -C "$W_TMP/wt-by" rev-parse --path-format=absolute --git-dir)"
mkdir -p "$BYR/reviewr/index-1"
wtl ot
git -C "$W_REPO" worktree add -q "$W_TMP/wt-ot" -b "feat/ot-wt"
wst "$(jq -cn --arg p "$W_TMP/wt-ot" --arg r "$W_REPO" '{workspaces: [{workspace_id: "w-ot", worktree: {checkout_path: $p, repo_root: $r}}]}')"
out="$(ow engine close --repo "$W_REPO" --lane ot --yes 2>&1)"
check "a plain close finishes" "CLOSED ot" "$out"
# shellcheck disable=SC2012  # ls of two fixed names
check "the other worktree's record keeps git's files" "HEAD gitdir" "$(cd "$BYR" && ls HEAD gitdir | tr '\n' ' ')"
check "and git still knows that worktree" "ok" "$(git -C "$W_TMP/wt-by" status --porcelain >/dev/null 2>&1 && echo ok)"
check_absent "nothing is said about it" "DAMAGED" "$out"
# something else (another tool, during the removal) empties the other record: the close says so
wtl od
git -C "$W_REPO" worktree add -q "$W_TMP/wt-od" -b "feat/od-wt"
wst "$(jq -cn --arg p "$W_TMP/wt-od" --arg r "$W_REPO" --arg b "$BYR" '{workspaces: [{workspace_id: "w-od", worktree: {checkout_path: $p, repo_root: $r}}], remove_harms: $b}')"
out="$(ow engine close --repo "$W_REPO" --lane od --yes 2>&1)"
check "the close still finishes for its own worktree" "CLOSED od" "$out"
check "it names the harmed record" "OTHER WORKTREE RECORD DAMAGED: wt-by" "$out"
check "and says not to prune" "never run git worktree prune" "$out"
check "the lane notes it" "OTHER WORKTREE RECORD DAMAGED: wt-by" "$(wl od '.history | join("\n")')"
check "the other tool's folder there is kept" "1" "$([ -d "$BYR/reviewr/index-1" ] && echo 1 || echo 0)"
# something else removes another worktree normally (record and checkout) during the close: no damage
git -C "$W_REPO" worktree add -q "$W_TMP/wt-nr" -b feat/nr-wt
wtl nc
git -C "$W_REPO" worktree add -q "$W_TMP/wt-nc" -b "feat/nc-wt"
wst "$(jq -cn --arg p "$W_TMP/wt-nc" --arg r "$W_REPO" --arg o "$W_TMP/wt-nr" '{workspaces: [{workspace_id: "w-nc", worktree: {checkout_path: $p, repo_root: $r}}], remove_also: $o}')"
out="$(ow engine close --repo "$W_REPO" --lane nc --yes 2>&1)"
check "a close during another normal removal finishes" "CLOSED nc" "$out"
check "the other worktree was removed normally" "0" "$([ -e "$W_TMP/wt-nr" ] || [ -d "$W_REPO/.git/worktrees/wt-nr" ] && echo 1 || echo 0)"
check_absent "a record removed with its checkout is no damage" "DAMAGED" "$out"
check_absent "and the lane notes no damage" "DAMAGED" "$(wl nc '.history | join("\n")')"
# the same, but git keeps that record folder with another tool's files (reviewr/): still no damage
git -C "$W_REPO" worktree add -q "$W_TMP/wt-nk" -b feat/nk-wt
wtl nq
git -C "$W_REPO" worktree add -q "$W_TMP/wt-nq" -b "feat/nq-wt"
wst "$(jq -cn --arg p "$W_TMP/wt-nq" --arg r "$W_REPO" --arg o "$W_TMP/wt-nk" '{workspaces: [{workspace_id: "w-nq", worktree: {checkout_path: $p, repo_root: $r}}], remove_also: $o, remove_also_keeps: true}')"
out="$(ow engine close --repo "$W_REPO" --lane nq --yes 2>&1)"
check "a close during another removal that keeps its record folder finishes" "CLOSED nq" "$out"
check "the other checkout is gone, its record folder kept with the other tool's files" "1" "$([ ! -e "$W_TMP/wt-nk" ] && [ -d "$W_REPO/.git/worktrees/wt-nk/reviewr/index-1" ] && echo 1 || echo 0)"
check_absent "a record whose checkout is gone is no damage, also with its folder kept" "DAMAGED" "$out"
check_absent "and the lane notes no damage there" "DAMAGED" "$(wl nq '.history | join("\n")')"
# the stub never acts on a checkout outside its own state folder (an empty one is the current folder)
git -C "$W_REPO" worktree add -q "$W_TMP/wt-cw" -b feat/cw-wt
CWR="$(git -C "$W_TMP/wt-cw" rev-parse --path-format=absolute --git-dir)"
printf '{"worktree_remove": "leftover", "checkouts": {"w-none": ""}}' >"$W_TMP/state.json"
# shellcheck disable=SC2031  # PATH is set for this subshell only
(cd "$W_TMP/wt-cw" && PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$W_TMP" herdr worktree remove --workspace w-none >/dev/null 2>&1)
# shellcheck disable=SC2012  # ls of two fixed names
check "stub herdr: a leftover removal without a checkout leaves the current worktree's record" "HEAD gitdir" "$(cd "$CWR" && ls HEAD gitdir 2>/dev/null | tr '\n' ' ')"

echo "== owned: worktree safety (M9) =="
wsafe() { # lane, then a command that makes the checkout unsafe
    wtl "$1"
    git -C "$W_REPO" worktree add -q "$W_TMP/wt-$1" -b "feat/$1"
    wst "$(jq -cn --arg w "w-$1" --arg p "$W_TMP/wt-$1" '{workspaces: [{workspace_id: $w, worktree: {checkout_path: $p}}]}')"
}
wsafe sd; echo x >"$W_TMP/wt-sd/new.txt"; git -C "$W_TMP/wt-sd" add new.txt
check "an uncommitted change: worktree kept" "worktree kept: the checkout has uncommitted changes" "$(ow engine close --repo "$W_REPO" --lane sd --yes 2>&1)"
check "the lane stays done" "done" "$(wl sd .state)"
wsafe si; printf 'secret.env\n' >"$W_TMP/wt-si/.gitignore"; git -C "$W_TMP/wt-si" add .gitignore; git -C "$W_TMP/wt-si" -c user.name=t -c user.email=t@t commit -qm ignore; echo k >"$W_TMP/wt-si/secret.env"
check "an ignored file that is not build output: kept" "ignored files that are not build output" "$(ow engine close --repo "$W_REPO" --lane si --yes 2>&1)"
wsafe sg; printf 'panel/dist-test/\ncoverage/\ntest-results/\n' >"$W_TMP/wt-sg/.gitignore"; mkdir -p "$W_TMP/wt-sg/panel"; echo {} >"$W_TMP/wt-sg/panel/package.json"; git -C "$W_TMP/wt-sg" add .gitignore panel/package.json; git -C "$W_TMP/wt-sg" -c user.name=t -c user.email=t@t commit -qm ignore
git -C "$W_REPO" update-ref refs/remotes/origin/feat/sg "$(git -C "$W_TMP/wt-sg" rev-parse HEAD)"
mkdir -p "$W_TMP/wt-sg/panel/dist-test" "$W_TMP/wt-sg/coverage" "$W_TMP/wt-sg/test-results"
echo t >"$W_TMP/wt-sg/panel/dist-test/a.test.js"; echo c >"$W_TMP/wt-sg/coverage/lcov.info"; echo r >"$W_TMP/wt-sg/test-results/r.xml"
out="$(ow engine close --repo "$W_REPO" --lane sg --yes 2>&1)"
check "generated test output (panel/dist-test, coverage, test-results) is build output: the close goes on" "CLOSED sg" "$out"
check_absent "it is not named as a lost file" "not build output" "$out"
wsafe su; git -C "$W_TMP/wt-su" -c user.name=t -c user.email=t@t commit -q --allow-empty -m local
check "a commit pushed nowhere: kept" "not pushed" "$(ow engine close --repo "$W_REPO" --lane su --yes 2>&1)"
n="$(wl su '.owned[] | select(.kind == "worktree") | .n')"
ow lane own --repo "$W_REPO" --lane su --kind worktree --entry "$n" --transferred 7 >/dev/null
check "the user's keep it: transferred, the lane closes" "CLOSED su" "$(ow engine close --repo "$W_REPO" --lane su --yes 2>&1)"
check "nothing removed" "1" "$([ -d "$W_TMP/wt-su" ] && echo 1 || echo 0)"
check "the branch is kept" "feat/su" "$(git -C "$W_REPO" branch --list feat/su | tr -d ' *+')"
# a squash merge leaves the branch's commits off main: pushed means on origin/<branch>, or in the
# recorded PR head once the remote branch is deleted; the recorded head may be older than the branch
wsafe sq; git -C "$W_TMP/wt-sq" -c user.name=t -c user.email=t@t commit -q --allow-empty -m a
yq -i ".facts.pr.headRefOid = \"$(git -C "$W_TMP/wt-sq" rev-parse HEAD)\"" "$W_DIR/sq.yaml"
for m in b c d; do git -C "$W_TMP/wt-sq" -c user.name=t -c user.email=t@t commit -q --allow-empty -m "$m"; done
git -C "$W_REPO" update-ref refs/remotes/origin/feat/sq "$(git -C "$W_TMP/wt-sq" rev-parse HEAD)"
out="$(ow engine close --repo "$W_REPO" --lane sq --yes 2>&1)"
check "squash-merged, the branch equal to origin/<branch> beyond the PR head: the close goes on" "CLOSED sq" "$out"
check_absent "no commit counted as not pushed" "not pushed" "$out"
wsafe sx; git -C "$W_TMP/wt-sx" -c user.name=t -c user.email=t@t commit -q --allow-empty -m a
yq -i ".facts.pr.headRefOid = \"$(git -C "$W_TMP/wt-sx" rev-parse HEAD)\"" "$W_DIR/sx.yaml"
out="$(ow engine close --repo "$W_REPO" --lane sx --yes 2>&1)"
check "the remote branch deleted after the merge, the commits in the PR head: the close goes on" "CLOSED sx" "$out"
wsafe sy; git -C "$W_TMP/wt-sy" -c user.name=t -c user.email=t@t commit -q --allow-empty -m a
git -C "$W_REPO" update-ref refs/remotes/origin/feat/sy "$(git -C "$W_TMP/wt-sy" rev-parse HEAD)"
yq -i ".facts.pr.headRefOid = \"$(git -C "$W_TMP/wt-sy" rev-parse HEAD)\"" "$W_DIR/sy.yaml"
git -C "$W_TMP/wt-sy" -c user.name=t -c user.email=t@t commit -q --allow-empty -m local
check "a commit beyond origin/<branch> and the PR head: kept" "worktree kept: 1 commit(s) not pushed" "$(ow engine close --repo "$W_REPO" --lane sy --yes 2>&1)"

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
ow lane own --repo "$W_REPO" --lane ab --kind tab --id t-ab --workspace w1 >/dev/null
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
ow lane new --repo "$W_REPO" --lane ad --pattern solo --idea x --gate true --branch feat/ad >/dev/null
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
ow lane new --repo "$W_REPO" --lane fc --pattern solo --idea x --gate true --branch feat/fc >/dev/null
ow lane own --repo "$W_REPO" --lane fc --kind agent --id claude-fc-impl --pane w-fc:p2 >/dev/null
ow lane own --repo "$W_REPO" --lane fc --kind tab --id t-fc --workspace w-fc >/dev/null
ow lane own --repo "$W_REPO" --lane fc --kind tab --intent >/dev/null
ow lane own --repo "$W_REPO" --lane fc --kind worktree --id x --workspace w-fc --path "$W_TMP/wt-fc" >/dev/null
ow lane ask --repo "$W_REPO" --lane fc --text "which colour?" >/dev/null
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
unset -f fcst

scratch_prune "$W_REPO" 2>/dev/null
rm -rf "$W_TMP"
unset XDG_CONFIG_HOME
unset -f ow wl wst wpr wgh wdone dlane wtl wsafe wrm wleft
