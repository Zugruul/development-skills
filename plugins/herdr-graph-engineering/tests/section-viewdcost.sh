#!/usr/bin/env bash
# run-tests: alone
# section-viewdcost.sh -- sourced by run-tests.sh; do not run standalone.
# The cost of the per-lane view files (src/view.sh view_d_write) on a lane folder of the shape of a
# busy one: 292 lanes (285 closed, 7 open), entries of 5 KB to 79 KB (median about 16 KB), invented
# text. Ticks with view.d and ticks without it (HERDR_GRAPH_VIEW_D=0) run in turn, so a change of the
# host's load falls on both; the median total_ms (ticktime.jsonl) with view.d is within 5 % of the one
# without it, or within 50 ms, the larger. It runs alone (a timing bench).
# HERDR_GRAPH_TEST_VIEWD_TICKS (default 20) ticks of each kind.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

VC2_TMP="$(cd "$(mktemp -d)" && pwd -P)"
VC2_R="$VC2_TMP/repo" VC2_N="${HERDR_GRAPH_TEST_VIEWD_TICKS:-20}"
git init -q -b main "$VC2_R" && git -C "$VC2_R" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
jq -cn '{agents: {o: {name: "graph", pane_id: "w1:p1", agent: "claude", agent_status: "idle", state_change_seq: 3, screen: "x"}}}' >"$VC2_TMP/state.json"
vc2() { local s="$1"; shift; (cd "$VC2_TMP" && env -u HERDR_GRAPH_EVENT -u HERDR_GRAPH_IN_TICK PATH="$FIX/stub-herdr:$FIX/stub-gh:$PATH" HERDR_STUB_DIR="$VC2_TMP" GH_STUB_DIR="$VC2_TMP" \
    HERDR_GRAPH_NO_SIGNAL=1 HERDR_GRAPH_PUSH_GRACE=0 HERDR_GRAPH_NO_LOOP_ENSURE=1 HERDR_GRAPH_JSON_CACHE="$VC2_TMP/jcache" bash "$PLUGIN/scripts/$s.sh" "$@"); }
vc2 session set --key pane --value w1:p1 >/dev/null
vc2 session set --key orchestrator --value graph >/dev/null
VC2_D="$VC2_R/.git/herdr-graph"
vc2 lane new --repo "$VC2_R" --lane o001 --pattern solo --idea x --owner graph --gate true >/dev/null 2>&1
vc2 lane new --repo "$VC2_R" --lane c001 --pattern solo --idea x --owner graph --gate true >/dev/null 2>&1
lane_close_fixture vc2 "$VC2_R" c001 >/dev/null 2>&1
# the idea text of lane i: invented words, sized to spread the entries like the real folder's
vc2_text() { awk -v n="$1" 'BEGIN { srand(n); w = "alpha beta gamma delta lane node gate review merge tick panel view"; split(w, a, " ")
    s = ""; while (length(s) < n) s = s a[int(rand() * 12) + 1] " "; print s }'; }
for i in $(seq 2 7); do
    l="$(printf 'o%03d' "$i")"
    sed "s/o001/$l/g" "$VC2_D/o001.yaml" >"$VC2_D/$l.yaml"
done
for i in $(seq 2 285); do
    l="$(printf 'c%03d' "$i")"
    # sizes: most 3 to 25 KB of text, every 40th lane 70 KB
    if [ $((i % 40)) -eq 0 ]; then n=70000; else n=$((3000 + (i * 7919) % 22000)); fi
    sed "s/c001/$l/g" "$VC2_D/closed/c001.yaml" | yq ".idea = \"$(vc2_text "$n")\"" >"$VC2_D/closed/$l.yaml"
done
vc2_tick() { vc2 engine tick --repo "$VC2_R" --no-gh >/dev/null 2>&1; tail -1 "$VC2_D/ticktime.jsonl" | jq -r '.total_ms'; }
vc2_tick >/dev/null
vc2_tick >/dev/null

echo "== viewdcost: the fixture has the shape of a busy folder =="
check_eq "292 lanes in view.json" "292" "$(jq length "$VC2_D/view.json")"
check_eq "292 lane files in view.d" "292" "$(jq '.lanes | length' "$VC2_D/view.d/index.json")"
check "view.json is about 5 MB" "big" "$(s="$(wc -c <"$VC2_D/view.json" | tr -d ' ')"; [ "$s" -ge 3000000 ] && echo big || echo "small: $s")"

echo "== viewdcost: $VC2_N ticks with view.d, $VC2_N without, in turn =="
on="" off=""
for i in $(seq 1 "$VC2_N"); do
    on="$on$(vc2_tick)"$'\n'
    off="$off$(HERDR_GRAPH_VIEW_D=0 vc2_tick)"$'\n'
done
med() { printf '%s' "$1" | grep -E '^[0-9]+$' | sort -n | awk '{ a[NR] = $1 } END { if (NR == 0) print 0; else if (NR % 2) print a[(NR + 1) / 2]; else print int((a[NR / 2] + a[NR / 2 + 1]) / 2) }'; }
m_on="$(med "$on")" m_off="$(med "$off")"
lim=$((m_off * 5 / 100)); [ "$lim" -ge 50 ] || lim=50
echo "median total_ms: with view.d $m_on, without $m_off, bound +$lim"
check "the median tick with view.d is within 5 % or 50 ms of the one without ($m_on vs $m_off ms)" "within" \
    "$([ "$m_off" -gt 0 ] && [ "$m_on" -le $((m_off + lim)) ] && echo within || echo "over: $m_on vs $m_off + $lim")"
check_eq "and view.d still holds every lane" "292" "$(jq '.lanes | length' "$VC2_D/view.d/index.json")"

rm -rf "${VC2_TMP:?}"
