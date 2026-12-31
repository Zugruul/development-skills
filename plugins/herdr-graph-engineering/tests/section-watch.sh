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
    with_live "$W_TMP" "claude-$1" ws lane node --repo "$W_REPO" --lane "$1" --node investigate --status running --agent "claude-$1" >/dev/null; }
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
# the event is written once the watch has taken its starting point (HERDR_GRAPH_EVENTS_WATCH_READY),
# not after a fixed time: a loaded host can start the watch later than that
wready() { local i=0; while [ ! -e "$1" ] && [ "$i" -lt 300 ]; do sleep 0.1; i=$((i + 1)); done; }
# the lane and its agent first (no event yet: reconcile logs it); 60 s is only the most the watch
# waits for the event (it ends at once with it): a loaded host can take 20 s for one reconcile
wlane b; wagent b blocked ''
HERDR_GRAPH_EVENTS_WATCH_READY="$W_TMP/ready-w2" ws events watch --lane b --reason blocked --count 1 --timeout 60 >"$W_TMP/w2.out" &
wpid=$!
wready "$W_TMP/ready-w2"
check "the watch says when it has taken its starting point" "ready" "$([ -e "$W_TMP/ready-w2" ] && echo ready || echo "not ready after 30 s")"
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

echo "== watch: rotation is one global step, and watch reads across it =="
# one opened line for a lane, written as a session writes it (src/events.sh event_log)
# shellcheck disable=SC1091,SC2034  # sourced at run time; src/events.sh reads HERE
elog() { (HERE="$PLUGIN/scripts"; . "$PLUGIN/scripts/src/common.sh"; . "$PLUGIN/scripts/src/events.sh"
    event_log graph '{}' "$(jq -cn --arg l "$1" '{open: {k: {lane: $l, node: "n", reason: "r"}}}')"); }
W_OLD1="$(cat "$W_LOG.1")"
# another session rotates now: its rotate lock is held by a live process
sleep 30 & W_HOLD=$!
mkdir "$W_LOG.rotate" && echo "$W_HOLD" >"$W_LOG.rotate/pid"
HERDR_GRAPH_EVENT_LOG_MAX=10 elog held
check_eq "while another session holds the rotate lock, the log is not moved again" "$W_OLD1" "$(cat "$W_LOG.1")"
check "and the line is still written" '"lane":"held"' "$(cat "$W_LOG")"
kill "$W_HOLD" 2>/dev/null; wait "$W_HOLD" 2>/dev/null
HERDR_GRAPH_EVENT_LOG_MAX=10 elog after
check "a lock of a dead process is stale: the next write rotates" '"lane":"held"' "$(cat "$W_LOG.1")"
check "and the lock is gone" "no" "$([ -d "$W_LOG.rotate" ] && echo yes || echo no)"
# two sessions see a full log at once: the other one rotates right after this one read the size;
# under the lock this one reads the size again and finds the log rotated already
W_FULL="$(cat "$W_LOG")"
# shellcheck disable=SC2016  # the function is written for BASH_ENV
printf 'wc() { local o; o="$(command wc "$@")"; [ -e "%s/raced" ] || { : >"%s/raced"; command mv -f "%s" "%s.1"; : >"%s"; }; printf "%%s\\n" "$o"; }\n' \
    "$W_TMP" "$W_TMP" "$W_LOG" "$W_LOG" "$W_LOG" >"$W_TMP/race.sh"
(export HERDR_GRAPH_EVENT_LOG_MAX=10 BASH_ENV="$W_TMP/race.sh" PLUGIN; bash -c "$(declare -f elog); elog second")
check_eq "a log the other session just rotated is not rotated a second time (its history kept)" "$W_FULL" "$(cat "$W_LOG.1")"
check "the second session's line starts the new log" '"lane":"second"' "$(cat "$W_LOG")"
rm -f "$W_TMP/race.sh"
# watch: lines written between a poll and a rotation are read from events.jsonl.1
W_X="$(jq -c '.lane = "rotx" | .kind = "opened"' <<<"$(tail -1 "$W_LOG.1")")"
printf '%s\n' "$W_X" >>"$W_LOG"
HERDR_GRAPH_EVENTS_WATCH_READY="$W_TMP/ready-wr" ws events watch --json --kind opened --count 2 --timeout 10 >"$W_TMP/wr.out" &
wpid=$!
wready "$W_TMP/ready-wr"
printf '%s\n' "$(jq -c '.lane = "rotx2"' <<<"$W_X")" >>"$W_LOG"
mv -f "$W_LOG" "$W_LOG.1"
printf '%s\n' '{"session":"graph","kind":"opened","lane":"roty"}' >"$W_LOG"
wait "$wpid"; rc=$?
check_rc "watch reads across a rotation" 0 "$rc"
check "the line written to the old log just before it moved" '"lane":"rotx2"' "$(cat "$W_TMP/wr.out")"
check "and the new log's line" '"lane":"roty"' "$(cat "$W_TMP/wr.out")"
check_absent "not the old log's lines read before" '"lane":"rotx",' "$(cat "$W_TMP/wr.out")"
unset -f elog


echo "== watch: hooks run a command for each event that matches =="
# wait up to 10 s for a file to hold a text
wwait() { local i=0; while [ "$i" -lt 50 ]; do grep -qF -- "$2" "$1" 2>/dev/null && return 0; sleep 0.2; i=$((i + 1)); done; return 1; }
W_HOOKS="$XDG_STATE_HOME/herdr-graph/hooks"
out="$(ws events hook add --name rec --lane c --kind opened --command "cat >>'$W_TMP/rec.out'")"; rc=$?
check_rc "hook add" 0 "$rc"
check "says what it added" "HOOK rec" "$out"
ws events hook add --name env --lane c --command "printf '%s %s %s\n' \"\$HERDR_GRAPH_EVENT_KIND\" \"\$HERDR_GRAPH_EVENT_LANE\" \"\$HERDR_GRAPH_EVENT_REASON\" >>'$W_TMP/env.out'" >/dev/null
ws events hook add --name scrub --lane zz --command "printf '%s %s %s\n' \"\${HERDR_GRAPH_EVENT-unset}\" \"\${HERDR_GRAPH_PANEL-unset}\" \"\${HERDR_GRAPH_IN_TICK-unset}\" >>'$W_TMP/scrub.out'" >/dev/null
out="$(ws events hook list)"
check "list names it with its filters" "rec lane=c kind=opened" "$out"
check "and the other" "env lane=c" "$out"
wlane c; wagent c blocked ''
start="$(date +%s)"; wat 2000700
check "the hook gets the event's JSON line on stdin" '"lane":"c"' "$(wwait "$W_TMP/rec.out" '"lane":"c"'; cat "$W_TMP/rec.out" 2>/dev/null)"
check "and the event in its environment" "opened c blocked" "$(wwait "$W_TMP/env.out" 'opened c'; cat "$W_TMP/env.out" 2>/dev/null)"
check_absent "only the events that match" '"lane":"a"' "$(cat "$W_TMP/rec.out" 2>/dev/null)"
# hook-run.sh started from a panel tick inside an engine tick: none of their marks reaches the command
(cd "$W_TMP" && HERDR_GRAPH_EVENT=1 HERDR_GRAPH_PANEL=1 HERDR_GRAPH_IN_TICK=1 bash "$PLUGIN/scripts/hook-run.sh" scrub '{"kind":"opened","lane":"zz"}')
check_eq "a hook runs without HERDR_GRAPH_EVENT, _PANEL and _IN_TICK, so its gh calls are not refused" "unset unset unset" "$(cat "$W_TMP/scrub.out" 2>/dev/null)"
ws events hook add --name fails --lane c --kind delivered --command 'exit 3' >/dev/null
ws events hook add --name hangs --lane c --kind delivered --timeout 1 --command 'sleep 30' >/dev/null
start="$(date +%s)"
ws notify take --session graph >/dev/null 2>&1
check "a hanging hook never holds the engine" "yes" "$([ $(($(date +%s) - start)) -lt 5 ] && echo yes)"
W_HLOG="$XDG_STATE_HOME/herdr-graph/hooks.log"
check "a failed hook is logged with its exit code" "fails exit 3 delivered c/investigate blocked" "$(wwait "$W_HLOG" 'fails exit'; cat "$W_HLOG" 2>/dev/null)"
check "a hook past its timeout is stopped and logged" "hangs timeout 1s delivered c/investigate blocked" "$(wwait "$W_HLOG" 'hangs timeout'; cat "$W_HLOG" 2>/dev/null)"
check_absent "a hook that succeeds is not logged" " rec " "$(cat "$W_HLOG" 2>/dev/null)"
# on a failure, the logged line (exit code or timeout) says why the hook failed
grep -F " rec " "$W_HLOG" 2>/dev/null | sed "s/^/     hooks.log: /"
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

echo "== watch: a state over 128 KiB (one argument's limit on Linux) still logs and is written =="
W_SDIR="$XDG_STATE_HOME/herdr-graph/sessions"
jq -cn '{open: {}, sent: ([range(300) | {key: "k\(.)", value: {key: "k\(.)", lane: "old", reason: "r", closed_at: 1, pad: ("x" * 600)}}] | from_entries)}' >"$W_SDIR/big.events.json"
check "the state is over 128 KiB" "yes" "$([ "$(wc -c <"$W_SDIR/big.events.json")" -gt 131072 ] && echo yes)"
# shellcheck disable=SC1091,SC2034  # sourced at run time; src/events.sh reads HERE
(HERE="$PLUGIN/scripts"; . "$PLUGIN/scripts/src/common.sh"; . "$PLUGIN/scripts/src/events.sh"
    state_change big '.open.kbig = {key: "kbig", lane: "big", node: "n", reason: "r"}')
check "the event is logged" '"lane":"big"' "$(grep '"session":"big"' "$W_LOG")"
check "and the state is written" "kbig" "$(jq -r '.open | keys[]' "$W_SDIR/big.events.json")"

echo "== watch: no log yet =="
W_EMPTY="$W_TMP/empty"
mkdir -p "$W_EMPTY"
XDG_STATE_HOME="$W_EMPTY" ws events watch --timeout 2 >/dev/null 2>"$W_TMP/nolog.err"; rc=$?
check_rc "watch with no log waits to its timeout: exit 1" 1 "$rc"
check_eq "and says once that no events are logged yet, with no shell error" "no events logged yet" "$(cat "$W_TMP/nolog.err")"
XDG_STATE_HOME="$W_EMPTY" ws events log >/dev/null 2>"$W_TMP/nolog.err"; rc=$?
check_rc "log with no log: exit 1" 1 "$rc"
check_eq "and says so" "no events logged yet" "$(cat "$W_TMP/nolog.err")"

rm -rf "$W_TMP"
export XDG_STATE_HOME="$W_STATE_OLD"
unset -f ws wsm wagent wlane wat wready
