#!/usr/bin/env bash
# section-watch.sh -- sourced by run-tests.sh; do not run standalone.
# The event log and events.sh: every change of a session's events (opened, delivered, reminder,
# acked, closed) is one JSON line in <state>/herdr-graph/events.jsonl; events.sh log reads it,
# events.sh watch follows it, both with filters; events.sh hook runs a command for each event that
# matches, detached, with a timeout.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

W_TMP="$(mktemp -d)"
W_REPO="$W_TMP/repo"
git init -q -b main "$W_REPO" && git -C "$W_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
W_STATE_OLD="$XDG_STATE_HOME"; export XDG_STATE_HOME="$W_TMP/state"
W_CLOCK=2000000
ws() { local s="$1"; shift; (cd "$W_TMP" && PATH="$FIX/stub-herdr:$FIX/stub-gh:$PATH" HERDR_STUB_DIR="$W_TMP" GH_STUB_DIR="$W_TMP" HERDR_ENV=1 NO_COLOR=1 HERDR_GRAPH_CLOCK="$W_CLOCK" HERDR_GRAPH_NO_SIGNAL=1 HERDR_GRAPH_WATCH_POLL=0.2 bash "$PLUGIN/scripts/$s.sh" "$@"); }
wsm() { jq -c "$@" "$W_TMP/state.json" >"$W_TMP/state.new" && mv "$W_TMP/state.new" "$W_TMP/state.json"; }
W_LOG="$XDG_STATE_HOME/herdr-graph/events.jsonl"
jq -cn '{agents: {o: {name: "graph", pane_id: "w1:p1", agent: "claude", agent_status: "working", state_change_seq: 1}}}' >"$W_TMP/state.json"
: >"$W_TMP/calls.log"
ws session set --key pane --value w1:p1 >/dev/null
ws session set --key orchestrator --value graph >/dev/null
# shellcheck disable=SC2016
wagent() { wsm --arg l "$1" --arg s "$2" --arg t "$3" '.agents[$l] = {name: "claude-\($l)", pane_id: "w2-\($l):p1", agent: "claude", agent_status: $s, state_change_seq: ((.agents[$l].state_change_seq // 0) + 1), screen: $t}'; }
wlane() { # the new lane is the engine's own write: no tick before its node runs (no DO start event)
    HERDR_GRAPH_IN_TICK=1 ws lane new --repo "$W_REPO" --lane "$1" --pattern investigate --idea x --owner graph >/dev/null
    ws lane node --repo "$W_REPO" --lane "$1" --node investigate --status running --agent "claude-$1" >/dev/null; }
wat() { W_CLOCK="$1"; ws notify reconcile --session graph >/dev/null 2>&1; }

echo "== watch: every change of an event is one line in the log =="
wlane a
wagent a idle 'NODE investigate RESULT: pass abc1111'
wat 2000000
check "the log exists after an event" "yes" "$([ -s "$W_LOG" ] && echo yes)"
check "an opened line" '"kind":"opened"' "$(grep '"lane":"a"' "$W_LOG")"
out="$(ws events log)"
check "log prints it as a line" "graph opened a/investigate finished-pass abc1111" "$out"
check "with the time" "1970-01-24T03:33:20Z" "$out"
ws notify take --session graph >/dev/null 2>&1
check "take: a delivered line" "graph delivered a/investigate finished-pass" "$(ws events log)"
wat 2000400
check "a reminder line with its number" "graph reminder a/investigate finished-pass abc1111 (reminder 1)" "$(ws events log)"
ws notify ack --session graph --lane a --note "secret words of mine" >/dev/null 2>&1
check "ack: an acked line" "graph acked a/investigate finished-pass" "$(ws events log)"
check_absent "the ack note stays out of the log" "secret words" "$(cat "$W_LOG")"
wagent a idle 'NODE investigate RESULT: pass abc2222'
wat 2000500
out="$(ws events log --lane a)"
check "a new result: the old event closed" "graph closed a/investigate finished-pass abc1111" "$out"
check "and the new one opened" "graph opened a/investigate finished-pass abc2222" "$out"
check "every line is JSON with the fields" '["opened","graph","a","investigate","finished-pass"]' \
    "$(head -1 "$W_LOG" | jq -c '[.kind, .session, .lane, .node, .reason]')"

echo "== watch: log filters =="
out="$(ws events log --kind acked)"
check "--kind" "acked a/investigate" "$out"
check_absent "--kind leaves the rest out" "opened" "$out"
out="$(ws events log --kind opened,closed --lane a)"
check "a comma list is any of them" "closed a/investigate" "$out"
check "both kinds" "opened a/investigate" "$out"
check_absent "not the others" "delivered" "$out"
check "--reason and --node" "opened a/investigate" "$(ws events log --reason finished-pass --node investigate --session graph)"
check "--last" "1" "$(ws events log --last 1 | wc -l | tr -d ' ')"
check "--json prints the lines as they are" '"kind":"acked"' "$(ws events log --json --kind acked)"
ws events log --lane nosuch >/dev/null; rc=$?
check_rc "nothing matches: exit 1" 1 "$rc"
ws events log --bogus >/dev/null 2>&1; rc=$?
check_rc "an unknown flag: exit 2" 2 "$rc"
ws events >/dev/null 2>&1; rc=$?
check_rc "no command: exit 2" 2 "$rc"

echo "== watch: follow the log =="
ws events watch --lane a --timeout 1 >"$W_TMP/w0.out"; rc=$?
check_rc "past events are not replayed: timeout, exit 1" 1 "$rc"
check "and nothing printed" "" "$(cat "$W_TMP/w0.out")"
ws events watch --lane a --kind opened --from-start --count 2 --timeout 5 >"$W_TMP/w1.out"; rc=$?
check_rc "--from-start replays them; --count stops it" 0 "$rc"
check "the first" "opened a/investigate finished-pass abc1111" "$(cat "$W_TMP/w1.out")"
check "the second" "opened a/investigate finished-pass abc2222" "$(cat "$W_TMP/w1.out")"
check "exactly --count lines" "2" "$(wc -l <"$W_TMP/w1.out" | tr -d ' ')"
ws events watch --lane b --reason blocked --count 1 --timeout 20 >"$W_TMP/w2.out" &
wpid=$!
sleep 1
wlane b; wagent b blocked ''
wat 2000600
wait "$wpid"; rc=$?
check_rc "a new event that matches ends the watch" 0 "$rc"
check "and is printed" "graph opened b/investigate blocked" "$(cat "$W_TMP/w2.out")"
ws events watch --json --lane b --from-start --count 1 --timeout 5 >"$W_TMP/w3.out"
check "watch --json" '"lane":"b"' "$(cat "$W_TMP/w3.out")"

echo "== watch: the log is bounded =="
HERDR_GRAPH_EVENT_LOG_MAX=10 ws notify take --session graph >/dev/null 2>&1
check "a full log moves to events.jsonl.1" "yes" "$([ -s "$W_LOG.1" ] && echo yes)"
check "the new line starts a new log" "delivered b/investigate" "$(jq -r '"\(.kind) \(.lane)/\(.node)"' "$W_LOG")"
out="$(ws events log)"
check "log reads both, the old first" "opened a/investigate finished-pass abc1111" "$(head -1 <<<"$out")"
check "the newest last" "delivered b/investigate blocked" "$(tail -1 <<<"$out")"


echo "== watch: hooks run a command for each event that matches =="
# wait up to 10 s for a file to hold a text
wwait() { local i=0; while [ "$i" -lt 50 ]; do grep -qF -- "$2" "$1" 2>/dev/null && return 0; sleep 0.2; i=$((i + 1)); done; return 1; }
W_HOOKS="$XDG_STATE_HOME/herdr-graph/hooks"
out="$(ws events hook add --name rec --lane c --kind opened --command "cat >>'$W_TMP/rec.out'")"; rc=$?
check_rc "hook add" 0 "$rc"
check "says what it added" "HOOK rec" "$out"
ws events hook add --name env --lane c --command "printf '%s %s %s\n' \"\$HERDR_GRAPH_EVENT_KIND\" \"\$HERDR_GRAPH_EVENT_LANE\" \"\$HERDR_GRAPH_EVENT_REASON\" >>'$W_TMP/env.out'" >/dev/null
out="$(ws events hook list)"
check "list names it with its filters" "rec lane=c kind=opened" "$out"
check "and the other" "env lane=c" "$out"
wlane c; wagent c blocked ''
start="$(date +%s)"; wat 2000700
check "the hook gets the event's JSON line on stdin" '"lane":"c"' "$(wwait "$W_TMP/rec.out" '"lane":"c"'; cat "$W_TMP/rec.out" 2>/dev/null)"
check "and the event in its environment" "opened c blocked" "$(wwait "$W_TMP/env.out" 'opened c'; cat "$W_TMP/env.out" 2>/dev/null)"
check_absent "only the events that match" '"lane":"a"' "$(cat "$W_TMP/rec.out" 2>/dev/null)"
ws events hook add --name fails --lane c --kind delivered --command 'exit 3' >/dev/null
ws events hook add --name hangs --lane c --kind delivered --timeout 1 --command 'sleep 30' >/dev/null
start="$(date +%s)"
ws notify take --session graph >/dev/null 2>&1
check "a hanging hook never holds the engine" "yes" "$([ $(($(date +%s) - start)) -lt 5 ] && echo yes)"
W_HLOG="$XDG_STATE_HOME/herdr-graph/hooks.log"
check "a failed hook is logged with its exit code" "fails exit 3 delivered c/investigate blocked" "$(wwait "$W_HLOG" 'fails exit'; cat "$W_HLOG" 2>/dev/null)"
check "a hook past its timeout is stopped and logged" "hangs timeout 1s delivered c/investigate blocked" "$(wwait "$W_HLOG" 'hangs timeout'; cat "$W_HLOG" 2>/dev/null)"
check_absent "a hook that succeeds is not logged" " rec " "$(cat "$W_HLOG" 2>/dev/null)"
check "events.sh hook log prints it" "fails exit 3" "$(ws events hook log)"
out="$(ws events hook remove --name hangs)"; rc=$?
check_rc "hook remove" 0 "$rc"
check_absent "removed from the list" "hangs" "$(ws events hook list)"
ws events hook remove --name hangs >/dev/null 2>&1; rc=$?
check_rc "removing an unknown hook: exit 1" 1 "$rc"
ws events hook add --name 'bad name' --command true >/dev/null 2>&1; rc=$?
check_rc "a name with other characters: exit 2" 2 "$rc"
ws events hook add --name nocmd >/dev/null 2>&1; rc=$?
check_rc "no command: exit 2" 2 "$rc"
ws events hook add --name t --command true --timeout x >/dev/null 2>&1; rc=$?
check_rc "a timeout that is no number: exit 2" 2 "$rc"
check "no hook file of a refused add" "no" "$([ -e "$W_HOOKS/nocmd.json" ] && echo yes || echo no)"
unset -f wwait

rm -rf "$W_TMP"
export XDG_STATE_HOME="$W_STATE_OLD"
unset -f ws wsm wagent wlane wat
