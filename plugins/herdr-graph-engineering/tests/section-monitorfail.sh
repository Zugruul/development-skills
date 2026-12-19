#!/usr/bin/env bash
# section-monitorfail.sh -- sourced by run-tests.sh; do not run standalone.
# A failed monitor check (NODE <n> STEP: <check> fail <report>) is one item in view.json monitor.check_failed,
# never a loose attention line: its summary from the report, its fails in a row, its tier (next or
# needs), its fix (route the open finding, else re-run the check); status.sh --text shows the same,
# and the item clears itself when a later check passes.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }
echo "== monitorfail: a failed monitor check is an item with why and fix =="

MF_TMP="$(mktemp -d)"
MF_REPO="$MF_TMP/repo"
git init -q -b main "$MF_REPO" && git -C "$MF_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
mfs() { local s="$1"; shift; (cd "$MF_TMP" && PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$MF_TMP" HERDR_ENV=1 NO_COLOR=1 bash "$PLUGIN/scripts/$s.sh" "$@"); }
MF_DIR="$(git -C "$MF_REPO" rev-parse --path-format=absolute --git-common-dir)/herdr-graph"
MF_REP="$MF_TMP/mon-report.md"
mfs lane new --repo "$MF_REPO" --lane mon --pattern monitor --idea watch --owner graph --input targets="cmd: echo ok" --input until=closed >/dev/null
mfs lane node --repo "$MF_REPO" --lane mon --node monitor --status running --agent claude-m --output "$MF_REP" >/dev/null
mfscreen() { jq -cn --arg t "$1" '{agents: {a: {name: "claude-m", pane_id: "w1:p1", agent_status: "idle", state_change_seq: 3, screen: $t}}}' >"$MF_TMP/state.json"; rm -f "$MF_DIR/live.json" "$MF_DIR/busy.json"; mfs drift --repo "$MF_REPO" >/dev/null; }
mfjson() { mfs status --json --repo "$MF_REPO" | jq -c '.[] | select(.lane == "mon")'; }
printf '# report\n- check 105: ok, load 1.0, 0 new findings\n- check 106: fail, load 9.0, 1 new findings; F1 load high\n- check 107: fail, load 9.5, 0 new findings · report: %s\n' "$MF_REP" >"$MF_REP"
mfscreen "NODE monitor STEP: check-107 fail $MF_REP"
MF_V="$(mfjson)"
check "the failed check is an item" "check-107" "$(jq -r '.monitor.check_failed.check' <<<"$MF_V")"
check "no loose attention line for it" "0" "$(jq -r '[.attention[] | select(test("step check-107"))] | length' <<<"$MF_V")"
check "[why]: the report's summary line, not only its path" "check 107: fail, load 9.5, 0 new findings" "$(jq -r '.monitor.check_failed.summary' <<<"$MF_V")"
check "its fails in a row" "2" "$(jq -r '.monitor.check_failed.fails' <<<"$MF_V")"
check "under NEXT: two fails, the orchestrator acts" "next" "$(jq -r '.monitor.check_failed.tier' <<<"$MF_V")"
check "[fix] without a finding re-runs the check" "rerun|Re-run the check of monitor lane mon: monitor.sh report-now --monitor mon" "$(jq -r '"\(.monitor.check_failed.fix.kind)|\(.monitor.check_failed.fix.text)"' <<<"$MF_V")"
MF_T="$(mfs status --text --repo "$MF_REPO")"
check "status.sh --text: the same item" "NEXT: check-107 failed (2 in a row): check 107: fail, load 9.5, 0 new findings" "$MF_T"
check "status.sh --text: the same fix" "fix: Re-run the check of monitor lane mon" "$MF_T"

printf -- '- check 108: fail, load 9.9, 0 new findings\n' >>"$MF_REP"
mfscreen "NODE monitor STEP: check-108 fail $MF_REP"
MF_V="$(mfjson)"
check "three fails in a row with no finding: NEEDS YOU" "needs 3" "$(jq -r '"\(.monitor.check_failed.tier) \(.monitor.check_failed.fails)"' <<<"$MF_V")"
check "status.sh --text: NEEDS YOU" "NEEDS YOU: check-108 failed (3 in a row)" "$(mfs status --text --repo "$MF_REPO")"

# an open finding the monitor raised: the orchestrator routes it (NEXT), [fix] says which
jq -cn '{monitor: "mon", findings: {F1: {state: "open", raised: 1}, F2: {state: "open", raised: 2}, F0: {state: "cleared", raised: 3}}}' >"$MF_DIR/mon-status.json"
MF_V="$(mfjson)"
check "a raised finding: NEXT, its fix routes it" "next|route|Fix monitor finding F2 of lane mon" "$(jq -r '"\(.monitor.check_failed.tier)|\(.monitor.check_failed.fix.kind)|\(.monitor.check_failed.fix.text)"' <<<"$MF_V")"

# a later passing check clears the item
printf -- '- check 109: ok, load 1.1, 0 new findings\n' >>"$MF_REP"
mfscreen "NODE monitor STEP: check-109 pass $MF_REP"
MF_V="$(mfjson)"
check "a passing check clears the item" "null" "$(jq -r '.monitor.check_failed' <<<"$MF_V")"
check_absent "status.sh --text: no item after the pass" "check-108 failed" "$(mfs status --text --repo "$MF_REPO")"

rm -rf "${MF_TMP:?}"
unset -f mfs mfscreen mfjson
