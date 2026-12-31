#!/usr/bin/env bash
# section-notify.sh -- sourced by run-tests.sh; do not run standalone.
# Waking the orchestrator: one event per real change, delivered by the waiter, else pushed only
# onto an empty input box; never an agent's text; reminders, then "needs manual intervention".
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

N_TMP="$(mktemp -d)"
N_REPO="$N_TMP/repo"
git init -q -b main "$N_REPO" && git -C "$N_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
N_STATE_OLD="$XDG_STATE_HOME"; export XDG_STATE_HOME="$N_TMP/state"
export N_CLOCK=1000000
ns() { local s="$1"; shift; (cd "$N_TMP" && PATH="$FIX/stub-herdr:$FIX/stub-gh:$PATH" HERDR_STUB_DIR="$N_TMP" GH_STUB_DIR="$N_TMP" HERDR_ENV=1 NO_COLOR=1 HERDR_GRAPH_CLOCK="$N_CLOCK" HERDR_GRAPH_NO_SIGNAL=1 HERDR_GRAPH_PUSH_GRACE=0 bash "$PLUGIN/scripts/$s.sh" "$@"); }
nst() { printf '%s' "$1" >"$N_TMP/state.json"; : >"$N_TMP/calls.log"; }
nsm() { jq -c "$1" "$N_TMP/state.json" >"$N_TMP/state.new" && mv "$N_TMP/state.new" "$N_TMP/state.json"; }
N_EV="$XDG_STATE_HOME/herdr-graph/sessions/graph.events.json"
nev() { jq -r "$1" "$N_EV" 2>/dev/null; }
nrec() { ns notify reconcile --session graph >/dev/null 2>&1; }
ntake() { ns notify take --session graph 2>&1; }
BOX='transcript
────────────────────────
❯ 
────────────────────────'
nagent() { jq -cn --arg n "$1" --arg p "$2" --arg s "$3" --arg t "${4:-}" '{name: $n, pane_id: $p, agent: "claude", agent_status: $s, state_change_seq: 3, screen: $t}'; }
nstate() { jq -cn --argjson o "$(nagent graph w1:p1 "${1:-idle}" "${2:-$BOX}")" --argjson a "$(nagent claude-a w2:p1 "${3:-idle}" 'NODE investigate RESULT: pass abc1234')" --argjson b "$(nagent claude-b w3:p1 "${4:-working}" '')" '{agents: {o: $o, a: $a, b: $b}}'; }
nst "$(nstate)"
ns session set --key pane --value w1:p1 >/dev/null
ns session set --key orchestrator --value graph >/dev/null
nlane() { ns lane new --repo "$N_REPO" --lane "$1" --pattern investigate --idea x --owner "${2:-graph}" >/dev/null
    with_live "$N_TMP" "claude-$1" ns lane node --repo "$N_REPO" --lane "$1" --node investigate --status running --agent "claude-$1" >/dev/null; }
nlane a; nlane b
ns lane new --repo "$N_REPO" --lane theirs --pattern investigate --idea x --owner graph-2 >/dev/null
with_live "$N_TMP" claude-theirs ns lane node --repo "$N_REPO" --lane theirs --node investigate --status running --agent claude-theirs >/dev/null

echo "== notify: one change, one event =="
nrec
check "a finished agent is an event" "a investigate finished-pass" "$(nev '.open[] | "\(.lane) \(.node) \(.reason)"')"
check "another orchestrator's lane is not mine" "[]" "[$(nev '[.open[] | select(.lane == "theirs") | .lane] | join(" ")')]"
check "a working agent is none" "[]" "[$(nev '[.open[] | select(.lane == "b") | .reason] | join(" ")')]"
nrec; nrec
check "the same facts give one key" "1" "$(nev '.open | length')"
ns notify reconcile --session graph >/dev/null 2>&1 & ns notify reconcile --session graph >/dev/null 2>&1; wait
check "two parallel scans give one event" "1" "$(nev '.open | length')"
check "the pane index knows the lane's pane" "investigate" "$(jq -r .node "$XDG_STATE_HOME/herdr-graph/panes/w2_p1.lane" 2>/dev/null)"

echo "== notify: several lanes make one batch, without any agent text =="
nsm '.agents.b.agent_status = "blocked"'
nrec
msg="$(ntake)"
check "one message, with the short fixed prefix" "graph: a/investigate finished-pass, b/investigate blocked" "$msg"
check_absent "no instruction tail: the skill says how to handle it" "skill" "$msg"
check_absent "and no command" "notify.sh" "$msg"
check "naming each lane, node and a reason code" "a/investigate finished-pass" "$msg"
check "and the other" "b/investigate blocked" "$msg"
check_absent "never an agent's text or ref" "abc1234" "$msg"
check "it is one line" "1" "$(wc -l <<<"$msg" | tr -d ' ')"
ntake >/dev/null; rc=$?
check_rc "delivered events are not delivered again" 1 "$rc"
check "but stay open until recorded" "2" "$(nev '.open | length')"
check "resume.sh prints them" "a/investigate finished-pass" "$(ns resume --session graph)"

echo "== notify: a flapping agent does not resend =="
nsm '.agents.b.agent_status = "working"'; nrec
nsm '.agents.b.agent_status = "blocked"'; N_CLOCK=1000010; nrec
ntake >/dev/null; rc=$?
check_rc "blocked again within a minute: nothing new" 1 "$rc"
nsm '.agents.b.agent_status = "working"'; N_CLOCK=1000020; nrec
nsm '.agents.b.agent_status = "blocked"'; N_CLOCK=1000200; nrec
check "gone for longer, it is a new event" "b/investigate blocked" "$(ntake)"
echo "== notify: recording the node arms it again =="
ns lane node --repo "$N_REPO" --lane b --node investigate --status running --note "answered on its screen" >/dev/null
nrec
check "the same state after a record is new" "b/investigate blocked" "$(ntake)"

echo "== notify: stopped must hold for 30 seconds =="
# a close releases the lane's agents (engine.sh release), and a blocked agent refuses: b is idle first
nsm '.agents.b.agent_status = "idle"'
lane_close_fixture ns "$N_REPO" b >/dev/null
# reconcile ticks the engine, which nudges a stopped agent once per run (#716): this run counts as nudged
nsm '.agents.a.screen = "thinking"'; HERDR_GRAPH_IN_TICK=1 ns lane node --repo "$N_REPO" --lane a --node investigate --status running --note again >/dev/null
lane_nudged_fixture ns "$N_REPO" a investigate
rm -f "$N_REPO/.git/herdr-graph/live.json"
N_CLOCK=1001000; nrec
# the stopped event itself is not out yet (another lane's event, under a loaded machine, may be)
check_absent "just stopped: not yet" "a/investigate stopped" "$(ntake)"
N_CLOCK=1001031; nrec
check "still stopped after 30 s" "a/investigate stopped" "$(ntake)"

echo "== notify: reminders after 5 and 15 minutes; the second is the orchestrator's line, never NEEDS YOU =="
N_CLOCK=1001200; nrec
ntake >/dev/null; rc=$?
check_rc "before 5 minutes nothing" 1 "$rc"
: >"$N_TMP/calls.log"
N_CLOCK=1001332; nrec
check "after 5 minutes: a reminder" "a/investigate stopped (reminder 1)" "$(ntake)"
check "and a notification to the user" "notification show" "$(cat "$N_TMP/calls.log")"
N_CLOCK=1001600; nrec; ntake >/dev/null; rc=$?
check_rc "no more until 15 minutes" 1 "$rc"
nman() { ns status --json --repo "$N_REPO" | jq -r '.[] | select(.lane == "a") | "\(.manual) \(.attention | join(" | "))"'; }
check_absent "after the first reminder: no mark" "unhandled after two reminders" "$(nman)"
N_CLOCK=1001932; nrec
check "after 15 minutes: the second" "(reminder 2)" "$(ntake)"
check "right after it the orchestrator's line, with what is unhandled" "‼ orchestrator: investigate stopped unhandled after two reminders; the orchestrator acts" "$(nman)"
check "an orchestrator event is no manual mark for the user" "false " "$(ns status --json --repo "$N_REPO" | jq -r '.[] | select(.lane == "a") | "\(.manual // false) "')"
N_CLOCK=1002232; nrec
ntake >/dev/null; rc=$?
check_rc "no third reminder" 1 "$rc"
nsec() { ns status --json --repo "$N_REPO" | jq -r --arg l "${1:-a}" '.[] | select(.lane == $l) | "\(.section) \(.base_section)"'; }
check "the lane stays in its own section, out of NEEDS YOU" "working working" "$(nsec)"
check "the NEEDS YOU count leaves it out" "0" "$(ns status --json --repo "$N_REPO" | jq -r '[.[] | select(.lane == "a" and .section == "needs")] | length')"
check_absent "status --text puts no needs-you line on it" "needs manual intervention" "$(ns status --text --repo "$N_REPO")"
ns lane node --repo "$N_REPO" --lane a --node investigate --status "done" --result pass --ref report.md >/dev/null
nrec
check "recorded: the event closes" "0" "$(nev '[.open[] | select(.node == "investigate")] | length')"
check_absent "and the line goes" "‼ orchestrator" "$(nman)"

echo "== notify: a paused lane sends no stopped event and no reminder =="
ns lane new --repo "$N_REPO" --lane first --pattern investigate --idea x --owner graph >/dev/null
# lane first owns no workspace: its DO start line wakes the orchestrator once (notify.sh do); handled here
ns engine tick --repo "$N_REPO" --lane first --wait >/dev/null 2>&1
ns notify ack --session graph --lane first --note "only the hold of lane p waits on it" >/dev/null 2>&1
nlane p
nsm '.agents.p = {name: "claude-p", pane_id: "w5:p1", agent: "claude", agent_status: "idle", state_change_seq: 3, screen: "thinking"}'
ns engine pause --repo "$N_REPO" --lane p --text "wait for lane first to merge" --until first >/dev/null 2>&1
N_CLOCK=1003000; nrec; N_CLOCK=1003031; nrec; N_CLOCK=1003400; nrec; N_CLOCK=1004000; nrec
check "no event for the paused lane" "0" "$(nev '[.open[] | select(.lane == "p")] | length')"
ntake >/dev/null; rc=$?
check_rc "nothing to deliver" 1 "$rc"
check "it shows PAUSED with its reason, not manual intervention" "paused false" "$(ns status --json --repo "$N_REPO" | jq -r '.[] | select(.lane == "p") | "\(.section) \(.manual // false)"')"

echo "== notify: a question waiting for the user reminds the user, never wakes the chat =="
ns lane ask --person access --repo "$N_REPO" --lane a --text "ship it?" >/dev/null
N_CLOCK=1003000; nrec; ntake >/dev/null; rc=$?
check_rc "the orchestrator knows its own question" 1 "$rc"
: >"$N_TMP/calls.log"; N_CLOCK=1003301; nrec; ntake >/dev/null; rc=$?
check_rc "no wake at 5 minutes" 1 "$rc"
check "the user is reminded" "notification show a needs you" "$(cat "$N_TMP/calls.log")"
N_CLOCK=1003901; nrec
check "and the lane marked at 15 minutes" "true" "$(nman)"
check "the user acts on their own question" "awaiting-user unhandled after two reminders; you act" "$(nman)"
check "a user's event puts the lane under NEEDS YOU" "needs " "$(nsec)"
nsm '.notify = "disabled"'
ns lane answer --repo "$N_REPO" --lane a --text yes >/dev/null
ns lane ask --person access --repo "$N_REPO" --lane a --text "again?" >/dev/null
N_CLOCK=1005000; nrec; N_CLOCK=1005301; nrec
check "notifications that show nothing are noticed" "off" "$(nev .notifications)"
check "and said" "Herdr notifications are off" "$(ns notify list --session graph)"
ns lane answer --repo "$N_REPO" --lane a --text yes >/dev/null; nrec

echo "== notify: the push fallback =="
nlane c; nsm '.agents.c = {name: "claude-c", pane_id: "w4:p1", agent: "claude", agent_status: "blocked", state_change_seq: 1}'
N_CLOCK=1006000; nrec
push() { : >"$N_TMP/calls.log"; ns notify push --session graph >/dev/null 2>&1; cat "$N_TMP/calls.log"; }
mkdir -p "$(dirname "$N_EV")"
printf '%s' "$$" >"${N_EV%.events.json}.waiter"; touch "${N_EV%.events.json}.beat"
check_absent "with a live waiter nothing is pushed" "agent prompt" "$(push)"
rm -f "${N_EV%.events.json}.waiter" "${N_EV%.events.json}.beat"
nsm '.agents.o.agent_status = "blocked"'
check_absent "an orchestrator with a dialog open gets nothing" "agent prompt" "$(push)"
nsm '.agents.o.agent_status = "working"'
check_absent "nor a working one: its idle event delivers" "agent prompt" "$(push)"
nsm '.agents.o.agent_status = "idle"'
nsm '.agents.o.screen = "────\n❯ please do not\n────"'
out="$(push)"
check_absent "never onto a half-typed draft" "agent prompt" "$out"
check "the user is told instead" "notification show" "$out"
check_absent "once" "notification show" "$(push)"
nsm '.agents.o.screen = "Do you want to proceed?\n❯ 1. Yes\n  2. No"'
check_absent "never onto a dialog that is not detected as blocked" "agent prompt" "$(push)"
nsm '.agents.o.screen = "nothing recognisable here"'
check_absent "never when the box cannot be read" "agent prompt" "$(push)"
nsm '.agents.o.screen = "────\n❯ \u001b[2mTry \"fix lint errors\"\u001b[0m\n────"'
out="$(push)"
check "a dim placeholder is an empty box" "agent prompt graph graph: " "$out"
check "the screen is read with its styles" "--ansi" "$out"
check "pushed events are delivered" "1" "$(nev '[.open[] | select(.delivered_at != null)] | length')"
nlane d; nsm '.agents.d = {name: "claude-d", pane_id: "w5:p1", agent: "claude", agent_status: "blocked", state_change_seq: 1} | .agents.o.agent_status = "idle" | .agents.o.screen = "────\n❯ \n────"'
N_CLOCK=1006030; nrec
check_absent "at most one push a minute" "agent prompt" "$(push)"
N_CLOCK=1006062
check "then the next" "d/investigate blocked" "$(push)"

echo "== notify: a gone orchestrator keeps the events and never pushes to a namesake =="
nlane e; nsm '.agents.e = {name: "claude-e", pane_id: "w6:p1", agent: "claude", agent_status: "blocked", state_change_seq: 1} | .agents.o.pane_id = "w9:p9"'
ns session set --session graph-x --key pane --value w9:p9 >/dev/null
N_CLOCK=1007000; nrec
out="$(push)"
check_absent "a namesake in another session's pane gets nothing" "agent prompt" "$out"
check "the user is told" "notification show" "$out"
check_absent "once" "notification show" "$(push)"
check "the event is kept" "e/investigate blocked" "$(ns notify list --session graph)"
check "the session keeps its pane" "w1:p1" "$(yq -r .pane "$XDG_STATE_HOME/herdr-graph/sessions/graph.yaml")"
nsm '.agents.x = {name: "graph", pane_id: "w9:p8", agent: "claude", agent_status: "idle", state_change_seq: 1, screen: "x"}'
rm -f "$XDG_STATE_HOME/herdr-graph/sessions/graph-x.yaml"
check_absent "two agents with the name: nothing is pushed" "agent prompt" "$(push)"
nsm 'del(.agents.x)'

echo "== notify: an orchestrator that a Herdr restart moved is found again by its name =="
nsm '.agents.o.agent_status = "idle"'
check "push rebinds the session to the moved pane and delivers" "agent prompt graph" "$(push)"
check "the session records the new pane" "w9:p9" "$(yq -r .pane "$XDG_STATE_HOME/herdr-graph/sessions/graph.yaml")"
check "the pane index follows" "graph." "$(cat "$XDG_STATE_HOME/herdr-graph/panes/w9_p9.orch" 2>/dev/null)."
ns session set --key pane --value w1:p1 >/dev/null
nsm '.agents.o.pane_id = "w1:p1"'

echo "== notify: herdr events: the plugin hook =="
ev() { HERDR_PLUGIN_EVENT_JSON="$1" ns signal herdr >/dev/null 2>&1; }
# a lane pane's event: the pass reads view.json as it is, and its background job (signal-drift) ticks and
# then delivers what the tick changed. evj waits (at most 90 s) until that job has ended, so the check
# reads its result and the job does not run into the next check, which has a later clock
N_CO="$XDG_STATE_HOME/herdr-graph/coalesce"
njobs() { if [ -f "$N_CO/signal-drift.jsonl" ]; then wc -l <"$N_CO/signal-drift.jsonl" | tr -d ' '; else echo 0; fi; }
evj() {
    local n i=0
    n="$(njobs)"
    HERDR_GRAPH_SIGNAL_GAP=0 ev "$1"
    while [ "$i" -lt 450 ]; do
        if [ "$(njobs)" -gt "$n" ] && [ ! -d "$N_CO/signal-drift.run" ] && [ ! -d "$N_CO/notify-signal.run" ]; then return 0; fi
        sleep 0.2; i=$((i + 1))
    done
    echo "FAIL evj: the background job of the event did not end in 90 s"; fails=$((fails + 1))
}
: >"$N_TMP/calls.log"
ev '{"event":"pane_agent_status_changed","data":{"pane_id":"w77:p1","agent_status":"idle","agent":"claude"}}'
check "a pane that is no lane's and not the orchestrator's: nothing runs" "[]" "[$(cat "$N_TMP/calls.log")]"
ntake >/dev/null
nlane f; nsm '.agents.f = {name: "claude-f", pane_id: "w8:p1", agent: "claude", agent_status: "blocked", state_change_seq: 1}'
N_CLOCK=1008000; nrec
nsm '.agents.o.agent_status = "idle"'
: >"$N_TMP/calls.log"
ev '{"event":"pane_agent_status_changed","data":{"pane_id":"w1:p1","agent_status":"idle","agent":"claude"}}'
check "the orchestrator turning idle flushes the queue" "agent prompt graph graph: " "$(cat "$N_TMP/calls.log")"
N_CLOCK=1008100
nsm '.agents.o.agent_status = "idle" | .agents.f.agent_status = "working"'; nrec; N_CLOCK=1008200; nsm '.agents.f.agent_status = "blocked"'
: >"$N_TMP/calls.log"
evj '{"event":"pane_agent_status_changed","data":{"pane_id":"w8:p1","agent_status":"blocked","agent":"claude"}}'
check "a lane pane's event reconciles and delivers" "f/investigate blocked" "$(cat "$N_TMP/calls.log")"
ns lane node --repo "$N_REPO" --lane f --node investigate --status "done" --result pass --ref report.md >/dev/null
N_CLOCK=1008300
nsm 'del(.agents.e)'
: >"$N_TMP/calls.log"
evj '{"event":"workspace_closed","data":{"type":"workspace_closed","workspace_id":"w6"}}'
check "a closed workspace has no pane: everything is reconciled" "e/investigate gone" "$(ns notify list --session graph)"
check_absent "a closed pane never closes a lane" "closed" "$(ns lane list --repo "$N_REPO" --all | grep '^e')"

echo "== notify: a gate that records itself still wakes the chat =="
lane_close_fixture ns "$N_REPO" e >/dev/null
ns lane new --repo "$N_REPO" --lane g --pattern solo --idea x --gate true --owner graph >/dev/null
ns lane node --repo "$N_REPO" --lane g --node tests --status "done" --result pass >/dev/null
N_CLOCK=1009000; ns notify gate --repo "$N_REPO" --lane g --node tests >/dev/null 2>&1; nrec
check "the gate's result is an event" "g/tests gate-pass" "$(ntake)"
ns lane note --repo "$N_REPO" --lane g --text "seen it" >/dev/null; nrec
check_absent "delivered, and the tick left no DO line for its node: it closes by itself" "g/tests gate-pass" "$(ns notify list --session graph)"
check "auto-acked, with why" "auto-acked: superseded by the engine tick (no DO line left)" "$(nev '[.sent[] | select(.lane == "g" and .node == "tests") | .ack_note] | join(" ")')"
check "the DO line of the next node carries what is left" "g/impl do-start" "$(ns notify list --session graph)"

echo "== notify: an engine record stays open until it is delivered (AFK, auto-merge) =="
ns session afk on >/dev/null 2>&1
ns lane new --repo "$N_REPO" --lane rc --pattern pair --idea x --gate true --owner graph >/dev/null 2>&1
ns session automerge on --repo "$N_REPO" --lane rc >/dev/null 2>&1
ns lane node --repo "$N_REPO" --lane rc --node review --status "done" --result changes >/dev/null
N_CLOCK=1009100; ns notify recorded --repo "$N_REPO" --lane rc --node review --reason changes >/dev/null 2>&1
# the engine goes on by itself (the retry): the lane is written again, the orchestrator has not acted
ns lane node --repo "$N_REPO" --lane rc --node impl --status running --note "retry 1" >/dev/null
N_CLOCK=1009150; nrec; N_CLOCK=1009200; nrec
check "a recorded-changes event stays open while the engine moves on" "rc/review recorded-changes" "$(ns notify list --session graph)"
out="$(AW_MAX=3 HERDR_GRAPH_TICK=0.2 HERDR_GRAPH_BATCH=0 HERDR_GRAPH_WAIT_MAX=3 HERDR_PANE_ID=w1:p1 ns await --session graph 2>&1)"; rc=$?
check_rc "the waiter (the Stop hook's) wakes the chat with it" 2 "$rc"
check "and names it" "rc/review recorded-changes" "$out"
N_CLOCK=1009300; nrec
check_absent "delivered, the retry routed it: the next tick closes it by itself" "rc/review recorded-changes" "$(ns notify list --session graph)"
check "the log says the engine closed it" "closed rc/review recorded-changes (by engine)" "$(ns events log --lane rc --kind closed 2>&1)"
# a DO line of a later round has the same key as the earlier round's: the earlier ack (still in
# .acks) must not close it. Lane "old" has no lane file, so no tick says or drops its DO lines.
N_DOK="$N_REPO|old|do|no-post review-post"
jq -c --arg k "$N_DOK" --arg r "$N_REPO" '.acks[$k] = {repo: $r, lane: "old", node: "review-post", reason: "do-no-post", run: "", stamp: "", drift: false, note: "round 1", at: 1009000}
    | .open[$k] = {key: $k, fp: $k, repo: $r, lane: "old", node: "review-post", reason: "do-no-post", ref: "", run: "", rev: 0, do: true, report: true,
        deliver: true, first_seen: 1009390, delivered_at: null, reminders: 0, due: false, notify_due: false, manual: false}' "$N_EV" >"$N_EV.new" && mv "$N_EV.new" "$N_EV"
N_CLOCK=1009400; nrec; N_CLOCK=1009450; nrec
check "round 2's do-no-post stays open" "old/review-post do-no-post" "$(ns notify list --session graph)"
check_absent "and is not acked by round 1's ack" "acknowledged" "$(ns notify list --session graph | grep 'old/review-post')"
ns notify ack --session graph --lane old --reason do-no-post --note "round 2" >/dev/null 2>&1; nrec
check_absent "its own ack closes it" "old/review-post" "$(ns notify list --session graph)"
ns session afk off >/dev/null 2>&1
ns lane node --repo "$N_REPO" --lane rc --node review --status "done" --result pass >/dev/null
N_CLOCK=1009500; ns notify recorded --repo "$N_REPO" --lane rc --node review --reason pass >/dev/null 2>&1; nrec
check "a new record is a new event" "rc/review recorded-pass" "$(ns notify list --session graph)"
lane_close_fixture ns "$N_REPO" rc >/dev/null 2>&1
N_CLOCK=1009550; nrec
check_absent "the lane closed: its record closes" "rc/review " "$(ns notify list --session graph)"
check "by the engine" "closed rc/review recorded-pass (by engine)" "$(ns events log --lane rc --kind closed 2>&1)"

echo "== notify: a gate or engine record closes by itself when the lane state supersedes it =="
ns lane new --repo "$N_REPO" --lane sp --pattern investigate --idea x --owner graph >/dev/null 2>&1
ns lane node --repo "$N_REPO" --lane sp --node investigate --status "done" --result fail >/dev/null
N_CLOCK=1009600; ns notify recorded --repo "$N_REPO" --lane sp --node investigate --reason fail >/dev/null 2>&1; nrec
check "a record not delivered yet stays open" "sp/investigate recorded-fail [not delivered yet]" "$(ns notify list --session graph)"
ns lane note --repo "$N_REPO" --lane sp --text "x" >/dev/null
N_CLOCK=1009610; ns notify recorded --repo "$N_REPO" --lane sp --node investigate --reason fail >/dev/null 2>&1; nrec
check "a newer result of the node closes the older one" "1" "$(nev '[.open[] | select(.lane == "sp" and .reason == "recorded-fail")] | length')"
check "auto-acked: superseded by the newer result" "auto-acked: superseded by a newer result of investigate" "$(nev '[.sent[] | select(.lane == "sp") | .ack_note] | join(" | ")')"
ns lane node --repo "$N_REPO" --lane sp --node investigate --status running --note "run again" >/dev/null
N_CLOCK=1009620; nrec
check_absent "the node runs again: closed" "sp/investigate recorded-fail" "$(ns notify list --session graph)"
check "auto-acked: superseded by the new run" "auto-acked: superseded by investigate running again" "$(nev '[.sent[] | select(.lane == "sp") | .ack_note] | join(" | ")')"
ns lane new --repo "$N_REPO" --lane sm --pattern investigate --idea x --owner graph >/dev/null 2>&1
ns lane node --repo "$N_REPO" --lane sm --node investigate --status "done" --result pass >/dev/null
N_CLOCK=1009700; ns notify recorded --repo "$N_REPO" --lane sm --node investigate --reason pass >/dev/null 2>&1; nrec
check "a recorded-pass event" "sm/investigate recorded-pass" "$(ns notify list --session graph)"
yq -i '.state = "merged"' "$(find "$N_REPO/.git/herdr-graph" -name sm.yaml | head -n 1)"
N_CLOCK=1009710; nrec
check_absent "the lane merged: closed" "sm/investigate recorded-pass" "$(ns notify list --session graph)"
check "auto-acked: superseded by the merge" "auto-acked: superseded by lane merged" "$(nev '[.sent[] | select(.lane == "sm") | .ack_note] | join(" | ")')"
N_CLOCK=1011000; nrec
check_absent "no record of these lanes escalates" "‼ orchestrator: investigate recorded" "$(ns status --json --repo "$N_REPO" | jq -r '.[] | select(.lane | IN("sp", "sm", "g", "rc")) | .attention | join(" | ")')"
lane_close_fixture ns "$N_REPO" sp >/dev/null 2>&1; lane_close_fixture ns "$N_REPO" sm >/dev/null 2>&1
echo "== notify: a session with many decisions still sees a finished agent =="
# the decide.sh records of a long session pass 128 KiB: the view must still hold every lane, so a
# finished agent is an event (it was neither recorded nor delivered when jq got them as one argument)
N_SY="$XDG_STATE_HOME/herdr-graph/sessions/graph.yaml"
jq -cn --arg r "$N_REPO" '[range(900) | {id: ., at: "2026-12-03T08:00:00Z", tier: 1, class: "no-post", lane: "old\(.)", repo: $r, node: "review-post",
    what: "do not post round \(.)", why: ("AFK and auto-merge are on " * 6), source: "orchestrator"}]' >"$N_TMP/decs.json"
cp "$N_SY" "$N_TMP/session.bak"
yq -i '.decisions = load("'"$N_TMP/decs.json"'")' "$N_SY"
check "the decisions pass 128 KiB" "yes" "$([ "$(wc -c <"$N_TMP/decs.json")" -gt 131072 ] && echo yes)"
nlane big; nsm '.agents.big = {name: "claude-big", pane_id: "w13:p1", agent: "claude", agent_status: "idle", state_change_seq: 1, screen: "NODE investigate RESULT: pass big1"}'
N_CLOCK=1009600; nrec
check "the view still holds the lane" "big" "$(jq -r '.[] | select(.lane == "big") | .lane' "$N_REPO/.git/herdr-graph/view.json" 2>/dev/null)"
check "its finished agent is an event" "big/investigate finished-pass" "$(ns notify list --session graph)"
cp "$N_TMP/session.bak" "$N_SY"
nsm 'del(.agents.big)'
lane_close_fixture ns "$N_REPO" big >/dev/null 2>&1
check "gate.sh signals the end of a gate run in its tab" 'notify.sh" gate' "$(sed -n '/^exec)/,/^start)/p' "$PLUGIN/scripts/gate.sh")"

echo "== notify: the full sweep checks cleanup and merges =="
ns lane new --repo "$N_REPO" --lane s --pattern investigate --idea x --branch feat/s --workspace w-s --owner graph >/dev/null
git -C "$N_REPO" worktree add -q -b feat/s "$N_TMP/wt-s" main
git -C "$N_TMP/wt-s" -c user.name=t -c user.email=t@t commit -q --allow-empty -m work
ns lane node --repo "$N_REPO" --lane s --node investigate --status "done" --result pass --ref report.md >/dev/null
N_CLOCK=1010000
ns notify reconcile --session graph >/dev/null 2>&1
check_absent "an event reconcile asks nothing" "cleanup-ready" "$(ns notify list --session graph)"
ns notify reconcile --session graph --full >/dev/null 2>&1
ns lane ask --person access --repo "$N_REPO" --lane s --kind human --text "Sign in to the preview?" >/dev/null
sid="$(ns lane show --repo "$N_REPO" --lane s --json | jq -r '.questions[-1].id')"
ns lane asked --repo "$N_REPO" --lane s --id "$sid" >/dev/null; nrec
check "once asked it waits for the user" "s/- awaiting-user" "$(ns notify list --session graph)"
ns lane answer --repo "$N_REPO" --lane s --text yes >/dev/null
ns lane set --repo "$N_REPO" --lane s --key cleanup --value confirmed >/dev/null
N_CLOCK=1010100; nrec

echo "== notify: the panel's tick does not poll =="
nsm '(.agents // {}) |= map_values(.agent_status = "idle")'
for l in a c d f g s; do lane_close_fixture ns "$N_REPO" "$l" >/dev/null 2>&1; done
nlane t; nsm '.agents.t = {name: "claude-t", pane_id: "w11:p1", agent: "claude", agent_status: "idle", state_change_seq: 1, screen: "NODE investigate RESULT: pass t1"} | .agents.o.agent_status = "working"'
rm -f "$N_REPO/.git/herdr-graph/live.json"
N_CLOCK=1010500; : >"$N_TMP/calls.log"; ns notify tick >/dev/null 2>&1
check "a tick reads a finished agent" "agent read claude-t" "$(cat "$N_TMP/calls.log")"
# the 10 s are real time: say the cache was read just now, however slow this machine is
N_LIVE="$N_REPO/.git/herdr-graph/live.json"
# (60 s ahead: a loaded machine may start the next tick more than 10 s after this line)
jq -c --argjson t "$(($(date +%s) + 60))" '.fetched = $t' "$N_LIVE" >"$N_LIVE.new" && mv "$N_LIVE.new" "$N_LIVE"
: >"$N_TMP/calls.log"; N_CLOCK=1010505; ns notify tick >/dev/null 2>&1
check_absent "the next tick within 10 s reads no screen" "agent read claude-t" "$(cat "$N_TMP/calls.log")"
# old again, so the blocks below read the screens as before
jq -c '.fetched = 0' "$N_LIVE" >"$N_LIVE.new" && mv "$N_LIVE.new" "$N_LIVE"
echo "== notify: a gone orchestrator's events still close =="
ns lane node --repo "$N_REPO" --lane t --node investigate --status "done" --result pass --ref report.md >/dev/null
nsm 'del(.agents.o)'; N_CLOCK=1010600; ns notify tick >/dev/null 2>&1
check "what was handled closes, so no mark sticks" "0" "$(nev '[.open[] | select(.lane == "t" and .node == "investigate")] | length')"
nst "$(nstate)"

echo "== notify: what auto-merge can merge, the engine merges (no merge-ready event) =="
ns lane new --repo "$N_REPO" --lane mr --pattern solo --idea x --gate true --branch feat/mr --owner graph >/dev/null
git -C "$N_REPO" worktree add -q -b feat/mr "$N_TMP/wt-mr" main
git -C "$N_TMP/wt-mr" -c user.name=t -c user.email=t@t commit -q --allow-empty -m work
ns lane set --repo "$N_REPO" --lane mr --key pr --value https://github.com/o/r/pull/8 >/dev/null
for n in impl tests; do ns lane node --repo "$N_REPO" --lane mr --node "$n" --status "done" --result pass >/dev/null; done
jq -cn --arg h "$(git -C "$N_TMP/wt-mr" rev-parse HEAD)" '{"https://github.com/o/r/pull/8": {number: 8, url: "https://github.com/o/r/pull/8", state: "OPEN", isCrossRepository: false, headRefName: "feat/mr", headRefOid: $h, baseRefName: "main", isDraft: false, reviewDecision: "", mergeable: "MERGEABLE", statusCheckRollup: [], createdAt: "2999-01-01T00:00:00Z"}}' >"$N_TMP/gh.json"
N_CLOCK=1010700; ns notify reconcile --session graph --full >/dev/null 2>&1
check_absent "auto-merge off: nothing merged" "pr merge" "$(cat "$N_TMP/gh.log" 2>/dev/null)"
ns session automerge on --repo "$N_REPO" --lane mr >/dev/null
ns notify reconcile --session graph --full >/dev/null 2>&1
check_absent "on: an event never merges (no gh on the event path)" "pr merge" "$(cat "$N_TMP/gh.log" 2>/dev/null)"
ns ghfacts fetch --repo "$N_REPO" >/dev/null 2>&1
ns engine tick --act --repo "$N_REPO" >/dev/null 2>&1
check "on: the timer's tick merges it" "pr merge https://github.com/o/r/pull/8" "$(cat "$N_TMP/gh.log" 2>/dev/null)"
check_absent "no merge-ready event is left for the chat" "merge-ready" "$(ns notify list --session graph)"
check "the events code has no merge check of its own" "0" "$(grep -c 'merge.sh' "$PLUGIN/scripts/src/events.sh")"
lane_close_fixture ns "$N_REPO" mr >/dev/null
lane_close_fixture ns "$N_REPO" t >/dev/null

echo "== await: the waiter =="
aw() { HERDR_GRAPH_TICK=0.2 HERDR_GRAPH_BATCH=0 HERDR_GRAPH_WAIT_MAX="${AW_MAX:-3}" HERDR_PANE_ID="${AW_PANE:-w1:p1}" ns await "$@"; }
nsm '(.agents // {}) |= map_values(.agent_status = "idle")'
for l in a c d f g s; do lane_close_fixture ns "$N_REPO" "$l" >/dev/null 2>&1; done
N_CLOCK=1011000; nrec; ntake >/dev/null
out="$(AW_MAX=1 aw --session graph 2>&1)"; rc=$?
check_rc "with nothing to say it ends quietly at its limit" 0 "$rc"
check "silently, so no turn is spent" "[]" "[$out]"
nlane w; nsm '.agents.w = {name: "claude-w", pane_id: "w10:p1", agent: "claude", agent_status: "blocked", state_change_seq: 1}'
out="$(aw --session graph 2>"$N_TMP/aw.err")"; rc=$?
check_rc "an event ends it with exit 2, which wakes the chat" 2 "$rc"
check "the message goes to stderr" "graph: w/investigate blocked" "$(cat "$N_TMP/aw.err")"
check "the waiter runs no full sweep: the engine's timer reads pull requests (engine.sh loop)" "0" "$(nev '.swept_at // 0')"
# the waits here are for the event itself, with a long limit: a busy host starts a process in seconds
AW_MAX=120 aw --session graph >"$N_TMP/aw1.out" 2>&1 & first=$!
for _ in $(seq 600); do [ -s "${N_EV%.events.json}.waiter" ] && [ -f "${N_EV%.events.json}.beat" ] && break; sleep 0.1; done
check "a running waiter keeps a heartbeat" "yes" "$([ -f "${N_EV%.events.json}.beat" ] && echo yes)"
AW_MAX=1 aw --session graph >/dev/null 2>&1
wait "$first"; rc=$?
check_rc "a newer waiter takes over: only one per session" 0 "$rc"
out="$(printf '{}' | AW_PANE=w77:p1 aw --hook 2>&1)"; rc=$?
check_rc "the hook in another pane does nothing" 0 "$rc"
nsm '.agents.o.agent = "opencode"'
start=$(date +%s); out="$(printf '{}' | AW_MAX=30 aw --hook 2>&1)"; rc=$?
check_rc "the Claude Code hook leaves an OpenCode orchestrator alone" 0 "$rc"
ns lane node --repo "$N_REPO" --lane w --node investigate --status running --note rearm-oc >/dev/null
out="$(printf '{}' | aw --hook --client opencode 2>&1)"; rc=$?
check_rc "the OpenCode adapter arms it with --client opencode" 2 "$rc"
check "and gets the watcher's message" "graph: w/investigate blocked" "$out"
nsm '.agents.o.agent = "codex"'
start=$(date +%s); out="$(printf '{}' | AW_MAX=30 aw --hook 2>&1)"; rc=$?
check_rc "for a client that cannot be woken this way the hook returns" 0 "$rc"
check "at once, so its turn is never held" "yes" "$([ $(($(date +%s) - start)) -lt 10 ] && echo yes)"
nsm '.agents.o.agent = "claude"'
ns lane node --repo "$N_REPO" --lane w --node investigate --status running --note rearm >/dev/null
out="$(printf '{"stop_hook_active":false}' | aw --hook 2>&1)"; rc=$?
check_rc "armed by the hook in the orchestrator's Claude pane" 2 "$rc"

ns notify take --session graph >/dev/null 2>&1
# OpenCode killed with its pane: no exit handler of the adapter runs, so the waiter must notice
nsm '.agents.o.agent = "opencode" | .agents.w.agent_status = "working"'
rm -f "${N_EV%.events.json}.waiter"
(cd "$N_TMP" && printf '{}' | PATH="$FIX/stub-herdr:$FIX/stub-gh:$PATH" HERDR_STUB_DIR="$N_TMP" GH_STUB_DIR="$N_TMP" HERDR_ENV=1 HERDR_PANE_ID=w1:p1 HERDR_GRAPH_NO_SIGNAL=1 HERDR_GRAPH_TICK=0.2 HERDR_GRAPH_WAIT_MAX=300 \
    bash -c 'bash "$0" --hook --client opencode >/dev/null 2>&1 <&0 & for _ in $(seq 600); do [ -s "$1" ] && break; sleep 0.1; done; sleep 1' "$PLUGIN/scripts/await.sh" "${N_EV%.events.json}.waiter")
orphan="$(cat "${N_EV%.events.json}.waiter" 2>/dev/null)"
# its own limit is 300 s: gone within 120 s means it noticed
for _ in $(seq 600); do kill -0 "${orphan:-0}" 2>/dev/null || break; [ -n "$orphan" ] || break; sleep 0.2; done
check "the OpenCode waiter had started" "yes" "$([ -n "$orphan" ] && echo yes || echo "no waiter file, or it was gone already")"
check "and ends once the process that started it is gone" "gone" "$([ -n "$orphan" ] && kill -0 "$orphan" 2>/dev/null && echo alive || echo gone)"
[ -z "$orphan" ] || kill "$orphan" 2>/dev/null
nsm '.agents.o.agent = "claude"'

echo "== await: a scan another process holds does not hide an event =="
# an older waiter still finishing its scan holds the scan lock: the new waiter's first look is only a
# rescan request, so it must look again at its next tick, not after a minute
nsm '.agents.w.agent_status = "blocked"'
ns lane node --repo "$N_REPO" --lane w --node investigate --status running --note rearm-lock >/dev/null
ns notify take --session graph >/dev/null 2>&1
sleep 2 & holder=$!
mkdir -p "${N_EV%.events.json}.scan" && printf '%s\n' "$holder" >"${N_EV%.events.json}.scan/pid"
start=$(date +%s); out="$(AW_MAX=50 aw --session graph 2>&1)"; rc=$?
# a waiter that looks again only after a minute ends at its limit of 50 s, with exit 0
check_rc "the waiter still ends with the event" 2 "$rc"
# room for a busy host, where the start of the waiter alone takes many seconds (24 s on CI, 44 s seen)
check "well before the once-a-minute look" "yes" "$([ $(($(date +%s) - start)) -lt 60 ] && echo yes || echo "after $(($(date +%s) - start)) s")"
wait "$holder" 2>/dev/null

echo "== notify: a question that waits for nobody is no awaiting-user event and never manual =="
ns lane new --repo "$N_REPO" --lane m --pattern investigate --idea x --owner graph >/dev/null
N_MF="$(find "$N_REPO/.git/herdr-graph" -name m.yaml | head -n 1)"
yq -i '.state = "merged"' "$N_MF"
ns lane ask --person access --repo "$N_REPO" --lane m --kind stuck --text "stuck in merged 10 min: x" >/dev/null
N_CLOCK=2000000; nrec; N_CLOCK=2000400; nrec; N_CLOCK=2001000; nrec
check "a stuck question of a merged lane waits for nobody" "false" "$(ns status --json --repo "$N_REPO" | jq -r '.[] | select(.lane == "m") | .questions[0].waits')"
check "no awaiting-user event for it" "0" "$(nev '[.open[] | select(.lane == "m" and .reason == "awaiting-user")] | length')"
check "no manual mark" "false" "$(ns status --json --repo "$N_REPO" | jq -r '.[] | select(.lane == "m") | .manual // false')"
echo "== notify: an acked event drops the manual mark =="
ns lane new --repo "$N_REPO" --lane h --pattern investigate --idea x --owner graph >/dev/null
ns lane ask --person access --repo "$N_REPO" --lane h --text "ship h?" >/dev/null
N_CLOCK=2100000; nrec; N_CLOCK=2100400; nrec; N_CLOCK=2101000; nrec
check "unhandled after two reminders: marked" "true" "$(ns status --json --repo "$N_REPO" | jq -r '.[] | select(.lane == "h") | .manual // false')"
ns notify ack --session graph --lane h --reason awaiting-user --note "handled" >/dev/null 2>&1
N_CLOCK=2101050; nrec
check "acked: no manual mark" "false" "$(ns status --json --repo "$N_REPO" | jq -r '.[] | select(.lane == "h") | .manual // false')"
check_absent "and no manual line" "needs manual" "$(ns status --json --repo "$N_REPO" | jq -r '.[] | select(.lane == "h") | .attention | join(" | ")')"
# every loop this section started, by its path, until none is left (run-tests.sh: LEFTOVER)
stop_loops
rm -rf "$N_TMP"
export XDG_STATE_HOME="$N_STATE_OLD"; unset N_CLOCK
unset -f ns nst nsm nev nrec ntake nagent nstate nlane nman nsec push ev evj njobs aw
