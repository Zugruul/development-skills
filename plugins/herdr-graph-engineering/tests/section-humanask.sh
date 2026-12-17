#!/usr/bin/env bash
# section-humanask.sh -- sourced by run-tests.sh; do not run standalone.
# A step that waits for the user always shows under NEEDS YOU: the engine records the question of a
# ready human node, of a post step that AFK leaves to the user, of a failed gate with no retry edge and
# of a retry at its limit by itself, once for each run of the node. lane.sh ask replaces its text in place,
# and an acknowledged event hides no step that has no open question.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

HA_TMP="$(mktemp -d)"
HA_REPO="$HA_TMP/repo"
git init -q -b main "$HA_REPO" && git -C "$HA_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
HA_STATE_OLD="$XDG_STATE_HOME"; export XDG_STATE_HOME="$HA_TMP/state" XDG_CONFIG_HOME="$HA_TMP/config"
ha() { local s="$1"; shift; (cd "$HA_REPO" && PATH="$FIX/stub-herdr:$FIX/stub-gh:$PATH" HERDR_STUB_DIR="$HA_TMP" GH_STUB_DIR="$HA_TMP" HERDR_ENV=1 HERDR_PANE_ID=w1:p1 NO_COLOR=1 \
    HERDR_GRAPH_NO_SIGNAL=1 HERDR_GRAPH_REARM="${HA_REARM:-60}" bash "$PLUGIN/scripts/$s.sh" "$@" 2>&1); }
hatick() { ha engine tick --repo "$HA_REPO" --no-gh; }
hal() { ha lane show --repo "$HA_REPO" --lane "$1" --json | jq -r "$2"; }
hav() { ha status --json --repo "$HA_REPO" | jq -r --arg l "$1" ".[] | select(.lane == \$l) | $2"; }
hanode() { local l="$1" n="$2"; shift 2; ha lane node --repo "$HA_REPO" --lane "$l" --node "$n" "$@" >/dev/null; }
hapend() { ha notify list --session graph | grep -v acknowledged; }
printf '{}' >"$HA_TMP/gh.json"
printf '%s' '{"agents": {"o": {"name": "graph", "pane_id": "w1:p1", "agent": "claude", "agent_status": "idle"}}}' >"$HA_TMP/state.json"
ha session set --key pane --value w1:p1 >/dev/null
ha session set --key orchestrator --value graph >/dev/null
cat >"$HA_TMP/look.yaml" <<'YAML'
when: "x"
nodes:
  first: {agent: implementer, access: write, brief: "{idea}"}
  look: {human: "The list is ready: may the removal start?", needs: [first], retry: {to: first}}
  last: {agent: implementer, access: write, brief: "{idea}", needs: [look]}
done: [draft-pr]
YAML
cat >"$HA_TMP/gate.yaml" <<'YAML'
when: "x"
nodes:
  impl: {agent: implementer, access: write, brief: "{idea}"}
  tests: {gate: "{gate}", needs: [impl]}
done: [draft-pr, {gate: tests}]
YAML
sed 's/needs: \[impl\]}/needs: [impl], retry: {to: impl, max: 1}}/' "$HA_TMP/gate.yaml" >"$HA_TMP/max.yaml"
halane() { ha lane new --repo "$HA_REPO" --lane "$1" --pattern-file "$HA_TMP/$2.yaml" --idea x --gate false --owner graph >/dev/null; }

echo "== human ask: the engine records the question of a ready human node =="
halane lk look
hanode lk first --status "done" --result pass
out="$(hatick)"
check "the question is in the lane, with the pattern's text" "human look The list is ready: may the removal start?" "$(hal lk '(.questions // [])[0] | "\(.kind) \(.node) \(.text)"')"
check "the lane shows under NEEDS YOU, not working" "needs" "$(hav lk .section)"
check "engine.sh why says it waits for the user, and for what" "needs you: The list is ready: may the removal start?" "$(ha engine why --repo "$HA_REPO" --lane lk)"
check "the tick still names it for the orchestrator" "DO lk ask look: The list is ready: may the removal start?" "$out"
hatick >/dev/null; hatick >/dev/null
check "once: later ticks record no second question" "1" "$(hal lk '.questions | length')"
check "the event wakes the orchestrator" "lk/look do-ask" "$(hapend)"

echo "== human ask: lane.sh ask replaces the text of the engine's question =="
out="$(ha lane ask --repo "$HA_REPO" --lane lk --node look --kind human --title "Start removal" --text "Remove 3 old folders?" --option yes --option no)"
check "the same question id" "QUESTION 1" "$out"
check "its text, title and options are replaced, no second entry" '1 Remove 3 old folders? Start removal ["yes","no"]' "$(hal lk '"\(.questions | length) \(.questions[0].text) \(.questions[0].title) \(.questions[0].options | tojson)"')"
check "the line of the lane follows" "Remove 3 old folders?" "$(hal lk .question)"
ha lane asked --repo "$HA_REPO" --lane lk --id 1 >/dev/null
check_absent "once put to the user the tick says it no more" "DO lk ask" "$(hatick)"

echo "== human ask: an answer that nobody records is not asked again, and is not silent =="
ha lane answer --repo "$HA_REPO" --lane lk --id 1 --text yes >/dev/null
check_absent "right after the answer no event line" "DO lk ask-answered" "$(hatick)"
export HA_REARM=0
check "after the wait time the tick says it" "DO lk ask-answered look: question 1 has an answer" "$(hatick)"
check "and records no second question" "1" "$(hal lk '.questions | length')"
check "it is an event" "lk/look do-ask-answered" "$(hapend)"
ha notify ack --session graph --lane lk --reason do-ask-answered >/dev/null
check_absent "acknowledged" "do-ask-answered" "$(hapend)"
ha notify reconcile --session graph >/dev/null; hatick >/dev/null
check "the step still waits with no open question: the event comes again" "lk/look do-ask-answered" "$(hapend)"
unset HA_REARM
hanode lk look --status "done" --result changes
ha lane retry --repo "$HA_REPO" --lane lk --node look >/dev/null
hanode lk first --status "done" --result pass
hatick >/dev/null
check "a new run of the node is asked anew" "2 2" "$(hal lk '"\(.questions | length) \([.questions[] | select(.answer == null) | .id][0])"')"
hanode lk look --status "done" --result pass
check "the node recorded with no answer closes the engine's question" "0" "$(hal lk '[.questions[] | select(.answer == null)] | length')"

echo "== human ask: a question that is there already, and one that was dismissed =="
halane od look
hanode od first --status running
ha lane ask --repo "$HA_REPO" --lane od --node look --kind human --text "May I?" >/dev/null
hanode od first --status "done" --result pass
hatick >/dev/null
check "a lane with a question gets no second one" "1 May I?" "$(hal od '"\(.questions | length) \(.questions[0].text)"')"
ha lane withdraw --repo "$HA_REPO" --lane od --id 1 --reason "dismissed by the user in the panel" >/dev/null
hatick >/dev/null
check "dismissed, and the step still waits: it is under NEEDS YOU again" "needs" "$(hav od .section)"

ha engine pause --repo "$HA_REPO" --lane od --text "later" >/dev/null; hatick >/dev/null
check "a lane the user pauses shows as paused" "paused" "$(hav od .section)"
ha engine resume --repo "$HA_REPO" --lane od >/dev/null; hatick >/dev/null
check "resumed, the step asks again" "needs" "$(hav od .section)"

echo "== human ask: a failed gate with no retry edge, and a retry at its limit =="
halane fg gate
hanode fg impl --status "done" --result pass
HERDR_GRAPH_IN_TICK=1 hanode fg tests --status failed --result fail --exit 1
check "the failed gate is named for the orchestrator" "DO fg ask tests" "$(hatick)"
check "and its question is recorded" "failed tests tests failed" "$(hal fg '(.questions // [])[0] | "\(.kind) \(.node) \(.text)"')"
check "under NEEDS YOU" "needs" "$(hav fg .section)"
ha engine pause --repo "$HA_REPO" --lane fg --text "later" >/dev/null
check "paused: the gate is a failed gate again, not one to run" "failed" "$(hal fg .nodes.tests.status)"
ha engine resume --repo "$HA_REPO" --lane fg >/dev/null; hatick >/dev/null
check "resumed: the question is there again" "needs" "$(hav fg .section)"
halane mx max
yq -i '.nodes.impl.retries = 1' "$HA_REPO/.git/herdr-graph/mx.yaml"
hanode mx impl --status "done" --result pass
HERDR_GRAPH_IN_TICK=1 hanode mx tests --status failed --result fail --exit 1
hatick >/dev/null
check "the retry limit is asked by the engine" "retry-limit tests" "$(hal mx '(.questions // [])[0] | "\(.kind) \(.node)"')"
check "under NEEDS YOU too" "needs" "$(hav mx .section)"

echo "== human ask: AFK decides as before =="
halane af look
ha session afk on >/dev/null; ha session automerge on >/dev/null
hanode af first --status "done" --result pass
check "a second opinion decides" "DO af second-opinion look" "$(hatick)"
check "no question is recorded" "0" "$(hal af '(.questions // []) | length')"
ha session afk off >/dev/null
hatick >/dev/null
check "AFK off: the waiting lane gets its question" "1" "$(hal af '(.questions // []) | length')"
ha session afk on >/dev/null
check "AFK on again: it decides the open question" "DO af second-opinion look" "$(hatick)"
ha session automerge off >/dev/null
check "AFK without auto-merge leaves the step to the user" "needs" "$(hav af .section)"
ha session afk off >/dev/null

export XDG_STATE_HOME="$HA_STATE_OLD"
rm -rf "${HA_TMP:?}"
unset out
