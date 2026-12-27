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
# shellcheck disable=SC2016  # literal backticks of the role text
check "the role's check log line is a summary, never only see report" 'check <n>: <ok|warn|fail>, <the key numbers with their units>, <k> new findings`, then `; F<n> <symptom>`' "$M_ROLE"
# shellcheck disable=SC2016  # literal backticks of the role text
check "the role's check log line ends with its report path for the [report] button" '` · report: <the full path of {output_path}>`' "$M_ROLE"
M_ORCH="$(cat "$PLUGIN/skills/orchestrate/SKILL.md")"
check "the orchestrator alone decides what reaches the user" "you alone decide whether it reaches the user" "$M_ORCH"
check "the orchestrator routes each finding" "monitor.sh finding route --monitor M --id F --to act|user|dismiss" "$M_ORCH"
check "the orchestrator acks what it did" "monitor.sh finding ack" "$M_ORCH"
# shellcheck disable=SC2016  # literal backticks of the skill text
check "a finding for the user needs a reason" '`--to user` needs `--person REASON`' "$M_ORCH"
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
mw ask --person access --lane mon --kind stuck --text "stuck in working 2 min: old"
mw answer --lane mon --text "it watches"
: >"$M_TMP/calls.log"
M_OUT="$(HERDR_GRAPH_STUCK="working=1" ms engine tick --repo "$M_REPO" --lane mon --wait 2>&1)"
sleep 2
M_OUT="$M_OUT$(HERDR_GRAPH_STUCK="working=1" ms engine tick --repo "$M_REPO" --lane mon --wait 2>&1)"
check_absent "no stuck DO line" "DO mon stuck" "$M_OUT"
check_absent "no push-your-commit ping" "push your finished commit" "$M_OUT"
check_absent "no nudge" "agent prompt $M_AG" "$(cat "$M_TMP/calls.log")"
check_rc "an answered question is not raised again: no open stuck question" 0 "$(ml mon '[.questions[] | select(.kind == "stuck" and .answer == null)] | length')"
check "the lane stays monitoring" "monitoring" "$(ml mon .state)"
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
M_QT="$(ml mon '.questions[] | select(.kind == "finding") | .text')"
check "with the monitor's proposal, as the recommended first option" "1. fix it (recommended): retry impl" "$M_QT"
check_eq "the sections in order: what is wrong, why it matters, options, details, pointer" "Finding F1 needs|What is wrong: w1 waits|Why it matters:|What we can do|1. fix it|2. watch it longer|3. dismiss|Details:|- history line 4|- confidence high, tier safe, undo: none; note: w1 waits on its gate for 2 hours; I recommend a rerun|Full evidence: $M_FF (finding F1, round 2)." \
    "$(grep -E '^(Finding F1 needs|What is wrong|Why it matters|What we can do|[0-9]\. (fix it|watch it longer|dismiss)|Details:|- |Full evidence)' <<<"$M_QT" | sed -E 's/^(Finding F1 needs|Why it matters:|What we can do|1\. fix it|2\. watch it longer|3\. dismiss).*/\1/' | paste -sd'|' -)"
check_absent "no raw joined record in the question" "| evidence:" "$M_QT"
check "the options are answer choices too" '["fix it (recommended)","watch it longer","dismiss"]' "$(yq -o=json -I=0 '.questions[] | select(.kind == "finding") | .options' "$M_DIR/mon.yaml")"
ms monitor finding raise --repo "$M_REPO" --monitor mon --id F17 --symptom "the build waits" --evidence "$(printf 'p95 812 ms; loops 2; tick 9 s; rss 300 MB | %0300d' 0)" --action none --tier user --confidence medium --undo none >/dev/null 2>&1
ms monitor finding route --repo "$M_REPO" --monitor mon --id F17 --to user --note "your call" >/dev/null 2>&1
M_QT="$(ml mon '.questions[] | select(.source == "F17") | .text')"
check "no proposed action: the 2 default options" "1. start a fix lane: a lane finds and fixes the cause
2. dismiss: close the finding, nothing changes" "$M_QT"
check_eq "no proposed action: 2 answer choices" '["start a fix lane","dismiss"]' "$(yq -o=json -I=0 '.questions[] | select(.source == "F17") | .options' "$M_DIR/mon.yaml")"
check_eq "details: at most 2 evidence lines and the confidence line, then the pointer" "3" "$(sed -n '/^Details:/,/^Full evidence/p' <<<"$M_QT" | grep -c '^- ')"
check "details: the key numbers first" "- p95 812 ms" "$M_QT"
check_absent "a long evidence is not copied in full" "rss 300 MB" "$M_QT"
check "it points to the full evidence" "Full evidence: $M_FF (finding F17, round 1)." "$M_QT"
check "the full evidence stays in the finding record" "rss 300 MB" "$(jq -r '.findings.F17.evidence' "$M_SF")"
check "its source names the round" "F1-r2" "$(ml mon '.questions[] | select(.kind == "finding") | .source')"
M_OUT="$(mf_raise F2 user)"
check_rc "a user-tier finding is acted on only with a decide.sh class" 2 "$(ms monitor finding route --repo "$M_REPO" --monitor mon --id F2 --to act --note "retry" >/dev/null 2>&1; echo $?)"
mf_raise F3 safe >/dev/null
check "act with AFK off: recorded" "ROUTED F3 to act (AFK off" "$(ms monitor finding route --repo "$M_REPO" --monitor mon --id F3 --to act --note "I retried impl" 2>&1)"
ms session afk on >/dev/null 2>&1
mf_raise F4 safe >/dev/null
check_rc "under AFK an action needs its decide.sh class" 2 "$(ms monitor finding route --repo "$M_REPO" --monitor mon --id F4 --to act --note "retry" >/dev/null 2>&1; echo $?)"
check "under AFK it is recorded with decide.sh" "ROUTED F4 to act: decision" "$(ms monitor finding route --repo "$M_REPO" --monitor mon --id F4 --to act --class retry --note "retry impl" 2>&1)"
check "the decision names the finding" "finding F4: retry impl" "$(ms decide list 2>&1)"
check_rc "to the user with no reason: refused" 6 "$(ms monitor finding route --repo "$M_REPO" --monitor mon --id F2 --to user --note "needs your call" >/dev/null 2>&1; echo $?)"
check "with a reason, under AFK: one digest line" "ROUTED F2 to user: a digest line" "$(ms monitor finding route --repo "$M_REPO" --monitor mon --id F2 --to user --person access --note "needs your login" 2>&1)"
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
for i in F2 F4 F17; do ms monitor finding clear --repo "$M_REPO" --monitor mon --id "$i" --reason "test end" >/dev/null 2>&1; done

echo "== monitor: the view and the panel read the status file =="
printf '{"monitor":"mon","probes":{"health":{"state":"ok","stage":"rollout"},"errors":{"state":"fail","stage":"app"}},"findings":{"F7":{"state":"open"}}}\n' >"$M_SF"
printf -- '- %s RAISED F7 round 1: w1 waits\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" >>"$M_FF"
ms engine tick --repo "$M_REPO" --lane mon --wait >/dev/null 2>&1
M_VIEW="$(jq -c '.[] | select(.lane == "mon")' "$M_DIR/view.json")"
check "the view carries the monitor's status" "1" "$(jq -r '.monitor.fail' <<<"$M_VIEW")"
check "with its open findings" "1" "$(jq -r '.monitor.open_findings' <<<"$M_VIEW")"
check "the panel line shows it" "probes 1 ok, 1 fail · 1 open finding" "$(jq -r '.nodes[].progress' <<<"$M_VIEW")"
rm -f "$M_SF"; printf -- '- %s CLEARED F7: test end\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" >>"$M_FF"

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
# a cmd target passes the guard: the user approved this command. The sleep value is unique to this
# run (its pid in the fraction), so the count below sees no sleep of another gate or probe on the host
M_SLOW="sleep 30.0$$"
mkdir -p "$M_REPO/.herdr-graph" && printf 'monitor_allow:\n  - "%s"\n' "$M_SLOW" >"$M_REPO/.herdr-graph/settings.yaml"
M_T0="$(date +%s)"
M_OUT="$(ms monitor check --repo "$M_REPO" --cmd "$M_SLOW" --limit 2 2>&1)"; M_RC=$?
check_rc "a slow target: exit 124" 124 "$M_RC"
check "it says it stopped" "TIMEOUT: monitor.sh check stopped after 2s" "$M_OUT"
check_rc "at the limit" 1 "$([ $(($(date +%s) - M_T0)) -lt 10 ] && echo 1 || echo 0)"
check_rc "the slow command is stopped" 0 "$(pgrep -f "^$M_SLOW\$" | wc -l | tr -d ' ')"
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


echo "== monitoring: a monitor lane is MONITORING, never planning to merged, never merged =="
# mt: a lane.sh write as the engine makes it, with its output and exit code
mt() { (cd "$M_REPO" && HERDR_GRAPH_IN_TICK=1 bash "$PLUGIN/scripts/lane.sh" "$@" --repo "$M_REPO" 2>&1); }
mfix_done() { # lane: the lane DONE with its monitor node passed (a test fixture)
    yq -i '.state = "done" | .nodes.monitor.status = "done" | .nodes.monitor.result = "pass" | .nodes.monitor.run = (.nodes.monitor.run // "1-1") | .nodes.monitor.ref = "/r.md"' "$M_DIR/$1.yaml"
}
mlane mt1 solo
mlane mo monitor --input targets="mt1"
check "a new monitor lane is monitoring" "monitoring" "$(ml mo .state)"
for s in planning working reviewing landable merged; do
    check_rc "a monitor lane never moves to $s" 6 "$(mt transition --lane mo --to "$s" --reason x >/dev/null; echo $?)"
done
check "it moves to done by the table" "STATE mo monitoring -> done" "$(mt transition --lane mo --to "done" --reason x)"
check_rc "done -> monitoring is not a transition: only lane.sh restart makes it" 6 "$(mt transition --lane mo --to monitoring --reason x >/dev/null; echo $?)"
yq -i '.state = "working"' "$M_DIR/mo.yaml"
ms engine tick --repo "$M_REPO" --lane mo --wait >/dev/null 2>&1
check "an old working monitor lane moves to monitoring" "monitoring" "$(ml mo .state)"
yq -i '.pr = "https://github.com/o/r/pull/5" | .facts.pr = {"state": "MERGED", "number": 5, "url": "https://github.com/o/r/pull/5"}' "$M_DIR/mo.yaml"
M_OUT="$(ms engine tick --repo "$M_REPO" --lane mo --wait 2>&1)"
check "never merged: a merged pull request in its facts leaves it monitoring" "monitoring" "$(ml mo .state)"
check_absent "no merge-base line" "merge-base" "$M_OUT"
check_absent "no ready step" "done.sh ready" "$M_OUT"
check "the view shows it in the MONITORING group" "monitoring" "$(jq -r '.[] | select(.lane == "mo") | .section' "$M_DIR/view.json")"

echo "== monitoring: lane.sh transition checks the state again under the lock =="
M_YQ="$M_TMP/yqbin" && mkdir -p "$M_YQ"
M_REALYQ="$(command -v yq)"
cat >"$M_YQ/yq" <<EOF
#!/bin/sh
# the first read of .state while the flip mark exists: another writer moves the lane right after it
if [ "\$1" = -r ] && [ "\$2" = '.state // ""' ] && [ -f "$M_TMP/flip" ]; then
    "$M_REALYQ" "\$@"; rm -f "$M_TMP/flip"; "$M_REALYQ" -i '.state = "done"' "\$3"; exit 0
fi
exec "$M_REALYQ" "\$@"
EOF
chmod +x "$M_YQ/yq"
mlane mo2 monitor --input targets="mt1"
: >"$M_TMP/flip"
M_OUT="$(cd "$M_REPO" && PATH="$M_YQ:$PATH" HERDR_GRAPH_IN_TICK=1 bash "$PLUGIN/scripts/lane.sh" transition --lane mo2 --to "done" --reason x --repo "$M_REPO" 2>&1)"; M_RC=$?
check_rc "a move whose state changed before the lock is refused" 6 "$M_RC"
check "it names the change" "CHANGED: lane mo2 is done now, not monitoring" "$M_OUT"

# mraise MONITOR ID SYMPTOM [user]: a finding as the monitor raises it (an event); with user, the
# orchestrator routes it to the user: one NEEDS YOU question of kind finding
mraise() {
    ms monitor finding raise --repo "$M_REPO" --monitor "$1" --id "$2" --symptom "$3" --evidence "a check line" --action "none" --tier user --confidence high --undo "none" >/dev/null 2>&1
    [ "${4:-}" != user ] || ms monitor finding route --repo "$M_REPO" --monitor "$1" --id "$2" --to user --note "$3: your call" >/dev/null 2>&1
}
echo "== monitoring: STOP moves it to DONE with its final report; open questions stay =="
mlane mst monitor --input targets="mt1"
ms engine start --repo "$M_REPO" --lane mst --node monitor >/dev/null 2>&1
M_AG2="$(ml mst .nodes.monitor.agent)"
mraise mst F9 "mt1 waits" user
mw ask --person access --lane mst --kind stuck --text "stuck in monitoring 61 min: monitor monitor wrote no check line"
M_OUT="$(ms monitor stop --repo "$M_REPO" --monitor mst 2>&1)"
check "stop says what stays" "STOPPED mst (1 open questions stay under NEEDS YOU)" "$M_OUT"
check "the stop is the user's" "user" "$(ml mst .stop.by)"
check "the agent is asked for its final report" "The user stopped this monitor" "$(jq -r --arg a "$M_AG2" '.agents[$a].last_prompt' "$M_TMP/state.json")"
check "it watches until the report" "monitoring" "$(ml mst .state)"
M_REP2="$M_DIR/reports/mst-final.md"
printf '# Monitor\n\nstopped.\n' >"$M_REP2"
M_RUN2="$(ml mst .nodes.monitor.run)"
ms report --repo "$M_REPO" --lane mst --node monitor --run "$M_RUN2" --result pass --ref "$M_REP2" >/dev/null 2>&1
# the agent that reported is idle
mstub ".agents[\"$M_AG2\"].agent_status = \"idle\""
ms engine tick --repo "$M_REPO" --lane mst --wait >/dev/null 2>&1
check "STOP with an open user question: DONE" "done" "$(ml mst .state)"
check_rc "the finding question stays open" 1 "$(ml mst '[.questions[] | select(.kind == "finding" and .answer == null)] | length')"
check_rc "the stuck question is withdrawn" 0 "$(ml mst '[.questions[] | select(.kind == "stuck" and .answer == null)] | length')"
check "the lane shows under NEEDS YOU" "needs" "$(jq -r '.[] | select(.lane == "mst") | .section' "$M_DIR/view.json")"
check "it goes back to DONE once answered" "done" "$(jq -r '.[] | select(.lane == "mst") | .base_section' "$M_DIR/view.json")"
check_rc "a STOP on a DONE lane writes nothing" 6 "$(ms monitor stop --repo "$M_REPO" --monitor mst >/dev/null 2>&1; echo $?)"

echo "== monitoring: STOP with no live agent writes the final report itself =="
mlane mna monitor --input targets="mt1"
ms engine start --repo "$M_REPO" --lane mna --node monitor >/dev/null 2>&1
mstub "del(.agents[\"$(ml mna .nodes.monitor.agent)\"])"
M_OUT="$(ms monitor stop --repo "$M_REPO" --monitor mna 2>&1)"
check "stopped with no agent" "STOPPED mna" "$M_OUT"
ms engine tick --repo "$M_REPO" --lane mna --wait >/dev/null 2>&1
check "DONE" "done" "$(ml mna .state)"
check "the script wrote the report" "final report written by monitor.sh stop" "$(cat "$(ml mna .nodes.monitor.ref)")"

echo "== monitoring: the findings count reads the findings file =="
mraise mst F10 "second"
ms monitor finding clear --repo "$M_REPO" --monitor mst --id F10 --reason gone >/dev/null 2>&1
check_eq "RAISED minus CLEARED" "1" "$(ms monitor findings --repo "$M_REPO" --monitor mst --count 2>&1)"
check_eq "a monitor with no findings file" "0" "$(ms monitor findings --repo "$M_REPO" --monitor mna --count 2>&1)"
export HERDR_GRAPH_SESSION=monitor-findings-test
M_FF2="$M_DIR/reports/mst-findings.md"
mraise mst F11 "third"
check_eq "a new finding counts" "2" "$(ms monitor findings --repo "$M_REPO" --monitor mst --count 2>&1)"
ms monitor finding route --repo "$M_REPO" --monitor mst --id F11 --to dismiss --note "normal" >/dev/null 2>&1
check_eq "a route --to dismiss ends it" "1" "$(ms monitor findings --repo "$M_REPO" --monitor mst --count 2>&1)"
# an older monitor: the finding only in the findings file, ended by its lane question
printf -- '- %s RAISED F12 (question 1): old style\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" >>"$M_FF2"
check_eq "an older monitor's finding counts" "2" "$(ms monitor findings --repo "$M_REPO" --monitor mst --count 2>&1)"
mw ask --person access --lane mst --kind finding --source F12 --title "finding F12" --text "old style"
mw answer --lane mst --id "$(ml mst '[.questions[] | select(.source == "F12")][0].id')" --text "fixed"
check_eq "its answered lane question ends it" "1" "$(ms monitor findings --repo "$M_REPO" --monitor mst --count 2>&1)"
printf -- '- %s RAISED F13 (question 9): old style\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" >>"$M_FF2"
check "clear works for a finding only in the findings file" "CLEARED F13" "$(ms monitor finding clear --repo "$M_REPO" --monitor mst --id F13 --reason "fixed" 2>&1)"
check "and writes CLEARED there" "CLEARED F13: fixed" "$(cat "$M_FF2")"
check_eq "the count drops" "1" "$(ms monitor findings --repo "$M_REPO" --monitor mst --count 2>&1)"
check_rc "a finding never raised is still NOT OPEN" 6 "$(ms monitor finding clear --repo "$M_REPO" --monitor mst --id F99 --reason x >/dev/null 2>&1; echo $?)"
unset HERDR_GRAPH_SESSION

echo "== monitoring: restart moves DONE back to MONITORING, in one locked update =="
check_rc "restart only from DONE" 6 "$(ms monitor restart --repo "$M_REPO" --monitor mo >/dev/null 2>&1; echo $?)"
M_OUT="$(ms monitor restart --repo "$M_REPO" --monitor mst --targets "mt1, w1" 2>&1)"
check "restarted" "RESTARTED mst" "$M_OUT"
check "MONITORING again" "monitoring" "$(ml mst .state)"
check "the new targets" "mt1, w1" "$(ml mst .inputs.targets)"
check "the stop is gone" "null" "$(ml mst .stop)"
check "the old run is closed" "$M_RUN2" "$(ml mst '.nodes.monitor.closed_runs[]')"
check "a new run started" "running" "$(ml mst .nodes.monitor.status)"
check_absent "with a new run id" "$M_RUN2" "$(ml mst .nodes.monitor.run)"
check_rc "a late result of the old run is refused" 6 "$(ms report --repo "$M_REPO" --lane mst --node monitor --run "$M_RUN2" --result pass --ref "$M_REP2" >/dev/null 2>&1; echo $?)"
check "it says why" "NOT CURRENT" "$(ms report --repo "$M_REPO" --lane mst --node monitor --run "$M_RUN2" --result pass --ref "$M_REP2" 2>&1)"
ms engine tick --repo "$M_REPO" --lane mst --wait >/dev/null 2>&1
check "a tick right after the restart keeps it monitoring" "monitoring" "$(ml mst .state)"
mlane mtm monitor --input targets="mt1" --input until="time 2000-01-01T00:00:00Z"
mfix_done mtm
check "restart with every until met says so" "UNTIL MET" "$(ms monitor restart --repo "$M_REPO" --monitor mtm 2>&1)"
for e in "targets --set mt1,w2" "until --set merged" "report-now"; do
    mlane mre monitor --input targets="mt1"
    mfix_done mre
    # shellcheck disable=SC2086
    ms monitor $e --repo "$M_REPO" --monitor mre >/dev/null 2>&1
    check "monitor.sh ${e%% *} on a DONE lane restarts it" "monitoring" "$(ml mre .state)"
    rm -f "$M_DIR/mre.yaml"
done
echo "== monitoring: restart of a paused DONE monitor clears the pause, so a new run starts =="
for e in "restart" "targets --set mt1,w2" "until --set merged" "report-now"; do
    M_I=$((${M_I:-0} + 1)); M_PD="mpd$M_I"
    mlane "$M_PD" monitor --input targets="mt1"
    mfix_done "$M_PD"
    ms engine pause --repo "$M_REPO" --lane "$M_PD" --text "hold it" >/dev/null 2>&1
    check "the DONE monitor is paused (fixture)" "hold it" "$(ml "$M_PD" .paused.text)"
    # shellcheck disable=SC2086
    ms monitor $e --repo "$M_REPO" --monitor "$M_PD" >/dev/null 2>&1
    check "monitor.sh ${e%% *} on a paused DONE lane: MONITORING" "monitoring" "$(ml "$M_PD" .state)"
    check "monitor.sh ${e%% *} on a paused DONE lane: not paused" "null" "$(ml "$M_PD" .paused)"
    ms engine tick --repo "$M_REPO" --lane "$M_PD" --wait >/dev/null 2>&1
    check "monitor.sh ${e%% *} on a paused DONE lane: a new run starts" "running" "$(ml "$M_PD" .nodes.monitor.status)"
    rm -f "$M_DIR/$M_PD.yaml"
done
check "until --set sets the condition" "UNTIL mtm merged" "$(ms monitor until --repo "$M_REPO" --monitor mtm --set merged 2>&1)"

echo "== monitoring: CLOSE from MONITORING and from DONE; RESTORE back to MONITORING =="
mlane mcl monitor --input targets="mt1"
rm -rf "${M_TMP:?}/co-mcl"  # its checkout is gone: the close finds it absent
ms engine start --repo "$M_REPO" --lane mcl --node monitor >/dev/null 2>&1
mraise mcl F1 "x" user
check_rc "close needs --yes" 6 "$(ms monitor close --repo "$M_REPO" --monitor mcl >/dev/null 2>&1; echo $?)"
M_OUT="$(ms engine close --repo "$M_REPO" --lane mcl 2>&1)"
check "engine.sh close names the monitor close" "monitor.sh close --monitor mcl --yes" "$M_OUT"
M_OUT="$(ms monitor close --repo "$M_REPO" --monitor mcl --yes 2>&1)"
check "closed from MONITORING" "yes" "$([ -f "$M_DIR/closed/mcl.yaml" ] && echo yes)"
check "the script wrote the final report" "final report written by monitor.sh close" "$(cat "$(yq -r .nodes.monitor.ref "$M_DIR/closed/mcl.yaml")")"
check "the findings file stays" "RAISED F1" "$(cat "$M_DIR/reports/mcl-findings.md")"
check_rc "the close withdrew the open questions" 0 "$(yq -r '[.questions[] | select(.answer == null)] | length' "$M_DIR/closed/mcl.yaml")"
mlane mcd monitor --input targets="mt1"
rm -rf "${M_TMP:?}/co-mcd"  # its checkout is gone: the close finds it absent
mfix_done mcd
ms engine close --repo "$M_REPO" --lane mcd --yes >/dev/null 2>&1
check "engine.sh close --yes closes a DONE monitor" "yes" "$([ -f "$M_DIR/closed/mcd.yaml" ] && echo yes)"
mlane mcm monitor --input targets="mt1"
rm -rf "${M_TMP:?}/co-mcm"  # its checkout is gone: the close finds it absent
ms engine close --repo "$M_REPO" --lane mcm --yes >/dev/null 2>&1
check "engine.sh close --yes closes a MONITORING monitor" "yes" "$([ -f "$M_DIR/closed/mcm.yaml" ] && echo yes)"
ms restore --repo "$M_REPO" --lane mcd >/dev/null 2>&1
ms engine tick --repo "$M_REPO" --lane mcd --wait >/dev/null 2>&1
check "a restored monitor is MONITORING" "monitoring" "$(ml mcd .state)"
check "not paused" "null" "$(ml mcd .paused)"
check "its monitor node waits for a new run" "waiting" "$(ml mcd .nodes.monitor.status)"
check "its old run is closed" "1-1" "$(ml mcd '.nodes.monitor.closed_runs[]')"

echo "== monitoring: natural completion with an open finding: DONE, the finding stays under NEEDS YOU =="
# the agents of the blocks above are no longer needed: each holds its long prompt, and the stub's
# agent list must stay under the 128 KiB limit of one argument
mstub '.agents |= with_entries(select(.key == "graph"))'
mlane mnf monitor --input targets="mt1" --input until="time 2000-01-01T00:00:00Z"
ms engine start --repo "$M_REPO" --lane mnf --node monitor >/dev/null 2>&1
mraise mnf F3 "mt1 waits" user
M_REP3="$M_DIR/reports/mnf-final.md"
printf '# Monitor\n\nevery until met.\n' >"$M_REP3"
ms report --repo "$M_REPO" --lane mnf --node monitor --run "$(ml mnf .nodes.monitor.run)" --result pass --ref "$M_REP3" >/dev/null 2>&1
mstub ".agents[\"$(ml mnf .nodes.monitor.agent)\"].agent_status = \"idle\""
ms engine tick --repo "$M_REPO" --lane mnf --wait >/dev/null 2>&1
check "a passed final report with an open finding: DONE" "done" "$(ml mnf .state)"
check "the reason is the met until" "every target met its until" "$(ml mnf .state_reason)"
check_rc "the finding question stays open" 1 "$(ml mnf '[.questions[] | select(.kind == "finding" and .answer == null)] | length')"
check "the lane shows under NEEDS YOU" "needs" "$(jq -r '.[] | select(.lane == "mnf") | .section' "$M_DIR/view.json")"

echo "== monitoring: a refused close never stops the monitor =="
# the agents of the blocks above are no longer needed: each holds its long prompt, and the stub's
# agent list must stay under the 128 KiB limit of one argument
mstub '.agents |= with_entries(select(.key == "graph"))'
for M_EP in engine monitor; do
    # a paused monitor: refused before anything changes
    mlane "mp$M_EP" monitor --input targets="mt1"
    rm -rf "${M_TMP:?}/co-mp$M_EP"
    ms engine start --repo "$M_REPO" --lane "mp$M_EP" --node monitor >/dev/null 2>&1
    ms engine pause --repo "$M_REPO" --lane "mp$M_EP" --text "hold it" >/dev/null 2>&1
    M_RUNP="$(ml "mp$M_EP" .nodes.monitor.run)"
    if [ "$M_EP" = engine ]; then M_OUT="$(ms engine close --repo "$M_REPO" --lane "mp$M_EP" --yes 2>&1)"; M_RC=$?
    else M_OUT="$(ms monitor close --repo "$M_REPO" --monitor "mp$M_EP" --yes 2>&1)"; M_RC=$?; fi
    check_rc "$M_EP close of a paused monitor is refused" 6 "$M_RC"
    check "$M_EP close: it says paused" "is paused" "$M_OUT"
    check "$M_EP close: still MONITORING" "monitoring" "$(ml "mp$M_EP" .state)"
    check "$M_EP close: no stop recorded" "null" "$(ml "mp$M_EP" .stop)"
    check "$M_EP close: its run goes on" "running $M_RUNP" "$(ml "mp$M_EP" '"\(.nodes.monitor.status) \(.nodes.monitor.run)"')"
    # a resource that fails to release: the close fails after its preparation; the monitor watches again
    mlane "mr$M_EP" monitor --input targets="mt1"
    ms engine start --repo "$M_REPO" --lane "mr$M_EP" --node monitor >/dev/null 2>&1
    M_RUNR="$(ml "mr$M_EP" .nodes.monitor.run)"
    mstub '.workspace_list = "fail"'
    if [ "$M_EP" = engine ]; then M_OUT="$(ms engine close --repo "$M_REPO" --lane "mr$M_EP" --yes 2>&1)"; M_RC=$?
    else M_OUT="$(ms monitor close --repo "$M_REPO" --monitor "mr$M_EP" --yes 2>&1)"; M_RC=$?; fi
    mstub 'del(.workspace_list)'
    check_rc "$M_EP close with a failed release is refused" 6 "$M_RC"
    check "$M_EP close: it says the close failed" "NOT CLOSED" "$M_OUT"
    check "$M_EP close: it says the monitor watches again" "watches again" "$M_OUT"
    check "$M_EP close: the lane stays open" "yes" "$([ -f "$M_DIR/mr$M_EP.yaml" ] && echo yes)"
    check "$M_EP close: MONITORING again" "monitoring" "$(ml "mr$M_EP" .state)"
    check "$M_EP close: no stop left" "null" "$(ml "mr$M_EP" .stop)"
    check "$M_EP close: the prepared run is closed" "$M_RUNR" "$(ml "mr$M_EP" '.nodes.monitor.closed_runs[]')"
    ms engine tick --repo "$M_REPO" --lane "mr$M_EP" --wait >/dev/null 2>&1
    check "$M_EP close: a new run starts" "running" "$(ml "mr$M_EP" .nodes.monitor.status)"
done

echo "== monitoring: RESTORE of a paused monitor that was abandoned watches again =="
# the agents of the blocks above are no longer needed: each holds its long prompt, and the stub's
# agent list must stay under the 128 KiB limit of one argument
mstub '.agents |= with_entries(select(.key == "graph"))'
mlane mpa monitor --input targets="mt1"
rm -rf "${M_TMP:?}/co-mpa"
ms engine start --repo "$M_REPO" --lane mpa --node monitor >/dev/null 2>&1
ms engine pause --repo "$M_REPO" --lane mpa --text "hold it" >/dev/null 2>&1
ms engine close --repo "$M_REPO" --lane mpa --abandon --yes --text "not now" >/dev/null 2>&1
check "the paused monitor is closed" "yes" "$([ -f "$M_DIR/closed/mpa.yaml" ] && echo yes)"
ms restore --repo "$M_REPO" --lane mpa >/dev/null 2>&1
check "the restored monitor is not paused" "null" "$(ml mpa .paused)"
ms engine tick --repo "$M_REPO" --lane mpa --wait >/dev/null 2>&1
check "the restored monitor is MONITORING" "monitoring" "$(ml mpa .state)"
M_OUT="$(ms engine tick --repo "$M_REPO" --lane mpa --wait 2>&1)"
# its checkout was released by the close: the engine asks for the start of its next run
check "its next run can start" "DO mpa start monitor" "$M_OUT"
check "its monitor node waits for it" "waiting" "$(ml mpa .nodes.monitor.status)"

echo "== monitoring: the user's done (engine.sh done) ends a queued or an old monitor, never a merge =="
# the agents of the blocks above are no longer needed: each holds its long prompt, and the stub's
# agent list must stay under the 128 KiB limit of one argument
mstub '.agents |= with_entries(select(.key == "graph"))'
mlane mqd monitor --input targets="mt1"
yq -i '.state = "queued"' "$M_DIR/mqd.yaml"
M_OUT="$(ms engine "done" --repo "$M_REPO" --lane mqd --yes --text "turned off" 2>&1)"
check "a queued monitor: DONE on the user's word" "DONE mqd" "$M_OUT"
check "it is done" "done" "$(ml mqd .state)"
mlane mwd monitor --input targets="mt1"
yq -i '.state = "working"' "$M_DIR/mwd.yaml"
ms engine "done" --repo "$M_REPO" --lane mwd --yes --text "not needed" >/dev/null 2>&1
check "an old working monitor: DONE on the user's word" "done" "$(ml mwd .state)"
mlane mmd monitor --input targets="mt1"
mw set --lane mmd --key user_done --value "x"
check_rc "the user's done never opens a move to merged" 6 "$(mt transition --lane mmd --to merged --reason x >/dev/null; echo $?)"
check_rc "nor to working" 6 "$(mt transition --lane mmd --to working --reason x >/dev/null; echo $?)"
# a move refused under the lock (the state changed after the read): no user_done is left behind
M_YQ2="$M_TMP/yqbin2" && mkdir -p "$M_YQ2"
cat >"$M_YQ2/yq" <<EOF
#!/bin/sh
# the second read of .state while the count file exists: another writer moves the lane right after it
if [ "\$1" = -r ] && [ "\$2" = '.state // ""' ] && [ -f "$M_TMP/count" ]; then
    n="\$(cat "$M_TMP/count")"
    if [ "\$n" = 2 ]; then "$M_REALYQ" "\$@"; rm -f "$M_TMP/count"; "$M_REALYQ" -i '.state = "monitoring"' "\$3"; exit 0; fi
    echo 2 >"$M_TMP/count"
fi
exec "$M_REALYQ" "\$@"
EOF
chmod +x "$M_YQ2/yq"
mlane mrd monitor --input targets="mt1"
yq -i '.state = "queued"' "$M_DIR/mrd.yaml"
echo 1 >"$M_TMP/count"
M_OUT="$(cd "$M_REPO" && env -u HERDR_GRAPH_IN_TICK XDG_CONFIG_HOME="$M_TMP/config" PATH="$M_YQ2:$FIX/stub-herdr:$M_BIN:$PATH" HERDR_STUB_DIR="$M_TMP" GRAPH_GH=/nonexistent NO_COLOR=1 HERDR_ENV=1 bash "$PLUGIN/scripts/engine.sh" "done" --repo "$M_REPO" --lane mrd --yes --text "off" 2>&1)"; M_RC=$?
rm -f "$M_TMP/count"
check_rc "a done refused under the lock fails" 6 "$M_RC"
check "it says the state changed" "CHANGED" "$M_OUT"
check_eq "no partial user_done is left" "" "$(ml mrd '.user_done // ""')"

echo "== monitoring: the view and the text status =="
ms lane new --repo "$M_REPO" --lane mtt --pattern monitor --idea x --owner graph --input targets="mt1" --input until="mt1=time 2999-01-01T00:00:00Z" >/dev/null 2>&1
ms engine tick --repo "$M_REPO" --wait >/dev/null 2>&1
M_VIEW="$(jq -c '.[] | select(.lane == "mo")' "$M_DIR/view.json")"
check "the view has the monitor's targets" "mt1" "$(jq -r '.monitor.targets' <<<"$M_VIEW")"
check "its until" "merged-or-closed" "$(jq -r '.monitor.until.text' <<<"$M_VIEW")"
check "its findings count" "1" "$(jq -r '.[] | select(.lane == "mst") | .monitor.findings_open' "$M_DIR/view.json")"
check_eq "the view's two counts agree" "1 1" "$(jq -r '.[] | select(.lane == "mst") | "\(.monitor.findings_open) \(.monitor.open_findings)"' "$M_DIR/view.json")"
check "a time until has its end" "2999-01-01T00:00:00Z" "$(jq -r '.[] | select(.lane == "mtt") | .monitor.until.ends_at' "$M_DIR/view.json")"
check_rc "and the seconds left" 1 "$(jq -r '.[] | select(.lane == "mtt") | if .monitor.until.left_s > 0 then 1 else 0 end' "$M_DIR/view.json")"
# the file a monitor is based on (src/view.sh monitor_source), for the panel's "from:" line: its recorded
# source input; else, for a lane started before that input, a preset by its lane name; else the pattern
printf 'name: x\n' >"$M_TMP/my-preset.yaml"
ms lane new --repo "$M_REPO" --lane msrc --pattern monitor --idea x --owner graph --input targets="mt1" --input source="$M_TMP/my-preset.yaml" >/dev/null 2>&1
ms lane new --repo "$M_REPO" --lane monitor-plugin-perf-2 --pattern monitor --idea x --owner graph --input targets="mt1" >/dev/null 2>&1
ms engine tick --repo "$M_REPO" --wait >/dev/null 2>&1
check_eq "a recorded source is the monitor's from" "$M_TMP/my-preset.yaml" "$(jq -r '.[] | select(.lane == "msrc") | .monitor.source' "$M_DIR/view.json")"
check_eq "no source recorded: the preset of its lane name (a -N suffix dropped)" "$(cd "$PLUGIN/../monitors-extended/presets" && pwd -P)/plugin-perf.yaml" "$(jq -r '.[] | select(.lane == "monitor-plugin-perf-2") | .monitor.source' "$M_DIR/view.json")"
check_eq "no source and no preset: the plugin's monitor pattern" "$(cd "$PLUGIN/patterns" && pwd -P)/monitor.yaml" "$(jq -r '.[] | select(.lane == "mtt") | .monitor.source' "$M_DIR/view.json")"
# on WSL, the Windows form too (wslpath -w); a stub stands in for wslpath
mkdir -p "$M_TMP/wsl"
cat >"$M_TMP/wsl/wslpath" <<'EOF'
#!/usr/bin/env bash
[ "$1" = -w ] && printf 'F:%s\n' "${2//\//\\}"
EOF
chmod +x "$M_TMP/wsl/wslpath"
# shellcheck disable=SC2016  # $1 expands in the inner bash
check_eq "win_path: on WSL the Windows form" 'F:\a\b.yaml' "$(env WSL_DISTRO_NAME=x PATH="$M_TMP/wsl:$PATH" bash -c '. "$1"; win_path /a/b.yaml' _ "$PLUGIN/scripts/src/view.sh")"
M_OUT="$(ms status --text --cached --repo "$M_REPO" 2>&1)"
check "the text status has a MONITORING block" "MONITORING (" "$M_OUT"
check "a monitor row says what it watches" "watching: mt1" "$M_OUT"
echo "== monitor: AFK dismisses a duplicate finding with the settings skill's command (review round 2) =="
# the command is read from the settings skill's tier 1 table and run as written
# shellcheck disable=SC2016  # literal backticks
M_DCMD="$(sed -n '/^| Tier 1: simple, non-destructive situations/,/^$/p' "$PLUGIN/skills/settings/SKILL.md" | grep -F 'a duplicate monitor finding' | grep -o '`monitor.sh finding route [^`]*`' | head -1 | tr -d '`')"
check "the dismissal names the monitor lane" "--monitor <monitor lane>" "$M_DCMD"
check "and the duplicate finding" "--id <duplicate id>" "$M_DCMD"
mf_raise F7 safe >/dev/null; mf_raise F8 safe >/dev/null
M_DCMD="${M_DCMD//<root>/\"$M_REPO\"}"; M_DCMD="${M_DCMD//<monitor lane>/mon}"; M_DCMD="${M_DCMD//<duplicate id>/F8}"; M_DCMD="${M_DCMD//<first id>/F7}"
M_OUT="$(eval "ms monitor ${M_DCMD#monitor.sh }" 2>&1)"; M_RC=$?
check_rc "the documented dismissal runs" 0 "$M_RC"
check "it dismisses the duplicate" "ROUTED F8 to dismiss" "$M_OUT"
check "its note names the first finding" "dismissed duplicate of F7" "$(jq -r '.findings.F8 | "\(.state) \(.note)"' "$M_SF")"
check "the first finding stays open" "open" "$(jq -r '.findings.F7.state' "$M_SF")"
ms monitor finding clear --repo "$M_REPO" --monitor mon --id F7 --reason "test end" >/dev/null 2>&1

rm -rf "${M_TMP:?}"
