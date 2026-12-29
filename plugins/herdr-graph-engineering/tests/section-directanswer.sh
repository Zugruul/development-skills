#!/usr/bin/env bash
# section-directanswer.sh -- sourced by run-tests.sh; do not run standalone.
# The user answers an agent in the agent's own tab: its recorded question and its live ask are closed
# (hook.sh prompt and ask-done, lane.sh tab-answer), with the user's words in the lane file. A message
# of the orchestrator or the engine, a draft in the input box and a later question close nothing.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

DA_TMP="$(cd "$(mktemp -d)" && pwd -P)"
DA_REPO="$DA_TMP/repo"
git init -q -b main "$DA_REPO" && git -C "$DA_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
DA_STATE_OLD="$XDG_STATE_HOME"; export XDG_STATE_HOME="$DA_TMP/state"
DA_DIR="$DA_REPO/.git/herdr-graph"
da() { local s="$1"; shift; (cd "$DA_TMP" && PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$DA_TMP" HERDR_ENV=1 HERDR_GRAPH_NO_SIGNAL=1 bash "$PLUGIN/scripts/$s.sh" "$@"); }
dahook() { local pane="$1" ev="$2"; printf '%s' "$3" | HERDR_PANE_ID="$pane" da hook "$ev"; }
daprompt() { dahook w1:p2 prompt "$(jq -cn --arg p "$1" '{prompt: $p}')"; }
daq() { yq -o=json '.' "$DA_DIR/d.yaml" | jq -r --argjson i "$1" ".questions[] | select(.id == \$i) | $2"; }
daask() { da lane ask --person access --repo "$DA_REPO" --lane d "$@" | sed -n 's/^QUESTION //p'; }
dastate() { # status seq [agent kind]
    jq -cn --arg s "$1" --argjson q "$2" --arg k "${3:-claude}" '{agents: {
        a: {name: "agent-d", pane_id: "w1:p2", agent: $k, agent_status: $s, state_change_seq: $q},
        o: {name: "graph", pane_id: "w1:p1", agent: "claude", agent_status: "idle", state_change_seq: 1}}}' >"$DA_TMP/state.json"
}
daevents() { jq -s --arg n "$1" '[.[].open[]? | select(.lane == "d" and .node == $n and (.reason | IN("question", "ask-user")))] | length' "$XDG_STATE_HOME"/herdr-graph/sessions/*.events.json; }
daview() { jq -r ".[] | select(.lane == \"d\") | $1" "$DA_DIR/view.json"; }
dastop() { dahook w1:p2 stop "$(jq -cn --arg m "$1" '{last_assistant_message: $m, background_tasks: []}')"; }
dastate idle 1
da session set --key pane --value w1:p1 >/dev/null
da session set --key orchestrator --value graph >/dev/null
da lane new --repo "$DA_REPO" --lane d --pattern pair --idea x --gate true --branch feat/d --owner graph >/dev/null
da lane node --repo "$DA_REPO" --lane d --node impl --status running --agent agent-d --output "$DA_TMP/out.md" >/dev/null
DA_RUN="$(da lane show --repo "$DA_REPO" --lane d --json | jq -r .nodes.impl.run)"

echo "== direct answer: a message in the agent's tab closes its question =="
q="$(daask --node impl --kind human --text "Which port?")"
other="$(daask --node tests --text "Which gate?")"
stuck="$(daask --kind stuck --text "stuck in working")"
check "the item is open" "OPEN" "$(da lane item --repo "$DA_REPO" --lane d --id "$q")"
dastate working 2
daprompt $'Port 8080,\nplease'
check "the question is answered, with the user's text" "answered in the agent's tab: Port 8080, please" "$(daq "$q" .answer)"
check "by the user" "user" "$(daq "$q" .answered_by)"
check "the item is stale" "STALE" "$(da lane item --repo "$DA_REPO" --lane d --id "$q")"
check "the node runs again" "running" "$(yq -r .nodes.impl.status "$DA_DIR/d.yaml")"
check_absent "the view shows it no more" "Which port?" "$(daview '.question')"
da notify reconcile >/dev/null 2>&1
check_eq "and no open event asks it again" "0" "$(daevents impl)"

echo "== direct answer: the other open questions of the lane stay =="
check "another node's question" "null" "$(daq "$other" .answer)"
check "the stuck question" "null" "$(daq "$stuck" .answer)"

echo "== direct answer: a message of the orchestrator or the engine is no answer =="
q="$(daask --node impl --text "Which host?")"
dastate idle 3
printf 'Do the next step.\n' >"$DA_TMP/brief.md"
da brief send --agent agent-d --file "$DA_TMP/brief.md" >/dev/null 2>&1
daprompt $'  <pasted_content id="1a2b">\nDo the next step.\n</pasted_content id="1a2b">'
check "a text brief.sh sent" "null" "$(daq "$q" .answer)"
dahook w1:p1 send '{"tool_name":"Bash","tool_input":{"command":"herdr agent prompt \"agent-d\" \"go on\" --wait --until working"}}'
daprompt "go on"
check "a direct herdr agent prompt of the orchestrator" "null" "$(daq "$q" .answer)"
dahook w1:p1 send '{"tool_name":"Bash","tool_input":{"command":"herdr agent send-keys agent-d 1 enter"}}'
dahook w1:p2 ask-done '{"tool_name":"AskUserQuestion","tool_response":{"answers":{"Which host?":"a"}}}'
check "a dialog the orchestrator answered with keys" "null" "$(daq "$q" .answer)"
daprompt "<task-notification> <task-id>b1</task-id>"
check "a notification of the client" "null" "$(daq "$q" .answer)"

echo "== direct answer: a draft in the input box is no answer =="
dastop "Which host?"
jq -c '.agents.a.screen = "⏺ Which host?\n\n──────────\n❯ use the second\n──────────"' "$DA_TMP/state.json" >"$DA_TMP/s.new" && mv "$DA_TMP/s.new" "$DA_TMP/state.json"
da engine tick --repo "$DA_REPO" --no-gh >/dev/null 2>&1
check "the question stays open" "null" "$(daq "$q" .answer)"
check "its item too" "OPEN" "$(da lane item --repo "$DA_REPO" --lane d --id "$q")"

echo "== direct answer: the dialog in the tab =="
dahook w1:p2 ask-done '{"tool_name":"AskUserQuestion","tool_response":{"answers":{}}}'
check "a dialog that ended with no answer closes nothing" "null" "$(daq "$q" .answer)"
dahook w1:p2 ask-done '{"tool_name":"AskUserQuestion","tool_response":{"answers":{"Which host?":"the second"}}}'
check "its answer closes the question" "answered in the agent's tab: the second" "$(daq "$q" .answer)"

echo "== direct answer: a question asked after the message stays =="
q="$(daask --node impl --text "And the path?")"
da lane tab-answer --repo "$DA_REPO" --lane d --node impl --until 2020-01-01T00:00:00Z --text "late" >/dev/null
check "the new question is open" "null" "$(daq "$q" .answer)"
check "and shows" "OPEN" "$(da lane item --repo "$DA_REPO" --lane d --id "$q")"
daprompt "token=abcdefgh12345"
check_absent "a secret is not kept" "abcdefgh" "$(cat "$DA_DIR/d.yaml")"
check "its question is answered all the same" "text not kept" "$(daq "$q" .answer)"

echo "== direct answer: a live ask goes, and the next one shows =="
dastate idle 5
jq -cn --arg r "$DA_RUN" '{node: "impl", run: $r, result: "question", ref: "Which color?", final: true}' >"$DA_TMP/out.md.result.json"
dastop "Which color?"
da drift --repo "$DA_REPO" >/dev/null 2>&1
check "the live ask shows" "Which color?" "$(daview '.asks[].text')"
da notify reconcile >/dev/null 2>&1
check_eq "and is an open event" "1" "$(daevents impl)"
daprompt "blue"
check "answered: it is gone from the view at once" "[]" "$(daview '.asks | tojson')"
da notify reconcile >/dev/null 2>&1
check_eq "and no open event asks it again" "0" "$(daevents impl)"
check "the lane file keeps the answer" "answered in the agent's tab: blue" "$(yq -r '.history[]' "$DA_DIR/d.yaml")"
dastate idle 7
dastop "Painted it."
da drift --repo "$DA_REPO" >/dev/null 2>&1
check "the old result file brings it back no more" "[]" "$(daview '.asks | tojson')"
dastop "Which size?"
da drift --repo "$DA_REPO" >/dev/null 2>&1
check "the agent's next ask is a new item" "Which size?" "$(daview '.asks[].text')"
daprompt "big"

echo "== direct answer: a client with no hooks, by its state =="
dastate idle 9 agy
q="$(daask --node impl --text "Which name?")"
da engine tick --repo "$DA_REPO" --no-gh >/dev/null 2>&1
check "still idle: open" "null" "$(daq "$q" .answer)"
dastate working 10 agy
da engine tick --repo "$DA_REPO" --no-gh >/dev/null 2>&1
check "working again: answered" "answered in the agent's tab" "$(daq "$q" .answer)"
dastate idle 11 agy
q="$(daask --node impl --text "Which year?")"
dahook w1:p1 send '{"tool_name":"Bash","tool_input":{"command":"herdr agent prompt agent-d \"go on\""}}'
dastate working 12 agy
da engine tick --repo "$DA_REPO" --no-gh >/dev/null 2>&1
check "working on a text of the orchestrator: open" "null" "$(daq "$q" .answer)"

stop_loops
rm -rf "${DA_TMP:?}"
export XDG_STATE_HOME="$DA_STATE_OLD"
unset -f da dahook daprompt daq daask dastate daview daevents dastop
