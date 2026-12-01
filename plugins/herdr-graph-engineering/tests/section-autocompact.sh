#!/usr/bin/env bash
# section-autocompact.sh -- sourced by run-tests.sh; do not run standalone.
# Auto-compaction at 40% of the context for the orchestrator: autocompact.sh checks the running
# chat, prints how to turn it on for Claude Code, Codex and OpenCode, and writes a settings file
# only with --write (never the user's global ~/.claude settings). The compaction hooks keep firing
# on an automatic compaction, so the state survives it.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

A_TMP="$(mktemp -d)"
A_HOME="$A_TMP/home"
A_DIR="$A_TMP/orch"
mkdir -p "$A_HOME" "$A_DIR"
# ac: run autocompact.sh with a throwaway HOME and none of the compaction variables of this shell.
ac() { (cd "$A_DIR" && env -u CLAUDE_AUTOCOMPACT_PCT_OVERRIDE -u DISABLE_AUTO_COMPACT -u DISABLE_COMPACT -u CLAUDECODE HOME="$A_HOME" "$@"); }
AC="$PLUGIN/scripts/autocompact.sh"
empty() { if [ -z "$(ls -A "$1")" ]; then echo empty; else ls -A "$1"; fi; }

echo "== autocompact: check the running chat =="
out="$(ac env CLAUDECODE=1 CLAUDE_AUTOCOMPACT_PCT_OVERRIDE=40 bash "$AC" check 2>&1)"; rc=$?
check_rc "on at 40%: exit 0" 0 "$rc"
check "it says it is on" "AUTOCOMPACT ON 40%" "$out"
out="$(ac env CLAUDECODE=1 CLAUDE_AUTOCOMPACT_PCT_OVERRIDE=30 bash "$AC" check 2>&1)"; rc=$?
check_rc "lower than asked is still on" 0 "$rc"
check "and says the real value" "AUTOCOMPACT ON 30%" "$out"
out="$(ac env CLAUDECODE=1 bash "$AC" check 2>&1)"; rc=$?
check_rc "not set: exit 1" 1 "$rc"
check "it says it is off" "AUTOCOMPACT OFF" "$out"
check "it names the variable" "CLAUDE_AUTOCOMPACT_PCT_OVERRIDE=40" "$out"
check "it points at the print step" "autocompact.sh" "$out"
out="$(ac env CLAUDECODE=1 CLAUDE_AUTOCOMPACT_PCT_OVERRIDE=80 bash "$AC" check 2>&1)"; rc=$?
check_rc "higher than asked: exit 1" 1 "$rc"
check "it says it compacts later than asked" "AUTOCOMPACT OFF" "$out"
out="$(ac env CLAUDECODE=1 CLAUDE_AUTOCOMPACT_PCT_OVERRIDE=40 DISABLE_AUTO_COMPACT=1 bash "$AC" check 2>&1)"; rc=$?
check_rc "auto-compaction disabled: exit 1" 1 "$rc"
check "it names what disables it" "DISABLE_AUTO_COMPACT" "$out"
out="$(ac env CLAUDECODE=1 CLAUDE_AUTOCOMPACT_PCT_OVERRIDE=25 bash "$AC" check --pct 25 2>&1)"; rc=$?
check_rc "--pct changes the target" 0 "$rc"
out="$(ac bash "$AC" check 2>&1)"; rc=$?
check_rc "outside Claude Code: exit 1" 1 "$rc"
check "it cannot tell there" "AUTOCOMPACT UNKNOWN" "$out"
out="$(ac bash "$AC" check --pct 0 2>&1)"; rc=$?
check_rc "--pct must be 1 to 100" 2 "$rc"
out="$(ac bash "$AC" check --pct abc 2>&1)"; rc=$?
check_rc "--pct must be a number" 2 "$rc"
out="$(ac bash "$AC" bogus 2>&1)"; rc=$?
check_rc "an unknown command is a usage error" 2 "$rc"

echo "== autocompact: print how, per client =="
out="$(ac bash "$AC" 2>&1)"; rc=$?
check_rc "print is the default and succeeds" 0 "$rc"
check "claude: launch the orchestrator with the variable" "CLAUDE_AUTOCOMPACT_PCT_OVERRIDE=40 claude" "$out"
check "claude: or a settings file for the orchestrator's folder" "$A_DIR/.claude/settings.local.json" "$out"
check "claude: the settings snippet" '"CLAUDE_AUTOCOMPACT_PCT_OVERRIDE": "40"' "$out"
check "claude: how to write it" "--write" "$out"
check "codex: the token limit" "model_auto_compact_token_limit" "$out"
check "codex: 40% of a 400k window" "160000" "$(ac bash "$AC" print --window 400000 2>&1)"
check "opencode: a 60% reserve of a 400k window, in tokens (1.19.4 takes no share)" '"reserved": 240000' "$out"
check_absent "opencode: not the buffer key, which OpenCode 1.19.4 drops without a word" '"buffer"' "$out"
check "opencode: says which models it works for" "input limit" "$out"
check "opencode: the plugin brings the resume block back" "herdr-graph.js" "$out"
check "codex: its trusted hooks bring the resume block back" "trusted" "$out"
check_absent "codex: no longer said to have no hook" "no hook here" "$out"
check "print writes nothing" "no" "$([ -e "$A_DIR/.claude" ] && echo yes || echo no)"
check "print never touches the home folder" "empty" "$(empty "$A_HOME")"
out="$(ac bash "$AC" print --pct 50 2>&1)"
check "--pct reaches every client" "CLAUDE_AUTOCOMPACT_PCT_OVERRIDE=50 claude" "$out"
check "--pct reaches opencode" '"reserved": 200000' "$out"

echo "== autocompact: --write, only to the orchestrator folder's local settings =="
SL="$A_DIR/.claude/settings.local.json"
out="$(ac bash "$AC" print --write 2>&1)"; rc=$?
check_rc "--write succeeds" 0 "$rc"
check "it says what it wrote" "SETTINGS WRITTEN" "$out"
check "the setting is in the file" "40" "$(jq -r '.env.CLAUDE_AUTOCOMPACT_PCT_OVERRIDE' "$SL" 2>&1)"
check "it says when it applies" "next" "$out"
check "the home folder is untouched" "empty" "$(empty "$A_HOME")"
out="$(ac bash "$AC" print --write 2>&1)"; rc=$?
check_rc "writing again is fine" 0 "$rc"
check "and changes nothing" "ALREADY SET" "$out"
printf '{"permissions":{"allow":["Bash(ls)"]},"env":{"FOO":"1"}}\n' >"$SL"
out="$(ac bash "$AC" print --write 2>&1)"
check "it keeps the other settings" '["Bash(ls)"]' "$(jq -c '.permissions.allow' "$SL")"
check "it keeps the other env" "1" "$(jq -r '.env.FOO' "$SL")"
check "it adds the variable" "40" "$(jq -r '.env.CLAUDE_AUTOCOMPACT_PCT_OVERRIDE' "$SL")"
check "it backs the file up first" "backup" "$out"
check "the backup is the old file" "1" "$(find "$A_DIR/.claude" -name 'settings.local.json.bak.*' | wc -l | tr -d ' ')"
printf 'not json' >"$SL"
out="$(ac bash "$AC" print --write 2>&1)"; rc=$?
check_rc "a broken settings file is refused" 1 "$rc"
check "and left as it was" "not json" "$(cat "$SL")"
out="$(ac bash "$AC" print --write --dir "$A_HOME" 2>&1)"; rc=$?
check_rc "the home folder is refused" 1 "$rc"
check "it says why" "global" "$out"
check "nothing is written there" "empty" "$(empty "$A_HOME")"
mkdir -p "$A_TMP/other"
out="$(ac bash "$AC" print --write --dir "$A_TMP/other" 2>&1)"; rc=$?
check_rc "--dir picks the folder" 0 "$rc"
check "the file is in that folder" "40" "$(jq -r '.env.CLAUDE_AUTOCOMPACT_PCT_OVERRIDE' "$A_TMP/other/.claude/settings.local.json" 2>&1)"

echo "== autocompact: the state survives an automatic compaction =="
HJ="$PLUGIN/hooks/hooks.json"
check "the pre-compact hook fires on automatic and manual compaction" "any" "$(jq -r '.hooks.PreCompact[0].matcher // "" | if . == "" or . == "*" then "any" else . end' "$HJ" 2>&1)"
check "the session-start hook fires after any compaction" "compact" "$(jq -r '.hooks.SessionStart[0].matcher' "$HJ" 2>&1)"

echo "== autocompact: the skill and the docs =="
orch="$(cat "$PLUGIN/skills/orchestrate/SKILL.md" "$PLUGIN"/references/*.md)"
check "orchestrate: checks auto-compaction at the start" 'autocompact.sh" check' "$orch"
check "orchestrate: compacts at 40%" "40%" "$orch"
check "auto-compact: on writes after a backup" "backup" "$(cat "$PLUGIN/skills/auto-compact/SKILL.md" 2>/dev/null)"
rd="$(cat "$PLUGIN/README.md")"
check "README: the Claude Code variable" "CLAUDE_AUTOCOMPACT_PCT_OVERRIDE" "$rd"
check "README: codex" "model_auto_compact_token_limit" "$rd"
check "README: opencode" "compaction" "$rd"
check "README: the script" "autocompact.sh" "$rd"


echo "== autocompact: on, off and status, only in the orchestrator folder's local settings =="
A_ON="$A_TMP/onoff"
mkdir -p "$A_ON"
SO="$A_ON/.claude/settings.local.json"
out="$(ac bash "$AC" status --dir "$A_ON" 2>&1)"; rc=$?
check_rc "status with nothing set: exit 0" 0 "$rc"
check "status: the running chat" "AUTOCOMPACT UNKNOWN" "$out"
check "status: the local settings say not set" "LOCAL SETTINGS not set" "$out"
check "status writes nothing" "no" "$([ -e "$A_ON/.claude" ] && echo yes || echo no)"
out="$(ac bash "$AC" on --dir "$A_ON" 2>&1)"; rc=$?
check_rc "on succeeds" 0 "$rc"
check "on: 40 by default" "40" "$(jq -r '.env.CLAUDE_AUTOCOMPACT_PCT_OVERRIDE' "$SO" 2>&1)"
check "on: says what it wrote" "SETTINGS WRITTEN" "$out"
check "on: the home folder is untouched" "empty" "$(empty "$A_HOME")"
out="$(ac bash "$AC" on 35 --dir "$A_ON" 2>&1)"; rc=$?
check_rc "on with a percentage succeeds" 0 "$rc"
check "on 35: the file holds 35" "35" "$(jq -r '.env.CLAUDE_AUTOCOMPACT_PCT_OVERRIDE' "$SO" 2>&1)"
check "on 35: the old file is backed up" "backup" "$out"
out="$(ac bash "$AC" on --pct 30 --dir "$A_ON" 2>&1)"
check "on --pct: the file holds 30" "30" "$(jq -r '.env.CLAUDE_AUTOCOMPACT_PCT_OVERRIDE' "$SO" 2>&1)"
out="$(ac bash "$AC" on 0 --dir "$A_ON" 2>&1)"; rc=$?
check_rc "on 0: a usage error" 2 "$rc"
out="$(ac env CLAUDECODE=1 bash "$AC" status --dir "$A_ON" 2>&1)"; rc=$?
check_rc "status with the file set: exit 0" 0 "$rc"
check "status: the local settings value" "LOCAL SETTINGS CLAUDE_AUTOCOMPACT_PCT_OVERRIDE=30" "$out"
check "status: the running chat is still off until a restart" "AUTOCOMPACT OFF" "$out"
check "status: names the file" "$SO" "$out"
jq '.env.FOO = "1" | .permissions = {"allow": ["Bash(ls)"]}' "$SO" >"$SO.t" && mv "$SO.t" "$SO"
nb="$(find "$A_ON/.claude" -name 'settings.local.json.bak.*' | wc -l | tr -d ' ')"
out="$(ac bash "$AC" off --dir "$A_ON" 2>&1)"; rc=$?
check_rc "off succeeds" 0 "$rc"
check "off: says what it removed" "SETTINGS REMOVED" "$out"
check "off: the variable is gone" "gone" "$(jq -r '.env.CLAUDE_AUTOCOMPACT_PCT_OVERRIDE // "gone"' "$SO" 2>&1)"
check "off: the other env stays" "1" "$(jq -r '.env.FOO' "$SO")"
check "off: the other settings stay" '["Bash(ls)"]' "$(jq -c '.permissions.allow' "$SO")"
check "off: a backup first" "$((nb + 1))" "$(find "$A_ON/.claude" -name 'settings.local.json.bak.*' | wc -l | tr -d ' ')"
out="$(ac bash "$AC" off --dir "$A_ON" 2>&1)"; rc=$?
check_rc "off again is fine" 0 "$rc"
check "off again: nothing to do" "ALREADY OFF" "$out"
printf '{"env":{"CLAUDE_AUTOCOMPACT_PCT_OVERRIDE":"40"}}\n' >"$SO"
ac bash "$AC" off --dir "$A_ON" >/dev/null 2>&1
check "off: an env left empty is dropped" "null" "$(jq -c '.env' "$SO")"
mkdir -p "$A_TMP/none"
out="$(ac bash "$AC" off --dir "$A_TMP/none" 2>&1)"; rc=$?
check_rc "off with no file: exit 0" 0 "$rc"
check "off with no file: nothing to do" "ALREADY OFF" "$out"
check "off with no file creates nothing" "empty" "$(empty "$A_TMP/none")"
printf 'not json' >"$SO"
out="$(ac bash "$AC" off --dir "$A_ON" 2>&1)"; rc=$?
check_rc "off: a broken settings file is refused" 1 "$rc"
check "off: and left as it was" "not json" "$(cat "$SO")"
out="$(ac bash "$AC" on --dir "$A_HOME" 2>&1)"; rc=$?
check_rc "on: the home folder is refused" 1 "$rc"
out="$(ac bash "$AC" off --dir "$A_HOME" 2>&1)"; rc=$?
check_rc "off: the home folder is refused" 1 "$rc"
check "off: it says why" "global" "$out"
check "on and off: nothing written in the home folder" "empty" "$(empty "$A_HOME")"
out="$(ac bash "$AC" status --write 2>&1)"; rc=$?
check_rc "--write belongs to print only" 2 "$rc"

echo "== autocompact: the auto-compact skill =="
SK="$PLUGIN/skills/auto-compact/SKILL.md"
sk="$(cat "$SK" 2>/dev/null)"
check "the skill exists, named after its folder" "name: auto-compact" "$sk"
check "it names its command" "/herdr-graph-engineering:auto-compact" "$sk"
check "on, off and status" 'autocompact.sh" on' "$sk"
check "off runs the script" 'autocompact.sh" off' "$sk"
check "status runs the script" 'autocompact.sh" status' "$sk"
check "on without a percentage recommends 40" "40% (Recommended)" "$sk"
check "only the folder the orchestrator starts in" "the folder the orchestrator starts in" "$sk"
check "never the global settings" "never the global" "$sk"
check "lane agents keep the default" "lane agents keep the default" "$sk"
check "codex" "model_auto_compact_token_limit" "$sk"
check "opencode" "compaction.reserved" "$sk"
check "the argument without the placeholder" "leaves that placeholder as it is" "$sk"
check "the setting lives in the settings table" "| \`auto-compact\` |" "$(cat "$PLUGIN/skills/settings/SKILL.md")"
check "the settings skill names it in its description" "auto-compact" "$(sed -n 's/^description: //p' "$PLUGIN/skills/settings/SKILL.md")"
check "README lists the skill" "| \`auto-compact\` |" "$(cat "$PLUGIN/README.md")"

echo "== autocompact: the startup question =="
OS="$(cat "$PLUGIN/skills/orchestrate/SKILL.md")"
check "orchestrate: asks when check is not ON" "Compact at 40% (Recommended)" "$OS"
check "orchestrate: the answer is a standing answer" "standing answer" "$OS"
check "orchestrate: not after a compaction" "Do not ask it after a compaction" "$OS"
check "orchestrate: points at the skill" "herdr-graph-engineering:auto-compact" "$OS"
check_rc "orchestrate: under 25,000 bytes" 0 "$([ "$(wc -c <"$PLUGIN/skills/orchestrate/SKILL.md")" -lt 25000 ] && echo 0 || echo 1)"

rm -rf "$A_TMP"
