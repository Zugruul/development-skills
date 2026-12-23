#!/usr/bin/env bash
# shellcheck disable=SC2016  # single quotes: text of commands
# section-waitguard.sh -- sourced by run-tests.sh; do not run standalone.
# The hook that denies a foreground wait of 5 s or more in the orchestrator's chat, and only there. It
# never answers "allow". The count of the denied waits, the rules again, one NEEDS YOU item, the setting.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }
# shellcheck source=plugins/herdr-graph-engineering/tests/_chatrules.sh
. "$HERE/_chatrules.sh"

echo "== wait hook: it denies a foreground wait in the orchestrator's chat =="
for c in 'sleep 45' 'sleep 45; ls' 'until test -f x; do sleep 2; done' "bash -c 'sleep 30'" '(sleep 30)' 'gh run watch 1' 'tail -f log' 'npm test -- --watch' 'bash /p/wait.sh --timeout 60 --pid 1'; do
    cs session chat-rules given --fresh >/dev/null
    out="$(chook w1:p1 send "$(cbash "$c")")"; rc=$?
    check_rc "denied: $c" 2 "$rc"
    check "with the reason" "chat rules $C_N" "$out"
done
check "it names Claude Code's way" "run_in_background" "$out"
check_rc "in two lines at most" 0 "$([ "$(wc -l <<<"$out")" -le 2 ] && echo 0 || echo 1)"
check_absent "it answers no decision of its own on stdout" "permissionDecision" "$out"
for c in 'bash ../../scripts/gate.sh --lane l --node n --pane p' 'kubectl get pods -w' 'docker compose -f a.yml logs -f app'; do
    cs session chat-rules given --fresh >/dev/null
    out="$(chook w1:p1 send "$(cbash "$c")")"; rc=$?
    check_rc "denied: $c" 2 "$rc"
done
out="$(chook w1:p1 send '{"turn_id":"t1","tool_name":"Bash","tool_input":{"command":"sleep 45"}}')"
check_absent "Codex: not the option of another client" "run_in_background" "$out"
check "Codex: its own way" "End your turn" "$out"
out="$(chook w1:p1 send '{"tool_name":"shell","tool_input":{"command":["bash","-lc","sleep 45"]}}')"; rc=$?
check_rc "Codex's list form is read too" 2 "$rc"
out="$(chook w1:p1 send '{"tool_name":"bash","tool_input":{"command":"sleep 45"}}' --client opencode)"; rc=$?
check_rc "OpenCode: denied" 2 "$rc"
check "OpenCode: its own way" "background: true" "$out"

echo "== wait hook: what it lets through, with no output =="
cfree w1:p1 '{"tool_name":"Bash","tool_input":{"command":"sleep 45","run_in_background":true}}' "a command in the background of the client"
cfree w1:p1 '{"tool_name":"shell","tool_input":{"command":"sleep 45","background":true}}' "OpenCode's background option"
cfree w1:p1 '{"tool_name":"Bash","tool_input":{"command":"sleep 45","run_in_background":true,"description":"x"},"agent_id":"a"}' "in a subagent too"
cfree w1:p1 '{"tool_name":"Bash","agent_id":"a1","tool_input":{"command":"sleep 45"}}' "a subagent of the chat: it holds no answer"
cfree w1:p1 '{"tool_name":"Bash","tool_input":{"command":"sleep 45","timeout":3000}}' "a command that the client stops after 3 s"
cfree w1:p1 "$(cbash 'sleep 4')" "a wait under 5 s"
cfree w1:p1 "$(cbash 'git commit -m "sleep 45"')" "a commit message"
cfree w1:p1 "$(cbash $'cat <<\'EOF\'\nsleep 45\nEOF')" "a here-document"
cfree w1:p1 "$(cbash 'cat sleep; ls wait.sh')" "a file name"
cfree w1:p1 "$(cbash 'docker compose -f a.yml logs app')" "the logs of a compose file, with no --follow"
cfree w1:p1 "$(cbash 'bash -n scripts/wait.sh')" "a syntax check of a wait script"
cfree w1:p1 "$(cbash 'grep -rn "sleep 45" .')" "a search"
cfree w1:p1 "$(cbash 'bash gate.sh --lane l --node n --pane p --detach')" "a script with a sleep in it"
cfree w1:p1 'not json, sleep 45' "input that is no JSON"
cfree w1:p2 "$(cbash 'sleep 45')" "a lane agent keeps its waits"
cfree w9:p9 "$(cbash 'sleep 45')" "a pane of neither"
out="$(env -u HERDR_PANE_ID PATH="$FIX/stub-herdr:$PATH" bash "$PLUGIN/scripts/hook.sh" send <<<"$(cbash 'sleep 45')" 2>&1)"; rc=$?
check_rc "outside Herdr" 0 "$rc"
check_eq "nothing is said" "" "$out"
cs session chat-rules given --fresh >/dev/null
chook w1:p1 send "$(cbash 'herdr agent prompt claude-c "hi"')" >/dev/null
check_rc "a direct prompt to an agent is still marked" 0 "$([ -f "$C_TMP/state/herdr-graph/panes/claude-c.sent" ] && echo 0 || echo 1)"

echo "== wait hook: a harmless call starts no process =="
mkdir -p "$C_TMP/spy"
for t in awk jq yq git cat date sed bash sh grep tr; do printf '#!/bin/sh\necho %s >>"%s/spy.log"\n' "$t" "$C_TMP" >"$C_TMP/spy/$t"; chmod +x "$C_TMP/spy/$t"; done
: >"$C_TMP/spy.log"
HERDR_PANE_ID=w1:p1 PATH="$C_TMP/spy" /bin/bash "$PLUGIN/scripts/hook.sh" send <<<"$(cbash 'git status --short')"; rc=$?
check_rc "it ends well" 0 "$rc"
check_eq "with no program run" "" "$(cat "$C_TMP/spy.log")"

echo "== wait hook: the count, the rules again, one NEEDS YOU item =="
cneeds() { csess '[.needs[] | select(.title | test("waits in the foreground"))] | length'; }
cs session chat-rules given --fresh >/dev/null
out="$(chook w1:p1 send "$(cbash 'sleep 45')")"
check_absent "the first denial is short" "Answer the user first" "$out"
check "1 wait" "chat rules $C_N: in use, 1 wait stopped" "$(cs status --text --cached)"
chook w1:p1 send "$(cbash 'sleep 45')" >/dev/null
out="$(chook w1:p1 send "$(cbash 'sleep 45')")"
check "the third in 10 minutes brings the rules again" "Answer the user first" "$out"
check_eq "no NEEDS YOU item yet" 0 "$(cneeds)"
chook w1:p1 send "$(cbash 'sleep 45')" >/dev/null
out="$(chook w1:p1 send "$(cbash 'sleep 45')")"
check_absent "the rules come again one time only" "Answer the user first" "$out"
chook w1:p1 send "$(cbash 'sleep 45')" >/dev/null
check_eq "3 more: one NEEDS YOU item" 1 "$(cneeds)"
check "it names what the user types" "/reload-plugins" "$(csess '[.needs[] | select(.title | test("waits in the foreground"))][0].prompts[0]')"
for _ in 1 2 3 4; do out="$(chook w1:p1 send "$(cbash 'sleep 45')")"; done
check_eq "never a second one" 1 "$(cneeds)"
check_absent "and no rules again" "Answer the user first" "$out"
check "the resume block shows the count" "chat rules $C_N: in use, 10 waits stopped" "$(cs resume --session graph 2>/dev/null)"
cs session chat-rules given --fresh >/dev/null
check "a new chat starts at 0" "in use, 0 waits stopped" "$(cs status --text --cached)"
# three waits, more than 10 minutes apart
for _ in 1 2; do chook w1:p1 send "$(cbash 'sleep 45')" >/dev/null; done
yq -i '.chatrules.recent = [1, 2]' "$C_SESS/graph.yaml"
check_absent "waits more than 10 minutes apart bring no rules" "Answer the user first" "$(chook w1:p1 send "$(cbash 'sleep 45')")"
cold
out="$(chook w1:p1 send "$(cbash 'sleep 45')")"; rc=$?
check_rc "a chat without the rules is denied too" 2 "$rc"
check "and learns them from the denial" "Answer the user first" "$out"
check_eq "so its next message brings nothing" "" "$(chook w1:p1 prompt '{"prompt":"hi"}')"

echo "== wait hook: the setting =="
check "on by default" "WAIT-GUARD on (default)" "$(cs session setting wait-guard status)"
check "off for the session" "WAIT-GUARD off for this session" "$(cs session setting wait-guard off)"
cfree w1:p1 "$(cbash 'sleep 45')" "off: no wait is stopped"
check "the proof line says so" "the wait hook is off" "$(cs status --text --cached)"
check "in the settings block" "WAIT-GUARD off (session)" "$(cs resume --settings --session graph)"
cs session setting wait-guard on >/dev/null
out="$(chook w1:p1 send "$(cbash 'sleep 45')")"; rc=$?
check_rc "on again" 2 "$rc"
check "the user's default" "WAIT-GUARD on (session)" "$(HERDR_GRAPH_WAIT_GUARD=off cs session setting wait-guard status)"
cs session setting wait-guard on --repo "$C_REPO" >/dev/null 2>&1; rc=$?
check_rc "session scope only" 2 "$rc"
check "the settings table holds it" "| \`wait-guard\` |" "$(cat "$PLUGIN/skills/settings/SKILL.md")"

echo "== wait hook: the guard for data rules decides as before =="
check "its hook entry is the first of PreToolUse" 'guard' "$(jq -r '.hooks.PreToolUse[0].hooks[0].command' "$PLUGIN/hooks/hooks.json")"
check_eq "the wait check never prints a decision" "" "$(grep -n 'permissionDecision\|updatedInput' "$PLUGIN/scripts/hook.sh" "$PLUGIN/scripts/src/chatrules.sh" 2>&1)"

echo "== wait hook: OpenCode's adapter =="
if ! command -v node >/dev/null 2>&1; then
    check "node is on PATH, to test the OpenCode adapter" "yes" "no"
else
    cdrive() { # PANE ARGS-JSON [SESSION] [TOOL]
        (cd "$C_TMP" && PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$C_TMP" HERDR_ENV=1 HERDR_GRAPH_NO_SIGNAL=1 HERDR_PANE_ID="$1" \
            node "$FIX/opencode-driver.mjs" "$PLUGIN/opencode/herdr-graph.js" "$(jq -cn --argjson a "$2" --arg s "${3:-ses_main}" --arg t "${4:-bash}" \
                '{sessions: {ses_main: {}, ses_child: {parentID: "ses_main"}}, steps: [{tool: {name: $t, session: $s, args: $a}}]}')" 2>&1)
    }
    out="$(cdrive w1:p1 '{"command":"sleep 45"}')"
    check "the orchestrator's wait is denied" "TOOL bash denied: " "$out"
    check "with the way of this client" "background: true" "$out"
    check "also for the tool named shell" "TOOL shell denied: " "$(cdrive w1:p1 '{"command":"sleep 45"}' ses_main shell)"
    check "in the background: allowed" "TOOL bash allowed" "$(cdrive w1:p1 '{"command":"sleep 45","background":true}')"
    check "a commit message: allowed" "TOOL bash allowed" "$(cdrive w1:p1 '{"command":"git commit -m \"sleep 45\""}')"
    check "a subagent: allowed" "TOOL bash allowed" "$(cdrive w1:p1 '{"command":"sleep 45"}' ses_child)"
    check "a subagent's command that names herdr: allowed too" "TOOL bash allowed" "$(cdrive w1:p1 '{"command":"bash /p/herdr-graph-engineering/scripts/gate.sh --lane l --node n --pane p"}' ses_child)"
    check "a lane agent: allowed" "TOOL bash allowed" "$(cdrive w1:p2 '{"command":"sleep 45"}')"
    check "outside Herdr: allowed" "TOOL bash allowed" "$(cdrive "" '{"command":"sleep 45"}')"
fi

chat_done
