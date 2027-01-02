#!/usr/bin/env bash
# shellcheck disable=SC2016  # single quotes: jq programs and literal text
# section-agyorch.sh -- sourced by run-tests.sh; do not run standalone.
# An agy orchestrator (or any orchestrator whose Herdr agent name was dropped without a
# SessionStart hook): tick restores its name and lists it in view-repos.json; notify.sh prompt
# and push recognize agy's input box, busy subagent state, and dropped name; panel-action.sh,
# resume.sh and popup.sh reach it safely without touching a pane owned by another named agent.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

AO_TMP="$(mktemp -d)"
AO_REPO="$AO_TMP/repo"
git init -q -b main "$AO_REPO" && git -C "$AO_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
AO_REPO="$(cd "$AO_REPO" && pwd -P)"
ao() { local s="$1"; shift; (cd "$AO_REPO" && env -u HERDR_PANE_ID -u HERDR_TAB_ID -u HERDR_WORKSPACE_ID -u HERDR_GRAPH_IN_TICK XDG_CONFIG_HOME="$AO_TMP/config" XDG_STATE_HOME="$AO_TMP/state" PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$AO_TMP" GRAPH_GH=/nonexistent NO_COLOR=1 HERDR_GRAPH_KEY_WAIT=0 bash "$PLUGIN/scripts/$s.sh" "$@"); }
aost() { printf '%s' "$1" >"$AO_TMP/state.json"; : >"$AO_TMP/calls.log"; }

AO_RULE="────────────────────────────────────────────────────────────"
AO_EMPTY="$AO_RULE
>
$AO_RULE
? for shortcuts                                        auto · Gemini 4 Hydrogen · low"
AO_DRAFT="$AO_RULE
> my draft
$AO_RULE
? for shortcuts                                        auto · Gemini 4 Hydrogen · low"
AO_SUB="● Agent(research: check) Working

$AO_EMPTY · 1 subagent(s)"

aost '{}'
ao session set --session graph --key pane --value w8:pJA >/dev/null
ao session set --session graph --key orchestrator --value graph >/dev/null
ao lane new --repo "$AO_REPO" --lane a --pattern solo --idea "agy orch test" --gate true --branch feat/ao --owner graph >/dev/null 2>&1

echo "== agyorch: tick restores dropped orchestrator name and lists it in view-repos.json =="
aost '{"agents":{"orch":{"name":null,"agent":"agy","agent_status":"idle","pane_id":"w8:pJA","tab_id":"w8:t11","workspace_id":"w8","cwd":"/work"}}}'
ao engine tick --repo "$AO_REPO" --no-gh >/dev/null 2>&1
check_eq "tick gives an unnamed agy orchestrator its session name back" "graph" "$(jq -r '.agents.orch.name // "none"' "$AO_TMP/state.json")"
check_eq "view-repos.json lists the recovered agy orchestrator" "graph" "$(jq -r '[.orchestrators[].name] | join(" ")' "$AO_REPO/.git/herdr-graph/view-repos.json")"
# safety: a differently named agent in that pane is never renamed
aost '{"agents":{"other":{"name":"claude-other","agent":"claude","agent_status":"idle","pane_id":"w8:pJA","tab_id":"w8:t11","workspace_id":"w8"}}}'
ao engine tick --repo "$AO_REPO" --no-gh >/dev/null 2>&1
check_eq "tick leaves a differently named agent in the orchestrator pane alone" "claude-other" "$(jq -r '.agents.other.name // "none"' "$AO_TMP/state.json")"
# safety: another live agent already named graph blocks renaming an unnamed pane
aost '{"agents":{"live":{"name":"graph","agent":"claude","agent_status":"idle","pane_id":"w9:p1","tab_id":"w9:t1","workspace_id":"w9"},"orch":{"name":null,"agent":"agy","agent_status":"idle","pane_id":"w8:pJA","tab_id":"w8:t11","workspace_id":"w8"}}}'
ao engine tick --repo "$AO_REPO" --no-gh >/dev/null 2>&1
check_eq "tick does not steal the name when another live agent holds it" "none" "$(jq -r '.agents.orch.name // "none"' "$AO_TMP/state.json")"

echo "== agyorch: notify.sh prompt ([send]) with idle and busy agy orchestrator =="
ao session add --session graph --list needs --person access --text "Reload" --prompt "/reload-plugins" >/dev/null
aost "$(jq -cn --arg s "$AO_DRAFT" --arg c "$AO_EMPTY" '{agents:{orch:{name:null,agent:"agy",agent_status:"idle",pane_id:"w8:pJA",tab_id:"w8:t11",workspace_id:"w8",screen:$s,cleared:$c}}}')"
out="$(ao notify prompt --session graph --id 1 --index 0 2>&1)"; rc=$?
check_rc "notify prompt recovers unnamed idle agy orchestrator and submits" 0 "$rc"
check_eq "notify prompt prints sent for agy" "sent" "$out"
check_eq "notify prompt restored the agy orchestrator name" "graph" "$(jq -r '.agents.orch.name // "none"' "$AO_TMP/state.json")"
check_eq "notify prompt pressed enter in w8:pJA" "enter" "$(jq -r '.sent[-1].keys // ""' "$AO_TMP/state.json")"
# agy idle in Herdr while its subagent works -> queued via herdr agent prompt
aost "$(jq -cn --arg s "$AO_SUB" '{agents:{orch:{name:null,agent:"agy",agent_status:"idle",pane_id:"w8:pJA",tab_id:"w8:t11",workspace_id:"w8",screen:$s}}}')"
out="$(ao notify prompt --session graph --id 1 --index 0 2>&1)"; rc=$?
check_rc "notify prompt queues for an agy orchestrator whose subagent runs" 0 "$rc"
check_eq "notify prompt says queued" "sent: queued for the busy orchestrator" "$out"
check_eq "the prompt went through agent prompt" "/reload-plugins" "$(jq -r '.agents.orch.last_prompt // ""' "$AO_TMP/state.json")"

echo "== agyorch: notify.sh push recognizes agy box, draft and running subagent =="
rm -f "$AO_TMP/state/herdr-graph/sessions/graph.events.json" "$AO_TMP/state/herdr-graph/sessions/graph.prompt.json"
HERDR_GRAPH_NO_SIGNAL=1 ao notify gate --repo "$AO_REPO" --lane a --node impl >/dev/null 2>&1
aost "$(jq -cn --arg s "$AO_DRAFT" '{agents:{orch:{name:"graph",agent:"agy",agent_status:"idle",pane_id:"w8:pJA",tab_id:"w8:t11",workspace_id:"w8",screen:$s}}}')"
ao notify push --session graph >/dev/null 2>&1
check_absent "notify push does not push onto an agy draft" "agent prompt graph" "$(cat "$AO_TMP/calls.log")"
aost "$(jq -cn --arg s "$AO_SUB" '{agents:{orch:{name:"graph",agent:"agy",agent_status:"idle",pane_id:"w8:pJA",tab_id:"w8:t11",workspace_id:"w8",screen:$s}}}')"
ao notify push --session graph >/dev/null 2>&1
check_absent "notify push does not push while an agy subagent works" "agent prompt graph" "$(cat "$AO_TMP/calls.log")"
aost "$(jq -cn --arg s "$AO_EMPTY" '{agents:{orch:{name:null,agent:"agy",agent_status:"idle",pane_id:"w8:pJA",tab_id:"w8:t11",workspace_id:"w8",screen:$s}}}')"
ao notify push --session graph >/dev/null 2>&1
check "notify push recovers unnamed agy orchestrator and delivers when box is empty" "agent prompt graph" "$(cat "$AO_TMP/calls.log")"

echo "== agyorch: the running tasks that agy lists under its box are no draft and no dialog =="
AO_TASK="  ● [20:41:45] cd /mnt/g/Dev/app && npm run dev ... running"
AO_FOOT="esc to cancel   auto · Gemini Neon · high · 1 task(s) · /tasks"
aobox() { # screen -> which of the four checks hold
    bash -c 'HERE="$1/scripts"; . "$1/scripts/src/common.sh"; . "$1/scripts/src/events.sh"; . "$1/scripts/src/result.sh"
        o=""; box_empty "$2" agy && o="$o empty"; box_text "$2" agy && o="$o text"; agy_box "$2" && o="$o box"; agy_busy "$2" && o="$o busy"; echo "${o# }"' _ "$PLUGIN" "$1"
}
aopanel() { printf '%s\n' "$AO_RULE" "$1" "$AO_RULE" "${@:2}"; }
check_eq "one task: an empty box, and agy is not busy" "empty box" "$(aobox "$(aopanel ">" "$AO_TASK" "$AO_RULE" "$AO_FOOT")")"
check_eq "two tasks: the same" "empty box" "$(aobox "$(aopanel ">" "$AO_TASK" "  ○ [20:42:01] sleep 9 ... running" "$AO_RULE" "$AO_FOOT")")"
check_eq "a draft above the tasks is a draft" "text box" "$(aobox "$(aopanel "> my draft" "$AO_TASK" "$AO_RULE" "$AO_FOOT")")"
check_eq "a subagent beside the task: busy" "empty box busy" "$(aobox "$(aopanel ">" "$AO_TASK" "$AO_RULE" "$AO_FOOT · 1 subagent(s)")")"
check_eq "options under the tasks are a dialog" "" "$(aobox "$(aopanel ">" "$AO_TASK" "$AO_RULE" "1. Yes" "2. No")")"
check_eq "a list with no time is a dialog" "" "$(aobox "$(aopanel ">" "  ● Yes" "  ○ No" "$AO_RULE" "$AO_FOOT")")"
check_eq "tasks with no closing rule are not known" "" "$(aobox "$(aopanel ">" "$AO_TASK" "$AO_FOOT")")"
check_eq "tasks with no footer are not known" "" "$(aobox "$(aopanel ">" "$AO_TASK" "$AO_RULE")")"
rm -f "$AO_TMP/state/herdr-graph/sessions/graph.events.json"
HERDR_GRAPH_NO_SIGNAL=1 ao notify gate --repo "$AO_REPO" --lane a --node impl >/dev/null 2>&1
aost "$(jq -cn --arg s "$(aopanel ">" "$AO_TASK" "$AO_RULE" "$AO_FOOT")" '{agents:{orch:{name:"graph",agent:"agy",agent_status:"idle",pane_id:"w8:pJA",tab_id:"w8:t11",workspace_id:"w8",screen:$s}}}')"
ao notify push --session graph >/dev/null 2>&1
check "notify push delivers while a task of the agy orchestrator runs" "agent prompt graph" "$(cat "$AO_TMP/calls.log")"

echo "== agyorch: panel-action.sh, resume.sh and popup.sh reach an unnamed agy orchestrator =="
aost '{"agents":{"orch":{"name":null,"agent":"agy","agent_status":"idle","pane_id":"w8:pJA","tab_id":"w8:t11","workspace_id":"w8"}},"pane_list":[{"pane_id":"w8:pJA","tab_id":"w8:t11"}]}'
out="$(HERDR_PLUGIN_STATE_DIR="$AO_TMP/pstate" ao panel-action toggle 2>&1)"; rc=$?
check_rc "panel-action toggle finds an unnamed agy orchestrator pane" 0 "$rc"
check "panel-action toggle opens the panel" "PANEL OPEN" "$out"
aost '{"agents":{"orch":{"name":null,"agent":"agy","agent_status":"idle","pane_id":"w8:pJA","tab_id":"w8:t11","workspace_id":"w8"}}}'
(cd "$AO_REPO" && HERDR_PANE_ID=w8:pJA XDG_CONFIG_HOME="$AO_TMP/config" XDG_STATE_HOME="$AO_TMP/state" PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$AO_TMP" GRAPH_GH=/nonexistent NO_COLOR=1 bash "$PLUGIN/scripts/resume.sh" --session graph >/dev/null 2>&1)
check_eq "resume.sh restores the dropped name of an agy orchestrator" "graph" "$(jq -r '.agents.orch.name // "none"' "$AO_TMP/state.json")"
ao lane ask --person access --repo "$AO_REPO" --lane a --node impl --kind human --title "Port?" --text "Which port?" >/dev/null
aost '{"agents":{"orch":{"name":null,"agent":"agy","agent_status":"idle","pane_id":"w8:pJA","tab_id":"w8:t11","workspace_id":"w8"}}}'
out="$(printf '8080\n' | (cd "$AO_REPO" && GRAPH_LANE=a GRAPH_REPO="$AO_REPO" XDG_CONFIG_HOME="$AO_TMP/config" XDG_STATE_HOME="$AO_TMP/state" PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$AO_TMP" NO_COLOR=1 bash "$PLUGIN/scripts/popup.sh" answer 2>&1))"
check "popup answer delivers to an unnamed agy orchestrator" "Sent to graph." "$out"
check_eq "popup answer restored the name" "graph" "$(jq -r '.agents.orch.name // "none"' "$AO_TMP/state.json")"
check "popup answer message reached the orchestrator" "Answer for lane a" "$(jq -r '.agents.orch.last_prompt // ""' "$AO_TMP/state.json")"

echo "== agyorch: stale duplicate pane in another session is disambiguated by panes/<pane>.orch =="
ao session set --session graph-2 --key orchestrator --value graph-2 >/dev/null
ao session set --session graph-2 --key pane --value w8:pJA >/dev/null
# graph reclaims w8:pJA: panes/w8_pJA.orch now points to graph while graph-2 still holds the stale pane
ao session set --session graph --key pane --value w8:pJA >/dev/null
aost '{"agents":{"orch":{"name":null,"agent":"agy","agent_status":"idle","pane_id":"w8:pJA","tab_id":"w8:t11","workspace_id":"w8","cwd":"/work"}}}'
ao engine tick --repo "$AO_REPO" --no-gh >/dev/null 2>&1
check_eq "tick recovers unnamed agy orchestrator when panes/<pane>.orch names graph" "graph" "$(jq -r '.agents.orch.name // "none"' "$AO_TMP/state.json")"
aost "$(jq -cn --arg s "$AO_EMPTY" '{agents:{orch:{name:null,agent:"agy",agent_status:"idle",pane_id:"w8:pJA","tab_id":"w8:t11","workspace_id":"w8",screen:$s}}}')"
out="$(ao notify prompt --session graph --id 1 --index 0 2>&1)"; rc=$?
check_rc "notify prompt recovers graph despite stale graph-2 pane" 0 "$rc"
check_eq "notify prompt restored graph name despite stale graph-2 pane" "graph" "$(jq -r '.agents.orch.name // "none"' "$AO_TMP/state.json")"
aost '{"agents":{"orch":{"name":null,"agent":"agy","agent_status":"idle","pane_id":"w8:pJA","tab_id":"w8:t11","workspace_id":"w8"}}}'
out="$(printf '9090\n' | (cd "$AO_REPO" && GRAPH_LANE=a GRAPH_REPO="$AO_REPO" XDG_CONFIG_HOME="$AO_TMP/config" XDG_STATE_HOME="$AO_TMP/state" PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$AO_TMP" NO_COLOR=1 bash "$PLUGIN/scripts/popup.sh" answer 2>&1))"
check "popup answer delivers to graph despite stale graph-2 pane" "Sent to graph." "$out"
check_eq "popup answer restored graph name despite stale graph-2 pane" "graph" "$(jq -r '.agents.orch.name // "none"' "$AO_TMP/state.json")"
# safety: stale graph-2 cannot claim w8:pJA when panes/w8_pJA.orch says graph
ao session add --session graph-2 --list needs --person access --text "Stale" --prompt "/status" >/dev/null
aost "$(jq -cn --arg s "$AO_EMPTY" '{agents:{orch:{name:null,agent:"agy",agent_status:"idle",pane_id:"w8:pJA",tab_id:"w8:t11",workspace_id:"w8",screen:$s}}}')"
out="$(ao notify prompt --session graph-2 --id 1 --index 0 2>&1)"; rc=$?
check_rc "stale graph-2 is refused when panes/<pane>.orch names graph" 1 "$rc"
check_eq "stale graph-2 leaves unnamed pane untouched" "none" "$(jq -r '.agents.orch.name // "none"' "$AO_TMP/state.json")"

rm -rf "${AO_TMP:?}"
unset -f ao aost aobox aopanel
unset AO_TMP AO_REPO AO_RULE AO_EMPTY AO_DRAFT AO_SUB AO_TASK AO_FOOT
