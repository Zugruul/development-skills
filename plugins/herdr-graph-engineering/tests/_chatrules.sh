#!/usr/bin/env bash
# _chatrules.sh -- sourced by section-chatrules.sh and section-waitguard.sh: an orchestrator session in pane
# w1:p1 (graph) and a lane agent in w1:p2 (claude-c), in a scratch state folder, and the calls of the hook.
# shellcheck disable=SC2034  # the sections use them
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

C_TMP="$(cd "$(mktemp -d)" && pwd -P)"
C_REPO="$C_TMP/repo"
git init -q -b main "$C_REPO" && git -C "$C_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
C_STATE_OLD="$XDG_STATE_HOME"; export XDG_STATE_HOME="$C_TMP/state"
C_SESS="$C_TMP/state/herdr-graph/sessions"
cs() { local s="$1"; shift; (cd "$C_TMP" && PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$C_TMP" HERDR_ENV=1 HERDR_GRAPH_NO_SIGNAL=1 XDG_CONFIG_HOME="$C_TMP/cfg" bash "${C_SC:-$PLUGIN/scripts}/$s.sh" "$@"); }
# chook PANE EVENT JSON [ARGS...]: stdout and stderr together, the hook's exit code
chook() { local pane="$1" ev="$2" j="$3"; shift 3; HERDR_PANE_ID="$pane" cs hook "$ev" "$@" <<<"$j" 2>&1; }
cbash() { jq -cn --arg c "$1" '{tool_name: "Bash", tool_input: {command: $c}}'; }
csess() { jq -r "$1" "$C_SESS/${2:-graph}.json"; }
# cold: the session has got no rules
cold() { cs session chat-rules forget >/dev/null; }
printf '%s' '{"agents": {"a": {"name": "claude-c", "pane_id": "w1:p2", "agent": "claude", "agent_status": "working"}, "o": {"name": "graph", "pane_id": "w1:p1", "agent": "claude", "agent_status": "idle", "screen": "────────\n› \n────────"}}}' >"$C_TMP/state.json"
cs session set --key pane --value w1:p1 >/dev/null
cs session set --key orchestrator --value graph >/dev/null
cs lane new --repo "$C_REPO" --lane c --pattern investigate --idea x --owner graph >/dev/null
cs lane node --repo "$C_REPO" --lane c --node investigate --status running --agent claude-c >/dev/null
C_RULES="$PLUGIN/references/chat-rules.md"
C_N="$(sed -n '1s/^RULES \([0-9][0-9]*\)$/\1/p' "$C_RULES" 2>/dev/null)"
cfree() { local o r; o="$(chook "$1" send "$2")"; r=$?; check_rc "$3" 0 "$r"; check_eq "and says nothing" "" "$o"; }
chat_done() { # the end of both sections
    stop_loops
    rm -rf "${C_TMP:?}"
    export XDG_STATE_HOME="$C_STATE_OLD"
}
