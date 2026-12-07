#!/usr/bin/env bash
# section-plainfolder.sh -- sourced by run-tests.sh; do not run standalone.
# Engine fixes 1 and 5 of the task lanes: a lane for a plain folder (no git). Its lanes live in the
# plain-folder home, a git repository the engine makes in the state folder; their lane files,
# briefs and reports live in the state folder itself (~/.local/state/herdr-graph), never in /tmp;
# lane.sh, status.sh, the engine's close and restore.sh all take the plain folder as --repo.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

P_TMP="$(mktemp -d)"
P_DIR="$P_TMP/models"
mkdir -p "$P_DIR" "$P_TMP/state"
P_STATE="$P_TMP/state/herdr-graph"
P_BIN="$P_TMP/bin" && mkdir -p "$P_BIN"
for k in claude codex; do printf '#!/bin/sh\nexit 0\n' >"$P_BIN/$k"; chmod +x "$P_BIN/$k"; done
ps_() { local s="$1"; shift; (cd "$P_DIR" && env -u HERDR_PANE_ID -u HERDR_TAB_ID -u HERDR_WORKSPACE_ID -u HERDR_GRAPH_IN_TICK XDG_CONFIG_HOME="$P_TMP/config" XDG_STATE_HOME="$P_TMP/state" PATH="$FIX/stub-herdr:$P_BIN:$PATH" HERDR_STUB_DIR="$P_TMP" HERDR_STUB_KINDS="claude, codex" GRAPH_GH=/nonexistent NO_COLOR=1 HERDR_GRAPH_RESTORE_WAIT=1 bash "$PLUGIN/scripts/$s.sh" "$@"); }
printf '{}' >"$P_TMP/state.json"

echo "== plain folder: lane.sh new takes a folder with no git =="
out="$(HERDR_GRAPH_IN_TICK=1 ps_ lane new --repo "$P_DIR" --lane pl --pattern task --idea "fix the model folder" --owner graph 2>&1)"
check "the lane starts" "LANE pl" "$out"
check "it says where the lane lives" "PLAIN FOLDER: $P_DIR has no git repository; its lanes live in $P_STATE" "$out"
check "the lane file is in the state folder" "yes" "$([ -f "$P_STATE/pl.yaml" ] && echo yes)"
check_absent "and nothing is written in the plain folder" ".git" "$(ls -A "$P_DIR")"
PL="$(ps_ lane show --repo "$P_DIR" --lane pl --json)"
check "its target is the plain folder" "$P_DIR" "$(jq -r '.inputs.target // ""' <<<"$PL")"
check "the home is a git repository the engine made" "$P_STATE/home" "$(git -C "$P_STATE/home" rev-parse --show-toplevel 2>/dev/null)"
check "the home is in the registry" "$P_STATE/home" "$(cat "$P_STATE/repos" 2>/dev/null)"
check "a set target is kept" "/elsewhere" "$(HERDR_GRAPH_IN_TICK=1 ps_ lane new --repo "$P_DIR" --lane pt --pattern task --idea x --input target=/elsewhere >/dev/null 2>&1; ps_ lane show --repo "$P_DIR" --lane pt --json | jq -r '.inputs.target')"

echo "== plain folder: status and the panel source find the lane =="
check "status --repo with the plain folder" "pl" "$(ps_ status --text --repo "$P_DIR" 2>&1)"
check "status with no --repo (the registry)" "pl" "$(ps_ status --text 2>&1)"
check "the panel source names the state folder" "$P_STATE" "$(ps_ panel-sources 2>&1)"

echo "== plain folder: reports go to the state folder's reports, not /tmp =="
ps_ session set --key pane --value w1:p1 >/dev/null
ps_ session set --key orchestrator --value graph >/dev/null
(cd "$P_DIR" && HERDR_GRAPH_IN_TICK=1 XDG_STATE_HOME="$P_TMP/state" bash "$PLUGIN/scripts/lane.sh" own --repo "$P_DIR" --lane pl --kind worktree --id x --workspace w-pl --path "$P_STATE/home" >/dev/null)
ps_ engine start --repo "$P_DIR" --lane pl --node survey >/dev/null 2>&1
brief="$(jq -r '[.agents[] | select(.name | test("pl-survey"))][0].last_prompt // ""' "$P_TMP/state.json")"
check "the survey writes its report in the state folder" "$P_STATE/reports/pl-survey" "$brief"
check_absent "never in /tmp" "/tmp/herdr-graph" "$brief"

echo "== plain folder: close and reopen =="
out="$(ps_ engine close --repo "$P_DIR" --lane pt --abandon --yes --text "the test ends it" 2>&1)"
check "the engine closes it" "yes" "$([ -f "$P_STATE/closed/pt.yaml" ] && echo yes)"
check "restore.sh takes the plain folder" "pt" "$(ps_ restore --repo "$P_DIR" --lane pt 2>&1)"
check "the lane is open again" "yes" "$([ -f "$P_STATE/pt.yaml" ] && echo yes)"

rm -rf "${P_TMP:?}"
unset -f ps_
