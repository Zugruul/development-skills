#!/usr/bin/env bash
# section-mergepermission.sh -- sourced by run-tests.sh; do not run standalone.
# While auto-merge is on, Claude Code's permission check (auto mode's classifier) must not stop
# merge.sh: merge-permission.sh writes one narrow allow rule for this plugin's merge.sh into the
# orchestrator folder's .claude/settings.local.json (never the global settings, a backup first), and
# its status line (start.sh, resume.sh) says AUTOMERGE PERMISSION MISSING with the fix.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

P_TMP="$(mktemp -d)"
P_HOME="$P_TMP/home"
P_DIR="$P_TMP/orch"
P_STATE="$P_TMP/state"
mkdir -p "$P_HOME" "$P_DIR" "$P_STATE"
MP="$PLUGIN/scripts/merge-permission.sh"
P_RULE="Bash(bash $PLUGIN/scripts/merge.sh *)"
# mp: run merge-permission.sh in the orchestrator's folder with a throwaway HOME and state
mp() { (cd "$P_DIR" && env -u CLAUDECODE -u CLAUDE_PROJECT_DIR HOME="$P_HOME" XDG_STATE_HOME="$P_STATE" "$@"); }
P_SET="$P_DIR/.claude/settings.local.json"

echo "== merge-permission: write the allow rule =="
out="$(mp bash "$MP" on 2>&1)"; rc=$?
check_rc "on: exit 0" 0 "$rc"
check "it says what it wrote" "PERMISSION WRITTEN" "$out"
check "the rule names this plugin's merge.sh, no wildcard path" "$P_RULE" "$(jq -r '.permissions.allow[]' "$P_SET")"
check "the quoted form too" "Bash(bash \"$PLUGIN/scripts/merge.sh\" *)" "$(jq -r '.permissions.allow[]' "$P_SET")"
check_absent "never a wildcard bash rule" 'Bash(bash *' "$(jq -r '.permissions.allow[]' "$P_SET")"
check_absent "the global settings are untouched" "allow" "$(cat "$P_HOME/.claude/settings.json" 2>/dev/null)"

echo "== merge-permission: idempotent, keeps other keys, backup first =="
jq '.env = {"X": "1"} | .permissions.allow += ["Bash(ls:*)"]' "$P_SET" >"$P_SET.t" && mv "$P_SET.t" "$P_SET"
out="$(mp bash "$MP" on 2>&1)"; rc=$?
check_rc "on again: exit 0" 0 "$rc"
check "on again: already set" "ALREADY SET" "$out"
check "on again: no duplicate rule" "2" "$(jq '[.permissions.allow[] | select(test("merge.sh"))] | length' "$P_SET")"
check "on again: no backup when nothing changes" "0" "$(find "$P_DIR/.claude" -name 'settings.local.json.bak.*' | wc -l | tr -d ' ')"
jq '.permissions.allow = ["Bash(ls:*)"]' "$P_SET" >"$P_SET.t" && mv "$P_SET.t" "$P_SET"
out="$(mp bash "$MP" on 2>&1)"; rc=$?
check_rc "on over an existing file: exit 0" 0 "$rc"
check "it names the backup" "backup:" "$out"
check "a backup holds the old file" "1" "$(find "$P_DIR/.claude" -name 'settings.local.json.bak.*' | wc -l | tr -d ' ')"
check "other keys stay" '"X": "1"' "$(cat "$P_SET")"
check "other rules stay" "Bash(ls:*)" "$(cat "$P_SET")"

echo "== merge-permission: refusals =="
printf '{ not json' >"$P_SET"
out="$(mp bash "$MP" on 2>&1)"; rc=$?
check_rc "bad JSON: refused" 1 "$rc"
check "bad JSON: nothing changed" "nothing was changed" "$out"
check "bad JSON: the file stays as it was" "{ not json" "$(cat "$P_SET")"
out="$(cd "$P_HOME" && env -u CLAUDECODE HOME="$P_HOME" XDG_STATE_HOME="$P_STATE" bash "$MP" on 2>&1)"; rc=$?
check_rc "the home folder: refused" 1 "$rc"
check "the home folder: names the global settings" "global" "$out"
check "the home folder: no file written" "absent" "$([ -e "$P_HOME/.claude/settings.local.json" ] && echo present || echo absent)"
out="$(mp bash "$MP" bogus 2>&1)"; rc=$?
check_rc "an unknown command is a usage error" 2 "$rc"
rm -f -- "$P_SET"

echo "== merge-permission: the preflight line =="
sess_file="$P_STATE/herdr-graph/sessions/ptest.yaml"
mkdir -p "$(dirname "$sess_file")"
printf 'automerge:\n  session: "off"\n  repos: {}\n  lanes: {}\n' >"$sess_file"
out="$(mp env CLAUDECODE=1 bash "$MP" status --session ptest 2>&1)"; rc=$?
check_rc "status: exit 0" 0 "$rc"
check "auto-merge off: not needed" "AUTOMERGE PERMISSION NOT NEEDED" "$out"
printf 'automerge:\n  session: "off"\n  repos:\n    /some/repo: "on"\n  lanes: {}\n' >"$sess_file"
out="$(mp env CLAUDECODE=1 bash "$MP" status --session ptest 2>&1)"
check "auto-merge on for a repository, no rule: missing" "AUTOMERGE PERMISSION MISSING" "$out"
check "the missing line names the fix command" "merge-permission.sh on --dir $P_DIR" "$out"
printf 'automerge:\n  session: "on"\n' >"$sess_file"
out="$(mp env CLAUDECODE=1 bash "$MP" status --session ptest 2>&1)"
check "auto-merge on for the session, no rule: missing" "AUTOMERGE PERMISSION MISSING" "$out"
mp bash "$MP" on >/dev/null 2>&1
out="$(mp env CLAUDECODE=1 bash "$MP" status --session ptest 2>&1)"
check "with the rule: ok" "AUTOMERGE PERMISSION OK" "$out"
rm -f -- "$P_SET"
mkdir -p "$P_HOME/.claude"
jq -n --arg r "$P_RULE" '{permissions: {allow: [$r]}}' >"$P_HOME/.claude/settings.json"
out="$(mp env CLAUDECODE=1 bash "$MP" status --session ptest 2>&1)"
check "a rule the user put in the global settings counts" "AUTOMERGE PERMISSION OK" "$out"
rm -f -- "$P_HOME/.claude/settings.json"
out="$(mp bash "$MP" status --session ptest 2>&1)"
check "outside Claude Code: not checked, and why" "AUTOMERGE PERMISSION NOT CHECKED" "$out"
check "preflight.sh prints the line" "AUTOMERGE PERMISSION" "$(mp env CLAUDECODE=1 GRAPH_SOCAT=true bash "$PLUGIN/scripts/preflight.sh" --session ptest 2>&1)"
check "the settings skill offers the rule when auto-merge turns on" "merge-permission.sh" "$(cat "$PLUGIN/skills/settings/SKILL.md")"

rm -rf -- "${P_TMP:?}"
