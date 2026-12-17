#!/usr/bin/env bash
# section-resumedagent.sh -- sourced by run-tests.sh; do not run standalone.
# An agent that the user closes and resumes (Ctrl+C, then claude --resume) comes back in Herdr with
# its session id but without its name: the tick gives the name back (src/view.sh names_back). It
# matches by session id, else by pane, kind and folder, and takes no agent that is not the lane's.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

RA_TMP="$(mktemp -d)"
RA_REPO="$RA_TMP/repo"
git init -q -b main "$RA_REPO" && git -C "$RA_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
RA_STATE_OLD="$XDG_STATE_HOME" RA_CONFIG_OLD="${XDG_CONFIG_HOME:-}"
export XDG_STATE_HOME="$RA_TMP/state" XDG_CONFIG_HOME="$RA_TMP/config"
RA_CLOCK=1000000
ra() { local s="$1"; shift; (cd "$RA_TMP" && PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$RA_TMP" HERDR_ENV=1 NO_COLOR=1 GRAPH_GH=/nonexistent HERDR_GRAPH_CLOCK="$RA_CLOCK" HERDR_GRAPH_NO_SIGNAL=1 HERDR_GRAPH_PUSH_GRACE=0 bash "$PLUGIN/scripts/$s.sh" "$@" 2>&1); }
rajq() { jq -c "$@" "$RA_TMP/state.json" >"$RA_TMP/state.new" && mv "$RA_TMP/state.new" "$RA_TMP/state.json"; }
# shellcheck disable=SC2016  # $k, $n and the others are jq variables
# ragent KEY NAME PANE KIND SESSION [CWD]: a live agent; NAME or SESSION "-": Herdr shows none
ragent() {
    rajq --arg k "$1" --arg n "$2" --arg p "$3" --arg a "$4" --arg s "$5" --arg c "${6:-/w/$1}" '.agents[$k] = ({name: (if $n == "-" then null else $n end),
        pane_id: $p, agent: $a, agent_status: "working", state_change_seq: 3, cwd: $c, screen: "I stopped here."}
        + (if $s == "-" then {} else {agent_session: {value: $s}} end))'
}
raname() { jq -r --arg k "$1" '.agents[$k].name // "none"' "$RA_TMP/state.json"; }
# ralane LANE KIND SESSION: a lane whose investigate node runs with the agent NAME = KIND-LANE in pane w-LANE:p1
ralane() {
    ra lane new --repo "$RA_REPO" --lane "$1" --pattern investigate --idea x --owner graph >/dev/null
    ragent "$1" "$2-$1" "w-$1:p1" "$2" "$3"
    ra lane own --repo "$RA_REPO" --lane "$1" --kind agent --id "$2-$1" --pane "w-$1:p1" >/dev/null
    ra lane node --repo "$RA_REPO" --lane "$1" --node investigate --status running --agent "$2-$1" >/dev/null
}
ratick() { : >"$RA_TMP/calls.log"; ra engine tick --repo "$RA_REPO" >/dev/null; }
radrift() { ra status --json --cached --repo "$RA_REPO" | jq -r --arg l "$1" '.[] | select(.lane == $l) | .nodes[] | select(.node == "investigate") | "\(.status) \(.drift.kind // "none")"'; }
raevents() { jq -r --arg l "$1" '[.open[] | select(.lane == $l) | .reason] | join(" ")' "$XDG_STATE_HOME/herdr-graph/sessions/graph.events.json"; }
printf '{"agents": {}}' >"$RA_TMP/state.json"
ragent o graph w1:p1 claude orch-session
ra session set --key pane --value w1:p1 >/dev/null
ra session set --key orchestrator --value graph >/dev/null

echo "== resumedagent: closed and resumed, the agent gets its name back and its gone event closes =="
ralane a claude sess-a
ratick
check_absent "every name is there: no rename" "agent rename" "$(cat "$RA_TMP/calls.log")"
check "and one agent list for the tick" "1" "$(grep -c '^agent list' "$RA_TMP/calls.log")"
rajq 'del(.agents.a)'
ra notify reconcile --session graph >/dev/null
check "between the close and the resume the agent is away" "gone" "$(raevents a)"
ragent a - w-a:p1 claude sess-a
rajq '.agents.a.agent_status = "idle"'
RA_CLOCK=1000010
ra notify reconcile --session graph >/dev/null
check "resumed: it has its recorded name again" "claude-a" "$(raname a)"
check_absent "and its gone event closed by itself" "gone" "$(raevents a)"
check "idle in the middle of its work: stopped, the node still runs" "running stopped" "$(radrift a)"
check "no question is open" "questions 0" "questions $(ra status --json --cached --repo "$RA_REPO" | jq '[.[] | select(.lane == "a") | (.questions // [])[]] | length')"

echo "== resumedagent: Codex and OpenCode =="
ralane cx codex sess-cx; ralane oc opencode sess-oc
ragent cx - w-cx:p1 codex sess-cx; ragent oc - w-oc:p1 opencode sess-oc
ratick
check "Codex, by its session id" "codex-cx" "$(raname cx)"
check "OpenCode, by its session id" "opencode-oc" "$(raname oc)"
ragent cx - w-cx:p1 codex -
ratick
check "a resumed Codex that reports no session id yet: by pane, kind and folder" "codex-cx" "$(raname cx)"
ragent cx - w-cx:p1 codex - /elsewhere
ratick
check "another folder is not enough" "none" "$(raname cx)"
ragent cx - w-cx:p1 opencode -
ratick
check "nor is another kind" "none" "$(raname cx)"
ragent cx - w-other:p1 codex -
ratick
check "nor is another pane" "none" "$(raname cx)"

echo "== resumedagent: an agent that is not the lane's keeps what it has =="
ragent a - w-a:p1 claude sess-user
ratick
check "a new chat in the lane's pane (another session id) gets no name" "none" "$(raname a)"
ragent a - w-a:p1 claude -
ratick
check "a Claude Code agent whose session id is not reported yet: wait for it" "none" "$(raname a)"
ragent a mine w-a:p1 claude sess-a
ratick
check "an agent with another name keeps it" "mine" "$(raname a)"
ragent a - w-a:p1 claude sess-a; ragent a2 - w-a2:p1 claude sess-a
ratick
check "two agents with the session id: neither is renamed" "none none" "$(raname a) $(raname a2)"
rajq 'del(.agents.a2)'
ragent cx codex-cx w-cx:p1 codex sess-cx
ralane b codex -
ragent b - w-b:p1 codex sess-cx
ratick
check "an agent whose session id another lane recorded is not taken" "none" "$(raname b)"

ra engine loop --stop >/dev/null 2>&1 || true
export XDG_STATE_HOME="$RA_STATE_OLD"
if [ -n "$RA_CONFIG_OLD" ]; then export XDG_CONFIG_HOME="$RA_CONFIG_OLD"; else unset XDG_CONFIG_HOME; fi
rm -rf "${RA_TMP:?}"
unset -f ra rajq ragent raname ralane ratick radrift raevents
unset RA_TMP RA_REPO RA_STATE_OLD RA_CONFIG_OLD RA_CLOCK
