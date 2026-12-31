#!/usr/bin/env bash
# section-agentname.sh -- sourced by run-tests.sh; do not run standalone.
# lane.sh node --agent records only a name that a live agent has: with a made-up name, focus, briefs,
# watching and dispose find nobody. And a report lane whose finished node has no report file says so.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

AN_TMP="$(mktemp -d)"
AN_REPO="$AN_TMP/repo"
git init -q -b main "$AN_REPO" && git -C "$AN_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
an() { local s="$1"; shift; (cd "$AN_TMP" && PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$AN_TMP" HERDR_ENV=1 NO_COLOR=1 GRAPH_GH=/nonexistent HERDR_GRAPH_NO_SIGNAL=1 HERDR_GRAPH_IN_TICK="${AN_IN_TICK-1}" bash "$PLUGIN/scripts/$s.sh" "$@" 2>&1); }
annode() { an lane node --repo "$AN_REPO" --lane a --node investigate "$@"; }
anget() { yq -r "$1" "$AN_REPO/.git/herdr-graph/a.yaml"; }
anstate() { printf '%s' "$1" >"$AN_TMP/state.json"; }
AN_LIVE='{"agents": {"u": {"name": null, "pane_id": "w2:p1", "agent": "claude", "agent_status": "working"},
    "h": {"name": "helper", "pane_id": "w3:p1", "agent": "claude", "agent_status": "working", "agent_session": {"value": "sess-h"}, "cwd": "/w"}}}'
anstate "$AN_LIVE"
an lane new --repo "$AN_REPO" --lane a --pattern investigate --idea x --owner graph >/dev/null

echo "== agentname: lane.sh node --agent refuses a name that no live agent has =="
cp "$AN_REPO/.git/herdr-graph/a.yaml" "$AN_TMP/before.yaml"
AN_OUT="$(annode --status running --agent made-up)"; AN_RC=$?
check_rc "a made-up name is refused" 6 "$AN_RC"
check "it names the agent" "NO AGENT: no live agent is named made-up" "$AN_OUT"
check "and says how to give the agent its name" "herdr agent rename <pane id> made-up" "$AN_OUT"
check "the lane file did not change" "same" "$(cmp -s "$AN_REPO/.git/herdr-graph/a.yaml" "$AN_TMP/before.yaml" && echo same)"
annode --status running --agent helper >/dev/null
check "a live name is recorded, with its session id" "helper sess-h" "$(anget '.nodes.investigate.agent + " " + .agents.helper.session')"
AN_OUT="$(annode --status running --run-id 77-1 --agent claude-a-investigate)"
check "a start of the engine (its run id) is recorded at once" "claude-a-investigate" "$(anget .nodes.investigate.agent)"
annode --status "done" --result pass --agent claude-a-investigate >/dev/null
check "a finished node keeps the agent it already names, live or not" "done" "$(anget .nodes.investigate.status)"
AN_OUT="$(annode --status running --agent claude-a-investigate)"; AN_RC=$?
check_rc "but it runs again only with a live one" 6 "$AN_RC"
anstate '{"agents": {}}'
annode --status running --agent no-list >/dev/null
check "Herdr shows no agent at all: no evidence, recorded" "no-list" "$(anget .nodes.investigate.agent)"
AN_OUT="$(cd "$AN_TMP" && HERDR_BIN=/nonexistent/herdr HERDR_GRAPH_IN_TICK=1 bash "$PLUGIN/scripts/lane.sh" node --repo "$AN_REPO" --lane a --node investigate --status running --agent no-herdr 2>&1)"
check "Herdr not reachable: recorded as before" "no-herdr" "$(anget .nodes.investigate.agent)"

echo "== agentname: a finished node with no report file says why its lane stays WORKING =="
annode --status "done" --result pass >/dev/null
AN_IN_TICK="" an engine tick --repo "$AN_REPO" --no-gh >/dev/null
check "the reason names the node and what is missing" "working: every node finished, but investigate has no report file (lane.sh node --ref)" "$(anget '.state + ": " + .state_reason')"
printf 'r\n' >"$AN_TMP/report.md"
annode --status "done" --result pass --ref "$AN_TMP/report.md" >/dev/null
AN_IN_TICK="" an engine tick --repo "$AN_REPO" --no-gh >/dev/null
check "with its report the lane is done" "done" "$(anget .state)"

an engine loop --stop >/dev/null 2>&1 || true
rm -rf "${AN_TMP:?}"
unset -f an annode anget anstate
unset AN_TMP AN_REPO AN_LIVE AN_OUT AN_RC
