#!/usr/bin/env bash
# section-testjobs.sh -- sourced by run-tests.sh; do not run standalone.
# run-tests.sh runs at most N sections at once: N is --jobs, HERDR_GRAPH_TEST_JOBS or max(2, CPUs / 2),
# and N is one token pool for the whole host: runs that overlap share it, and a run that dies (kill,
# INT, TERM, a section timeout) frees its tokens.
# Proof: a copy of the runner with fake sections that count how many of them run at once.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

TJ_TMP="$(mktemp -d)"
TJ_P="$TJ_TMP/plugin" TJ_POOL="$TJ_TMP/pool" TJ_CNT="$TJ_TMP/count"
mkdir -p "$TJ_P/tests" "$TJ_CNT"
for d in scripts patterns roles skills references hooks opencode herdr-plugin.toml; do [ -e "$PLUGIN/$d" ] && ln -s "$PLUGIN/$d" "$TJ_P/$d"; done
ln -s "$FIX" "$TJ_P/tests/fixtures"
cp "$PLUGIN/tests/run-tests.sh" "$PLUGIN/tests/_lib.sh" "$PLUGIN/tests/_ghcache.sh" "$TJ_P/tests/"
# each fake section marks itself running, records how many are running, waits 1 s and unmarks. With TJ_MEET=N it
# waits first until N of them were seen running at one time (30 s at most), so a slow start of one is no miss
for i in 1 2 3 4 5 6; do
    cat >"$TJ_P/tests/section-fake$i.sh" <<'FAKE'
touch "$TJ_CNT/run.$$"
ls "$TJ_CNT" | grep -c '^run\.' >>"$TJ_CNT/seen.$$"
i=0
while [ "${TJ_MEET:-0}" -gt 0 ] && [ ! -e "$TJ_CNT/met" ] && [ "$i" -lt 300 ]; do
    n="$(ls "$TJ_CNT" | grep -c "^run\.")"
    [ "$n" -lt "$TJ_MEET" ] || { echo "$n" >>"$TJ_CNT/seen.$$"; touch "$TJ_CNT/met"; }
    sleep 0.1; i=$((i + 1))
done
sleep 1
ls "$TJ_CNT" | grep -c '^run\.' >>"$TJ_CNT/seen.$$"
rm -f "$TJ_CNT/run.$$"
check "fake section ran" "ok" "ok"
FAKE
done
# tj_run [VAR=VALUE ...] -- [ARGS]: the copy of the runner, with its own pool folder, no inherited job
# count and no load bound (the host's load would change the counts; part 6 tests the bound)
tj_run() { env -u HERDR_GRAPH_TEST_JOBS HERDR_GRAPH_TEST_MAX_LOAD=0 TJ_CNT="$TJ_CNT" HERDR_GRAPH_TEST_POOL="$TJ_POOL" "$@"; }
tj_max() { cat "$TJ_CNT"/seen.* 2>/dev/null | sort -n | tail -1; }
tj_left() { [ -n "$(ls "$TJ_POOL" 2>/dev/null)" ] && ls "$TJ_POOL" || echo none; }
# tj_wait [-gone] PATH: until PATH exists (with -gone: is gone), 30 s at most, polled every 0.1 s
tj_wait() { local i=0 g=""; [ "$1" != -gone ] || { g=1; shift; }; while [ "$i" -lt 300 ]; do if [ -n "$g" ]; then [ -e "$1" ] || [ -L "$1" ] || return 0; else [ -e "$1" ] && return 0; fi; sleep 0.1; i=$((i + 1)); done; return 1; }

# 1. the cap is applied: 6 sections, 2 at a time, never more than 2 running
out="$(tj_run TJ_MEET=2 bash "$TJ_P/tests/run-tests.sh" --jobs 2 2>&1)"
check "the first line names the job count" "run-tests: 6 sections, up to 2 at a time (host pool of 2, 0 held by other runs)" "$(head -1 <<<"$out")"
check "the capped run passes" "ALL PASS" "$out"
check "a run alone uses all of its jobs, never more" "2" "$(tj_max)"

# 2. the env override, and the default max(2, CPUs / 2)
rm -f "$TJ_CNT"/*
out="$(tj_run TJ_MEET=3 HERDR_GRAPH_TEST_JOBS=3 bash "$TJ_P/tests/run-tests.sh" 2>&1)"
check "HERDR_GRAPH_TEST_JOBS sets the job count" "6 sections, up to 3 at a time (host pool of 3," "$(head -1 <<<"$out")"
check "at most 3 sections ran at once" "3" "$(tj_max)"
tj_cpus="$(getconf _NPROCESSORS_ONLN 2>/dev/null || nproc 2>/dev/null || sysctl -n hw.ncpu 2>/dev/null || echo 4)"
tj_def=$((tj_cpus / 2)); [ "$tj_def" -ge 2 ] || tj_def=2
out="$(tj_run bash "$TJ_P/tests/run-tests.sh" fake1 2>&1)"
check "the default is max(2, CPUs / 2)" "1 sections, up to $tj_def at a time (host pool of $tj_def," "$(head -1 <<<"$out")"
check "a finished run gives back every token" "none" "$(tj_left)"

# a section that waits until it is released (30 s at most)
cat >"$TJ_P/tests/section-hold.sh" <<'HOLD'
touch "$TJ_CNT/held"
i=0; while [ ! -e "$TJ_CNT/release" ] && [ "$i" -lt 300 ]; do sleep 0.1; i=$((i + 1)); done
check "held section released" "ok" "ok"
HOLD
# a section that skipped checks says so in its result line; one that skipped none does not
rm -f "$TJ_CNT"/*
echo 'echo "SKIP skips: a tool is missing"; check "the rest ran" "ok" "ok"' >"$TJ_P/tests/section-skips.sh"
out="$(tj_run bash "$TJ_P/tests/run-tests.sh" skips fake1 2>&1)"
check_rc "a section's result line counts its SKIP lines" 1 "$(grep -cE '^SECTION skips [0-9.]+s ok, 1 SKIP$' <<<"$out")"
check_rc "a section with no SKIP line ends with ok" 1 "$(grep -cE '^SECTION fake1 [0-9.]+s ok$' <<<"$out")"
rm -f "$TJ_P/tests/section-skips.sh"
# 3. two runs at once share the pool: together they never run more than its 3 sections
rm -f "$TJ_CNT"/*
tj_run TJ_MEET=3 HERDR_GRAPH_TEST_JOBS=3 bash "$TJ_P/tests/run-tests.sh" fake1 fake2 fake3 fake4 fake5 fake6 >"$TJ_TMP/a.out" 2>&1 &
tj_a=$!
tj_run TJ_MEET=3 HERDR_GRAPH_TEST_JOBS=3 bash "$TJ_P/tests/run-tests.sh" fake1 fake2 fake3 fake4 fake5 fake6 >"$TJ_TMP/b.out" 2>&1
wait "$tj_a"
check "the first of two runs at once passes" "ALL PASS" "$(cat "$TJ_TMP/a.out")"
check "the second of two runs at once passes" "ALL PASS" "$(cat "$TJ_TMP/b.out")"
check "two runs at once never run more sections than the pool holds" "3" "$(tj_max)"
check "two finished runs leave no token" "none" "$(tj_left)"
# a run that starts while another holds a token says so
rm -f "$TJ_CNT"/*
tj_run HERDR_GRAPH_TEST_JOBS=2 bash "$TJ_P/tests/run-tests.sh" hold >"$TJ_TMP/a.out" 2>&1 &
tj_a=$!
tj_wait "$TJ_CNT/held"
out="$(tj_run HERDR_GRAPH_TEST_JOBS=2 bash "$TJ_P/tests/run-tests.sh" fake1 2>&1)"
check "a second run names the tokens the other run holds" "1 sections, up to 2 at a time (host pool of 2, 1 held by other runs)" "$(head -1 <<<"$out")"
touch "$TJ_CNT/release"
wait "$tj_a"

# 4. a killed run frees its tokens: kill -9 leaves a stale token, the next run removes it
rm -f "$TJ_CNT"/*
tj_run HERDR_GRAPH_TEST_JOBS=1 bash "$TJ_P/tests/run-tests.sh" hold >/dev/null 2>&1 &
tj_a=$!
tj_wait "$TJ_CNT/held"
tj_owner="$(readlink "$TJ_POOL/slot.1")"
kill -9 "$tj_owner" 2>/dev/null
touch "$TJ_CNT/release"
wait "$tj_a" 2>/dev/null
check "kill -9 leaves the run's token" "slot.1" "$(tj_left)"
out="$(tj_run HERDR_GRAPH_TEST_JOBS=1 timeout 60 bash "$TJ_P/tests/run-tests.sh" fake1 2>&1)"
check "the next run removes the token of the killed run" "1 sections, up to 1 at a time (host pool of 1, 0 held by other runs)" "$(head -1 <<<"$out")"
check "the next run gets the freed token and passes" "ALL PASS" "$out"
# TERM (and INT) end the run through its EXIT trap, which gives the tokens back
for tj_sig in TERM INT; do
    rm -f "$TJ_CNT"/*
    tj_run HERDR_GRAPH_TEST_JOBS=1 bash "$TJ_P/tests/run-tests.sh" hold >/dev/null 2>&1 &
    tj_a=$!
    tj_wait "$TJ_CNT/held"
    kill -"$tj_sig" "$(readlink "$TJ_POOL/slot.1")" 2>/dev/null
    tj_wait -gone "$TJ_POOL/slot.1"
    touch "$TJ_CNT/release"
    wait "$tj_a" 2>/dev/null
    check "a run stopped by $tj_sig gives back its token" "none" "$(tj_left)"
done
# a section that times out gives its token back at once: with 1 token the next section still runs
rm -f "$TJ_CNT"/*
out="$(tj_run HERDR_GRAPH_TEST_JOBS=1 timeout 60 bash "$TJ_P/tests/run-tests.sh" --timeout 1 hold fake1 2>&1)"
check "a timed-out section frees its token for the next one" "SECTION fake1" "$out"
check "the timed-out section is one FAIL line" "FAIL hold: timed out after 1 s" "$out"
check "the run with a timeout leaves no token" "none" "$(tj_left)"

# 5. a stale token (a dead pid, or a live pid that is no run-tests.sh: a reused pid) is removed
rm -f "$TJ_CNT"/*
sh -c 'exit 0' & tj_dead=$!; wait "$tj_dead"
ln -s "$tj_dead" "$TJ_POOL/slot.1"
sleep 30 & tj_other=$!
ln -s "$tj_other" "$TJ_POOL/slot.2"
out="$(tj_run TJ_MEET=2 HERDR_GRAPH_TEST_JOBS=2 bash "$TJ_P/tests/run-tests.sh" fake1 fake2 2>&1)"
kill "$tj_other" 2>/dev/null; wait "$tj_other" 2>/dev/null
check "a dead pid and a reused pid hold no token" "2 sections, up to 2 at a time (host pool of 2, 0 held by other runs)" "$(head -1 <<<"$out")"
check "both sections ran at once on the freed tokens" "2" "$(tj_max)"
check "their tokens are removed" "none" "$(tj_left)"

# 6. the host's load: a section starts only while the 1-minute load average is under
# HERDR_GRAPH_TEST_MAX_LOAD (default the CPU count; 0 is off), one always runs, so other work on
# the host (an engine, another lane's suite) slows the run instead of timing its sections out.
# HERDR_GRAPH_TEST_LOADAVG names a file to read the load from (its first number), for this test.
rm -f "$TJ_CNT"/*
echo "99.50 99.00 98.00 1/100 1" >"$TJ_TMP/loadavg"
out="$(tj_run HERDR_GRAPH_TEST_LOADAVG="$TJ_TMP/loadavg" HERDR_GRAPH_TEST_MAX_LOAD=4 bash "$TJ_P/tests/run-tests.sh" --jobs 3 fake1 fake2 fake3 2>&1)"
check "the run names the load bound" "run-tests: a section starts only while the load average is under 4 (HERDR_GRAPH_TEST_MAX_LOAD)" "$out"
check "under a high load the run still passes" "ALL PASS" "$out"
check "under a high load one section runs at a time" "1" "$(tj_max)"
check "and the run leaves no token" "none" "$(tj_left)"
rm -f "$TJ_CNT"/*
echo "0.50 0.40 0.30 1/100 1" >"$TJ_TMP/loadavg"
out="$(tj_run TJ_MEET=3 HERDR_GRAPH_TEST_LOADAVG="$TJ_TMP/loadavg" HERDR_GRAPH_TEST_MAX_LOAD=4 bash "$TJ_P/tests/run-tests.sh" --jobs 3 fake1 fake2 fake3 2>&1)"
check "under a low load all its jobs run" "3" "$(tj_max)"
rm -f "$TJ_CNT"/*
echo "99.50 99.00 98.00 1/100 1" >"$TJ_TMP/loadavg"
out="$(tj_run TJ_MEET=3 HERDR_GRAPH_TEST_LOADAVG="$TJ_TMP/loadavg" HERDR_GRAPH_TEST_MAX_LOAD=0 bash "$TJ_P/tests/run-tests.sh" --jobs 3 fake1 fake2 fake3 2>&1)"
check "HERDR_GRAPH_TEST_MAX_LOAD=0 turns the bound off" "3" "$(tj_max)"
check_absent "and the run names no load bound" "load average is under" "$out"
tj_cpus="$(getconf _NPROCESSORS_ONLN 2>/dev/null || nproc 2>/dev/null || sysctl -n hw.ncpu 2>/dev/null || echo 4)"
out="$(tj_run env -u HERDR_GRAPH_TEST_MAX_LOAD bash "$TJ_P/tests/run-tests.sh" --jobs 1 fake1 2>&1)"
check "the default bound is the CPU count" "load average is under $tj_cpus (HERDR_GRAPH_TEST_MAX_LOAD)" "$out"
# the real load is readable here: /proc/loadavg (Linux) or sysctl vm.loadavg (macOS)
check "the host's load average is read" "is a number" "$(env -u HERDR_GRAPH_TEST_LOADAVG bash "$PLUGIN/tests/run-tests.sh" --load 2>/dev/null | awk '/^[0-9]+(\.[0-9]+)?$/ { print "is a number"; exit } { print "no number: " $0; exit }')"

# 6b. the time limit of a section: 900 s on a host that starts a process in 5 ms or less; a slower
# one (macOS with an endpoint agent that checks each exec) gets 900 s for each 5 ms, at most 4 times;
# the run says so. --timeout and HERDR_GRAPH_TEST_TIMEOUT set it as given. HERDR_GRAPH_TEST_SPAWN_MS
# stands in for the measured time, for this test.
out="$(tj_run env -u HERDR_GRAPH_TEST_TIMEOUT HERDR_GRAPH_TEST_SPAWN_MS=15 bash "$TJ_P/tests/run-tests.sh" --jobs 1 fake1 2>&1)"
check "a slow process start lengthens the limit" "run-tests: a section may take 2700 s (900 s x 3: this host starts a process in 15 ms; --timeout or HERDR_GRAPH_TEST_TIMEOUT sets it)" "$out"
out="$(tj_run env -u HERDR_GRAPH_TEST_TIMEOUT HERDR_GRAPH_TEST_SPAWN_MS=90 bash "$TJ_P/tests/run-tests.sh" --jobs 1 fake1 2>&1)"
check "at most 4 times" "a section may take 3600 s (900 s x 4" "$out"
out="$(tj_run env -u HERDR_GRAPH_TEST_TIMEOUT HERDR_GRAPH_TEST_SPAWN_MS=2 bash "$TJ_P/tests/run-tests.sh" --jobs 1 fake1 2>&1)"
check_absent "a fast host keeps 900 s and names no longer limit" "a section may take" "$out"
out="$(tj_run env HERDR_GRAPH_TEST_TIMEOUT=50 HERDR_GRAPH_TEST_SPAWN_MS=15 bash "$TJ_P/tests/run-tests.sh" --jobs 1 --timeout 1 hold 2>&1)"
check "--timeout is taken as given" "FAIL hold: timed out after 1 s" "$out"
out="$(tj_run env HERDR_GRAPH_TEST_TIMEOUT=1 HERDR_GRAPH_TEST_SPAWN_MS=15 bash "$TJ_P/tests/run-tests.sh" --jobs 1 hold 2>&1)"
check "HERDR_GRAPH_TEST_TIMEOUT is taken as given" "FAIL hold: timed out after 1 s" "$out"
# a section gets the same factor: 1 on a host of normal speed, so its own time limits stay as written there
# shellcheck disable=SC2016  # the section that it writes expands the variable
printf 'check "factor" "x" "x"; echo "factor ${HERDR_GRAPH_TEST_SLOW:-none}"\n' >"$TJ_P/tests/section-slow.sh"
for v in "0 1" "2 1" "5 1" "6 2" "15 3" "90 4"; do
    check "a process start of ${v% *} ms: the section gets the factor ${v#* }" "factor ${v#* }" "$(tj_run HERDR_GRAPH_TEST_SPAWN_MS="${v% *}" bash "$TJ_P/tests/run-tests.sh" --jobs 1 slow 2>&1 | grep '^factor')"
done
check "also with a limit as given" "factor 3" "$(tj_run HERDR_GRAPH_TEST_SPAWN_MS=15 bash "$TJ_P/tests/run-tests.sh" --jobs 1 --timeout 60 slow 2>&1)"
rm -f "$TJ_P/tests/section-slow.sh"
check "the host's process start time is measured" "is a number" "$(env -u HERDR_GRAPH_TEST_SPAWN_MS bash "$PLUGIN/tests/run-tests.sh" --spawn-ms 2>/dev/null | awk '/^[0-9]+$/ { print "is a number"; exit } { print "no number: " $0; exit }')"

# 7. the same suite on Linux and macOS: the temp folder is a resolved path (macOS's TMPDIR,
# /var/folders/..., is a link into /private/var, and the scripts print the resolved path git and
# pwd -P give), and timeout and setsid are there (macOS has neither: tests/fixtures/stub-compat
# stands in, only where the system has none)
tj_d="$(mktemp -d)"
check_eq "mktemp -d gives a resolved path" "$tj_d" "$(cd "$tj_d" && pwd -P)"
rmdir "$tj_d"
check "timeout is on PATH" "timeout" "$(command -v timeout)"
check "setsid is on PATH" "setsid" "$(command -v setsid)"
TJ_C="$FIX/stub-compat"
check_rc "the timeout stand-in stops a command past its limit with 124" 124 "$("$TJ_C/timeout" 1 sleep 10 >/dev/null 2>&1; echo $?)"
check_rc "and passes the exit code of one that ends in time" 3 "$("$TJ_C/timeout" 10 sh -c 'exit 3' >/dev/null 2>&1; echo $?)"
check_eq "and its standard input" "in" "$(echo in | "$TJ_C/timeout" 10 cat)"
for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do "$TJ_C/timeout" 37.5 true; done
check_eq "a command that ends at once leaves no watcher sleep behind" "0" "$(pgrep -fx 'sleep 37\.5' | wc -l | tr -d ' ')"
check_rc "a bad duration is 125" 125 "$("$TJ_C/timeout" soon true >/dev/null 2>&1; echo $?)"
tj_s="$("$TJ_C/setsid" sh -c 'ps -o pgid= -p $$; echo $$' 2>/dev/null | tr -s ' \n' ' ')"
# shellcheck disable=SC2086  # two numbers, split on purpose
check_eq "the setsid stand-in runs its command as a process group leader" "yes" "$(set -- $tj_s; [ -n "${2:-}" ] && [ "$1" = "$2" ] && echo yes || echo "no: $tj_s")"
check_rc "and passes its exit code" 4 "$("$TJ_C/setsid" sh -c 'exit 4' >/dev/null 2>&1; echo $?)"
# the mktemp stand-in (on PATH only where mktemp gives a path through a link) resolves the real one's
tj_real="${HERDR_GRAPH_TEST_MKTEMP:-$(command -v mktemp)}"
mkdir -p "$TJ_TMP/real" && ln -s "$TJ_TMP/real" "$TJ_TMP/link"
printf '#!/bin/sh\nexec "%s" -d "%s/link/t.XXXXXX"\n' "$tj_real" "$TJ_TMP" >"$TJ_TMP/fake-mktemp"; chmod +x "$TJ_TMP/fake-mktemp"
tj_d="$(HERDR_GRAPH_TEST_MKTEMP="$TJ_TMP/fake-mktemp" "$TJ_C/mktemp" -d)"
check "the mktemp stand-in prints the folder's resolved path" "$(cd "$TJ_TMP/real" && pwd -P)/t." "$tj_d"
check_eq "and the folder is made" "yes" "$([ -d "$tj_d" ] && echo yes || echo no)"
check_rc "it passes a failure of the real mktemp" 1 "$(HERDR_GRAPH_TEST_MKTEMP=false "$TJ_C/mktemp" -d >/dev/null 2>&1; echo $?)"

rm -rf "${TJ_TMP:?}"
unset -f tj_run tj_max tj_left tj_wait
