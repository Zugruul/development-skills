#!/usr/bin/env bash
# section-hooks.sh -- sourced by run-tests.sh; do not run standalone.
# The hooks inside lane agents only observe: they store what the agent claimed, print nothing,
# never fail, and leave at once in a pane that is neither a lane's nor the orchestrator's. In the
# orchestrator's pane the Stop hook keeps a question from being left unasked.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

H_TMP="$(mktemp -d)"
H_REPO="$H_TMP/repo"
git init -q -b main "$H_REPO" && git -C "$H_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
H_STATE_OLD="$XDG_STATE_HOME"; export XDG_STATE_HOME="$H_TMP/state"
hs() { local s="$1"; shift; (cd "$H_TMP" && PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$H_TMP" HERDR_ENV=1 HERDR_GRAPH_NO_SIGNAL=1 bash "$PLUGIN/scripts/$s.sh" "$@"); }
hook() { local pane="$1" ev="$2"; printf '%s' "$3" | HERDR_PANE_ID="$pane" hs hook "$ev"; }
printf '%s' '{"agents": {"a": {"name": "claude-h", "pane_id": "w1:p2", "agent": "claude", "agent_status": "working"}, "o": {"name": "graph", "pane_id": "w1:p1", "agent": "claude", "agent_status": "idle"}}}' >"$H_TMP/state.json"
hs session set --key pane --value w1:p1 >/dev/null
hs session set --key orchestrator --value graph >/dev/null
hs lane new --repo "$H_REPO" --lane h --pattern investigate --idea x --owner graph >/dev/null
hs lane node --repo "$H_REPO" --lane h --node investigate --status running --agent claude-h >/dev/null
H_CLAIM="$H_REPO/.git/herdr-graph/claims/h/investigate.json"
hc() { jq -r "$1" "$H_CLAIM" 2>/dev/null; }
run="$(hs lane show --repo "$H_REPO" --lane h --json | jq -r .nodes.investigate.run)"

echo "== hooks: a foreign pane costs nothing =="
mkdir -p "$H_TMP/spy"
for t in yq herdr jq git; do printf '#!/bin/sh\necho %s >>"%s/spy.log"\n' "$t" "$H_TMP" >"$H_TMP/spy/$t"; chmod +x "$H_TMP/spy/$t"; done
# the hook's own exit code: it may end before it reads its input, and the writer's broken pipe is
# not the hook's (pipefail would report it)
out="$(printf '{"last_assistant_message":"NODE investigate RESULT: pass a"}' 2>/dev/null | PATH="$H_TMP/spy:$PATH" HERDR_PANE_ID=w7:p7 XDG_STATE_HOME="$H_TMP/state" bash "$PLUGIN/scripts/hook.sh" stop 2>&1; exit "${PIPESTATUS[1]}")"; rc=$?
check_rc "it exits 0" 0 "$rc"
check "printing nothing" "[]" "[$out]"
check "and calls no yq, herdr, jq or git" "[]" "[$(cat "$H_TMP/spy.log" 2>/dev/null)]"
out="$(printf '{}' | env -u HERDR_PANE_ID XDG_STATE_HOME="$H_TMP/state" bash "$PLUGIN/scripts/hook.sh" stop 2>&1)"
check "outside herdr it does nothing" "[]" "[$out]"

echo "== hooks: the lane's turn end is a claim =="
out="$(hook w1:p2 stop '{"hook_event_name":"Stop","last_assistant_message":"All done.\n\nNODE investigate RESULT: pass abc1234\n","background_tasks":[],"session_crons":[]}')"; rc=$?
check_rc "the stop hook succeeds" 0 "$rc"
check "and prints no decision" "[]" "[$out]"
check "the claim holds the result" "result pass abc1234 stop-hook" "$(hc '"\(.kind) \(.result) \(.ref) \(.source)"')"
check "of this run" "$run" "$(hc .run)"
hook w1:p2 stop '{"last_assistant_message":"I was told to end with:\nNODE investigate RESULT: pass abc\nI will do that when done.","background_tasks":[]}' >/dev/null
check "a quoted line before more text is no result" "none" "$(hc .kind)"
hook w1:p2 stop '{"last_assistant_message":"Tests are running.","background_tasks":[{"id":"1"}]}' >/dev/null
check "background work means not finished" "busy" "$(hc .kind)"
hook w1:p2 prompt '{"prompt":"also do this"}' >/dev/null
check "a new turn drops the old claim" "gone" "$([ -f "$H_CLAIM" ] && echo there || echo gone)"

echo "== hooks: questions, permissions and failures =="
out="$(hook w1:p2 ask '{"tool_name":"AskUserQuestion","tool_input":{"questions":[{"question":"Which time zone?","options":[{"label":"UTC"},{"label":"local"}]}]}}')"
check "the question hook prints nothing, so the dialog is untouched" "[]" "[$out]"
check "the exact question and options are kept" "Which time zone? [UTC | local]" "$(hc .ref)"
check "as a question" "question ask-hook" "$(hc '"\(.kind) \(.source)"')"
hook w1:p2 permission '{"tool_name":"AskUserQuestion","tool_input":{}}' >/dev/null
check "the dialog's own permission event keeps the question" "question" "$(hc .kind)"
hook w1:p2 ask-done '{"tool_name":"AskUserQuestion"}' >/dev/null
check "answered: the claim goes" "gone" "$([ -f "$H_CLAIM" ] && echo there || echo gone)"
out="$(hook w1:p2 permission '{"tool_name":"Bash","tool_input":{"command":"rm -rf build"}}')"
check "a permission request decides nothing" "[]" "[$out]"
check "it names the tool" "Bash: rm -rf build" "$(hc .ref)"
hook w1:p2 stop-failure '{"hook_event_name":"StopFailure","error":"rate_limit"}' >/dev/null
check "a failed turn is a failure claim" "failure rate_limit" "$(hc '"\(.kind) \(.ref)"')"
out="$(hook w1:p2 stop 'not json at all')"; rc=$?
check_rc "bad input never fails the agent" 0 "$rc"

echo "== hooks: the question tools of Codex and OpenCode =="
for tool in request_user_input question; do
    rm -f "$H_CLAIM"
    hook w1:p2 ask '{"tool_name":"'"$tool"'","tool_input":{"questions":[{"id":"tz","header":"Zone","question":"Which time zone?","options":[{"label":"UTC","description":"d"},{"label":"local","description":"d"}]}]}}' >/dev/null
    check "$tool: the exact question and options are kept" "Which time zone? [UTC | local]" "$(hc .ref)"
    hook w1:p2 permission '{"tool_name":"'"$tool"'","tool_input":{}}' >/dev/null
    check "$tool: its own permission event keeps the question" "question" "$(hc .kind)"
    hook w1:p2 ask-done '{"tool_name":"'"$tool"'"}' >/dev/null
    check "$tool: answered, the claim goes" "gone" "$([ -f "$H_CLAIM" ] && echo there || echo gone)"
done

echo "== hooks: a pane whose node moved on records nothing =="
hs lane node --repo "$H_REPO" --lane h --node investigate --status "done" --result pass --ref report.md >/dev/null
# the finished report lane is done: its close question was put to the user
hs lane asked --repo "$H_REPO" --lane h --id 1 >/dev/null
rm -f "$H_CLAIM"
hook w1:p2 stop '{"last_assistant_message":"NODE investigate RESULT: pass late"}' >/dev/null
check "no claim for a finished node" "gone" "$([ -f "$H_CLAIM" ] && echo there || echo gone)"

echo "== hooks: the orchestrator leaves no question unasked =="
hs lane new --repo "$H_REPO" --lane q --pattern investigate --idea x --owner graph >/dev/null
hs lane ask --person access --repo "$H_REPO" --lane q --text "merge order?" >/dev/null
out="$(hook w1:p1 stop '{"stop_hook_active":false}')"
check "the turn may not end" '"decision":"block"' "$out"
check "it names the lane and question" "q #1" "$out"
check "it names no dialog tool one client alone has" "question dialog" "$out"
check_absent "so Codex is not told to open a Claude Code dialog" "AskUserQuestion" "$out"
check "a second stop is let through" "[]" "[$(hook w1:p1 stop '{"stop_hook_active":true}')]"
hs session afk on >/dev/null
check "under AFK a question waits without a dialog" "[]" "[$(hook w1:p1 stop '{"stop_hook_active":false}')]"
out="$(hook w1:p1 prompt '{"prompt":"how is it going?"}')"
check "a message while AFK says to open no dialog" "Open no question dialog" "$out"
check_absent "and never asks if the user is still away" "still away" "$out"
check "it names the afk off command instead" "/herdr-graph-engineering:afk off" "$out"
check "as added context" "UserPromptSubmit" "$(jq -r .hookSpecificOutput.hookEventName <<<"$out")"
check "the watcher's own message is not the user" "[]" "[$(hook w1:p1 prompt '{"prompt":"graph: a/b blocked, c/- merged-early (reminder 1)"}')]"
check "the user's own words that start the same way are the user's" "AFK is on" "$(hook w1:p1 prompt '{"prompt":"graph: show me the lanes"}')"
# a click in the graph panel while AFK: the user is here for that one item
for msg in 'Start NEEDS YOU item v1\nitem: lane-question\nid: 1' 'Answer for lane q, recorded question 1 (node impl, \"merge order?\"): a first' 'Clean up lane q (/r): the user pressed close on it in the graph panel.'; do
    out="$(hook w1:p1 prompt "{\"prompt\":\"$msg\"}")"
    check "a panel click while AFK allows one dialog: ${msg%% (*}" "Open ONE question dialog" "$out"
    check "with previews" "preview" "$out"
    check "and AFK stays on" "AFK stays on" "$out"
    check_absent "never 'open no question dialog' for it" "Open no question dialog" "$out"
    check_absent "never asks if the user is still away" "still away" "$out"
done
check "as added context" "UserPromptSubmit" "$(jq -r .hookSpecificOutput.hookEventName <<<"$out")"
# a close or a done the user confirmed in the graph panel ([confirm?] or the confirm popup): run it, ask nothing
for msg in 'Close lane q (/r): the user pressed close on it in the graph panel and confirmed it there.' 'Mark lane q (/r) done: the user pressed [move to DONE] in the graph panel and confirmed it there.'; do
    out="$(hook w1:p1 prompt "{\"prompt\":\"$msg\"}")"
    check "a panel-confirmed close while AFK runs at once: ${msg%% (*}" "confirmed in the graph panel" "$out"
    check "it opens no question dialog" "open no question dialog" "$out"
    check "and AFK stays on" "AFK stays on" "$out"
    check_absent "never one dialog for it" "Open ONE question dialog" "$out"
done
# [turn off] on the AFK card of the graph panel: the user is back, as /herdr-graph-engineering:afk off
out="$(hook w1:p1 prompt '{"prompt":"AFK off request v1\nat: 2026-12-19T10:00:00Z"}')"
check "the panel's AFK off request turns AFK off" "session.sh afk off" "$out"
check "as the afk off command does" "/herdr-graph-engineering:afk off" "$out"
check "with the digest" "decide.sh digest" "$out"
check_absent "never 'only the command turns AFK off' for it" "Only /herdr-graph-engineering:afk off turns AFK off" "$out"
check_absent "never asks if the user is still away" "still away" "$out"
out="$(hook w1:p1 prompt '{"prompt":"please send AFK off request v1"}')"
check "the request's words inside a message are no request" "Only /herdr-graph-engineering:afk off turns AFK off" "$out"
out="$(hook w1:p1 prompt '{"prompt":"please Start NEEDS YOU item 3"}')"
check "the panel's words inside a message are no click" "Open no question dialog" "$out"
hs session afk off >/dev/null
check "AFK off: no reminder for a panel click either" "[]" "[$(hook w1:p1 prompt '{"prompt":"Start NEEDS YOU item v1"}')]"
hs session afk on >/dev/null
hs session afk off >/dev/null
check "AFK off: no reminder" "[]" "[$(hook w1:p1 prompt '{"prompt":"hi"}')]"
hs lane asked --repo "$H_REPO" --lane q --id 1 >/dev/null
check "once asked the turn may end" "[]" "[$(hook w1:p1 stop '{"stop_hook_active":false}')]"
hs lane ask --person access --repo "$H_REPO" --lane q --text "which base?" >/dev/null
check "a new question shows unasked in the view" "q #2" "$(hook w1:p1 stop '{"stop_hook_active":false}')"
# asked with no tick after it: the view still lags (its tick waits behind another tick's lock)
HERDR_GRAPH_IN_TICK=1 hs lane asked --repo "$H_REPO" --lane q --id 2 >/dev/null
check "the view still holds it unasked" "null" "$(jq -r '.[] | select(.lane == "q") | .questions[] | select(.id == 2) | .asked_at' "$H_REPO/.git/herdr-graph/view.json")"
check "asked in the lane file, the turn may end while the view lags" "[]" "[$(hook w1:p1 stop '{"stop_hook_active":false}')]"
hs lane new --repo "$H_REPO" --lane other --pattern investigate --idea x --owner someone-else >/dev/null
hs lane ask --person access --repo "$H_REPO" --lane other --text "not mine" >/dev/null
check "another orchestrator's questions are not mine" "[]" "[$(hook w1:p1 stop '{"stop_hook_active":false}')]"

echo "== hooks: the manifests =="
HJ="$PLUGIN/hooks/hooks.json"
hcmd() { jq -r --arg e "$1" '[.hooks[$e][]?.hooks[].command] | join("\n")' "$HJ"; }
for pair in Stop:stop UserPromptSubmit:prompt PreToolUse:ask PostToolUse:ask-done PreToolUse:send PermissionRequest:permission StopFailure:stop-failure PostToolUse:tool; do
    check "${pair%:*} runs hook.sh ${pair#*:}" "hook.sh\" ${pair#*:}" "$(hcmd "${pair%:*}")"
done
check "the question hooks match Claude Code's and Codex's question tools" "AskUserQuestion|request_user_input AskUserQuestion|request_user_input" "$(jq -r '"\(.hooks.PreToolUse[] | select(any(.hooks[]; .command | endswith("hook.sh\" ask"))) | .matcher) \(.hooks.PostToolUse[0].matcher)"' "$HJ")"
check "the resume hooks keep their whole block in Codex (its default cuts at about 2500 tokens)" "true" "$(jq '[.hooks.SessionStart[].hooks[] | select(.command | contains("resume.sh")) | .additionalContextLimit] | all(. >= 10000)' "$HJ")"
check "no hook guards commands" "2" "$(jq '[.hooks.PreToolUse, .hooks.PostToolUse] | length' "$HJ")"
w="$(jq -c '[.hooks.Stop[].hooks[] | select(.command | test("await.sh"))][0]' "$HJ")"
check "a Stop hook arms the waiter" 'await.sh\" --hook' "$w"
check "waking the chat" '"asyncRewake":true' "$w"
check "with a long enough timeout" '"timeout":86400' "$w"
# the events Herdr 0.9.5 was seen to run plugin hooks for
H_VERIFIED=" pane.agent_status_changed pane.closed pane.exited pane.moved tab.closed tab.renamed workspace.closed workspace.created workspace.renamed worktree.removed "
bad=""
while IFS= read -r ev; do
    case "$H_VERIFIED" in *" $ev "*) ;; *) bad="$bad $ev" ;; esac
done < <(sed -n 's/^on = "\(.*\)"$/\1/p' "$PLUGIN/herdr-plugin.toml")
check "every Herdr event the plugin hooks is a verified one" "[]" "[$bad]"
for ev in pane.agent_status_changed pane.closed pane.exited tab.closed workspace.closed; do
    check "the plugin listens to $ev" "on = \"$ev\"" "$(cat "$PLUGIN/herdr-plugin.toml")"
done


echo "== hooks: the signal is not on the panel path =="
# hook.sh runs on the panel path (no gh, no tick); the notify.sh signal it leaves behind must look
# again with a tick, so it does not inherit HERDR_GRAPH_PANEL
cp -R "$PLUGIN/scripts" "$H_TMP/scripts-copy"
# shellcheck disable=SC2016  # the spy expands it when it runs
printf '#!/usr/bin/env bash\nprintf "%%s\\n" "${HERDR_GRAPH_PANEL:-unset}" >"%s/signal.env"\n' "$H_TMP" >"$H_TMP/scripts-copy/notify.sh"
hs lane node --repo "$H_REPO" --lane h --node investigate --status running --agent claude-h >/dev/null 2>&1
printf '{"prompt":"go on"}' | (cd "$H_TMP" && PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$H_TMP" HERDR_ENV=1 HERDR_PANE_ID=w1:p2 bash "$H_TMP/scripts-copy/hook.sh" prompt >/dev/null 2>&1)
for _ in 1 2 3 4 5 6 7 8 9 10; do [ -s "$H_TMP/signal.env" ] && break; sleep 0.5; done
check "the signal runs without HERDR_GRAPH_PANEL" "unset" "$(cat "$H_TMP/signal.env" 2>/dev/null)"
# the hook leaves its work behind (lane.sh tab-answer and its tick, from the copy): it ends before the folder goes
hbusy() { ps -A -o args= 2>/dev/null | awk -v d="$H_TMP/scripts-copy/" 'index($0, d) && !/awk/ { f = 1 } END { exit !f }'; }
q=0; for ((i = 0; i < 600 && q < 5; i++)); do if hbusy; then q=0; else q=$((q + 1)); fi; sleep 0.1; done
unset -f hbusy

rm -rf "$H_TMP"
export XDG_STATE_HOME="$H_STATE_OLD"
unset -f hs hook hc hcmd
