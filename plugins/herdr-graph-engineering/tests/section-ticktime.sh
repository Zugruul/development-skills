#!/usr/bin/env bash
# section-ticktime.sh -- sourced by run-tests.sh; do not run standalone.
# Where a tick spends its time (src/ticktime.sh): each tick run of a lane folder appends one JSON
# line to <lane folder>/ticktime.jsonl with its total, its phases and each lane step; with
# HERDR_GRAPH_TICKTIME=calls also the external calls (git, yq, jq, herdr, the plugin's own scripts),
# with the heaviest (where, tool) pairs (by default no tool is wrapped: calls {} and top []). The
# file keeps its last 500 lines; HERDR_GRAPH_TICKTIME=0 writes none; the file is no watched file
# of the skip check. engine.sh ticktime prints a summary of it; graph: health gives the last run.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

TT_TMP="$(cd "$(mktemp -d)" && pwd -P)"
TT_REPO="$TT_TMP/repo"
git init -q -b main "$TT_REPO" && git -C "$TT_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
jq -cn '{agents: {o: {name: "graph", pane_id: "w1:p1", agent: "claude", agent_status: "idle", state_change_seq: 3, screen: "x"}}}' >"$TT_TMP/state.json"
ttc() { local s="$1"; shift; (cd "$TT_TMP" && env -u HERDR_GRAPH_EVENT -u HERDR_GRAPH_IN_TICK PATH="$FIX/stub-herdr:$FIX/stub-gh:$PATH" HERDR_STUB_DIR="$TT_TMP" GH_STUB_DIR="$TT_TMP" \
    HERDR_GRAPH_NO_SIGNAL=1 HERDR_GRAPH_PUSH_GRACE=0 HERDR_GRAPH_NO_LOOP_ENSURE=1 HERDR_GRAPH_JSON_CACHE="$TT_TMP/jcache" bash "$PLUGIN/scripts/$s.sh" "$@"); }
ttc session set --key pane --value w1:p1 >/dev/null
ttc session set --key orchestrator --value graph >/dev/null
ttc lane new --repo "$TT_REPO" --lane tta --pattern solo --idea x --owner graph --gate true >/dev/null 2>&1
ttc lane new --repo "$TT_REPO" --lane ttb --pattern solo --idea y --owner graph --gate true >/dev/null 2>&1
TT_DIR="$TT_REPO/.git/herdr-graph"
TT_F="$TT_DIR/ticktime.jsonl"
rm -f "$TT_F"

echo "== ticktime: a full tick writes one line =="
ttc engine tick --repo "$TT_REPO" --no-gh >/dev/null 2>&1
check_eq "one line" "1" "$(wc -l <"$TT_F" 2>/dev/null | tr -d ' ')"
l="$(tail -1 "$TT_F" 2>/dev/null)"
check_eq "a JSON object" "object" "$(jq -r type <<<"$l" 2>/dev/null)"
check_eq "scope full, no lane" "full null" "$(jq -r '"\(.scope) \(.lane)"' <<<"$l" 2>/dev/null)"
check_eq "total_ms and wait_ms are numbers" "number number" "$(jq -r '"\(.total_ms | type) \(.wait_ms | type)"' <<<"$l" 2>/dev/null)"
check_eq "the main phases" "true" "$(jq -r '.phases | has("migrate") and has("build") and has("lanes") and has("closed") and has("view") and has("notify")' <<<"$l" 2>/dev/null)"
check_eq "the phases add up to the total, at most" "true" "$(jq -r '([.phases[]] | add) <= .total_ms + 5' <<<"$l" 2>/dev/null)"
check_eq "one entry per lane step" "tta ttb" "$(jq -r '[.lanes[].lane] | sort | join(" ")' <<<"$l" 2>/dev/null)"
check_eq "each lane step has its ms and skip flag" "true" "$(jq -r 'all(.lanes[]; (.ms | type) == "number" and (.skip | type) == "boolean")' <<<"$l" 2>/dev/null)"
check_eq "by default no call is timed: calls and top are empty" "{} []" "$(jq -c '.calls, .top' <<<"$l" 2>/dev/null | tr '\n' ' ' | sed 's/ $//')"
if [ -n "${EPOCHREALTIME:-}" ]; then
    HERDR_GRAPH_TICKTIME=calls ttc engine tick --repo "$TT_REPO" --no-gh >/dev/null 2>&1
    l="$(tail -1 "$TT_F" 2>/dev/null)"
    check_eq "HERDR_GRAPH_TICKTIME=calls: jq calls are counted" "true" "$(jq -r '(.calls.jq.n // 0) > 0' <<<"$l" 2>/dev/null)"
    check_eq "herdr calls are counted" "true" "$(jq -r '(.calls.herdr.n // 0) > 0' <<<"$l" 2>/dev/null)"
    check_eq "the heaviest pairs name a phase or a lane" "true" "$(jq -r '(.top | length) > 0 and all(.top[]; (.where | type) == "string" and (.tool | type) == "string" and (.n | type) == "number")' <<<"$l" 2>/dev/null)"
    check_eq "a lane step's calls are noted under the lane" "true" "$(jq -r 'any(.top[]; .where == "tta" or .where == "ttb")' <<<"$l" 2>/dev/null)"
fi
check_eq "no temporary calls file is left" "" "$(find "$TT_DIR" -maxdepth 1 -name '.tick-calls.*' 2>/dev/null)"

echo "== ticktime: a lane-scoped tick =="
ttc engine tick --repo "$TT_REPO" --lane tta --no-gh >/dev/null 2>&1
l="$(tail -1 "$TT_F" 2>/dev/null)"
check_eq "scope lane, its lane" "lane tta" "$(jq -r '"\(.scope) \(.lane)"' <<<"$l" 2>/dev/null)"

echo "== ticktime: the file is no watched file of the skip check =="
ttc engine tick --repo "$TT_REPO" --no-gh >/dev/null 2>&1
ttc engine tick --repo "$TT_REPO" --no-gh >/dev/null 2>&1
l="$(tail -1 "$TT_F" 2>/dev/null)"
check_eq "an unchanged lane is skipped though the file was written" "true" "$(jq -r 'all(.lanes[]; .skip)' <<<"$l" 2>/dev/null)"

echo "== ticktime: off, and the trim =="
n0="$(wc -l <"$TT_F" | tr -d ' ')"
HERDR_GRAPH_TICKTIME=0 ttc engine tick --repo "$TT_REPO" --no-gh >/dev/null 2>&1
check_eq "HERDR_GRAPH_TICKTIME=0 writes no line" "$n0" "$(wc -l <"$TT_F" | tr -d ' ')"
for i in $(seq 1 700); do printf '{"ts":%s,"total_ms":1,"phases":{},"lanes":[],"calls":{},"top":[]}\n' "$i"; done >"$TT_F"
HERDR_GRAPH_TICKTIME=calls ttc engine tick --repo "$TT_REPO" --no-gh >/dev/null 2>&1
check_eq "past 600 lines the file keeps its last 500" "500" "$(wc -l <"$TT_F" | tr -d ' ')"
check_eq "the newest line is the last" "full" "$(tail -1 "$TT_F" | jq -r '.scope')"

echo "== ticktime: engine.sh ticktime, the summary =="
out="$(ttc engine ticktime --repo "$TT_REPO" 2>&1)"; rc=$?
check_rc "it runs" 0 "$rc"
check "a header with the run count" "RUNS" "$out"
check "a line per phase" "PHASE build" "$out"
if [ -n "${EPOCHREALTIME:-}" ]; then check "a line per tool (a run with call timing)" "TOOL jq" "$out"; fi
out="$(ttc engine ticktime --repo "$TT_REPO" --json 2>&1)"
check_eq "--json gives one object with phases, tools and lanes" "true" "$(jq -r 'has("runs") and has("phases") and has("tools") and has("lanes")' <<<"$out" 2>/dev/null)"
rm -f "$TT_F"
out="$(ttc engine ticktime --repo "$TT_REPO" 2>&1)"
check "no file: it says so" "NO TICKTIME" "$out"

echo "== ticktime: graph: health gives the last run =="
ttc engine tick --repo "$TT_REPO" --no-gh >/dev/null 2>&1
v="$( (cd "$TT_REPO" && env -u HERDR_PANE_ID PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$TT_TMP" NO_COLOR=1 bash "$PLUGIN/scripts/monitor.sh" probe --repo "$TT_REPO" --read "graph: health") 2>/dev/null | jq -c '.value | fromjson? // .')"
check_eq "tick_ms is the last total" "$(tail -1 "$TT_F" | jq -r .total_ms)" "$(jq -r '.tick_ms' <<<"$v" 2>/dev/null)"
check_eq "tick_phases holds the phases" "true" "$(jq -r '.tick_phases | has("build") and has("lanes")' <<<"$v" 2>/dev/null)"
check_eq "tick_slowest names a phase and its ms" "true" "$(jq -r '(.tick_slowest.phase | type) == "string" and (.tick_slowest.ms | type) == "number"' <<<"$v" 2>/dev/null)"

rm -rf "${TT_TMP:?}"
