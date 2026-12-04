#!/usr/bin/env bash
# section-monitor.sh -- sourced by run-tests.sh; do not run standalone.
# The shipped monitor lane type: the pattern passes check-pattern and is listed as a reading lane
# type; the role reports symptoms and never steers; a watching monitor lane gets no stuck ping or
# question and the view does not call it stopped; until conditions per target; findings raise once
# and clear; the watched set changes; monitor.sh check honours its time limit and never takes the
# tick lock; once every target met its until the engine asks for the final report, records it and
# the lane is DONE, never closed by itself.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

M_TMP="$(mktemp -d)"
M_REPO="$M_TMP/repo"
git init -q -b main "$M_REPO" && git -C "$M_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
M_DIR="$M_REPO/.git/herdr-graph"
M_BIN="$M_TMP/bin" && mkdir -p "$M_BIN"
for k in claude codex; do printf '#!/bin/sh\nexit 0\n' >"$M_BIN/$k"; chmod +x "$M_BIN/$k"; done
ms() { local s="$1"; shift; (cd "$M_REPO" && env -u HERDR_PANE_ID -u HERDR_TAB_ID -u HERDR_WORKSPACE_ID -u HERDR_GRAPH_IN_TICK XDG_CONFIG_HOME="$M_TMP/config" PATH="$FIX/stub-herdr:$M_BIN:$PATH" HERDR_STUB_DIR="$M_TMP" HERDR_STUB_KINDS="claude, codex" GRAPH_GH=/nonexistent NO_COLOR=1 HERDR_ENV=1 bash "$PLUGIN/scripts/$s.sh" "$@"); }
# the engine's own write: no tick runs before the test's own
mw() { (cd "$M_REPO" && HERDR_GRAPH_IN_TICK=1 bash "$PLUGIN/scripts/lane.sh" "$@" --repo "$M_REPO" >/dev/null 2>&1); }
ml() { yq -r "$2" "$M_DIR/$1.yaml"; }
mstub() { jq -c "$1" "$M_TMP/state.json" >"$M_TMP/s.json" && mv "$M_TMP/s.json" "$M_TMP/state.json"; }
mlane() { # lane pattern [input...]: a lane of the orchestrator graph whose checkout the engine owns
    local n="$1" p="$2"; shift 2
    ms lane new --repo "$M_REPO" --lane "$n" --pattern "$p" --idea "the $n thing" --gate true --branch "feat/$n" --owner graph "$@" >/dev/null 2>&1
    mkdir -p "$M_TMP/co-$n"
    mw own --lane "$n" --kind worktree --id x --workspace "w-$n" --path "$M_TMP/co-$n"
}
printf '{"agents": {"graph": {"name": "graph", "pane_id": "w1:p1", "agent": "claude", "agent_status": "working", "cwd": "/o"}}}' >"$M_TMP/state.json"
ms session set --key pane --value w1:p1 >/dev/null
ms session set --key orchestrator --value graph >/dev/null

echo "== monitor: the pattern, its lane type and its role =="
check "check-pattern passes" "PATTERN OK" "$(ms check-pattern --name monitor 2>&1)"
check "a reading lane type, listed after investigate" "monitor	monitor	plugin	Watch anything" "$(ms lane-types --recommend investigate --repo "$M_REPO" 2>&1)"
check_absent "never atomic for it" "atomic" "$(ms lane-types --recommend monitor --repo "$M_REPO" 2>&1 | head -2)"
M_ROLE="$(cat "$PLUGIN/roles/monitor.md")"
check "the role is read only" "Do not commit, push, merge, or post on GitHub" "$M_ROLE"
check "the role never steers" "Do not steer." "$M_ROLE"
check "the role reports symptoms with evidence and the suspected step" "the rule, script or role step you suspect failed" "$M_ROLE"
check "the role says who works now" "who works now (agent X, gate Y, or nobody)" "$M_ROLE"
check "the role never waits on the tick lock" "never \`status.sh\` without \`--cached\`" "$M_ROLE"
check "the role waits per client, never a foreground loop" "Never wait with a foreground sleep loop" "$M_ROLE"
check "the role names the Claude Code way" "Claude Code: the Monitor tool" "$M_ROLE"
check "the role sweeps outside the watch" "outside the watch" "$M_ROLE"
check "the router offers it" "watch, monitor or keep an eye on" "$(cat "$PLUGIN/references/router.md")"
check "the role never writes to NEEDS YOU" "never write to NEEDS YOU" "$M_ROLE"
check "the role reads only through monitor.sh probe" "Every read runs through \`monitor.sh probe\`" "$M_ROLE"
check "the role never works around a refusal" "Never work around a refusal" "$M_ROLE"
check "the role proposes actions with tiers" "--tier safe|user --confidence low|medium|high" "$M_ROLE"
check "the role reads the orchestrator's messages and tests the action" "test at this check whether the action worked" "$M_ROLE"
M_ORCH="$(cat "$PLUGIN/skills/orchestrate/SKILL.md")"
check "the orchestrator alone decides what reaches the user" "you alone decide whether it reaches the user" "$M_ORCH"
check "the orchestrator routes each finding" "monitor.sh finding route --monitor M --id F --to act|user|dismiss" "$M_ORCH"
check "the orchestrator acks what it did" "monitor.sh finding ack" "$M_ORCH"
check "under AFK a user-tier finding goes to NEEDS YOU" "Under AFK a user-tier finding goes to NEEDS YOU, never to a dialog" "$M_ORCH"
M_REF="$(cat "$PLUGIN/references/monitor.md")"
check "the reference states the guard" "Read only, enforced (the guard)" "$M_REF"
check "the reference states the approval rule" "monitor_allow" "$M_REF"
check "the reference states the probe parts" "**parse**" "$M_REF"

echo "== monitor: a watching monitor lane gets no stuck ping, no stuck question, and is not stopped =="
mlane w1 solo
mlane w2 solo
mlane mon monitor --input targets="w1, w2" --input until="w2=node impl passed"
ms engine start --repo "$M_REPO" --lane mon --node monitor >/dev/null 2>&1
M_AG="$(ml mon .nodes.monitor.agent)"
check "the monitor node runs with its agent" "running" "$(ml mon .nodes.monitor.status)"
# between checks Herdr shows the agent done, its screen holds no RESULT line
mstub ".agents[\"$M_AG\"].agent_status = \"done\" | .agents[\"$M_AG\"].state_change_seq += 1 | .agents[\"$M_AG\"].screen = \"Waiting 5 minutes for the next check.\""
ms drift --repo "$M_REPO" >/dev/null 2>&1
mw ask --lane mon --kind stuck --text "stuck in working 2 min: old"
mw answer --lane mon --text "it watches"
: >"$M_TMP/calls.log"
M_OUT="$(HERDR_GRAPH_STUCK="working=1" ms engine tick --repo "$M_REPO" --lane mon --wait 2>&1)"
sleep 2
M_OUT="$M_OUT$(HERDR_GRAPH_STUCK="working=1" ms engine tick --repo "$M_REPO" --lane mon --wait 2>&1)"
check_absent "no stuck DO line" "DO mon stuck" "$M_OUT"
check_absent "no push-your-commit ping" "push your finished commit" "$M_OUT"
check_absent "no nudge" "agent prompt $M_AG" "$(cat "$M_TMP/calls.log")"
check_rc "an answered question is not raised again: no open stuck question" 0 "$(ml mon '[.questions[] | select(.kind == "stuck" and .answer == null)] | length')"
check "the lane stays working" "working" "$(ml mon .state)"
M_VIEW="$(jq -c '.[] | select(.lane == "mon")' "$M_DIR/view.json")"
check_absent "the view does not call it stopped" "stopped without a RESULT line" "$(jq -r '.attention[]?' <<<"$M_VIEW")"
check "the view shows it watching its targets" "watching: w1, w2" "$(jq -r '.nodes[].progress' <<<"$M_VIEW")"
check "no view stuck" "" "$(jq -r '.stuck' <<<"$M_VIEW")"

echo "== monitor: the watched set changes =="
check "targets lists the current set" "lane w1" "$(ms monitor targets --repo "$M_REPO" --monitor mon 2>&1)"
check "targets --set replaces it" "TARGETS mon w1, w2, https://github.com/o/r/pull/7" "$(ms monitor targets --repo "$M_REPO" --monitor mon --set "w1, w2, https://github.com/o/r/pull/7" 2>&1)"
check "a pull request target" "pr https://github.com/o/r/pull/7" "$(ms monitor targets --repo "$M_REPO" --monitor mon 2>&1)"
check "the node brief shows the current set" "w1, w2, https://github.com/o/r/pull/7" "$(ml mon .graph.monitor.brief)"
check_rc "only a monitor lane has targets" 6 "$(ms lane set --repo "$M_REPO" --lane w1 --key targets --value x >/dev/null 2>&1; echo $?)"
ms monitor targets --repo "$M_REPO" --monitor mon --set "w1, w2" >/dev/null 2>&1

echo "== monitor: until conditions per target =="
M_OUT="$(ms monitor until --repo "$M_REPO" --monitor mon 2>&1)"; M_RC=$?
check_rc "not met yet: exit 1" 1 "$M_RC"
check "the default is merged-or-closed" "OPEN w1 merged-or-closed: state working" "$M_OUT"
check "a node condition" "OPEN w2 node impl passed" "$M_OUT"
mw node --lane w2 --node impl --status "done" --result pass
mw set --lane w1 --key pr --value https://github.com/o/r/pull/1
yq -i '.facts.pr = {"state": "MERGED", "number": 1, "url": "https://github.com/o/r/pull/1"}' "$M_DIR/w1.yaml"
M_OUT="$(ms monitor until --repo "$M_REPO" --monitor mon 2>&1)"; M_RC=$?
check "a merged pull request meets merged-or-closed" "MET w1 merged-or-closed" "$M_OUT"
check "a passed node meets its condition" "MET w2 node impl passed" "$M_OUT"
check_rc "every target met: exit 0" 0 "$M_RC"
ms lane new --repo "$M_REPO" --lane mon2 --pattern monitor --idea x --owner graph --input targets="cmd: echo deploy ok" --input until="time 2000-01-01T00:00:00Z" >/dev/null
check "a time condition in the past is met" "MET echo deploy ok time 2000-01-01T00:00:00Z" "$(ms monitor until --repo "$M_REPO" --monitor mon2 2>&1)"
ms lane new --repo "$M_REPO" --lane mon3 --pattern monitor --idea x --owner graph --input targets="w1" --input until="closed" >/dev/null
check "closed is not merged" "OPEN w1 closed" "$(ms monitor until --repo "$M_REPO" --monitor mon3 2>&1)"

echo "== monitor: a finding is an event for the orchestrator, never a NEEDS YOU question =="
mf_raise() { ms monitor finding raise --repo "$M_REPO" --monitor mon --id "$1" --symptom "w1 waits" --evidence "history line 4" --action "retry impl" --tier "$2" --confidence high --undo "none" 2>&1; }
check_rc "a finding needs its proposed action, tier, confidence and undo" 2 "$(ms monitor finding raise --repo "$M_REPO" --monitor mon --id F1 --text "w1 waits" >/dev/null 2>&1; echo $?)"
check_rc "a tier is safe or user" 2 "$(ms monitor finding raise --repo "$M_REPO" --monitor mon --id F1 --symptom a --evidence b --action c --tier maybe --confidence high --undo none >/dev/null 2>&1; echo $?)"
M_OUT="$(mf_raise F1 safe)"
check "raised as an event" "RAISED F1 round 1: event monitor-finding" "$M_OUT"
check_rc "no NEEDS YOU question from the monitor" 0 "$(ml mon '[(.questions // [])[] | select(.kind == "finding")] | length')"
M_EV="$(ms notify list --session graph 2>&1)"
check "the event wakes the orchestrator: lane, reason, finding id" "mon/- monitor-finding F1" "$M_EV"
check "its message carries the id, never the monitor's text" "monitor-finding F1" "$(ms notify take --session graph 2>&1)"
check_absent "no text of the monitor in the message" "w1 waits" "$(ms notify list --session graph 2>&1)"
check "a second raise waits for the route" "ALREADY F1 round 1" "$(mf_raise F1 safe)"
M_SF="$M_DIR/mon-status.json"
check "the status file holds the finding" "open safe high retry impl" "$(jq -r '.findings.F1 | "\(.state) \(.tier) \(.confidence) \(.action)"' "$M_SF")"
M_FF="$M_DIR/reports/mon-findings.md"
check "the findings file holds it" "RAISED F1 round 1" "$(cat "$M_FF")"
check "secrets are masked in a finding" "password=***" "$(ms monitor finding raise --repo "$M_REPO" --monitor mon --id F9 --symptom "login fails" --evidence "password=hunter2xyz" --action none --tier safe --confidence low --undo none >/dev/null 2>&1; jq -r '.findings.F9.evidence' "$M_SF")"
ms monitor finding clear --repo "$M_REPO" --monitor mon --id F9 --reason "test" >/dev/null 2>&1

echo "== monitor: the orchestrator routes each finding: dismiss, user, act =="
check_rc "a route needs a note" 2 "$(ms monitor finding route --repo "$M_REPO" --monitor mon --id F1 --to dismiss >/dev/null 2>&1; echo $?)"
check "dismissed with a note" "ROUTED F1 to dismiss" "$(ms monitor finding route --repo "$M_REPO" --monitor mon --id F1 --to dismiss --note "w1 waits for its gate: normal" 2>&1)"
check "the event is handled" "acknowledged" "$(ms notify list --session graph 2>&1 | grep 'monitor-finding F1')"
check "the monitor reads the route at its next check" "ROUTE F1 dismiss" "$(ms monitor check --repo "$M_REPO" --monitor mon --limit 20 2>&1)"
check "read once" "NO MESSAGES" "$(ms monitor inbox --repo "$M_REPO" --monitor mon 2>&1)"
M_OUT="$(mf_raise F1 safe)"
check "raised again: a new round" "RERAISED F1 round 2" "$M_OUT"
check "a new event for the new round" "monitor-finding F1" "$(ms notify list --session graph 2>&1 | grep -v acknowledged)"
M_OUT="$(ms monitor finding route --repo "$M_REPO" --monitor mon --id F1 --to user --note "w1 waits on its gate for 2 hours; I recommend a rerun" 2>&1)"
check "routed to the user: a NEEDS YOU question" "ROUTED F1 to user: question" "$M_OUT"
check "in the orchestrator's words, with the finding" "I recommend a rerun" "$(ml mon '.questions[] | select(.kind == "finding") | .text')"
check "with the monitor's proposal" "proposed: retry impl (tier safe, confidence high)" "$(ml mon '.questions[] | select(.kind == "finding") | .text')"
check "its source names the round" "F1-r2" "$(ml mon '.questions[] | select(.kind == "finding") | .source')"
M_OUT="$(mf_raise F2 user)"
check_rc "a user-tier finding is never acted on" 6 "$(ms monitor finding route --repo "$M_REPO" --monitor mon --id F2 --to act --note "retry" >/dev/null 2>&1; echo $?)"
mf_raise F3 safe >/dev/null
check "act with AFK off: recorded" "ROUTED F3 to act (AFK off" "$(ms monitor finding route --repo "$M_REPO" --monitor mon --id F3 --to act --note "I retried impl" 2>&1)"
ms session afk on --tiers 1 >/dev/null 2>&1
mf_raise F4 safe >/dev/null
check_rc "under AFK an action needs its decide.sh class" 2 "$(ms monitor finding route --repo "$M_REPO" --monitor mon --id F4 --to act --note "retry" >/dev/null 2>&1; echo $?)"
check "under AFK it is recorded with decide.sh" "ROUTED F4 to act: decision" "$(ms monitor finding route --repo "$M_REPO" --monitor mon --id F4 --to act --class retry --note "retry impl" 2>&1)"
check "the decision names the finding" "finding F4: retry impl" "$(ms decide list 2>&1)"
check "under AFK a user-tier finding goes to NEEDS YOU" "ROUTED F2 to user: question" "$(ms monitor finding route --repo "$M_REPO" --monitor mon --id F2 --to user --note "needs your call" 2>&1)"
ms session afk off >/dev/null 2>&1

echo "== monitor: ack and tell from the orchestrator; the monitor clears or raises again =="
check "ack" "ACKED F3" "$(ms monitor finding ack --repo "$M_REPO" --monitor mon --id F3 --did "retried impl at 10:02" 2>&1)"
ms monitor tell --repo "$M_REPO" --monitor mon --text "also watch lane w3" >/dev/null 2>&1
M_OUT="$(ms monitor inbox --repo "$M_REPO" --monitor mon 2>&1)"
check "the ack reaches the monitor" "ACK F3" "$M_OUT"
check "the tell reaches the monitor" "TELL" "$M_OUT"
check "the tell text" "also watch lane w3" "$M_OUT"
check "cleared after the action worked" "CLEARED F3" "$(ms monitor finding clear --repo "$M_REPO" --monitor mon --id F3 --reason "impl passed" 2>&1)"
check_rc "a cleared finding cannot be cleared again" 6 "$(ms monitor finding clear --repo "$M_REPO" --monitor mon --id F3 --reason x >/dev/null 2>&1; echo $?)"
check "clearing withdraws its open question" "cleared by the monitor: w1 moved" "$(ms monitor finding clear --repo "$M_REPO" --monitor mon --id F1 --reason "w1 moved" >/dev/null 2>&1; ml mon '.questions[] | select(.source == "F1-r2") | .withdrawn_reason')"
check "the file holds each step" "CLEARED F3" "$(cat "$M_FF")"
check "the file holds the route" "ROUTED F1 round 2 to user" "$(cat "$M_FF")"
check "status shows each finding with its route" "user" "$(ms monitor status --repo "$M_REPO" --monitor mon 2>&1 | jq -r '.findings.F1.route')"
for q in $(ml mon '[(.questions // [])[] | select(.kind == "finding" and .answer == null) | .id] | .[]'); do mw withdraw --lane mon --id "$q" --reason "test end"; done
for i in F2 F4; do ms monitor finding clear --repo "$M_REPO" --monitor mon --id "$i" --reason "test end" >/dev/null 2>&1; done

echo "== monitor: the view and the panel read the status file =="
printf '{"monitor":"mon","probes":{"health":{"state":"ok","stage":"rollout"},"errors":{"state":"fail","stage":"app"}},"findings":{"F7":{"state":"open"}}}\n' >"$M_SF"
ms engine tick --repo "$M_REPO" --lane mon --wait >/dev/null 2>&1
M_VIEW="$(jq -c '.[] | select(.lane == "mon")' "$M_DIR/view.json")"
check "the view carries the monitor's status" "1" "$(jq -r '.monitor.fail' <<<"$M_VIEW")"
check "with its open findings" "1" "$(jq -r '.monitor.open_findings' <<<"$M_VIEW")"
check "the panel line shows it" "probes 1 ok, 1 fail · 1 open finding" "$(jq -r '.nodes[].progress' <<<"$M_VIEW")"
rm -f "$M_SF"

echo "== monitor: check honours its time limit and never takes the tick lock =="
M_OUT="$(ms monitor check --repo "$M_REPO" --lane w1 --pr https://github.com/o/r/pull/9 2>&1)"
check "a lane block" "== lane w1 ==" "$M_OUT"
check "who works now" "works now: agent claude-w1-impl (impl)" "$M_OUT"
check "the engine's why" "why: w1:" "$M_OUT"
check "a pull request block" "pr https://github.com/o/r/pull/9: no facts cached" "$M_OUT"
check "the monitor's own set" "== lane w2 ==" "$(ms monitor check --repo "$M_REPO" --monitor mon 2>&1)"
# a held tick lock (a live process owns it): check does not wait on it
sleep 300 &
M_HOLD=$!
mkdir -p "$M_DIR/.tick" && printf '%s\n' "$M_HOLD" >"$M_DIR/.tick/pid"
M_T0="$(date +%s)"
M_OUT="$(ms monitor check --repo "$M_REPO" --lane w1 --limit 20 2>&1)"; M_RC=$?
check_rc "it ends at once with a held tick lock" 0 "$M_RC"
check "it says the lock is held" "tick lock held by $M_HOLD" "$M_OUT"
check "the lock stays the holder's" "$M_HOLD" "$(cat "$M_DIR/.tick/pid")"
check_rc "it did not wait" 1 "$([ $(($(date +%s) - M_T0)) -lt 15 ] && echo 1 || echo 0)"
rm -rf "${M_DIR:?}/.tick"
kill "$M_HOLD" 2>/dev/null; wait "$M_HOLD" 2>/dev/null
# a cmd target passes the guard: the user approved this command
mkdir -p "$M_REPO/.herdr-graph" && printf 'monitor_allow:\n  - "sleep 30"\n' >"$M_REPO/.herdr-graph/settings.yaml"
M_T0="$(date +%s)"
M_OUT="$(ms monitor check --repo "$M_REPO" --cmd "sleep 30" --limit 2 2>&1)"; M_RC=$?
check_rc "a slow target: exit 124" 124 "$M_RC"
check "it says it stopped" "TIMEOUT: monitor.sh check stopped after 2s" "$M_OUT"
check_rc "at the limit" 1 "$([ $(($(date +%s) - M_T0)) -lt 10 ] && echo 1 || echo 0)"
check_rc "the slow command is stopped" 0 "$(pgrep -f '^sleep 30$' | wc -l | tr -d ' ')"
check "a cmd target never runs past the guard" "REFUSED rm -rf x" "$(ms monitor check --repo "$M_REPO" --cmd "rm -rf x" --limit 20 2>&1)"

echo "== monitor: sweep names lanes with symptoms outside the watch =="
jq -c '[.[] | if .lane == "mon3" then .attention += ["impl: claude-x stopped without a RESULT line"] else . end]' "$M_DIR/view.json" >"$M_TMP/v.json" && cp "$M_TMP/v.json" "$M_DIR/view.json"
M_OUT="$(ms monitor sweep --repo "$M_REPO" --monitor mon 2>&1)"
check "a lane outside the watch" "OUTSIDE mon3" "$M_OUT"
check_absent "not the watched ones" "OUTSIDE w1" "$M_OUT"

echo "== monitor: every target met its until: the final report, recorded, DONE, never closed =="
ms session autoclose on >/dev/null
: >"$M_TMP/calls.log"
ms engine tick --repo "$M_REPO" --lane mon --wait >/dev/null 2>&1
check "the engine asks the agent for the final report" "Write your final report to your output file now" "$(jq -r --arg a "$M_AG" '.agents[$a].last_prompt' "$M_TMP/state.json")"
check "noted once" "final report asked monitor run" "$(ml mon '.notes[].text')"
: >"$M_TMP/calls.log"
ms engine tick --repo "$M_REPO" --lane mon --wait >/dev/null 2>&1
check_absent "asked once per run" "agent prompt $M_AG" "$(cat "$M_TMP/calls.log")"
M_REP="$M_DIR/reports/mon-final.md"
printf '# Monitor\n\nw1 merged, w2 impl passed.\n' >"$M_REP"
ms report --repo "$M_REPO" --lane mon --node monitor --run "$(ml mon .nodes.monitor.run)" --result pass --ref "$M_REP" >/dev/null 2>&1
ms engine tick --repo "$M_REPO" --lane mon --wait >/dev/null 2>&1
check "the report is recorded" "done pass $M_REP" "$(ml mon '"\(.nodes.monitor.status) \(.nodes.monitor.result) \(.nodes.monitor.ref)"')"
check "the lane is DONE" "done" "$(ml mon .state)"
check "never closed under auto-close" "yes" "$([ -f "$M_DIR/mon.yaml" ] && echo yes)"
ms session autoclose off >/dev/null

rm -rf "${M_TMP:?}"
