#!/usr/bin/env bash
# section-events-prompt.sh -- sourced by run-tests.sh; do not run standalone.
# A prompt click never leaves the watcher stuck: a waiting click expires, the "inserted" mark
# ends, and the push removes the plugin's own unsent text (src/events.sh).
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

P_TMP="$(mktemp -d)"
P_CLOCK=1000000
pg() { local s="$1"; shift; (cd "$P_TMP" && env -u HERDR_PANE_ID -u HERDR_TAB_ID -u HERDR_WORKSPACE_ID -u HERDR_PLUGIN_ID PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$P_TMP" HERDR_ENV=1 NO_COLOR=1 HERDR_GRAPH_KEY_WAIT=0 HERDR_GRAPH_CLOCK="$P_CLOCK" XDG_CONFIG_HOME="$P_TMP/config" bash "$PLUGIN/scripts/$s.sh" "$@"); }
P_EMPTY=$'› \n\n  100% context left'
P_OURS=$'› /reload-plugins\n\n  100% context left'
P_EDITED=$'› /reload-plugins and my own words\n\n  100% context left'
P_MORE=$'› /reload-plugins\n  my second line'
pstate() { # status [screen] [pane]
    jq -cn --arg s "$1" --arg scr "${2:-$P_EMPTY}" --arg p "${3:-w1:p1}" --arg after "$P_EMPTY" \
        '{agents: {graph: {name: "graph", pane_id: $p, agent: "codex", agent_status: $s, screen: $scr, cleared: $after}}}' >"$P_TMP/state.json"
    : >"$P_TMP/calls.log"
}
pfile="$XDG_STATE_HOME/herdr-graph/sessions/graph.prompt.json"
pmark() { if [ -f "$pfile" ]; then jq -r .state "$pfile"; else echo none; fi; }
ptyped() { jq -r '[.sent // [] | .[] | select(.text)] | length' "$P_TMP/state.json"; }
pcalls() { cat "$P_TMP/calls.log"; }

pstate idle
pg session set --key pane --value w1:p1 >/dev/null
pg session add --list needs --person access --text "Reload" --prompt "/reload-plugins" >/dev/null

echo "== prompt: each outcome of [send] says why and what next =="
pstate working
out="$(pg notify prompt --session graph --id 1 --index 0 2>&1)"
check "a busy orchestrator: the prompt goes to it as a queued message, and says so" "sent: queued for the busy orchestrator" "$out"
check "queued with herdr agent prompt, never typed in its box" "/reload-plugins|0" "$(jq -r '.agents.graph.last_prompt // ""' "$P_TMP/state.json")|$(ptyped)"
check "no waiting mark is left" "none" "$(pmark)"
pg session afk on >/dev/null 2>&1
pstate working
out="$(pg notify prompt --session graph --id 1 --index 0 2>&1)"
check "under AFK too: a queued message submits itself, nobody must press Enter" "sent: queued for the busy orchestrator" "$out"
check "under AFK no mark is left" "none" "$(pmark)"
pg session afk off >/dev/null 2>&1

# a waiting mark from an older version: the poll still ends it
pwait() { jq -cn --argjson c "$P_CLOCK" '{id: 1, n: 0, text: "/reload-plugins", state: "waiting", since: $c}' >"$pfile"; }
echo "== prompt: a waiting click expires =="
pstate idle
pwait
out="$(pg notify prompt --session graph --id 1 --index 0 2>&1)"
check "a click on a waiting mark cancels it, with the cause and the next step" "cancelled: [send] pressed again while waiting; press [send] to queue it again" "$out"
check "the cancel removes the mark" "none" "$(pmark)"
pstate blocked
pwait
P_CLOCK=1000059
pg notify prompt --session graph --retry >/dev/null 2>&1
check "under 60 s it still waits" "waiting" "$(pmark)"
P_CLOCK=1000061
pstate idle
out="$(pg notify prompt --session graph --retry 2>&1)"
check "after 60 s it is dropped, and said" "not sent: orchestrator busy for over 60 s; press [send] again" "$out"
check "nothing is typed" "0" "$(ptyped)"
check "the mark is gone" "none" "$(pmark)"
P_CLOCK=1000000

echo "== prompt: a waiting click is never typed under AFK =="
pwait
pg session afk on >/dev/null 2>&1
pstate idle
out="$(pg notify prompt --session graph --retry 2>&1)"
check "AFK drops it, and says why" "not sent: AFK turned on while it waited; press [send] again" "$out"
check "under AFK nothing is typed" "0" "$(ptyped)"
check "no mark stays" "none" "$(pmark)"
pg session afk off >/dev/null 2>&1

echo "== prompt: the inserted mark ends =="
pinsert() { pstate idle; pg notify prompt --session graph --id 1 --index 0 >/dev/null 2>&1; }
pinsert
check "a click on an idle orchestrator is inserted" "inserted" "$(pmark)"
# gone: no agent at all (since #836 the one agent with its name in another pane is the orchestrator, moved)
pstate idle "$P_OURS"; printf '{"agents":{}}' >"$P_TMP/state.json"
pg notify prompt --session graph --retry >/dev/null 2>&1
check_rc "the orchestrator gone: the mark changed" 0 $?
check "and is dropped" "none" "$(pmark)"
pinsert
pstate idle "$P_OURS"
P_CLOCK=$((P_CLOCK + 599))
pg notify prompt --session graph --retry >/dev/null 2>&1
check "under 10 minutes it stays" "inserted" "$(pmark)"
P_CLOCK=$((P_CLOCK + 2))
out="$(pg notify prompt --session graph --retry 2>&1)"
check "after 10 minutes it is dropped" "none" "$(pmark)"
check "its unsent text is cleared" "pane send-keys w1:p1 ctrl+e ctrl+u" "$(pcalls)"
check "and said" "removed the unsent prompt" "$out"
pinsert
pstate idle "$P_EDITED"
P_CLOCK=$((P_CLOCK + 601))
pg notify prompt --session graph --retry >/dev/null 2>&1
check "an edited box loses the mark" "none" "$(pmark)"
check_absent "but keeps the user's text" "send-keys" "$(pcalls)"

echo "== prompt: its unsent text never blocks the push =="
P_REPO="$P_TMP/repo"
git init -q -b main "$P_REPO" && git -C "$P_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
pg session set --key orchestrator --value graph >/dev/null
pg lane new --repo "$P_REPO" --lane pl --pattern investigate --idea y --owner graph >/dev/null
pevent() { rm -f "$XDG_STATE_HOME/herdr-graph/sessions/graph.events.json"; pg notify gate --repo "$P_REPO" --lane pl --node investigate >/dev/null 2>&1; }
ppush() { (export HERDR_GRAPH_NO_SIGNAL=1; pevent); pg notify push --session graph >/dev/null 2>&1; }
pinsert
pstate idle "$P_OURS"
ppush
check_absent "a fresh insert is left for the user" "send-keys" "$(pcalls)"
check_absent "and nothing is pushed onto it" "agent prompt" "$(pcalls)"
P_CLOCK=$((P_CLOCK + 61))
pstate idle "$P_OURS"
ppush
check "after 60 s the push clears it" "pane send-keys w1:p1 ctrl+e ctrl+u" "$(pcalls)"
check "and delivers the event" "agent prompt graph graph: pl/investigate gate-" "$(pcalls)"
check "the mark leaves with it" "none" "$(pmark)"
for screen in "$P_EDITED" "$P_MORE"; do
    pinsert
    P_CLOCK=$((P_CLOCK + 61))
    pstate idle "$screen"
    ppush
    check_absent "a box with the user's words is never cleared" "send-keys" "$(pcalls)"
    check_absent "nor pushed onto" "agent prompt" "$(pcalls)"
done

rm -rf "$P_TMP"
