#!/usr/bin/env bash
# section-testjobs.sh -- sourced by run-tests.sh; do not run standalone.
# run-tests.sh runs at most J sections at once: N is --jobs, HERDR_GRAPH_TEST_JOBS or max(2, CPUs / 2),
# and a run shares N with the other run-tests.sh runs alive on the host (J = max(1, N / (K + 1))).
# Proof: a copy of the runner with fake sections that count how many of them run at once.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

TJ_TMP="$(mktemp -d)"
TJ_P="$TJ_TMP/plugin" TJ_LOCKS="$TJ_TMP/locks" TJ_CNT="$TJ_TMP/count"
mkdir -p "$TJ_P/tests" "$TJ_CNT"
for d in scripts patterns roles skills references hooks opencode herdr-plugin.toml; do [ -e "$PLUGIN/$d" ] && ln -s "$PLUGIN/$d" "$TJ_P/$d"; done
ln -s "$FIX" "$TJ_P/tests/fixtures"
cp "$PLUGIN/tests/run-tests.sh" "$PLUGIN/tests/_lib.sh" "$PLUGIN/tests/_ghcache.sh" "$TJ_P/tests/"
# each fake section marks itself running, records how many are running, waits 1 s and unmarks
for i in 1 2 3 4 5 6; do
    cat >"$TJ_P/tests/section-fake$i.sh" <<'FAKE'
touch "$TJ_CNT/run.$$"
ls "$TJ_CNT" | grep -c '^run\.' >>"$TJ_CNT/seen.$$"
sleep 1
ls "$TJ_CNT" | grep -c '^run\.' >>"$TJ_CNT/seen.$$"
rm -f "$TJ_CNT/run.$$"
check "fake section ran" "ok" "ok"
FAKE
done
# tj_run [VAR=VALUE ...] -- [ARGS]: the copy of the runner, with its own lock folder and no inherited job count
tj_run() { env -u HERDR_GRAPH_TEST_JOBS TJ_CNT="$TJ_CNT" HERDR_GRAPH_TEST_LOCKS="$TJ_LOCKS" "$@"; }
tj_max() { cat "$TJ_CNT"/seen.* 2>/dev/null | sort -n | tail -1; }
tj_left() { [ -n "$(ls "$TJ_LOCKS" 2>/dev/null)" ] && ls "$TJ_LOCKS" || echo none; }

# 1. the cap is applied: 6 sections, 2 at a time, never more than 2 running
out="$(tj_run bash "$TJ_P/tests/run-tests.sh" --jobs 2 2>&1)"
check "the first line names the job count" "run-tests: 6 sections, 2 at a time (cap 2, 0 other run(s) on this host)" "$(head -1 <<<"$out")"
check "the capped run passes" "ALL PASS" "$out"
check "at most 2 sections ran at once" "2" "$(tj_max)"

# 2. the env override, and the default max(2, CPUs / 2)
rm -f "$TJ_CNT"/*
out="$(tj_run HERDR_GRAPH_TEST_JOBS=3 bash "$TJ_P/tests/run-tests.sh" 2>&1)"
check "HERDR_GRAPH_TEST_JOBS sets the job count" "6 sections, 3 at a time (cap 3," "$(head -1 <<<"$out")"
check "at most 3 sections ran at once" "3" "$(tj_max)"
tj_cpus="$(getconf _NPROCESSORS_ONLN 2>/dev/null || nproc 2>/dev/null || sysctl -n hw.ncpu 2>/dev/null || echo 4)"
tj_def=$((tj_cpus / 2)); [ "$tj_def" -ge 2 ] || tj_def=2
out="$(tj_run bash "$TJ_P/tests/run-tests.sh" fake1 2>&1)"
check "the default is max(2, CPUs / 2)" "1 sections, $tj_def at a time (cap $tj_def," "$(head -1 <<<"$out")"
check "a finished run leaves no pid file" "none" "$(tj_left)"

# 3. a second concurrent run halves its jobs: run A waits in its section until it is released
cat >"$TJ_P/tests/section-hold.sh" <<'HOLD'
touch "$TJ_CNT/held"
i=0; while [ ! -e "$TJ_CNT/release" ] && [ "$i" -lt 300 ]; do sleep 0.1; i=$((i + 1)); done
check "held section released" "ok" "ok"
HOLD
rm -f "$TJ_CNT"/*
tj_run HERDR_GRAPH_TEST_JOBS=4 bash "$TJ_P/tests/run-tests.sh" hold >"$TJ_TMP/a.out" 2>&1 &
tj_a=$!
bash "$PLUGIN/scripts/wait.sh" --timeout 30 --file "$TJ_CNT/held" >/dev/null 2>&1
out="$(tj_run HERDR_GRAPH_TEST_JOBS=4 bash "$TJ_P/tests/run-tests.sh" fake1 fake2 2>&1)"
check "a second run while one is running takes half the jobs" "2 sections, 2 at a time (cap 4, 1 other run(s) on this host)" "$(head -1 <<<"$out")"
touch "$TJ_CNT/release"
wait "$tj_a"
check "the first run took all the jobs" "1 sections, 4 at a time (cap 4, 0 other run(s) on this host)" "$(head -1 "$TJ_TMP/a.out")"
check "with 1 job and one other run, a run still gets 1 job" "1 at a time (cap 1, 1 other run(s)" "$(
    rm -f "$TJ_CNT"/*
    tj_run HERDR_GRAPH_TEST_JOBS=1 bash "$TJ_P/tests/run-tests.sh" hold >/dev/null 2>&1 &
    b=$!
    bash "$PLUGIN/scripts/wait.sh" --timeout 30 --file "$TJ_CNT/held" >/dev/null 2>&1
    tj_run HERDR_GRAPH_TEST_JOBS=1 bash "$TJ_P/tests/run-tests.sh" fake1 2>&1 | head -1
    touch "$TJ_CNT/release"
    wait "$b"
)"

# 4. a stale pid file (a dead pid) is ignored and removed
rm -f "$TJ_CNT"/*
sh -c 'exit 0' & tj_dead=$!; wait "$tj_dead"
: >"$TJ_LOCKS/$tj_dead"
# a live pid that is not a run-tests.sh (a reused pid) is ignored too
sleep 30 & tj_other=$!
: >"$TJ_LOCKS/$tj_other"
out="$(tj_run HERDR_GRAPH_TEST_JOBS=4 bash "$TJ_P/tests/run-tests.sh" fake1 2>&1)"
kill "$tj_other" 2>/dev/null; wait "$tj_other" 2>/dev/null
check "a dead pid and a reused pid do not count as runs" "1 sections, 4 at a time (cap 4, 0 other run(s) on this host)" "$(head -1 <<<"$out")"
check "their pid files are removed" "none" "$(tj_left)"

rm -rf "${TJ_TMP:?}"
unset -f tj_run tj_max tj_left
