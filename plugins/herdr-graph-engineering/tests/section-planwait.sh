#!/usr/bin/env bash
# section-planwait.sh -- sourced by run-tests.sh; do not run standalone.
# A plan that waits for the user (lane.sh plan) because they reserved the plans (--limit plan-approval): any lane, with or without a plan approval node, records
# its plan file (.md or .html) as the plan approval question with the options Approve, Decline, Steer
# and Fix. view.json says approval_ok, so NEEDS YOU shows it with its buttons and its open link. It is an
# ask-plan event for the orchestrator (with or without auto-ask). A new revision replaces the open item;
# --withdraw clears it; plan-view.sh open records it; plan-view.sh answer reads each option.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

W_TMP="$(mktemp -d)"
W_REPO="$W_TMP/repo"
git init -q -b main "$W_REPO" && git -C "$W_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
W_STATE_OLD="$XDG_STATE_HOME"; export XDG_STATE_HOME="$W_TMP/state"
pw() { local s="$1"; shift; (cd "$W_REPO" && PATH="$FIX/stub-herdr:$FIX/stub-gh:$PATH" HERDR_STUB_DIR="$W_TMP" GH_STUB_DIR="$W_TMP" NO_COLOR=1 HERDR_GRAPH_CLOCK="${W_CLOCK:-1000000}" HERDR_GRAPH_NO_SIGNAL=1 HERDR_GRAPH_OPEN_CMD="$FIX/stub-open/record-open" HERDR_GRAPH_OPEN_LOG="$W_TMP/opened.log" bash "$PLUGIN/scripts/$s.sh" "$@" 2>&1); }
opened() { { cat "$W_TMP/opened.log" 2>/dev/null || true; } | grep -c . || true; }
wl() { pw lane show --repo "$W_REPO" --lane "$1" --json | jq -r "$2"; }
wv() { pw status --json --repo "$W_REPO" | jq -r --arg l "$1" ".[] | select(.lane == \$l) | $2"; }
printf '{}' >"$W_TMP/gh.json"
printf '%s' '{"agents": {"o": {"name": "graph", "pane_id": "w1:p1", "agent": "claude", "agent_status": "idle"}}}' >"$W_TMP/state.json"
pw session set --key pane --value w1:p1 >/dev/null
pw session set --key orchestrator --value graph >/dev/null
# nobody reserved the plans: the orchestrator decides it, and auto-open-plans still shows it
printf '# Plan\n\n## TL;DR\n- a\n' >"$W_TMP/dc-plan-r1.md"
pw lane new --repo "$W_REPO" --lane dc --pattern investigate --idea x --owner graph >/dev/null
pw session setting auto-open-plans on --session graph >/dev/null
out="$(pw lane plan --repo "$W_REPO" --lane dc --ref "$W_TMP/dc-plan-r1.md")"
check "a plan that nobody reserved is decided" "PLAN dc decide revision 1" "$out"
check "auto-open-plans opens it" "OPENED $W_TMP/dc-plan-r1.html" "$out"
check "no question" "0" "$(wl dc '(.questions // []) | length')"
pw session setting auto-open-plans clear --session graph >/dev/null; rm -f "$W_TMP/opened.log"
pw session add --list standing --text "I approve each plan myself" --limit plan-approval >/dev/null
D="$W_TMP/reports"
mkdir -p "$D"
printf '<html><body>credits plan</body></html>\n' >"$D/credits-plan.html"
printf '# Plan\n\n## TL;DR\n- migrate the jobs\n' >"$D/pw-plan-r1.md"
printf '# Plan\n\n## TL;DR\n- migrate the jobs\n\n## Changes since revision 1\n- split step 2\n' >"$D/pw-plan-r2.md"

# a follow-up plan: the lane's pattern has no plan approval node
pw lane new --repo "$W_REPO" --lane pw --pattern investigate --idea x --owner graph >/dev/null

echo "== plan waits: lane.sh plan records the plan as the approval question =="
out="$(pw lane plan --repo "$W_REPO" --lane pw --ref "$D/credits-plan.html")"
check "an HTML plan is recorded" "PLAN pw question 1 revision 1" "$out"
check "with the four decision options" '["approve","decline","steer","fix"]' "$(wl pw '.questions[0].options | tojson')"
check "as a plan approval question" "plan-approval human true" "$(wl pw '.questions[0] | "\(.purpose) \(.kind) \(.plan)"')"
check "its title names the plan and its revision" "Plan r1 waits for you: credits-plan.html" "$(wl pw '.questions[0].title')"
check "its text holds the browser link" "file://$D/credits-plan.html" "$(wl pw '.questions[0].text')"
pw lane plan --repo "$W_REPO" --lane pw --ref "$D/missing.md" >/dev/null; rc=$?
check_rc "a missing plan file is refused" 2 "$rc"
pw lane plan --repo "$W_REPO" --lane pw --ref "$D/../reports" >/dev/null; rc=$?
check_rc "a folder is refused" 2 "$rc"

echo "== plan waits: view.json makes it a NEEDS YOU approval =="
pw engine tick --repo "$W_REPO" --lane pw --no-gh >/dev/null
check "approval_ok with no plan approval node" "plan-approval true" "$(wv pw '.questions[] | select(.id == 1) | "\(.purpose) \(.approval_ok)"')"
check "its ref is the plan file" "$D/credits-plan.html" "$(wv pw '.questions[] | select(.id == 1) | .ref')"
check "the lane is under NEEDS YOU" "needs" "$(wv pw '.section')"

echo "== plan waits: an ask-plan event wakes the orchestrator =="
pw notify reconcile --session graph >/dev/null 2>&1
msg="$(pw notify take --session graph)"
check "the event names the plan question (auto-ask off in the suite)" "pw/- ask-plan #1" "$msg"
check_absent "never the plan's text" "credits" "$msg"

echo "== plan waits: a new revision replaces the item =="
out="$(pw lane plan --repo "$W_REPO" --lane pw --ref "$D/pw-plan-r2.md")"
check "revision 2 is recorded" "PLAN pw question 2 revision 2" "$out"
check "one open plan item" "2" "$(wl pw '[.questions[] | select(.answer == null and .purpose == "plan-approval") | .id] | join(",")')"
check "the earlier one is withdrawn as replaced" "replaced by revision 2" "$(wl pw '.questions[0].withdrawn_reason')"
check "the title shows the revision" "Plan r2 waits for you: pw-plan-r2.md" "$(wl pw '.questions[1].title')"
check "the text has the changed-since note from the plan" "Changed since revision 1: split step 2" "$(wl pw '.questions[1].text')"
check "a Markdown plan links its HTML view" "file://$D/pw-plan-r2.html" "$(wl pw '.questions[1].text')"
check "plan-view.sh renders that HTML view" "yes" "$([ -f "$D/pw-plan-r2.html" ] && echo yes || echo no)"
out="$(pw lane plan --repo "$W_REPO" --lane pw --ref "$D/pw-plan-r2.md" --text "kept step 3")"
check "--text gives the changed-since note" "Changed since: kept step 3" "$(wl pw '.questions[-1].text')"

echo "== plan waits: clearing =="
check "--withdraw clears the open item" "PLAN pw withdrawn 1" "$(pw lane plan --repo "$W_REPO" --lane pw --withdraw)"
check "no open plan item" "0" "$(wl pw '[.questions[] | select(.answer == null and .purpose == "plan-approval")] | length')"
check "--withdraw with nothing open says so" "PLAN pw withdrawn 0" "$(pw lane plan --repo "$W_REPO" --lane pw --withdraw)"
pw lane plan --repo "$W_REPO" --lane pw --ref "$D/pw-plan-r2.md" >/dev/null
qid="$(wl pw '[.questions[] | select(.answer == null and .purpose == "plan-approval") | .id][0]')"
pw lane answer --repo "$W_REPO" --lane pw --id "$qid" --text approve >/dev/null
check "an answer clears it" "0" "$(wl pw '[.questions[] | select(.answer == null and .purpose == "plan-approval")] | length')"

echo "== plan waits: plan-view.sh open records the plan it opens =="
out="$(pw plan-view open html --lane pw --dir "$D" --repo "$W_REPO")"
check "open records it" "PLAN pw question" "$out"
check "and still asks again" "ASK AGAIN" "$out"
check "the newest revision is the open item" "$D/pw-plan-r2.md" "$(wl pw '[.questions[] | select(.answer == null and .purpose == "plan-approval") | .ref][0]')"

echo "== plan waits: plan-view.sh answer reads each decision option =="
check "Approve approves" "APPROVE" "$(pw plan-view answer --lane pw --dir "$D" --text approve)"
check "Decline stops the plan step" "DECLINE" "$(pw plan-view answer --lane pw --dir "$D" --text "decline: not now")"
check "Decline keeps the why" "not now" "$(pw plan-view answer --lane pw --dir "$D" --text "decline: not now")"
check "Steer sends the text to the agent with brief.sh" "STEER use the queue (send it to the lane's agent with brief.sh" "$(pw plan-view answer --lane pw --dir "$D" --text "steer: use the queue")"
check "Fix sends it back with changes" "FIX add tests (send it to the lane's agent with brief.sh" "$(pw plan-view answer --lane pw --dir "$D" --text "fix: add tests")"
check "Steer and Fix keep the item open until the new revision" "keep the plan item open" "$(pw plan-view answer --lane pw --dir "$D" --text "fix: add tests")"

echo "== plan waits: auto-open-plans =="
check "nothing opened while auto-open-plans is off (the default)" "0" "$(opened)"
check "status prints the default" "AUTOOPENPLANS off" "$(pw session setting auto-open-plans status --session graph)"
check "the session-start SETTINGS lines show it" "AUTOOPENPLANS off" "$(pw resume --settings --session graph)"
pw lane new --repo "$W_REPO" --lane ao --pattern investigate --idea x --owner graph >/dev/null
printf '# Plan\n\n## TL;DR\n- a\n' >"$D/ao-plan-r1.md"
printf '# Plan\n\n## TL;DR\n- b\n' >"$D/ao-plan-r2.md"
printf '# Plan\n\n## TL;DR\n- c\n' >"$D/ao-plan-r3.md"
printf '# Plan\n\n## TL;DR\n- d\n' >"$D/ao-plan-r4.md"
pw lane plan --repo "$W_REPO" --lane ao --ref "$D/ao-plan-r1.md" >/dev/null
check "off: the plan item, never the browser" "0" "$(opened)"
check "on for the session" "AUTOOPENPLANS on for this session" "$(pw session setting auto-open-plans on --session graph)"
out="$(pw lane plan --repo "$W_REPO" --lane ao --ref "$D/ao-plan-r2.md")"
check "on: the new revision opens in the browser" "OPENED $D/ao-plan-r2.html" "$out"
check "the opener got the HTML once" "1 $D/ao-plan-r2.html" "$(opened) $(cat "$W_TMP/opened.log")"
pw lane plan --repo "$W_REPO" --lane ao --ref "$D/ao-plan-r2.md" >/dev/null
pw engine tick --repo "$W_REPO" --lane ao --no-gh >/dev/null
check "the same revision never opens again" "1" "$(opened)"
pw lane plan --repo "$W_REPO" --lane ao --ref "$D/ao-plan-r2.md" --text "a note" >/dev/null
check "nor when its item is recorded again" "1" "$(opened)"
pw session afk on --session graph >/dev/null
out="$(pw lane plan --repo "$W_REPO" --lane ao --ref "$D/ao-plan-r3.md")"
check "AFK on: nothing opens" "1" "$(opened)"
check "it is a question that waits, and its HTML too" "NOT OPENED: AFK is on" "$out"
check "with its number" "PLAN ao question" "$out"
pw session afk off --session graph >/dev/null
pw session setting auto-open-plans off --repo "$W_REPO" --session graph >/dev/null
pw session setting auto-open-plans on --session graph >/dev/null
check "the repository off wins over the session on" "AUTOOPENPLANS off (repository)" "$(pw session setting auto-open-plans status --repo "$W_REPO" --lane ao --session graph)"
pw lane plan --repo "$W_REPO" --lane ao --ref "$D/ao-plan-r4.md" >/dev/null
check "repository off: nothing opens" "1" "$(opened)"
pw session setting auto-open-plans on --repo "$W_REPO" --lane ao --session graph >/dev/null
check "the lane on wins over the repository off" "AUTOOPENPLANS on (lane)" "$(pw session setting auto-open-plans status --repo "$W_REPO" --lane ao --session graph)"
pw lane plan --repo "$W_REPO" --lane ao --ref "$D/ao-plan-r4.md" --text "lane on" >/dev/null
check "lane on: revision 4 opens" "2" "$(opened)"
check "clear removes the lane's value" "AUTOOPENPLANS cleared" "$(pw session setting auto-open-plans clear --repo "$W_REPO" --lane ao --session graph)"
check "the settings table holds it" "| \`auto-open-plans\` |" "$(cat "$PLUGIN/skills/settings/SKILL.md")"
check "its alias skill runs the settings skill" "settings" "$(cat "$PLUGIN/skills/auto-open-plans/SKILL.md")"
check "the README lists it" "auto-open-plans" "$(cat "$PLUGIN/README.md")"
pw session setting auto-open-plans off --session graph >/dev/null

echo "== plan waits: a finished plan node's plan waits at its approval node, from the lane itself =="
printf '# Plan\n\n## TL;DR\n- ship it\n' >"$D/pv-plan-r1.md"
pw lane new --repo "$W_REPO" --lane pv --pattern preview --idea x --gate true --owner graph >/dev/null
pw lane node --repo "$W_REPO" --lane pv --node plan --status "done" --result pass --ref "$D/pv-plan-r1.md" >/dev/null
pw lane node --repo "$W_REPO" --lane pv --node review --status "done" --result pass --ref "$D/pv-plan-r1.md" >/dev/null
pw engine tick --repo "$W_REPO" --lane pv --no-gh >/dev/null
check "the tick records the plan at the approval node" "Plan r1 waits for you: pv-plan-r1.md" "$(wl pv '[.questions[] | select(.answer == null)][0].title')"
check "the item is the plan approval question of the node" "approve plan-approval $D/pv-plan-r1.md" "$(wl pv '[.questions[] | select(.answer == null)][0] | "\(.node) \(.purpose) \(.ref)"')"
check "its HTML is rendered with no step of the orchestrator" "yes" "$([ -f "$D/pv-plan-r1.html" ] && echo yes || echo no)"
pw engine tick --repo "$W_REPO" --lane pv --no-gh >/dev/null
check "a second tick records it once" "1" "$(wl pv '[.questions[] | select(.purpose == "plan-approval")] | length')"
pw engine tick --repo "$W_REPO" --lane pv --no-gh >/dev/null
check "approval_ok in the view" "true" "$(wv pv '.questions[] | select(.purpose == "plan-approval") | .approval_ok')"
pw lane node --repo "$W_REPO" --lane pv --node approve --status "done" --result pass >/dev/null
check "its approval node recorded done clears the item" "0" "$(wl pv '[.questions[] | select(.answer == null and .purpose == "plan-approval")] | length')"

pw lane new --repo "$W_REPO" --lane pa --pattern preview --idea x --gate true --owner graph >/dev/null
for n in plan review; do pw lane node --repo "$W_REPO" --lane pa --node "$n" --status "done" --result pass --ref "$D/pv-plan-r1.md" >/dev/null; done
pw engine tick --repo "$W_REPO" --lane pa --no-gh >/dev/null
pw lane ask --person access --repo "$W_REPO" --lane pa --node approve --kind human --text "Approve it?" >/dev/null
check "the orchestrator's text replaces the item's, which stays the approval question" "1 Approve it? plan-approval $D/pv-plan-r1.md" "$(wl pa '"\(.questions | length) \(.questions[0].text) \(.questions[0].purpose) \(.questions[0].ref)"')"
pw lane answer --repo "$W_REPO" --lane pa --id 1 --text approve >/dev/null
pw engine tick --repo "$W_REPO" --lane pa --no-gh >/dev/null
check "an answered plan is not asked a second time" "1" "$(wl pa '.questions | length')"

echo "== plan waits: no plan waiting, no plan item =="
pw lane new --repo "$W_REPO" --lane np --pattern investigate --idea x --owner graph >/dev/null
pw lane ask --person access --repo "$W_REPO" --lane np --node investigate --kind agent --text "which order?" >/dev/null
pw lane node --repo "$W_REPO" --lane np --node investigate --status "done" --result pass --ref "$D/pw-plan-r1.md" >/dev/null
pw engine tick --repo "$W_REPO" --lane np --no-gh >/dev/null
check "a finished agent with a report is no plan item" "0" "$(wl np '[.questions[] | select(.purpose == "plan-approval")] | length')"
check "its question is no approval" "false" "$(wv np '[.questions[] | .approval_ok == true] | any')"
rm -f "$XDG_STATE_HOME/herdr-graph/sessions/graph.events.json"
pw notify reconcile --session graph >/dev/null 2>&1
check_absent "and raises no ask-plan event" "np/investigate ask-plan" "$(pw notify list --session graph)"
pw lane set --repo "$W_REPO" --lane np --key state --value merged >/dev/null 2>&1 || yq -i '.state = "merged"' "$W_REPO/.git/herdr-graph/np.yaml"
pw lane plan --repo "$W_REPO" --lane np --ref "$D/pw-plan-r1.md" >/dev/null; rc=$?
check_rc "a merged lane takes no plan item" 6 "$rc"

echo "== plan waits: the docs name the command =="
check "the planner's role brief records it" "lane.sh plan" "$(cat "$PLUGIN/roles/planner.md")"
check "the investigator's role brief records it" "lane.sh plan" "$(cat "$PLUGIN/roles/investigator.md")"
check "running.md names lane.sh plan" "lane.sh plan" "$(cat "$PLUGIN"/references/running/*.md)"
check "running.md names the ask-plan event" "ask-plan" "$(cat "$PLUGIN"/references/running/*.md)"

stop_loops 2>/dev/null || true
export XDG_STATE_HOME="$W_STATE_OLD"
rm -rf "${W_TMP:?}"
