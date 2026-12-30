#!/usr/bin/env bash
# section-agentcmd.sh -- sourced by run-tests.sh; do not run standalone.
# Registered agent commands (scripts/src/agentcmd.sh): kind.sh register, unregister and commands, what
# they refuse, how kind.sh picks a registered name, and the engine start, retry and reopen of an agent
# that runs one: the registered command gets the arguments of its schema's kind.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

AC_TMP="$(mktemp -d)"
AC_REPO="$AC_TMP/repo"
git init -q -b main "$AC_REPO" && git -C "$AC_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
AC_BIN="$AC_TMP/bin" && mkdir -p "$AC_BIN"
for k in claude codex claude-enterprise; do printf '#!/bin/sh\nexit 0\n' >"$AC_BIN/$k"; done
# the registered command records the arguments it gets
printf '#!/bin/sh\nprintf "%%s\\n" "$@" >"%s/ran"\n' "$AC_TMP" >"$AC_BIN/claude-unsloth"
chmod +x "$AC_BIN"/*
AC_FILE="$AC_TMP/config/herdr-graph/agent-commands.json"
ac() { local s="$1"; shift; (cd "$AC_REPO" && env -u HERDR_PANE_ID -u HERDR_TAB_ID -u HERDR_WORKSPACE_ID -u HERDR_GRAPH_IN_TICK HERDR_GRAPH_SESSION=ac-test XDG_CONFIG_HOME="$AC_TMP/config" PATH="$FIX/stub-herdr:$AC_BIN:$PATH" HERDR_STUB_DIR="$AC_TMP" HERDR_STUB_KINDS="claude, codex" GRAPH_GH=/nonexistent NO_COLOR=1 HERDR_GRAPH_START_WAIT=5 bash "$PLUGIN/scripts/$s.sh" "$@" 2>&1); }
acst() { printf '%s' "$1" >"$AC_TMP/state.json"; : >"$AC_TMP/calls.log"; }
aclane() { # name
    ac lane new --repo "$AC_REPO" --lane "$1" --pattern solo --idea "build $1" --gate true --branch "feat/$1" >/dev/null
    (cd "$AC_REPO" && HERDR_GRAPH_IN_TICK=1 bash "$PLUGIN/scripts/lane.sh" own --repo "$AC_REPO" --lane "$1" --kind worktree --id x --workspace "w-$1" --path "$AC_REPO" >/dev/null)
}
acst '{}'

echo "== agent commands: register, list, unregister =="
check "register says the name, the schema and the command" "REGISTERED claude-unsloth schema claude runs claude-unsloth" "$(ac kind register claude-unsloth --schema claude)"
out="$(ac kind register codex-work --schema codex --command /opt/none/codex)"
check "a command that is not here is registered with a note" "NOTE NOT INSTALLED: codex-work" "$out"
out="$(ac kind commands)"
check "the list shows it" "COMMAND claude-unsloth schema claude runs claude-unsloth" "$out"
check "the list says what is not installed" "COMMAND codex-work schema codex runs /opt/none/codex (not installed)" "$out"
check "the file holds only names" '{"codex-work":{"schema":"codex","command":"/opt/none/codex"}}' "$(jq -c '.commands | del(."claude-unsloth")' "$AC_FILE")"
check "unregister" "UNREGISTERED codex-work" "$(ac kind unregister codex-work)"
check_absent "it is gone from the list" "codex-work" "$(ac kind commands)"
out="$(ac kind unregister codex-work)"; rc=$?
check_rc "an unknown name is refused" 6 "$rc"

echo "== agent commands: what register refuses =="
before="$(cat "$AC_FILE")"
acno() { local d="$1" w="$2" o r; shift 2; o="$(ac kind register "$@")"; r=$?; check_rc "$d: refused" 2 "$r"; check "$d: why" "$w" "$o"; }
acno "a built-in kind" "built-in agent kind" claude --schema claude
acno "a name with other characters" "a name is" 'My_Claude' --schema claude
acno "a word of the preferred-agents setting" "preferred-agents" review --schema claude
acno "an unknown schema" "--schema must be one of" x1 --schema nope
acno "no schema" "--schema must be one of" x1
acno "a command with arguments" "no arguments" x1 --schema claude --command "claude --model x"
acno "a command with shell characters" "no arguments" x1 --schema claude --command 'claude;id'
acno "a relative path" "no arguments" x1 --schema claude --command ./claude
check "a refused call changes nothing" "$before" "$(cat "$AC_FILE")"

echo "== agent commands: one writer at a time, and a dead writer's lock is taken over =="
acreg() { ac kind register "$1" --schema claude --command claude; }
for i in 1 2 3 4; do acreg "at-once-$i" >"$AC_TMP/reg.$i" & AC_PIDS="${AC_PIDS:-} $!"; done
# shellcheck disable=SC2086  # a list of pids
wait $AC_PIDS
check "registrations at once: each one is kept" "at-once-1 at-once-2 at-once-3 at-once-4" "$(jq -r '[.commands | keys[] | select(startswith("at-once-"))] | join(" ")' "$AC_FILE")"
sleep 0 & AC_DEAD=$!
wait "$AC_DEAD"
mkdir -p "$AC_FILE.lock" && echo "$AC_DEAD" >"$AC_FILE.lock/pid"
check "a lock whose process is gone is taken over" "REGISTERED after-dead" "$(acreg after-dead)"
check "and given back" "absent" "$([ -d "$AC_FILE.lock" ] && echo present || echo absent)"
mkdir -p "$AC_FILE.lock" && echo "$$" >"$AC_FILE.lock/pid"
before="$(cat "$AC_FILE")"
out="$(acreg too-late)"; rc=$?
check_rc "a live holder: refused after the wait" 1 "$rc"
check "it names the holder" "is held by process $$" "$out"
check_eq "nothing is written" "$before" "$(cat "$AC_FILE")"
check "the holder keeps its lock" "$$" "$(cat "$AC_FILE.lock/pid" 2>/dev/null)"
rm -rf "${AC_FILE:?}.lock"
for i in at-once-1 at-once-2 at-once-3 at-once-4 after-dead; do ac kind unregister "$i" >/dev/null; done

echo "== agent commands: kind.sh picks one only when it is named =="
out="$(ac kind --role implementer --list)"
check "the list offers it on request" "CANDIDATE claude-unsloth on-request" "$out"
check "no pick takes it by itself" "KIND claude|" "$(ac kind --role implementer | grep -E '^(KIND|COMMAND)' | tr '\n' '|')"
out="$(ac kind --role implementer --kind claude-unsloth)"
check "--kind takes it: its schema is the kind" "KIND claude" "$out"
check "and the command is named with its path" "COMMAND claude-unsloth $AC_BIN/claude-unsloth" "$out"
check "with the arguments of the schema" "ARGS --settings" "$out"
check "a second opinion takes it too" "COMMAND claude-unsloth" "$(ac kind --role reviewer --scenario second-opinion --kind claude-unsloth)"
check "a review counts it as its schema's kind" "SAME KIND" "$(ac kind --role reviewer --not claude --kind claude-unsloth)"
check "work with a data mark never runs on it" "no profile covers the registered command claude-unsloth" "$(ac kind --role implementer --kind claude-unsloth --data phi)"
out="$(ac session setting preferred-agents "claude-unsloth only" --session ac-test)"
check "preferred-agents takes it" "PREFERRED-AGENTS claude-unsloth only" "$out"
check_absent "with no note, for it is installed" "NOTE" "$out"
check "the preference picks it" "COMMAND claude-unsloth" "$(ac kind --role implementer)"
out="$(ac kind --role reviewer --not claude)"
check "a review with only this one allowed runs on it" "COMMAND claude-unsloth" "$out"
check "and kind diversity is off" "DIVERSITY-OFF" "$out"
ac session setting preferred-agents "claude-unsloth, codex" --session ac-test >/dev/null
ac kind unregister claude-unsloth >/dev/null
out="$(ac kind --role implementer)"
check "unregistered: the setting that names it warns" "WARNING claude-unsloth is not installed" "$out"
check "and the next kind runs" "KIND codex" "$out"
ac session setting preferred-agents clear --session ac-test >/dev/null
out="$(ac kind --role implementer --kind claude-unsloth)"; rc=$?
check_rc "--kind of an unregistered name is refused" 6 "$rc"
check "as a kind that is not installed" "NOT INSTALLED: claude-unsloth" "$out"

echo "== agent commands: engine.sh start runs the registered command =="
ac kind register claude-unsloth --schema claude >/dev/null
aclane u1
acst '{"pane_exec": true}'
out="$(ac engine start --repo "$AC_REPO" --lane u1 --node impl --kind claude-unsloth)"; rc=$?
check_rc "the start works" 0 "$rc"
check "it names the command" "STARTED u1 impl claude-u1-impl (command claude-unsloth)" "$out"
typed="$(jq -r '.panes[].typed[0]' "$AC_TMP/state.json")"
check "the pane's shell gets the command first" "alias claude=$AC_BIN/claude-unsloth" "$typed"
start="$(grep 'agent start claude-u1-impl' "$AC_TMP/calls.log")"
check "then Herdr starts the schema's kind" "--kind claude" "$start"
check "the alias comes before the start" "pane run|agent start" "$(grep -oE '^(pane run|agent start claude-u1)' "$AC_TMP/calls.log" | sed 's/ claude-u1//' | paste -sd'|' -)"
# what the pane's shell does with the two lines: the alias, then the line Herdr types
printf '%s\nclaude %s\n' "$typed" "$(sed -n "s/.* -- //p" <<<"$start" | sed -E "s/(\{.*\})/'\1'/")" >"$AC_TMP/pane.sh"
PATH="$AC_BIN:$PATH" bash -O expand_aliases "$AC_TMP/pane.sh" >/dev/null 2>&1
check "the registered command runs with claude's arguments" '--settings|{"idleCompaction":false' "$(paste -sd'|' - <"$AC_TMP/ran")"
AC_L="$AC_REPO/.git/herdr-graph/u1.yaml"
check "the lane records the kind and the command" "claude claude-unsloth" "$(yq -r '.nodes.impl.kind + " " + ([.owned[] | select(.kind == "agent")][-1].command)' "$AC_L")"

echo "== agent commands: reopen runs the same command; another command is another agent =="
yq -i '.agents."claude-u1-impl" = {"kind": "claude", "session": "sid-1"}' "$AC_L"
AC_ST="$(jq -c '.agents[].agent_status = "idle"' "$AC_TMP/state.json")"
acst '{"pane_exec": true}'
out="$(ac reopen --repo "$AC_REPO" --lane u1 --agent claude-u1-impl)"
check "reopen brings the chat back" "REOPENED u1 claude-u1-impl" "$out"
check "with the registered command" "alias claude=$AC_BIN/claude-unsloth" "$(cat "$AC_TMP/calls.log")"
check "and claude's resume arguments" "-- --resume sid-1 --settings" "$(cat "$AC_TMP/calls.log")"
# in one write, right before the start: a tick would start a waiting node by itself
ac kind register claude-unsloth --schema codex >/dev/null
acst '{"pane_exec": true}'
check "registered again with another schema: refused, never the plain client" "NOT REOPENED: claude-unsloth is registered with schema codex, and this agent is claude" "$(ac reopen --repo "$AC_REPO" --lane u1 --agent claude-u1-impl)"
check_absent "and no agent starts" "agent start claude-u1" "$(cat "$AC_TMP/calls.log")"
ac kind register claude-unsloth --schema claude >/dev/null
acst "$AC_ST"
yq -i 'del(.owned[] | select(.owned_by == "reopened")) | .nodes.impl.status = "waiting"' "$AC_L"
out="$(ac engine start --repo "$AC_REPO" --lane u1 --node impl --kind claude)"
check "a start on another command does not reuse the agent" "it runs another agent command" "$out"
aclane u3
mv "$AC_BIN/claude-unsloth" "$AC_BIN/gone"
acst '{}'
out="$(ac engine start --repo "$AC_REPO" --lane u3 --node impl --kind claude-unsloth)"
check "a command that is gone is refused, never plain claude" "DO u3 start impl implementer; why: kind.sh: NOT INSTALLED: claude-unsloth is registered" "$out"
check_absent "and starts nothing" "agent start claude-u" "$(cat "$AC_TMP/calls.log")"
echo "== agent commands: the skills run the script =="
check "kind-register registers" 'scripts/kind.sh" register <name> --schema <schema>' "$(cat "$PLUGIN/skills/kind-register/SKILL.md")"
check "kind-unregister unregisters" 'scripts/kind.sh" unregister <name>' "$(cat "$PLUGIN/skills/kind-unregister/SKILL.md")"
for f in skills/kind-register/SKILL.md docs/agents.md; do
    check "$f: a shell alias is not found" "is not found" "$(grep -F .zshrc "$PLUGIN/$f")"
    # shellcheck disable=SC2016  # literal text of the script
    check "$f: it shows the script that works" 'exec claude "$@"' "$(cat "$PLUGIN/$f")"
done
declare -F stop_loops >/dev/null 2>&1 && stop_loops
rm -rf "${AC_TMP:?}"
