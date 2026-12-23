#!/usr/bin/env bash
# shellcheck disable=SC2016  # single quotes: text of commands
# section-chatrules.sh -- sourced by run-tests.sh; do not run standalone.
# The chat rules with a number (references/chat-rules.md): each orchestrator session gets a version one
# time (the start, the resume block, the wake after an update, the next message, a denial), and the
# hook denies a foreground wait of 5 s or more, there only. It never answers "allow".
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

C_TMP="$(cd "$(mktemp -d)" && pwd -P)"
C_REPO="$C_TMP/repo"
git init -q -b main "$C_REPO" && git -C "$C_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
C_STATE_OLD="$XDG_STATE_HOME"; export XDG_STATE_HOME="$C_TMP/state"
C_SESS="$C_TMP/state/herdr-graph/sessions"
cs() { local s="$1"; shift; (cd "$C_TMP" && PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$C_TMP" HERDR_ENV=1 HERDR_GRAPH_NO_SIGNAL=1 XDG_CONFIG_HOME="$C_TMP/cfg" bash "${C_SC:-$PLUGIN/scripts}/$s.sh" "$@"); }
# chook PANE EVENT JSON [ARGS...]: stdout and stderr together, the hook's exit code
chook() { local pane="$1" ev="$2" j="$3"; shift 3; HERDR_PANE_ID="$pane" cs hook "$ev" "$@" <<<"$j" 2>&1; }
cbash() { jq -cn --arg c "$1" '{tool_name: "Bash", tool_input: {command: $c}}'; }
csess() { jq -r "$1" "$C_SESS/${2:-graph}.json"; }
# cold: the session has got no rules
cold() { cs session chat-rules forget >/dev/null; }
printf '%s' '{"agents": {"a": {"name": "claude-c", "pane_id": "w1:p2", "agent": "claude", "agent_status": "working"}, "o": {"name": "graph", "pane_id": "w1:p1", "agent": "claude", "agent_status": "idle", "screen": "────────\n› \n────────"}}}' >"$C_TMP/state.json"
cs session set --key pane --value w1:p1 >/dev/null
cs session set --key orchestrator --value graph >/dev/null
cs lane new --repo "$C_REPO" --lane c --pattern investigate --idea x --owner graph >/dev/null
cs lane node --repo "$C_REPO" --lane c --node investigate --status running --agent claude-c >/dev/null
C_RULES="$PLUGIN/references/chat-rules.md"
C_N="$(sed -n '1s/^RULES \([0-9][0-9]*\)$/\1/p' "$C_RULES" 2>/dev/null)"

echo "== chat rules: one short file with a number =="
check_rc "its first line is RULES and a number" 0 "$([ -n "$C_N" ] && echo 0 || echo 1)"
check "answer the user first" "Answer the user first" "$(cat "$C_RULES" 2>&1)"
check "no foreground wait" "No foreground wait" "$(cat "$C_RULES" 2>&1)"
check "no poll" "Do not poll" "$(cat "$C_RULES" 2>&1)"
check_rc "short: at most 1500 characters" 0 "$([ "$(wc -c <"$C_RULES")" -le 1500 ] && echo 0 || echo 1)"
check "the orchestrate skill names the file" "references/chat-rules.md" "$(cat "$PLUGIN/skills/orchestrate/SKILL.md")"

echo "== chat rules: the next message brings them, one time =="
check "before: not in the chat yet" "chat rules $C_N: not in the chat yet" "$(cs status --text --cached)"
out="$(chook w1:p1 prompt '{"prompt":"how is it going?"}')"
check "a session with no number gets the rules with the next message" "Answer the user first" "$(jq -r .hookSpecificOutput.additionalContext <<<"$out")"
check "as added context" "UserPromptSubmit" "$(jq -r .hookSpecificOutput.hookEventName <<<"$out")"
check_eq "the session file records the number" "$C_N" "$(csess .chatrules.number)"
check_rc "and when" 0 "$([[ "$(csess .chatrules.at)" =~ ^20[0-9-]+T[0-9:]+Z$ ]] && echo 0 || echo 1)"
check_eq "a session that is up to date gets nothing" "" "$(chook w1:p1 prompt '{"prompt":"and now?"}')"
check "status.sh shows the proof" "chat rules $C_N: in use, 0 waits stopped" "$(cs status --text --cached)"
# an older number: the session got the rules of an older release
yq -i '.chatrules.number = 0' "$C_SESS/graph.yaml"
out="$(chook w1:p1 prompt '{"prompt":"graph: c/investigate blocked"}')"
check "a session with an older number gets them, also with the watcher's message" "RULES $C_N" "$out"
check_eq "one time" "" "$(chook w1:p1 prompt '{"prompt":"graph: c/investigate blocked"}')"
cold; cs session afk on >/dev/null
out="$(chook w1:p1 prompt '{"prompt":"hi"}' | jq -r .hookSpecificOutput.additionalContext)"
check "under AFK: the rules" "Answer the user first" "$out"
check "and the AFK text, in one answer" "Open no question dialog" "$out"
cs session afk off >/dev/null
check_eq "a lane agent gets no rules" "" "$(chook w1:p2 prompt '{"prompt":"hi"}')"
check_eq "a pane of neither gets none" "" "$(chook w9:p9 prompt '{"prompt":"hi"}')"

echo "== chat rules: session start, resume block, start.sh, wake =="
cold
out="$(printf '{"source":"compact"}' | HERDR_PANE_ID=w1:p1 HERDR_GRAPH_HOOK_WAIT=0 cs resume --hook session-start 2>/dev/null | jq -r .hookSpecificOutput.additionalContext)"
check "the session start hook brings the rules" "Answer the user first" "$out"
check_eq "and records them" "$C_N" "$(csess .chatrules.number)"
check_eq "a lane agent's session start brings none" "" "$(printf '{}' | HERDR_PANE_ID=w1:p2 cs resume --hook session-start 2>/dev/null)"
cold
out="$(HERDR_PANE_ID=w1:p1 cs resume 2>/dev/null)"
check "the resume block holds the rules" "Answer the user first" "$out"
check "and the proof line" "chat rules $C_N: in use, 0 waits stopped" "$out"
check_eq "the chat that ran it has them" "$C_N" "$(csess .chatrules.number)"
cold
cs resume --session graph >/dev/null 2>&1
check_eq "resume.sh outside the orchestrator's pane records nothing" "null" "$(csess .chatrules.number)"
check "start.sh prints the rules" "Answer the user first" "$(HERDR_PANE_ID=w1:p1 cs start 2>&1)"
check_eq "and records them" "$C_N" "$(csess .chatrules.number)"
cwake() { # the wake after a reload: what is typed into the chat
    jq '.agents.o.screen = "❯ /reload-plugins\n  ⎿  Reloaded: 5 plugins\n────────\n› \n────────" | del(.agents.o.last_prompt)' "$C_TMP/state.json" >"$C_TMP/s.new" && mv "$C_TMP/s.new" "$C_TMP/state.json"
    rm -f "$C_SESS/graph.events.json"
    cs notify push --session graph >/dev/null 2>&1
    jq -r '.agents.o.last_prompt // "none"' "$C_TMP/state.json"
}
cold
out="$(cwake)"
check "the wake after an update brings the rules" "Answer the user first" "$out"
check_eq "in one line" 1 "$(wc -l <<<"$out" | tr -d ' ')"
check_eq "and records them" "$C_N" "$(csess .chatrules.number)"
out="$(cwake)"
check "a session that has them: the wake" "plugins reloaded" "$out"
check_absent "without the rules" "Answer the user first" "$out"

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
out="$(chook w1:p1 send '{"turn_id":"t1","tool_name":"Bash","tool_input":{"command":"sleep 45"}}')"
check_absent "Codex: not the option of another client" "run_in_background" "$out"
check "Codex: its own way" "End your turn" "$out"
out="$(chook w1:p1 send '{"tool_name":"shell","tool_input":{"command":["bash","-lc","sleep 45"]}}')"; rc=$?
check_rc "Codex's list form is read too" 2 "$rc"
out="$(chook w1:p1 send '{"tool_name":"bash","tool_input":{"command":"sleep 45"}}' --client opencode)"; rc=$?
check_rc "OpenCode: denied" 2 "$rc"
check "OpenCode: its own way" "background: true" "$out"

echo "== wait hook: what it lets through, with no output =="
cfree() { local o r; o="$(chook "$1" send "$2")"; r=$?; check_rc "$3" 0 "$r"; check_eq "and says nothing" "" "$o"; }
cfree w1:p1 '{"tool_name":"Bash","tool_input":{"command":"sleep 45","run_in_background":true}}' "a command in the background of the client"
cfree w1:p1 '{"tool_name":"shell","tool_input":{"command":"sleep 45","background":true}}' "OpenCode's background option"
cfree w1:p1 '{"tool_name":"Bash","tool_input":{"command":"sleep 45","run_in_background":true,"description":"x"},"agent_id":"a"}' "in a subagent too"
cfree w1:p1 '{"tool_name":"Bash","agent_id":"a1","tool_input":{"command":"sleep 45"}}' "a subagent of the chat: it holds no answer"
cfree w1:p1 '{"tool_name":"Bash","tool_input":{"command":"sleep 45","timeout":3000}}' "a command that the client stops after 3 s"
cfree w1:p1 "$(cbash 'sleep 4')" "a wait under 5 s"
cfree w1:p1 "$(cbash 'git commit -m "sleep 45"')" "a commit message"
cfree w1:p1 "$(cbash $'cat <<\'EOF\'\nsleep 45\nEOF')" "a here-document"
cfree w1:p1 "$(cbash 'cat sleep; ls wait.sh')" "a file name"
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
check_rc "a direct prompt to an agent is still marked" 0 "$(ls "$C_TMP/state/herdr-graph"/*/*claude-c* "$C_TMP/state/herdr-graph"/*claude-c* >/dev/null 2>&1 && echo 0 || find "$C_TMP/state" -name '*claude_c*' -o -name '*claude-c*' | grep -q . && echo 0 || echo 1)"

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
check "its hook entry is the first of PreToolUse" 'data-rules.sh" guard' "$(sed 's/\\//g' <<<"$(jq -r '.hooks.PreToolUse[0].hooks[0].command' "$PLUGIN/hooks/hooks.json")")"
check_eq "the wait check never prints a decision" "" "$(grep -n 'permissionDecision\|updatedInput' "$PLUGIN/scripts/hook.sh" "$PLUGIN/scripts/src/chatrules.sh" 2>&1)"

echo "== an update in the middle of a session =="
# the client keeps the hook files of the copy it loaded (0.9.0, rules 1); Herdr installed a newer copy
# (9.9.0, with the next rules) and the engine loop runs it
C_OLD="$C_TMP/client/herdr-graph-engineering" C_NEW="$C_TMP/cfg/herdr/plugins/github-installations/hge/1-0/checkout/herdr-graph-engineering"
for d in "$C_OLD" "$C_NEW"; do mkdir -p "$d"; cp -R "$PLUGIN/scripts" "$PLUGIN/references" "$PLUGIN/.claude-plugin" "$PLUGIN/patterns" "$PLUGIN/roles" "$d/"; done
cver() { jq --arg v "$2" '.version = $v' "$PLUGIN/.claude-plugin/plugin.json" >"$1/.claude-plugin/plugin.json"; }
cver "$C_OLD" 0.9.0; cver "$C_NEW" 9.9.0
C_NEXT=$((C_N + 1))
sed "1s/.*/RULES $C_NEXT/" "$C_RULES" >"$C_NEW/references/chat-rules.md"
# the old copy knows no wait at all: a rule that a later release adds
printf 'nothingatall\n' >"$C_OLD/scripts/src/wait-words"
sleep 600 & C_LOOP=$!
printf '%s\n' "$C_LOOP" >"$C_TMP/state/herdr-graph/loop.pid"
printf '%s\n' "$C_OLD/scripts" >"$C_TMP/state/herdr-graph/loop.code"
printf '%s\n' "$C_OLD/scripts" >"$C_TMP/state/herdr-graph/copies"
C_SC="$C_OLD/scripts"
check_eq "before the update: the session is up to date" "" "$(chook w1:p1 prompt '{"prompt":"hi"}')"
cfree w1:p1 "$(cbash 'sleep 45')" "and its hook knows no wait"
printf '%s\n' "$C_NEW/scripts" >>"$C_TMP/state/herdr-graph/copies"
printf '%s\n' "$C_NEW/scripts" >"$C_TMP/state/herdr-graph/loop.code"
out="$(chook w1:p1 send "$(cbash 'sleep 45')")"; rc=$?
check_rc "after it, with no reload: a plain sleep is denied by the new copy" 2 "$rc"
check "by the new rules" "chat rules $C_NEXT" "$out"
check_eq "a harmless command still passes" "" "$(chook w1:p1 send "$(cbash 'git status')")"
yq -i ".chatrules.number = $C_N" "$C_SESS/graph.yaml"
check "the next message brings the new rules" "RULES $C_NEXT" "$(chook w1:p1 prompt '{"prompt":"go on"}')"
check_eq "one time" "" "$(chook w1:p1 prompt '{"prompt":"go on"}')"
check_eq "the session file has the new number" "$C_NEXT" "$(csess .chatrules.number)"
unset C_SC
kill "$C_LOOP" 2>/dev/null; wait "$C_LOOP" 2>/dev/null
rm -f "$C_TMP/state/herdr-graph/loop.pid" "$C_TMP/state/herdr-graph/loop.code" "$C_TMP/state/herdr-graph/copies"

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
    check "a lane agent: allowed" "TOOL bash allowed" "$(cdrive w1:p2 '{"command":"sleep 45"}')"
    check "outside Herdr: allowed" "TOOL bash allowed" "$(cdrive "" '{"command":"sleep 45"}')"
fi

stop_loops
rm -rf "${C_TMP:?}"
export XDG_STATE_HOME="$C_STATE_OLD"
unset -f cs chook cbash csess cold cwake cfree cneeds cver cdrive 2>/dev/null
