#!/usr/bin/env bash
# section-namesbackplace.sh -- sourced by run-tests.sh; do not run standalone.
# An agent without a name whose session id no lane recorded gets its name back by its place: the tab
# its node recorded in the lane's workspace, else the lane's checkout (src/view.sh names_back), also
# when its node is done. section-resumedagent.sh has the match by session id. Many lanes per tick: each
# lane is one case, so the section needs few ticks.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

NP_TMP="$(mktemp -d)"
NP_REPO="$NP_TMP/repo"
git init -q -b main "$NP_REPO" && git -C "$NP_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
NP_STATE_OLD="$XDG_STATE_HOME" NP_CONFIG_OLD="${XDG_CONFIG_HOME:-}"
export XDG_STATE_HOME="$NP_TMP/state" XDG_CONFIG_HOME="$NP_TMP/config"
np() { local s="$1"; shift; (cd "$NP_TMP" && PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$NP_TMP" HERDR_ENV=1 NO_COLOR=1 GRAPH_GH=/nonexistent HERDR_GRAPH_CLOCK=1000000 HERDR_GRAPH_NO_SIGNAL=1 HERDR_GRAPH_PUSH_GRACE=0 bash "$PLUGIN/scripts/$s.sh" "$@" 2>&1); }
npjq() { jq -c "$@" "$NP_TMP/state.json" >"$NP_TMP/state.new" && mv "$NP_TMP/state.new" "$NP_TMP/state.json"; }
npfile() { printf '%s' "$NP_REPO/.git/herdr-graph/$1.yaml"; }
npset() { yq -i "$2" "$(npfile "$1")"; }
# nplane LANE TAB [CHECKOUT]: an open lane whose finished node names an agent that no record knows,
# copied from one lane that lane.sh made (a lane.sh new for each case would be slow)
# shellcheck disable=SC2016  # jq variables
nplane() {
    L="$1" T="$2" yq '.lane = strenv(L) | .workspace = "w-" + strenv(L) | .nodes.investigate.agent = "claude-" + strenv(L)
        | .nodes.investigate.tab = strenv(T)' "$NP_TMP/lane.yaml" >"$(npfile "$1")"
    npjq --arg w "w-$1" --arg c "${3:-/wt/$1}" '.workspaces = ((.workspaces // []) + [{workspace_id: $w, worktree: {checkout_path: $c}}])'
}
# npagent KEY NAME PANE TAB WORKSPACE CWD [SESSION]: a live Claude Code agent; NAME "-": Herdr shows none
# shellcheck disable=SC2016  # jq variables
npagent() {
    npjq --arg k "$1" --arg n "$2" --arg p "$3" --arg t "$4" --arg w "$5" --arg c "$6" --arg s "${7:-}" '.agents[$k] = ({name: (if $n == "-" then null else $n end),
        pane_id: $p, tab_id: $t, workspace_id: $w, cwd: $c, agent: "claude", agent_status: "working", state_change_seq: 3, screen: "x"}
        + (if $s == "" then {} else {agent_session: {value: $s}} end))'
}
npname() { jq -r --arg k "$1" '.agents[$k].name // "none"' "$NP_TMP/state.json"; }
nptick() { : >"$NP_TMP/calls.log"; np engine tick --repo "$NP_REPO" >/dev/null; }
printf '{"agents": {}}' >"$NP_TMP/state.json"
npagent o graph w1:p1 w1:t1 w1 /w/o orch-session
np session set --key pane --value w1:p1 >/dev/null
np session set --key orchestrator --value graph >/dev/null
np lane new --repo "$NP_REPO" --lane seed --pattern investigate --idea x --owner graph >/dev/null
np lane node --repo "$NP_REPO" --lane seed --node investigate --status "done" --result pass >/dev/null
mv "$(npfile seed)" "$NP_TMP/lane.yaml"

echo "== namesbackplace: a finished step's agent, by the recorded tab, else by the checkout =="
# t: the tab; c: another tab, a folder in the checkout; r: its node still runs; two: two nodes, each in its tab
nplane t w-t:t1; npagent t - w-t:p1 w-t:t1 w-t /wt/t sess-t
nplane c ""; npagent c - w-x:p7 w-x:t7 w-x /wt/c/src
nplane r w-r:t1; npset r '.nodes.investigate.status = "running"'; npagent r - w-r:p1 w-r:t1 w-r /wt/r
nplane two w-two:t1
npset two '.graph.second = .graph.investigate | .graph.second.needs = ["investigate"] | .nodes.second = .nodes.investigate | .nodes.second.agent = "claude-two-b" | .nodes.second.tab = "w-two:t2"'
npagent two - w-two:p1 w-two:t1 w-two /wt/two
nptick
check "the tab the node recorded, in the lane's workspace: the name comes back" "claude-t" "$(npname t)"
check "no tab: the folder of the agent is in the lane's checkout" "claude-c" "$(npname c)"
check "a running node whose agent no record knows, too" "claude-r" "$(npname r)"
check "the tab is better evidence than the checkout of another node of the lane" "claude-two" "$(npname two)"
check "the panel can focus it: the node is done and its agent live" "done [working]" \
    "$(np status --json --cached --repo "$NP_REPO" | jq -r '.[] | select(.lane == "t") | .nodes[] | select(.node == "investigate") | "\(.status) [\(.live)]"')"
check "its session id is recorded, so its tokens count" "sess-t" "$(yq -r '.agents["claude-t"].session' "$(npfile t)")"
rm -f "$(npfile two)"
nptick
check_absent "every name is there: no rename" "agent rename" "$(cat "$NP_TMP/calls.log")"

echo "== namesbackplace: never the wrong agent, and never a guess =="
npcase() { nplane "$1" "w-$1:t1" "${2:-}"; npagent "$1" - "w-$1:p1" "w-$1:t1" "w-$1" "${2:-/wt/$1}"; }
NP_WHY=""
npwhy() { NP_WHY="$NP_WHY$1"$'\t'"$2"$'\n'; }
npcase ws; npagent ws - w-ws:p1 w-ws:t1 w-other /elsewhere; npwhy ws "another workspace and another checkout"
npcase dir; npagent dir - w-dir:p1 w-dir:t1 w-dir /elsewhere; npwhy dir "the tab, but a folder outside the checkout"
npcase pre; npagent pre - w-pre:p1 w-pre:t1 w-pre /wt/pre-two; npwhy pre "a checkout whose path only starts the same"
npcase tab2; npagent tab2b - w-tab2:p2 w-tab2:t1 w-tab2 /wt/tab2; npwhy tab2 "two agents without a name in the tab"; npwhy tab2b "the second of them"
npcase co2; npagent co2 - w-co2:p1 w-co2:t8 w-co2 /wt/co2; npagent co2b - w-co2:p2 w-co2:t9 w-co2 /wt/co2; npwhy co2 "two in the checkout"; npwhy co2b "the second of them"
npcase known; npagent known - w-known:p1 w-known:t1 w-known /wt/known sess-t; npwhy known "its session id is another agent's"
npcase own; npset own '.owned = [{"n": 1, "kind": "agent", "status": "released", "name": "claude-own", "pane": "w-own:p1"}]'; npwhy own "the engine released the agent of the node"
npcase shut; npset shut '.nodes.investigate.tab_closed = true'; npwhy shut "the engine closed the tab of the node"
npcase gone; npset gone '.disposed = {"by": "user", "at": "2026-01-01T00:00:00Z"}'; npwhy gone "the agents of the lane are disposed of"
npcase sess; npset sess '.agents["claude-sess"] = {"node": "investigate", "kind": "claude", "session": "sess-old"}'
npagent sess - w-sess:p1 w-sess:t1 w-sess /wt/sess sess-new; npwhy sess "the lane knows another session id for its agent"
npcase wait; npset wait '.agents["claude-wait"] = {"node": "investigate", "kind": "claude", "session": "sess-w"}'; npwhy wait "the lane knows the session id, and Herdr shows none yet"
npcase kind; npset kind '.agents["claude-kind"] = {"node": "investigate", "kind": "codex"}'; npwhy kind "another client than the recorded one"
npcase pane; npcase taker; npset taker '.nodes.investigate.status = "failed" | .owned = [{"n": 1, "kind": "agent", "status": "owned", "name": "claude-taker", "pane": "w-pane:p1"}]'; npwhy pane "another lane owns the pane"
npcase share; nplane share2 "" /wt/share; npwhy share "two lanes in one checkout"
npcase shutlane; npset shutlane '.state = "closed"'; npwhy shutlane "a closed lane"
nplane main "" "$NP_REPO"; npagent main - w-main:p1 w-main:t1 w-main "$NP_REPO"; npwhy main "the repository's own checkout, where any chat may run"
nplane named w-named:t1; npagent named mine w-named:p1 w-named:t1 w-named /wt/named
npcase twice; nplane twice2 w-twice2:t1; npset twice2 '.nodes.investigate.agent = "claude-twice"'
npagent twice2 - w-twice2:p1 w-twice2:t1 w-twice2 /wt/twice2; npwhy twice "one name, two agents"; npwhy twice2 "the second of them"
# an orchestrator's pane that two sessions record with different names keeps no name (orch_names_back)
npcase orch
mkdir -p "$XDG_STATE_HOME/herdr-graph/sessions"
printf 'orchestrator: graph-7\npane: w-orch:p1\n' >"$XDG_STATE_HOME/herdr-graph/sessions/graph-7.yaml"
printf 'orchestrator: graph-8\npane: w-orch:p1\n' >"$XDG_STATE_HOME/herdr-graph/sessions/graph-8.yaml"
npwhy orch "the pane a session records for its orchestrator"
nptick
while IFS=$'\t' read -r k why; do
    [ -z "$k" ] || check "$why: no name" "none" "$(npname "$k")"
done <<<"$NP_WHY"
check "an agent that has a name keeps it" "mine" "$(npname named)"
check_absent "nothing was renamed" "agent rename" "$(cat "$NP_TMP/calls.log")"
rm -f "$(npfile share2)"
nptick
check "one lane left in the checkout: it gets its agent" "claude-share" "$(npname share)"

np engine loop --stop >/dev/null 2>&1 || true
export XDG_STATE_HOME="$NP_STATE_OLD"
if [ -n "$NP_CONFIG_OLD" ]; then export XDG_CONFIG_HOME="$NP_CONFIG_OLD"; else unset XDG_CONFIG_HOME; fi
rm -rf "${NP_TMP:?}"
unset -f np npjq npfile npset nplane npagent npname nptick npcase npwhy
unset NP_TMP NP_REPO NP_STATE_OLD NP_CONFIG_OLD NP_WHY k why
