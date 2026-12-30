#!/usr/bin/env bash
# shellcheck disable=SC2016  # the checks match literal shell text
# section-optime.sh -- sourced by run-tests.sh; do not run standalone.
# The operation time log (src/optime.sh): one JSON line per timed command in
# <state>/herdr-graph/optime.jsonl, the source of the plugin-health monitor's percentiles.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

echo "== optime: the log lines =="
OT_TMP="$(mktemp -d)"
OT_STATE="$OT_TMP/state"
mkdir -p "$OT_STATE/herdr-graph"
OT_LOG="$OT_STATE/herdr-graph/optime.jsonl"
otlib() { XDG_STATE_HOME="$OT_STATE" bash -c '. "$1/scripts/src/optime.sh"; shift; eval "$*"' _ "$PLUGIN" "$@"; }

otlib 'ot_begin; ot_end lane-write "/r/.git/herdr-graph"'
check_eq "ot_end writes one line with the op, whole ms and the lane folder" 'lane-write|true|/r/.git/herdr-graph' \
    "$(jq -r '[.op, ((.ms | type) == "number" and .ms >= 0 and (.ts | type) == "number"), .dir] | join("|")' "$OT_LOG" 2>/dev/null)"
otlib 'ot_add hook:standup 1234'
check_eq "ot_add OP MS: a line with no lane folder" '{"op":"hook:standup","ms":1234,"dir":null}' "$(tail -n 1 "$OT_LOG" | jq -c '{op, ms, dir}')"
otlib 'ot_add notify 2500'
check_eq "each line has its start: the end less the run time, in s with ms" "true" \
    "$(tail -n 1 "$OT_LOG" | jq -r '(.start | type) == "number" and (.ts - .start) >= 1.4 and (.ts - .start) <= 3.6' 2>&1)"
otlib 'ot_add "bad op" 1; ot_add ok -1; ot_add ok 1.5; ot_end resume'
check_eq "a bad op, a bad ms, and ot_end without ot_begin write nothing" "3" "$(wc -l <"$OT_LOG" | tr -d ' ')"
otlib 'ot_add q 5 "/a \"b\" \\c"'
check_eq "a lane folder with quotes and a backslash stays valid JSON" '/a "b" \c' "$(tail -n 1 "$OT_LOG" | jq -r .dir)"
HERDR_GRAPH_TICKTIME=0 otlib 'ot_begin; ot_end close; ot_add notify 3'
check_eq "HERDR_GRAPH_TICKTIME=0 times nothing" "4" "$(wc -l <"$OT_LOG" | tr -d ' ')"
rm -f "$OT_LOG"
XDG_STATE_HOME="$OT_TMP/none" bash -c '. "$1/scripts/src/optime.sh"; ot_add notify 3' _ "$PLUGIN"
check_eq "no state folder: no file is made" "absent" "$([ -e "$OT_TMP/none" ] && echo made || echo absent)"

echo "== optime: the trim =="
awk 'BEGIN {for (i = 0; i < 24010; i++) print "{\"ts\":1,\"op\":\"x\",\"ms\":1,\"dir\":null}"}' >"$OT_LOG"
otlib 'RANDOM=0; for i in $(seq 1 400); do ot_add x 1; done'
check "the file keeps its last OT_KEEP lines after a trim" "trimmed" "$([ "$(wc -l <"$OT_LOG" | tr -d ' ')" -le 20400 ] && echo trimmed || echo "$(wc -l <"$OT_LOG") lines")"

echo "== optime: the timed commands =="
# a tick run's line (src/ticktime.sh tt_write): full-tick, or lane-tick for engine.sh tick --lane L
rm -f "$OT_LOG"
mkdir -p "$OT_TMP/lf"
XDG_STATE_HOME="$OT_STATE" bash -c '. "$1/scripts/src/common.sh"; . "$1/scripts/src/ticktime.sh"; d="$2"; tick_tmp() { :; }; tt_init; tt_start "$d"; tt_write "$d"; lane=L; tt_start "$d"; tt_write "$d"' _ "$PLUGIN" "$OT_TMP/lf"
check_eq "each tick run adds full-tick or lane-tick with its lane folder" "full-tick $OT_TMP/lf,lane-tick $OT_TMP/lf" "$(jq -rs 'map("\(.op) \(.dir)") | join(",")' "$OT_LOG")"
check_eq "the tick line has the same total as ticktime.jsonl" "$(jq -s -c 'map(.total_ms)' "$OT_TMP/lf/ticktime.jsonl")" "$(jq -s -c 'map(.ms)' "$OT_LOG")"
check "the timed commands are named in the sources" "ot_end lane-write" "$(cat "$PLUGIN/scripts/lane.sh")"
check "hook-run times each hook run" 'ot_end "hook:$name"' "$(cat "$PLUGIN/scripts/hook-run.sh")"
check "brief.sh times its send" "ot_end brief-send" "$(cat "$PLUGIN/scripts/brief.sh")"
check "resume.sh times a resume" "ot_end resume" "$(cat "$PLUGIN/scripts/resume.sh")"
check "notify.sh times a reconcile" "ot_end notify" "$(cat "$PLUGIN/scripts/notify.sh")"
check "engine.sh times a close" "ot_end close" "$(cat "$PLUGIN/scripts/engine.sh")"
check "the panel times each refresh of its view" "opTimeRecorder('panel-refresh')" "$(cat "$PLUGIN/panel/src/main.tsx")"
check "the panel bundle has the refresh line" "panel-refresh" "$(cat "$PLUGIN/panel/dist/panel.mjs")"
# a client hook of a graph pane (the pane index marks it a lane's): one agent-hook line, from its start
rm -f "$OT_LOG"
mkdir -p "$OT_STATE/herdr-graph/panes"; : >"$OT_STATE/herdr-graph/panes/w1_p1.lane"
echo '{}' | XDG_STATE_HOME="$OT_STATE" XDG_CONFIG_HOME="$OT_TMP/config" HERDR_PANE_ID=w1:p1 HERDR_GRAPH_NO_SIGNAL=1 HERDR_SOCKET_PATH="$OT_TMP/no.sock" \
    bash "$PLUGIN/scripts/hook.sh" permission >/dev/null 2>&1
check_eq "hook.sh times each client hook of a graph pane" "agent-hook:permission true" \
    "$(jq -r '"\(.op) \(.ms >= 0 and .start <= .ts + 1)"' "$OT_LOG" 2>&1)"
rm -f "$OT_LOG"
echo '{}' | XDG_STATE_HOME="$OT_STATE" HERDR_PANE_ID=w9:p9 bash "$PLUGIN/scripts/hook.sh" permission >/dev/null 2>&1
check_eq "a pane that is no graph pane's writes no line" "absent" "$([ -e "$OT_LOG" ] && echo written || echo absent)"
check "the reference documents the log" "optime.jsonl" "$(cat "$PLUGIN"/references/monitor/*.md)"

echo "== optime: the GitHub fetch of facts --refresh, and merge.sh run from start to end =="
# their network share was in no log: a slow gh stands for the network
git init -q -b main "$OT_TMP/repo" && git -C "$OT_TMP/repo" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
git -C "$OT_TMP/repo" remote add origin https://github.com/o/r.git
printf '{}' >"$OT_TMP/state.json"; printf '{}' >"$OT_TMP/gh.json"
mkdir -p "$OT_TMP/bin"
printf '#!/usr/bin/env bash\nsleep 0.5\nexec "%s/stub-gh/gh" "$@"\n' "$FIX" >"$OT_TMP/bin/gh"; chmod +x "$OT_TMP/bin/gh"
otx() { local s="$1"; shift; (cd "$OT_TMP/repo" && env -u HERDR_PANE_ID -u HERDR_GRAPH_EVENT -u HERDR_GRAPH_PANEL -u HERDR_GRAPH_IN_TICK XDG_STATE_HOME="$OT_STATE" PATH="$FIX/stub-herdr:$PATH" GRAPH_GH="$OT_TMP/bin/gh" \
    HERDR_STUB_DIR="$OT_TMP" GH_STUB_DIR="$OT_TMP" HERDR_GRAPH_NO_SIGNAL=1 HERDR_GRAPH_NO_LOOP_ENSURE=1 bash "$PLUGIN/scripts/$s.sh" "$@"); }
otx lane new --repo "$OT_TMP/repo" --lane a --pattern solo --idea x --gate true --branch feat/a >/dev/null 2>&1
otx lane set --repo "$OT_TMP/repo" --lane a --key pr --value https://github.com/o/r/pull/1 >/dev/null 2>&1
# otl OP: the lines of OP: how many, whether the slow gh is in the time, the lane folder
otl() { jq -rs --arg o "$1" 'map(select(.op == $o)) | "\(length) \(all(.[]; .ms >= 500)) \(.[0].dir)"' "$OT_LOG" 2>/dev/null; }
OT_DIR="$(cd "$OT_TMP/repo" && pwd)/.git/herdr-graph"
rm -f "$OT_LOG"
out="$(otx engine facts --refresh --repo "$OT_TMP/repo" 2>&1)"
check "the facts are fetched" "FETCHED" "$out"
check_eq "facts --refresh: one line for the fetch, its gh call in the time" "1 true null" "$(otl facts-fetch)"
check_eq "and the tick after it has a line of its own" "1" "$(jq -rs 'map(select(.op == "full-tick")) | length' "$OT_LOG")"
rm -f "$OT_LOG"
jq '.backoff_until = "2999-01-01T00:00:00Z"' "$OT_STATE/herdr-graph/gh/status.json" >"$OT_TMP/s.json" && mv "$OT_TMP/s.json" "$OT_STATE/herdr-graph/gh/status.json"
otx engine facts --refresh --repo "$OT_TMP/repo" >/dev/null 2>&1; rc=$?
check_rc "a refresh in a backoff ends with 4 as before" 4 "$rc"
check_eq "and its line is a kind of its own, so it does not lower the fetch times" "facts-fetch:failed" "$(jq -r .op "$OT_LOG" 2>/dev/null)"
rm -f "$OT_LOG"
otx merge check --repo "$OT_TMP/repo" --lane a >/dev/null 2>&1
check_eq "merge.sh check writes no line" "0" "$(jq -rs 'map(select(.op | startswith("merge-run"))) | length' "$OT_LOG" 2>/dev/null)"
otx merge run --repo "$OT_TMP/repo" --lane a >/dev/null 2>&1; rc=$?
check_rc "a refused merge ends with 6 as before" 6 "$rc"
check_eq "and has its line" "merge-run:refused $OT_DIR" "$(jq -r 'select(.op | startswith("merge-run")) | "\(.op) \(.dir)"' "$OT_LOG" 2>/dev/null)"
unset -f otx otl
rm -rf "${OT_TMP:?}"
