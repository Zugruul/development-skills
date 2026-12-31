#!/usr/bin/env bash
# section-settingsguard.sh -- sourced by run-tests.sh; do not run standalone.
# The plugin never changes a user's settings by itself: start.sh, resume.sh (every mode), every hook
# of hooks.json and the waiter run in a scratch HOME and repository, in the orchestrator's pane and
# in a lane agent's, and no settings file of Claude Code, Codex, OpenCode or Herdr changes, none is
# created. autocompact.sh writes only with on or --write.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

G_TMP="$(mktemp -d)"
G_HOME="$G_TMP/home"
G_CFG="$G_TMP/config"
G_REPO="$G_TMP/repo"
G_BARE="$G_TMP/bare"
mkdir -p "$G_HOME/.claude" "$G_HOME/.codex" "$G_CFG/opencode" "$G_CFG/herdr" "$G_TMP/state" "$G_TMP/scratch"
printf '{"env":{"FOO":"1"},"permissions":{"allow":["Bash(ls)"]}}\n' >"$G_HOME/.claude/settings.json"
printf '{"env":{"BAR":"2"}}\n' >"$G_HOME/.claude/settings.local.json"
printf 'model = "x"\n' >"$G_HOME/.codex/config.toml"
printf '{"compaction":{"auto":true}}\n' >"$G_CFG/opencode/opencode.json"
printf '[keys]\n' >"$G_CFG/herdr/config.toml"
git init -q -b main "$G_REPO"
mkdir -p "$G_REPO/.claude"
printf '{"permissions":{"allow":["Bash(make)"]}}\n' >"$G_REPO/.claude/settings.json"
printf '{"model":"y"}\n' >"$G_REPO/opencode.json"
git -C "$G_REPO" add -A && git -C "$G_REPO" -c user.name=t -c user.email=t@t commit -q -m init
# a repository with no settings at all: nothing may appear in it
git init -q -b main "$G_BARE" && git -C "$G_BARE" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init

# snap: every settings file of the four clients under the scratch HOME, config and both repositories,
# with its checksum, and whether each repository has a .claude folder
snap() {
    find "$G_HOME" "$G_CFG" "$G_REPO" "$G_BARE" -name .git -prune -o -type f \( -name 'settings*.json' -o -name 'config.toml' -o -name 'opencode.json' -o -name 'opencode.jsonc' -o -name '*.bak.*' \) -print 2>/dev/null |
        LC_ALL=C sort | while IFS= read -r f; do cksum <"$f" | sed "s|^|$f |"; done
    for d in "$G_BARE/.claude" "$G_BARE/.codex" "$G_BARE/.opencode"; do [ ! -e "$d" ] || echo "created $d"; done
}
# gs SCRIPT ARGS...: a plugin script as the orchestrator or a lane agent would run it, in the scratch
# HOME, with no compaction override, inside Claude Code
# shellcheck disable=SC2086  # G_WRAP is a command prefix, split on purpose
gs() {
    local s="$1"; shift
    (cd "${G_CWD:-$G_REPO}" && env -u CLAUDE_AUTOCOMPACT_PCT_OVERRIDE -u DISABLE_AUTO_COMPACT -u DISABLE_COMPACT \
        HOME="$G_HOME" CLAUDE_CONFIG_DIR="$G_HOME/.claude" CODEX_HOME="$G_HOME/.codex" XDG_CONFIG_HOME="$G_CFG" \
        OPENCODE_CONFIG_DIR="$G_CFG/opencode" HERDR_CONFIG_PATH="$G_CFG/herdr/config.toml" XDG_STATE_HOME="$G_TMP/state" \
        PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$G_TMP" HERDR_ENV=1 HERDR_PANE_ID="${G_PANE:-w1:p1}" CLAUDECODE=1 \
         NO_COLOR=1 HERDR_GRAPH_NO_SIGNAL=1 HERDR_GRAPH_HOOK_WAIT=2 ${G_WRAP:-} bash "$PLUGIN/scripts/$s.sh" "$@")
}
gagent() { jq -cn --arg n "$1" --arg p "$2" --arg d "$3" '{name: $n, pane_id: $p, tab_id: ($p | split(":")[0] + ":t1"), workspace_id: ($p | split(":")[0]), agent: "claude", agent_status: "idle", state_change_seq: 1, cwd: $d, foreground_cwd: $d}'; }
jq -cn --argjson o "$(gagent graph w1:p1 "$G_REPO")" --argjson l "$(gagent claude-g-impl w2:p1 "$G_TMP/lane")" '{agents: {o: $o, l: $l}}' >"$G_TMP/state.json"
before="$(snap)"
check "the scratch settings are in place" "$G_HOME/.claude/settings.json" "$before"

echo "== settings guard: start.sh and resume.sh in the orchestrator's pane =="
gs start --scratch "$G_TMP/scratch" >/dev/null 2>&1
check "start.sh changes no settings file" "$before" "$(snap)"
gs resume >/dev/null 2>&1
gs resume --settings >/dev/null 2>&1
check "resume.sh and resume.sh --settings change no settings file" "$before" "$(snap)"
out="$(gs resume --settings 2>&1)"
check "the settings block shows auto-compact off: a check, not a write" "AUTOCOMPACT OFF" "$out"
gs lane new --repo "$G_REPO" --lane g --pattern solo --idea x --owner graph >/dev/null 2>&1
gs lane node --repo "$G_REPO" --lane g --node impl --status running --agent claude-g-impl >/dev/null 2>&1
before="$(snap)"

echo "== settings guard: every hook of hooks.json, in the orchestrator's pane and a lane's =="
for pane in w1:p1 w2:p1 w9:p9; do
    for src in startup resume compact clear; do
        printf '{"hook_event_name":"SessionStart","source":"%s"}' "$src" | G_PANE=$pane gs resume --hook session-start >/dev/null 2>&1
    done
    printf '{"hook_event_name":"PreCompact","trigger":"auto"}' | G_PANE=$pane gs resume --hook pre-compact >/dev/null 2>&1
    printf '{"hook_event_name":"PreCompact","trigger":"manual"}' | G_PANE=$pane gs resume --hook pre-compact >/dev/null 2>&1
    printf '{"prompt":"go"}' | G_PANE=$pane gs hook prompt >/dev/null 2>&1
    printf '{"tool_name":"AskUserQuestion","tool_input":{"questions":[{"question":"Compact this chat at 40%% of its context?","options":[{"label":"Compact at 40%% (Recommended)"},{"label":"Keep the default"}]}]}}' | G_PANE=$pane gs hook ask >/dev/null 2>&1
    printf '{"tool_name":"AskUserQuestion"}' | G_PANE=$pane gs hook ask-done >/dev/null 2>&1
    printf '{"tool_name":"Bash","tool_input":{"command":"ls"}}' | G_PANE=$pane gs hook permission >/dev/null 2>&1
    printf '{"tool_name":"Bash","tool_input":{"command":"ls"},"reason":"[Rule]"}' | G_PANE=$pane gs hook denied >/dev/null 2>&1
    printf '{"last_assistant_message":"NODE impl RESULT: pass abc","background_tasks":[]}' | G_PANE=$pane gs hook stop >/dev/null 2>&1
    printf '{"error":"rate_limit"}' | G_PANE=$pane gs hook stop-failure >/dev/null 2>&1
    printf '{"tool_name":"Bash","tool_input":{"command":"gh pr close 9 -R o/r"}}' | G_PANE=$pane gs hook tool >/dev/null 2>&1
    printf '{"tool_name":"Bash","tool_input":{"command":"herdr agent prompt x hi"}}' | G_PANE=$pane gs hook send >/dev/null 2>&1
    printf "{}" | G_PANE=$pane G_WRAP="timeout 10" gs await --hook >/dev/null 2>&1
    printf '{"tool_name":"mcp__datadog__query","tool_input":{}}' | G_PANE=$pane gs data-rules guard >/dev/null 2>&1
    printf "{}" | G_PANE=$pane HERDR_GRAPH_PROFILE=claude-default HERDR_GRAPH_VERIFY_FILE="$G_TMP/verify-$pane.json" gs data-rules verify --self >/dev/null 2>&1
    check "pane $pane: no hook changes a settings file" "$before" "$(snap)"
done
# every command of hooks.json is one of the above: a new hook needs a line here
cmds="$(jq -r '.hooks[][].hooks[].command' "$PLUGIN/hooks/hooks.json" | sed 's|.*/scripts/||' | LC_ALL=C sort -u | tr '\n' '|')"
check "the hooks run above are every hook of hooks.json" "await.sh\" --hook|data-rules.sh\" guard|data-rules.sh\" verify --self|hook.sh\" ask|hook.sh\" ask-done|hook.sh\" denied|hook.sh\" permission|hook.sh\" prompt|hook.sh\" send|hook.sh\" stop|hook.sh\" stop-failure|hook.sh\" tool|resume.sh\" --hook pre-compact|resume.sh\" --hook session-start|" "$cmds"

echo "== settings guard: from a folder with no settings, the orchestrator's start writes none =="
before="$(snap)"
G_CWD="$G_BARE" gs start --scratch "$G_TMP/scratch" >/dev/null 2>&1
printf '{"hook_event_name":"SessionStart","source":"startup"}' | G_CWD="$G_BARE" gs resume --hook session-start >/dev/null 2>&1
G_CWD="$G_BARE" gs resume --settings >/dev/null 2>&1
check "no .claude, .codex or .opencode appears, nothing changes" "$before" "$(snap)"

echo "== settings guard: autocompact.sh writes only with on or --write =="
for a in "" print "print --pct 40" check "check --pct 40" status "status --pct 40" off; do
    # shellcheck disable=SC2086  # the words are the arguments
    G_CWD="$G_BARE" gs autocompact $a --dir "$G_BARE" >/dev/null 2>&1 || G_CWD="$G_BARE" gs autocompact $a >/dev/null 2>&1
    check "autocompact.sh ${a:-(no argument)} writes nothing" "$before" "$(snap)"
done
G_CWD="$G_BARE" gs autocompact on --dir "$G_BARE" >/dev/null 2>&1
check "autocompact.sh on writes the local settings of that folder" "40" "$(jq -r '.env.CLAUDE_AUTOCOMPACT_PCT_OVERRIDE' "$G_BARE/.claude/settings.local.json" 2>&1)"
check "and nothing else: the global settings stay as they were" "$(grep "$G_HOME" <<<"$before")" "$(snap | grep "$G_HOME")"
check "the committed settings of a repository stay as they were" "$(grep "$G_REPO" <<<"$before")" "$(snap | grep "$G_REPO")"
check "the written file is not a change git would commit" "[]" "[$(git -C "$G_BARE" status --porcelain 2>&1)]"
before="$(snap)"
for a in "" print status; do
    # shellcheck disable=SC2086  # the words are the arguments
    G_CWD="$G_BARE" gs merge-permission $a --dir "$G_BARE" >/dev/null 2>&1
    check "merge-permission.sh ${a:-(no argument)} writes nothing (only on writes)" "$before" "$(snap)"
done

echo "== settings guard: nothing outside autocompact.sh writes the variable or the settings files =="
# every script that names a settings file or the variable, outside autocompact.sh, only reads it or
# passes it on a lane agent's command line (--settings) or clears it (hx -u); src/agy.sh only reads
# agy's own settings.json, and agy-permissions.sh writes that file only with on and off
sg_re='(^|[^A-Za-z0-9_-])settings(\.local)?\.json|CLAUDE_AUTOCOMPACT_PCT_OVERRIDE|model_auto_compact_token_limit|"compaction"'
# a name that only ends with settings.json (standup-settings.json, the standup's own file) is no Claude settings file
check "standup-settings.json alone does not count" "0" "$(printf '%s\n' "f=lanes/standup-settings.json" | grep -cE "$sg_re")"
check "settings.local.json counts" "1" "$(printf '%s\n' "f=.claude/settings.local.json" | grep -cE "$sg_re")"
w="$(grep -lE "$sg_re" "$PLUGIN"/scripts/*.sh "$PLUGIN"/scripts/src/*.sh "$PLUGIN"/opencode/*.js 2>/dev/null | sed "s|$PLUGIN/||" | LC_ALL=C sort | tr '\n' ' ')"
check "only these name them" "scripts/agy-permissions.sh scripts/autocompact.sh scripts/engine.sh scripts/fetch.sh scripts/merge-permission.sh scripts/reopen.sh scripts/restore.sh scripts/src/agy.sh scripts/src/common.sh " "$w"
check_absent "the OpenCode adapter writes no file" "writeFile" "$(cat "$PLUGIN/opencode/herdr-graph.js")"
for f in engine fetch reopen restore; do
    check "scripts/$f.sh clears the override for the agent it starts" "hx -u" "$(grep -n CLAUDE_AUTOCOMPACT_PCT_OVERRIDE "$PLUGIN/scripts/$f.sh")"
done
check "the lane settings are passed on the command line only" "LANE_CLAUDE_SETTINGS='{\"idleCompaction\":false,\"env\":{\"CLAUDE_AUTOCOMPACT_PCT_OVERRIDE\":\"\"}}'" "$(cat "$PLUGIN/scripts/src/common.sh")"
check_absent "LANE_CLAUDE_SETTINGS is never written to a file" ">" "$(grep -h 'LANE_CLAUDE_SETTINGS' "$PLUGIN"/scripts/*.sh | grep -v '^\s*#' | grep -v -- '--settings')"

stop_loops
rm -rf "${G_TMP:?}"
