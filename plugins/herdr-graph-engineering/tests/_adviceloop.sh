#!/usr/bin/env bash
# _adviceloop.sh -- the lanes of section-adviceloop.sh and section-advicenotes.sh (sourced by them; do not run
# standalone): one implementer, one reviewer whose changes verdict sends the work back.

# shellcheck source=plugins/herdr-graph-engineering/tests/_noqueue.sh
. "$HERE/_noqueue.sh"
printf '%s\n' 'when: "x"' 'nodes:' '  impl: {agent: implementer, access: write, brief: "{idea}"}' '  review: {agent: reviewer, access: read, brief: "{idea}", needs: [impl], retry: {to: impl, on: changes}}' 'done: [draft-pr]' >"$NE_TMP/rev.yaml"
AL_SAYS="review asked for changes, retry impl"
# alold LANE: the lane started 3 hours ago, past the working plus the reviewing limit
alold() { AT="$(jq -rn 'now - 10800 | floor | todate')" yq -i '.history[0] |= sub("^[^ ]+"; strenv(AT))' "$NF_D/$1.yaml"; }
alticks() { local i; for ((i = 0; i < $2; i++)); do netick "$1" >/dev/null; done; }
alnotes() { nel "$1" '[(.notes // [])[] | select(.text | test("^advice: retried")) | .text | sub(" in .*"; "")] | join(", ")'; }
alsize() { wc -c <"$NF_D/$1.yaml" | tr -d ' '; }
# alagain LANE: the implementer works again on what the review asked for (its agent works: no recovery, no start)
alagain() {
    local a="claude-$1-impl"
    jq --arg a "$a" '.agents[$a] = {name: $a, pane_id: ("p:" + $a), agent: "claude", agent_status: "working", state_change_seq: 3, screen: "x"}' "$NE_TMP/state.json" >"$NE_TMP/s" && mv "$NE_TMP/s" "$NE_TMP/state.json"
    HERDR_GRAPH_IN_TICK=1 nenode "$1" impl --status running --agent "$a"
}
# alpass LANE: the implementer ended its run, with no tick of its own
alpass() { HERDR_GRAPH_IN_TICK=1 nenode "$1" impl --status "done" --result pass; }
# alround LANE N: the reviewer asks for changes with its findings file N, and a tick records it
alround() { alpass "$1"; nfasks "$1" review "$2"; netick "$1"; }
alrounds() { nel "$1" '.history[]' | grep -cE "^[^ ]+ $AL_SAYS [0-9]+\$"; }
al_end() { unset -f alold alticks alnotes alsize alagain alpass alround alrounds al_end; ne_end; }
