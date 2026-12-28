#!/usr/bin/env bash
# section-afkitemsmore.sh -- sourced by run-tests.sh; do not run standalone.
# The edges of an item that waits: no automatic close takes a question or a prepared terminal away unseen, an open item
# hides no agent that hangs, a step of the user keeps its window, and a question asked again with other options is one item.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

# shellcheck source=plugins/herdr-graph-engineering/tests/_noqueue.sh
. "$HERE/_noqueue.sh"
AM_D="$NE_REPO/.git/herdr-graph"
ne session afk on >/dev/null
export HERDR_GRAPH_IN_TICK=1

echo "== afk items: an automatic close takes no open item away =="
for l in quest term; do
    ne lane new --repo "$NE_REPO" --lane "$l" --pattern investigate --idea x --owner graph >/dev/null
    nenode "$l" investigate --status "done" --result pass
    yq -i '.state = "done" | .state_since = "2026-12-01T00:00:00Z"' "$AM_D/$l.yaml"
    ne session autoclose on --repo "$NE_REPO" --lane "$l" >/dev/null
done
ai_ask quest --person access --text "Sign in to the shop" >/dev/null
# the item of a prepared terminal that waits, as terminal.sh writes it
R="$NE_REPO" yq -i '.next_id = 7 | .needs = [{"id": 6, "at": "2026-12-01T00:00:00Z", "title": "Your turn: Trust it", "text": "x", "person": "access", "lane": "term", "repo": strenv(R), "terminal": 1}]' "$XDG_STATE_HOME/herdr-graph/sessions/graph.yaml"
check "a done lane with an open question: not closed" "waits under NEEDS YOU" "$(ne engine close --repo "$NE_REPO" --lane quest --no-gh)"
check_eq "and it shows under NEEDS YOU" "needs" "$(ai_view quest | jq -r .section)"
check "a done lane with a prepared terminal that waits: not closed" "waits under NEEDS YOU" "$(ne engine close --repo "$NE_REPO" --lane term --no-gh)"
check_eq "the terminal keeps its item" 1 "$(ne session show --json | jq '[.needs[] | select(.terminal != null)] | length')"

echo "== afk items: an open item hides no agent that hangs =="
printf '%s\n' 'when: "x"' 'nodes:' '  a: {agent: implementer, access: write, brief: "{idea}"}' '  b: {agent: reviewer, access: read, brief: "{idea}"}' 'done: [draft-pr]' >"$NE_TMP/two.yaml"
jq 'reduce ("ag-hangq", "ag-hangn") as $a (.; .agents[$a] = {name: $a, pane_id: ("p:" + $a), agent: "claude", agent_status: "idle", state_change_seq: 3, screen: ""})' "$NE_TMP/state.json" >"$NE_TMP/s" && mv "$NE_TMP/s" "$NE_TMP/state.json"
for l in hangq hangn; do
    nelane "$l" two
    nenode "$l" a --status running --agent "ag-$l"
done
ai_ask hangq --node b --person access --text "The code of the shop" >/dev/null
ne session add --list needs --person access --title Key --text x --lane hangn --repo "$NE_REPO" >/dev/null
unset HERDR_GRAPH_IN_TICK
for l in hangq hangn; do
    netick "$l" >/dev/null # its first tick writes the history
    yq -i '.state = "working" | .state_since = "2019-01-01T00:00:00Z" | .history = ["2019-01-01T00:00:00Z created", "2020-01-01T00:00:00Z note: stuck: recovery (ping)"]' "$AM_D/$l.yaml"
    check "$l: its other agent hangs, and the engine says so" "DO $l decide stuck" "$(netick "$l")"
done

export HERDR_GRAPH_IN_TICK=1

echo "== afk items: a step of the user keeps its window =="
printf '%s\n' 'when: "x"' 'nodes:' '  accept: {run: user, open: "https://example.org/accept", ask: "Accept the licence."}' 'done: [draft-pr]' >"$NE_TMP/step.yaml"
printf '#!/bin/sh\n:\n' >"$NE_TMP/opener" && chmod +x "$NE_TMP/opener"
export HERDR_GRAPH_OPENER="$NE_TMP/opener"
nelane step step; netick step >/dev/null
ne lane ask --repo "$NE_REPO" --lane step --node accept --kind human --person access --text "Accept it, please" >/dev/null
ai_old access late "accept: Accept the licence." >/dev/null
ne session afk off >/dev/null
check "its text was replaced under AFK: the window still opens" "(opened: https://example.org/accept)" "$(netick step)"
nelane late step; netick late >/dev/null
check_absent "a step that starts with AFK off: the old line of it goes" "late" "$(ne decide digest)"
unset HERDR_GRAPH_OPENER

echo "== afk items: what waits for the user reminds nobody =="
# two DO lines that were delivered an hour ago; the lane has no file, so no tick drops them
AM_EV="$XDG_STATE_HOME/herdr-graph/sessions/graph.events.json"
ai_events >/dev/null
jq -c --arg r "$NE_REPO" --argjson t "$(($(date +%s) - 3600))" 'reduce ("around", "no-post") as $w (.; "\($r)|old|do|\($w) look" as $k
    | .open[$k] = {key: $k, fp: $k, repo: $r, lane: "old", node: "look", reason: "do-\($w)", ref: "", run: "", rev: 0, do: true, report: true,
        deliver: true, first_seen: $t, delivered_at: $t, reminders: 0, due: false, notify_due: false, manual: false})' "$AM_EV" >"$NE_TMP/ev" && mv "$NE_TMP/ev" "$AM_EV"
ai_events >/dev/null
check_eq "another line reminds, the waiting item does not" "do-around 0 do-no-post 2" "$(jq -r '[.open[] | select(.lane == "old") | "\(.reason) \(.reminders)"] | sort | join(" ")' "$AM_EV")"

echo "== afk items: asked again with other options =="
nelane again look
ai_ask again --person limit --text "Go past the limit?" --option yes --option no >/dev/null
check "the same number" "QUESTION 1" "$(ai_ask again --person limit --text "Go past the limit?" --option now --option later)"
check_eq "one item, with the new options" '1 ["now","later"]' "$(ne lane show --repo "$NE_REPO" --lane again --json | jq -r '"\(.questions | length) \(.questions[0].options | tojson)"')"

echo "== afk items: a node that runs again asks the same question =="
ai_ask again --node look --person access --text "The code of the shop" >/dev/null
nenode again look --status running
check "the same number" "QUESTION 2" "$(ai_ask again --node look --person access --text "The code of the shop")"
check_eq "the node waits again" "blocked" "$(nel again .nodes.look.status)"
check_eq "and there is one item of it" 1 "$(nel again '[.questions[] | select(.node == "look")] | length')"

echo "== afk items: the same question at the same moment =="
nelane plain look; nelane marked look
ne lane mark --repo "$NE_REPO" --lane marked --tags phi --from test >/dev/null
for l in plain marked; do
    for n in 1 2 3; do ai_ask "$l" --person access --text "Sign in" >/dev/null & done
    ai_ask "$l" --person access --text "Something else" >/dev/null &
    wait
    check_eq "$l: three equal asks and another one at once are two items" "2 [1,2]" "$(nel "$l" '.questions | length') $(nel "$l" '[.questions[].id]' | yq -o json -I0 .)"
done

echo "== afk items: a need with no repository follows its lane too =="
ne session add --list needs --person access --title "No repo" --text x --lane again >/dev/null
ne lane rename --repo "$NE_REPO" --lane again --to renamed >/dev/null
check_eq "renamed" "renamed" "$(ne session show --json | jq -r '.needs[] | select(.title == "No repo") | .lane')"

unset HERDR_GRAPH_IN_TICK
ne_end
