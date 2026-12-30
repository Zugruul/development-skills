#!/usr/bin/env bash
# shellcheck disable=SC2016  # single quotes: text of commands
# section-chatrules.sh -- sourced by run-tests.sh; do not run standalone.
# The chat rules with a number (references/chat-rules.md): each orchestrator session gets a version one
# time (the start, the resume block, the wake after an update, the next message, a denial), also a session
# that runs while the plugin is updated.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }
# shellcheck source=plugins/herdr-graph-engineering/tests/_chatrules.sh
. "$HERE/_chatrules.sh"

echo "== chat rules: one short file with a number =="
check_rc "its first line is RULES and a number" 0 "$([ -n "$C_N" ] && echo 0 || echo 1)"
check "answer the user first" "Answer the user first" "$(cat "$C_RULES" 2>&1)"
check "no foreground wait" "No foreground wait" "$(cat "$C_RULES" 2>&1)"
check "no poll" "Do not poll" "$(cat "$C_RULES" 2>&1)"
check "a server that the chat starts is registered in the same step" "In the same step in which you start a server" "$(cat "$C_RULES" 2>&1)"
check "with servers.sh add" 'run `servers.sh add --type local' "$(cat "$C_RULES" 2>&1)"
check "also when a command starts it inside" "a command that starts a server inside it" "$(cat "$C_RULES" 2>&1)"
check "removed when the program ends" 'When the program ends, run `servers.sh del`' "$(cat "$C_RULES" 2>&1)"
check "a server that is not a web page too" 'not a web page: `--port 7777/udp` in place of `--link`' "$(cat "$C_RULES" 2>&1)"
check "one command does both" '`servers.sh run --id <name> --port 7777/udp -- <command>` does both' "$(cat "$C_RULES" 2>&1)"
check_rc "short: at most 1500 characters" 0 "$([ "$(wc -c <"$C_RULES")" -le 1500 ] && echo 0 || echo 1)"
check "the orchestrate skill names the file" "\`../../references/chat-rules.md\`" "$(cat "$PLUGIN/skills/orchestrate/SKILL.md")"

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
check "and the AFK text, in one answer" "Open no dialog" "$out"
cs session afk off >/dev/null
check_eq "a lane agent gets no rules" "" "$(chook w1:p2 prompt '{"prompt":"hi"}')"
check_eq "a pane of neither gets none" "" "$(chook w9:p9 prompt '{"prompt":"hi"}')"

echo "== chat rules: session start, resume block, start.sh, wake =="
cold
out="$(printf '{"source":"compact"}' | HERDR_PANE_ID=w1:p1 HERDR_GRAPH_HOOK_WAIT=0 cs resume --hook session-start 2>/dev/null | jq -r .hookSpecificOutput.additionalContext)"
check "the session start hook brings the rules" "Answer the user first" "$out"
check "after a compaction also the rule for a server" "Register each server" "$out"
check_eq "and records them" "$C_N" "$(csess .chatrules.number)"
check_eq "a lane agent's session start brings none" "" "$(printf '{}' | HERDR_PANE_ID=w1:p2 cs resume --hook session-start 2>/dev/null)"
cold
out="$(HERDR_PANE_ID=w1:p1 cs resume 2>/dev/null)"
check "the resume block holds the rules" "Answer the user first" "$out"
check "also the rule for a server" "Register each server" "$out"
check "and the proof line" "chat rules $C_N: in use, 0 waits stopped" "$out"
check_eq "the chat that ran it has them" "$C_N" "$(csess .chatrules.number)"
cold
cs resume --session graph >/dev/null 2>&1
check_eq "resume.sh outside the orchestrator's pane records nothing" "null" "$(csess .chatrules.number)"
check "start.sh prints the rules" "Answer the user first" "$(HERDR_PANE_ID=w1:p1 cs start 2>&1)"
check_eq "and records them" "$C_N" "$(csess .chatrules.number)"
cwake() { # the wake after a reload: what is typed into the chat
    jq '.agents.o.screen = "❯ /reload-plugins\n  ⎿  Reloaded: 5 plugins\n────────\n› \n────────" | del(.agents.o.last_prompt) | .agents.o.agent_status = "idle"' "$C_TMP/state.json" >"$C_TMP/s.new" && mv "$C_TMP/s.new" "$C_TMP/state.json"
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
# shellcheck disable=SC2034  # cs (_chatrules.sh) reads it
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

chat_done
