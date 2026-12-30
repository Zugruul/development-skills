#!/usr/bin/env bash
# run-tests: alone
# section-tickcost.sh -- sourced by run-tests.sh; do not run standalone.
# The cost of a tick with many open lanes (F4): a lane whose inputs did not change since its last
# full run is skipped and its lines are printed again (src/tickskip.sh), so a tick of 50 unchanged
# lanes starts at most 20 jq per lane and ends within a time limit. A skipped tick prints what a
# full one prints; a change to a lane, an agent or a watched file is seen at the next tick; an entry
# older than HERDR_GRAPH_TICK_SKIP_MAX is run again. The lane's scalar fields come from one jq
# (lane_fields). The engine's own view files (view-repos.json too) are no watched files. It runs alone (a timing bench).
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

TC_TMP="$(cd "$(mktemp -d)" && pwd -P)"
TC_REPO="$TC_TMP/repo" TC_N="${HERDR_GRAPH_TEST_TICK_LANES:-50}" TC_LIMIT="${HERDR_GRAPH_TEST_TICK_LIMIT:-15}"
git init -q -b main "$TC_REPO" && git -C "$TC_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
# a jq that counts its starts
mkdir -p "$TC_TMP/shim"
printf '#!/usr/bin/env bash\necho x >>"%s/jq.count"\nexec "%s" "$@"\n' "$TC_TMP" "$(command -v jq)" >"$TC_TMP/shim/jq"
chmod +x "$TC_TMP/shim/jq"
jq -cn '{agents: {o: {name: "graph", pane_id: "w1:p1", agent: "claude", agent_status: "idle", state_change_seq: 3, screen: "x"}}}' >"$TC_TMP/state.json"
# an entry stays fresh for the whole section on a slow machine too; a check that is about its age sets its own
tc() { local s="$1"; shift; (cd "$TC_TMP" && env -u HERDR_GRAPH_EVENT -u HERDR_GRAPH_IN_TICK PATH="${TC_SHIM:+$TC_TMP/shim:}$FIX/stub-herdr:$FIX/stub-gh:$PATH" HERDR_STUB_DIR="$TC_TMP" GH_STUB_DIR="$TC_TMP" \
    HERDR_GRAPH_TICK_SKIP_MAX="${HERDR_GRAPH_TICK_SKIP_MAX:-86400}" HERDR_GRAPH_NO_SIGNAL=1 HERDR_GRAPH_PUSH_GRACE=0 HERDR_GRAPH_NO_LOOP_ENSURE=1 HERDR_GRAPH_JSON_CACHE="$TC_TMP/jcache" bash "$PLUGIN/scripts/$s.sh" "$@"); }
tick() { tc engine tick --repo "$TC_REPO" --no-gh 2>&1; }
tc session set --key pane --value w1:p1 >/dev/null
tc session set --key orchestrator --value graph >/dev/null
tc lane new --repo "$TC_REPO" --lane l001 --pattern solo --idea x --owner graph --gate true >/dev/null 2>&1
TC_DIR="$TC_REPO/.git/herdr-graph"
for i in $(seq 2 "$TC_N"); do
    l="$(printf 'l%03d' "$i")"
    sed "s/l001/$l/g" "$TC_DIR/l001.yaml" >"$TC_DIR/$l.yaml"
done
tick >/dev/null
tick >/dev/null

echo "== tickcost: a tick of $TC_N unchanged lanes =="
: >"$TC_TMP/jq.count"
t0="$(date +%s)"
out1="$(TC_SHIM=1 tick)"
secs=$(($(date +%s) - t0))
n="$(wc -l <"$TC_TMP/jq.count" | tr -d ' ')"
check "at most 20 jq starts per lane ($n for $TC_N lanes)" "few" "$([ "$n" -le $((TC_N * 20)) ] && echo few || echo "$n jq")"
check "within $TC_LIMIT s ($secs s)" "fast" "$([ "$secs" -le "$TC_LIMIT" ] && echo fast || echo "slow: $secs s")"
check_eq "a line for every lane" "$TC_N" "$(grep -c '^OK l' <<<"$out1")"
full="$(HERDR_GRAPH_TICK_SKIP_MAX=0 tick)"
check_eq "a skipped tick prints what a full tick prints" "$full" "$out1"
# the checks below need no 50 lanes: 10 keep them short
for i in $(seq 11 "$TC_N"); do rm -f "$TC_DIR/$(printf 'l%03d' "$i").yaml"; done
TC_N=10
tick >/dev/null
tick >/dev/null

echo "== tickcost: a change is seen at the next tick =="
tc engine pause --lane l007 --repo "$TC_REPO" --text "hold it" >/dev/null 2>&1
out2="$(tick)"
check "the paused lane's line follows its change" "paused" "$(grep '^[A-Z]* l007 ' <<<"$out2")"
out2="$(tick)"
check_eq "and the next identical tick folds it, and prints each lane that has a DO line whole" \
    "$(HERDR_GRAPH_TICK_FULL=1 tick | grep -v ' l007 ')" "$(grep -v '^SAME ' <<<"$out2")"
check_eq "with one line that names what it hides" "SAME 1 lane unchanged since their last tick: l007 (--full prints their lines)" \
    "$(grep '^SAME ' <<<"$out2")"
# an agent of the stub herdr changes: the view changes, so every lane runs again
jq '.agents.o.agent_status = "working"' "$TC_TMP/state.json" >"$TC_TMP/s.json" && mv "$TC_TMP/s.json" "$TC_TMP/state.json"
tick >/dev/null
out3="$(tick)"
check_eq "an agent's change: the next tick prints what a full tick prints" "$(HERDR_GRAPH_TICK_SKIP_MAX=0 tick)" "$out3"
# a watched file: a session setting
tick >/dev/null
tc session gates off >/dev/null 2>&1
: >"$TC_TMP/jq.count"
TC_SHIM=1 tick >/dev/null
n="$(wc -l <"$TC_TMP/jq.count" | tr -d ' ')"
check "a session file written: every lane runs again (many jq: $n)" "full" "$([ "$n" -gt $((TC_N * 20)) ] && echo full || echo "skipped: $n jq")"

echo "== tickcost: a change to one lane's view entry runs that lane only =="
# each lane's key holds its own view entry, not the whole view: a live lane (a gate's progress, a
# monitor's clock) changed the view on every tick, so no settled lane was ever skipped
# every lane paused, as l007 is: a lane with nothing to do is one a tick may fold
for i in $(seq 1 "$TC_N"); do
    l="$(printf 'l%03d' "$i")"
    [ "$l" = l007 ] || sed "s/l007/$l/g" "$TC_DIR/l007.yaml" >"$TC_DIR/$l.yaml"
done
tick >/dev/null
out4="$(tick)"                              # a run that is read: only that one records what it showed
sed 's/^idea: .*/idea: y/' "$TC_DIR/l003.yaml" >"$TC_TMP/l003.yaml" && cat "$TC_TMP/l003.yaml" >"$TC_DIR/l003.yaml"
out4="$(tick)"
check_eq "the lane whose entry changed runs; the other $((TC_N - 1)) are skipped" "l003:false $((TC_N - 1)) skipped" \
    "$(tail -1 "$TC_DIR/ticktime.jsonl" | jq -r '[.lanes[] | select(.lane == "l003") | "l003:\(.skip)"][0] + " \([.lanes[] | select(.lane != "l003" and .skip)] | length) skipped"')"
check_eq "and only the lane that changed prints: the others are named, not printed again" "" \
    "$(grep -v '^SAME ' <<<"$out4" | grep -v 'l003')"
check "the others are in one SAME line" "SAME $((TC_N - 1)) lanes unchanged since their last tick:" "$out4"

echo "== tickcost: the view's own parse cache (view-cache) is no watched file =="
tick >/dev/null
mkdir -p "$XDG_STATE_HOME/herdr-graph/view-cache" && echo x >"$XDG_STATE_HOME/herdr-graph/view-cache/decisions-x.json"
: >"$TC_TMP/jq.count"
TC_SHIM=1 tick >/dev/null
n="$(wc -l <"$TC_TMP/jq.count" | tr -d ' ')"
check_eq "a view-cache write: the next tick is still skipped" "skipped" "$([ "$n" -le $((TC_N * 20)) ] && echo skipped || echo "full: $n jq")"

echo "== tickcost: the state folder's notes, written between ticks, are no watched files =="
# the repository map (lane_repos), the hook's copy note (copy_hook_note) and a waiter's scan marks
# (await.sh), its heartbeat (.beat, every 2 s) and pid note (.waiter): each changes many times a
# minute, so no lane was skipped (lanes phase 8 s of 33 s)
mkdir -p "$XDG_STATE_HOME/herdr-graph/sessions"
for tcf in repos.map hook.code sessions/x.scanned sessions/x.rescan sessions/x.scan sessions/x.beat sessions/x.waiter; do
    tick >/dev/null
    echo "$RANDOM" >"$XDG_STATE_HOME/herdr-graph/$tcf"
    : >"$TC_TMP/jq.count"
    TC_SHIM=1 tick >/dev/null
    n="$(wc -l <"$TC_TMP/jq.count" | tr -d ' ')"
    check_eq "a $tcf write: the next tick is still skipped" "skipped" "$([ "$n" -le $((TC_N * 20)) ] && echo skipped || echo "full: $n jq")"
done

echo "== tickcost: the engine's own view-repos.json, written every tick, is no watched file =="
tick >/dev/null
check_eq "the tick writes view-repos.json" "yes" "$([ -f "$TC_DIR/view-repos.json" ] && echo yes || echo no)"
touch "$TC_DIR/view-repos.json"
: >"$TC_TMP/jq.count"
TC_SHIM=1 tick >/dev/null
n="$(wc -l <"$TC_TMP/jq.count" | tr -d ' ')"
check_eq "a view-repos.json write: the next tick is still skipped" "skipped" "$([ "$n" -le $((TC_N * 20)) ] && echo skipped || echo "full: $n jq")"

echo "== tickcost: an entry older than HERDR_GRAPH_TICK_SKIP_MAX runs again =="
tick >/dev/null
sleep 2
: >"$TC_TMP/jq.count"
HERDR_GRAPH_TICK_SKIP_MAX=1 TC_SHIM=1 tick >/dev/null
n="$(wc -l <"$TC_TMP/jq.count" | tr -d ' ')"
check "an old entry: the lanes run again ($n jq)" "full" "$([ "$n" -gt $((TC_N * 20)) ] && echo full || echo "skipped: $n jq")"

echo "== tickcost: a full tick's cost per lane stays bounded =="
: >"$TC_TMP/jq.count"
HERDR_GRAPH_TICK_SKIP_MAX=0 TC_SHIM=1 tick >/dev/null
n="$(wc -l <"$TC_TMP/jq.count" | tr -d ' ')"
check "a full tick: at most 90 jq starts per lane ($n for $TC_N lanes; 66 to 87 before lane_fields)" "bounded" "$([ "$n" -le $((TC_N * 90)) ] && echo bounded || echo "$n jq")"
# a user has many sessions: the owner's session of each lane is read once per tick, not once per
# lane and step and session file (lane_session_cache), and the lane's view entry, the step output
# and the stuck limits take no jq or process of their own (macOS starts a process in ~7 ms)
for s in s1 s2 s3 s4 s5 s6; do tc session set --session "$s" --key orchestrator --value "orch-$s" >/dev/null; done
: >"$TC_TMP/jq.count"
HERDR_GRAPH_TICK_SKIP_MAX=0 TC_SHIM=1 tick >/dev/null
n="$(wc -l <"$TC_TMP/jq.count" | tr -d ' ')"
check "with 7 sessions, a full tick: at most 55 jq starts per lane ($n for $TC_N lanes; before the session cache, 60 a lane with one session)" "bounded" "$([ "$n" -le $((TC_N * 55)) ] && echo bounded || echo "$n jq")"

echo "== tickcost: lane_fields reads the scalar fields in one jq, as jq -r gives each =="
# shellcheck source=/dev/null
tlf() { (. "$PLUGIN/scripts/src/common.sh"; lane_fields "$1"; printf '%s|%s|%s\n' "$LF_LANE" "$LF_STATE" "$LF_OWNER"); }
check_eq "strings" "a|working|graph" "$(tlf '{"lane":"a","state":"working","owner":"graph"}')"
check_eq "missing fields: null, then empty" "null||" "$(tlf '{}')"
check_eq "a number" "7||" "$(tlf '{"lane":7}')"

rm -rf "${TC_TMP:?}"
unset -f tc tick tlf
