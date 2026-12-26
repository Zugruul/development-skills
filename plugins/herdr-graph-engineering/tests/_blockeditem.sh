#!/usr/bin/env bash
# _blockeditem.sh -- the fixture of section-blockedhook.sh, section-blockeditem.sh and
# section-blockedprompt.sh (sourced): a repository with a stub Herdr, and lanes whose agent runs.
# shellcheck disable=SC2016,SC2034  # jq programs in single quotes; the sections read these names
B_TMP="$(mktemp -d)"
B_REPO="$B_TMP/repo"
git init -q -b main "$B_REPO" && git -C "$B_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
B_DIR="$B_REPO/.git/herdr-graph"
B_NO=0
B_BIN="$B_TMP/bin" && mkdir -p "$B_BIN"
for k in claude codex; do printf '#!/bin/sh\nexit 0\n' >"$B_BIN/$k"; chmod +x "$B_BIN/$k"; done
B_STATE_OLD="${XDG_STATE_HOME:-}"; export XDG_STATE_HOME="$B_TMP/state"
bs() { local s="$1"; shift; (cd "$B_REPO" && env -u HERDR_TAB_ID -u HERDR_WORKSPACE_ID HERDR_PANE_ID="${B_PANE:-}" XDG_CONFIG_HOME="$B_TMP/config" PATH="$FIX/stub-herdr:$B_BIN:$PATH" HERDR_STUB_DIR="$B_TMP" HERDR_STUB_KINDS="claude, codex" GRAPH_GH=/nonexistent NO_COLOR=1 HERDR_ENV=1 HERDR_GRAPH_NO_SIGNAL=1 bash "$PLUGIN/scripts/$s.sh" "$@"); }
bw() { (cd "$B_REPO" && HERDR_GRAPH_IN_TICK=1 bash "$PLUGIN/scripts/lane.sh" "$@" --repo "$B_REPO" >/dev/null 2>&1); }
bl() { yq -r "$2" "$B_DIR/$1.yaml"; }
bstub() { jq -c "$@" "$B_TMP/state.json" >"$B_TMP/s.json" && mv "$B_TMP/s.json" "$B_TMP/state.json"; }
bagent() { bstub --arg a "$1" --arg s "$2" --arg t "${3:-I stop here.}" '.agents[$a].agent_status = $s | .agents[$a].state_change_seq += 1 | .agents[$a].screen = $t'; }
blane() { # lane [pattern] [node]: a lane with its node running; B_AG its agent. No engine start: the engine's own writes
    local n="${3:-impl}"
    B_AG="claude-$1-$n" B_NO=$((B_NO + 1))
    bstub --arg a "$B_AG" --arg p "w9:p$B_NO" '.agents[$a] = {name: $a, pane_id: $p, agent: "claude", agent_status: "working", state_change_seq: 1, screen: "I work.", cwd: "/c"}'
    HERDR_GRAPH_IN_TICK=1 bs lane new --repo "$B_REPO" --lane "$1" --pattern "${2:-solo}" --idea "build $1" --gate true --branch "feat/$1" --owner graph ${4:+--input "$4"} >/dev/null 2>&1
    mkdir -p "$B_TMP/co-$1"
    bw own --lane "$1" --kind worktree --id x --workspace "w-$1" --path "$B_TMP/co-$1"
    HERDR_GRAPH_IN_TICK=1 bs lane node --repo "$B_REPO" --lane "$1" --node "$n" --status running --agent "$B_AG" >/dev/null 2>&1
}
bhook() { # event json: a hook of agent B_AG
    local pane
    pane="$(jq -r --arg a "$B_AG" '.agents[$a].pane_id' "$B_TMP/state.json")"
    printf '%s' "$2" | B_PANE="$pane" bs hook "$1"
}
# bview: the agents read again and the view built; btick LANE: also the engine's acts on that lane (a nudge)
bview() { bs drift --repo "$B_REPO" --quiet >/dev/null 2>&1; }
btick() { bs drift --repo "$B_REPO" --quiet >/dev/null 2>&1; B_OUT="$(bs engine tick --repo "$B_REPO" --lane "$1" --wait 2>&1)"; }
bv() { jq -r --arg l "$1" ".[] | select(.lane == \$l) | $2" "$B_DIR/view.json"; }
bprompts() { grep -c "agent prompt $B_AG" "$B_TMP/calls.log" 2>/dev/null || true; }
B_DENY='{"hook_event_name":"PermissionDenied","tool_name":"Bash","tool_input":{"command":"git push origin HEAD"},"tool_use_id":"t1","reason":"[Destructive or Unwanted Actions] it pushes"}'
B_STOP='{"hook_event_name":"Stop","last_assistant_message":"I cannot go on.","background_tasks":[],"session_crons":[]}'
printf '{"agents": {"graph": {"name": "graph", "pane_id": "w1:p1", "agent": "claude", "agent_status": "working", "cwd": "/o"}}}' >"$B_TMP/state.json"
bs session set --key pane --value w1:p1 >/dev/null
bs session set --key orchestrator --value graph >/dev/null

bdone() { export XDG_STATE_HOME="$B_STATE_OLD"; rm -rf "${B_TMP:?}"; }
