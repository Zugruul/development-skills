#!/usr/bin/env bash
# section-leftover.sh -- sourced by run-tests.sh; do not run standalone.
# No test process or event outlives or escapes its test (F36, F60):
# - run_limit's watchdog (src/proc.sh) ends with the shell that started it, and stops its command:
#   an engine loop stopped during a tick left its watchdog (args "bash .../engine.sh loop") in a
#   630 s sleep, with no test mark and no parent.
# - the runner stops every process whose command line or working folder lies in a section's scratch
#   folders, also when the folder is gone, and fails the section with "LEFTOVER <pid> <cmd>".
# - the runner refuses a section whose state folder is the real one.
# - a run leaves the real state folder unchanged: a file there that names this run's scratch fails it.
# Proof: a copy of the runner with fake sections.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

LV_TMP="$(cd "$(mktemp -d)" && pwd -P)"
LV_P="$LV_TMP/plugin" LV_REAL="$LV_TMP/real/herdr-graph"
mkdir -p "$LV_P/tests" "$LV_REAL/sessions"
for d in scripts patterns roles skills references hooks opencode herdr-plugin.toml .claude-plugin; do [ -e "$PLUGIN/$d" ] && ln -s "$PLUGIN/$d" "$LV_P/$d"; done
ln -s "$FIX" "$LV_P/tests/fixtures"
cp "$PLUGIN/tests/run-tests.sh" "$PLUGIN/tests/_lib.sh" "$PLUGIN/tests/_ghcache.sh" "$LV_P/tests/"
printf '{"type":"do-start","lane":"live"}\n' >"$LV_REAL/sessions/s1.events.json"
# lv_run ARGS: the copy of the runner, one job, its own pool, no load bound, a fake real state folder
lv_run() {
    env -u HERDR_GRAPH_TEST_JOBS HERDR_GRAPH_TEST_MAX_LOAD=0 HERDR_GRAPH_TEST_SPAWN_MS=1 HERDR_GRAPH_TEST_POOL="$LV_TMP/pool" \
        HERDR_GRAPH_TEST_REAL_STATE="$LV_REAL" LV_TMP="$LV_TMP" bash "$LV_P/tests/run-tests.sh" --jobs 1 "$@" 2>&1
}
# lv_alive TEXT: the pids of the processes whose command line holds TEXT (never this shell)
lv_alive() { ps -A -o pid=,args= 2>/dev/null | LV_T="$1" awk -v me="$$" 'index($0, ENVIRON["LV_T"]) && $1 != me { print $1; n++ } END { if (!n) print "none" }'; }
lv_sum() { cksum <"$LV_REAL/sessions/s1.events.json"; }
lv_sum0="$(lv_sum)"
# lv_waitgone SECONDS TEXT: until no process holds TEXT in its command line (bounded)
lv_waitgone() {
    local end=$((SECONDS + $1))
    while [ "$SECONDS" -lt "$end" ]; do [ "$(lv_alive "$2")" = none ] && return 0; sleep 0.2; done
    return 1
}

echo "== leftover: run_limit's watchdog ends with the shell that started it, and stops its command =="
printf 'sleep 120\n' >"$LV_TMP/hang.sh"
printf '. "%s/scripts/src/proc.sh"\nrun_limit 120 bash "%s/hang.sh"\n' "$PLUGIN" "$LV_TMP" >"$LV_TMP/rl.sh"
bash "$LV_TMP/rl.sh" &
lv_rl=$!
lv_i=0; while [ "$(lv_alive "$LV_TMP/hang.sh")" = none ] && [ "$lv_i" -lt 100 ]; do sleep 0.1; lv_i=$((lv_i + 1)); done
check "the watchdog and its command run" "running" "$([ "$(lv_alive "$LV_TMP/hang.sh")" != none ] && echo running || echo none)"
kill -9 "$lv_rl" 2>/dev/null; wait "$lv_rl" 2>/dev/null
lv_waitgone 10 "$LV_TMP/rl.sh"
check "its shell killed: the watchdog ends within 10 s" "none" "$(lv_alive "$LV_TMP/rl.sh")"
lv_waitgone 5 "$LV_TMP/hang.sh"
check "and its command too" "none" "$(lv_alive "$LV_TMP/hang.sh")"

echo "== leftover: a watchdog stopped with TERM stops its own sleep too (LEFTOVER sleep 5) =="
printf 'sleep 60\n' >"$LV_TMP/hang2.sh"
printf '. "%s/scripts/src/proc.sh"\nrun_limit 60 bash "%s/hang2.sh"\n' "$PLUGIN" "$LV_TMP" >"$LV_TMP/rl2.sh"
bash "$LV_TMP/rl2.sh" &
lv_rl=$!
lv_dog="" lv_sl="" lv_i=0
while [ -z "$lv_sl" ] && [ "$lv_i" -lt 100 ]; do
    sleep 0.1; lv_i=$((lv_i + 1))
    # the watchdog: the child of rl2.sh that is a copy of its shell; its sleep: the watchdog's child
    lv_dog="$(ps -A -o pid=,ppid=,args= 2>/dev/null | awk -v p="$lv_rl" -v s="$LV_TMP/rl2.sh" '$2 == p && index($0, s) { print $1; exit }')"
    [ -z "$lv_dog" ] || lv_sl="$(ps -A -o pid=,ppid=,args= 2>/dev/null | awk -v p="$lv_dog" '$2 == p && $3 == "sleep" { print $1; exit }')"
done
check "the watchdog sleeps" "running" "$([ -n "$lv_sl" ] && echo running || echo none)"
[ -z "$lv_dog" ] || kill "$lv_dog" 2>/dev/null
sleep 1
check "its TERM stops its sleep at once" "gone" "$([ -n "$lv_sl" ] && kill -0 "$lv_sl" 2>/dev/null && echo "alive" || echo gone)"
kill9_tree "$lv_rl"; [ -z "$lv_sl" ] || kill -9 "$lv_sl" 2>/dev/null; wait "$lv_rl" 2>/dev/null
lv_waitgone 5 "$LV_TMP/hang2.sh"

echo "== leftover: an engine loop stopped during a tick leaves no process of its copy =="
LV_E="$LV_TMP/e/herdr-graph-engineering"
mkdir -p "$LV_E"
cp -R "$PLUGIN/scripts" "$PLUGIN/patterns" "$PLUGIN/roles" "$PLUGIN/references" "$PLUGIN/.claude-plugin" "$LV_E/"
printf '#!/usr/bin/env bash\nsleep 120\n' >"$LV_E/scripts/ghfacts.sh"
mkdir -p "$LV_TMP/erun" "$LV_TMP/est"
(cd "$LV_TMP" && env -u HERDR_GRAPH_PANEL -u HERDR_GRAPH_EVENT -u HERDR_GRAPH_IN_TICK HERDR_STUB_DIR="$LV_TMP" HERDR_GRAPH_TEST_RUN="$LV_TMP/erun" \
    XDG_STATE_HOME="$LV_TMP/est" HERDR_GRAPH_TICK_EVERY=1 HERDR_GRAPH_LOOP_GH_LIMIT=120 GRAPH_GH=/nonexistent bash "$LV_E/scripts/engine.sh" loop --ensure </dev/null >/dev/null 2>&1)
lv_i=0; while [ "$(lv_alive "$LV_E/scripts/ghfacts.sh")" = none ] && [ "$lv_i" -lt 300 ]; do sleep 0.1; lv_i=$((lv_i + 1)); done
check "the loop's fetch hangs" "running" "$([ "$(lv_alive "$LV_E/scripts/ghfacts.sh")" != none ] && echo running || echo none)"
lv_lp="$(cat "$LV_TMP/est/herdr-graph/loop.pid" 2>/dev/null)"
[ -z "$lv_lp" ] || kill "$lv_lp" 2>/dev/null
lv_waitgone 10 "$LV_E/scripts"
check "the loop stopped: no process of its copy within 10 s (F36)" "none" "$(lv_alive "$LV_E/scripts")"

echo "== leftover: stop_loops stops a crashed loop's watchdog that outlived its pid file =="
rm -rf "${LV_TMP:?}/est"
mkdir -p "$LV_TMP/est"
(cd "$LV_TMP" && env -u HERDR_GRAPH_PANEL -u HERDR_GRAPH_EVENT -u HERDR_GRAPH_IN_TICK HERDR_STUB_DIR="$LV_TMP" HERDR_GRAPH_TEST_RUN="$LV_TMP/erun" \
    XDG_STATE_HOME="$LV_TMP/est" HERDR_GRAPH_TICK_EVERY=1 HERDR_GRAPH_LOOP_GH_LIMIT=120 GRAPH_GH=/nonexistent bash "$LV_E/scripts/engine.sh" loop --ensure </dev/null >/dev/null 2>&1)
lv_i=0; while [ "$(lv_alive "$LV_E/scripts/ghfacts.sh")" = none ] && [ "$lv_i" -lt 300 ]; do sleep 0.1; lv_i=$((lv_i + 1)); done
lv_lp="$(cat "$LV_TMP/est/herdr-graph/loop.pid" 2>/dev/null)"
# a crash: KILL runs no exit trap, and the pid file goes
[ -z "$lv_lp" ] || kill -9 "$lv_lp" 2>/dev/null
rm -f "$LV_TMP/est/herdr-graph/loop.pid"
check "the crashed loop's watchdog is still there" "running" "$([ "$(lv_alive "$LV_E/scripts/engine.sh loop")" != none ] && echo running || echo none)"
stop_loops "$LV_TMP"
check "stop_loops: no process of its copy is left, at once" "none" "$(lv_alive "$LV_E/scripts")"

echo "== leftover: kill9_tree leaves no child its parent started while it ran (LEFTOVER sleep 5.0) =="
# a parent that starts a new child every few ms, as a loop starts its next sleep: a child started
# between kill9_tree's list and its KILL of the parent had no parent left to find it by
lv_sd="9$$.3"
# shellcheck disable=SC2016  # the script's own variables, expanded when it runs
printf 'i=0\nwhile [ "$i" -lt 2000 ]; do sleep %s & sleep 0.002; i=$((i + 1)); done\n' "$lv_sd" >"$LV_TMP/spawn.sh"
bash "$LV_TMP/spawn.sh" &
lv_sp=$!
sleep 0.5
kill9_tree "$lv_sp"; wait "$lv_sp" 2>/dev/null
sleep 0.3
check "kill9_tree: no child of a parent that kept starting children is left" "none" "$(lv_alive "sleep $lv_sd")"
lv_left="$(lv_alive "sleep $lv_sd")"
# shellcheck disable=SC2086  # a list of pids
[ "$lv_left" = none ] || kill -9 $lv_left 2>/dev/null

echo "== leftover: run-tests.sh --one takes a relative section path, and fails on a missing one =="
printf 'check "relative section ran" "ok" "ok"\n' >"$LV_TMP/section-rel.sh"
out="$(cd "$LV_TMP" && env -u HERDR_GRAPH_TEST_RUN HERDR_GRAPH_TEST_REAL_STATE="$LV_REAL" bash "$LV_P/tests/run-tests.sh" --one section-rel.sh 2>&1)"; rc=$?
check_rc "a relative path: the section runs and passes" 0 "$rc"
check "its check ran" "ok   relative section ran" "$out"
out="$(cd "$LV_TMP" && env -u HERDR_GRAPH_TEST_RUN HERDR_GRAPH_TEST_REAL_STATE="$LV_REAL" bash "$LV_P/tests/run-tests.sh" --one section-none.sh 2>&1)"; rc=$?
check_rc "a missing section file: exit 2" 2 "$rc"
check "with a clear FAIL" "FAIL --one section-none.sh: no such section file" "$out"
check_absent "never ALL PASS" "ALL PASS" "$out"

echo "== leftover: the runner stops a process a section forgot, and fails it with LEFTOVER =="
cat >"$LV_P/tests/section-forget.sh" <<'FORGET'
lf_t="$(mktemp -d)"
printf 'sleep 120\n' >"$lf_t/forgot.sh"
# its own process group, no parent, another test mark: as the F36 loops were
(HERDR_GRAPH_TEST_RUN="$lf_t/run" setsid bash "$lf_t/forgot.sh" </dev/null >/dev/null 2>&1 &)
echo "$lf_t" >"$LV_TMP/forget.dir"
sleep 0.5
check "forget section ran" "ok" "ok"
FORGET
out="$(lv_run forget)"
lv_fd="$(cat "$LV_TMP/forget.dir" 2>/dev/null)"
check "the section fails with LEFTOVER" "LEFTOVER " "$out"
check "the line names the process" "$lv_fd/forgot.sh" "$(grep LEFTOVER <<<"$out")"
check "the run fails" "FAILURE(S)" "$out"
lv_waitgone 5 "$lv_fd/forgot.sh"
check "and the process is stopped" "none" "$(lv_alive "$lv_fd/forgot.sh")"

echo "== leftover: the same after the section removed its folder =="
cat >"$LV_P/tests/section-forgetrm.sh" <<'FORGETRM'
lf_t="$(mktemp -d)"
printf 'sleep 120\n' >"$lf_t/forgot.sh"
(HERDR_GRAPH_TEST_RUN="$lf_t/run" setsid bash "$lf_t/forgot.sh" </dev/null >/dev/null 2>&1 &)
echo "$lf_t" >"$LV_TMP/forgetrm.dir"
sleep 0.5
rm -rf "${lf_t:?}"
check "forgetrm section ran" "ok" "ok"
FORGETRM
out="$(lv_run forgetrm)"
lv_fd="$(cat "$LV_TMP/forgetrm.dir" 2>/dev/null)"
check "its folder is gone" "gone" "$([ -d "$lv_fd" ] && echo there || echo gone)"
check "the section still fails with LEFTOVER" "LEFTOVER " "$out"
lv_waitgone 5 "$lv_fd/forgot.sh"
check "and the process is stopped" "none" "$(lv_alive "$lv_fd/forgot.sh")"

echo "== leftover: a clean section passes, and the real state is unchanged =="
cat >"$LV_P/tests/section-clean.sh" <<'CLEAN'
lc_t="$(mktemp -d)"
(cd "$lc_t" && sleep 0.2)
rm -rf "${lc_t:?}"
check "clean section ran" "ok" "ok"
CLEAN
out="$(lv_run clean)"
check "a clean section passes" "ALL PASS" "$out"
check_absent "with no LEFTOVER" "LEFTOVER" "$out"
check "the run says the real state holds nothing of it" "ok   suite: the real state folder holds nothing of this run" "$out"
check "the real session's event file is unchanged" "$lv_sum0" "$(lv_sum)"

echo "== leftover: a section that writes into the real state fails the run =="
cat >"$LV_P/tests/section-escape.sh" <<'ESCAPE'
printf '{"type":"do-start","lane":"rv","repo":"%s/repo"}\n' "$(mktemp -d)" >>"$HERDR_GRAPH_TEST_REAL_STATE/sessions/s1.events.json"
check "escape section ran" "ok" "ok"
ESCAPE
out="$(lv_run escape)"
check "the run names the real file that holds its scratch" "FAIL suite: a test wrote into the real state folder: $LV_REAL/sessions/s1.events.json" "$out"
check "and fails" "FAILURE(S)" "$out"

echo "== leftover: the runner refuses a section whose state folder is the real one =="
mkdir -p "$LV_TMP/bin" "$LV_TMP/fixed"
# mktemp gives the fixed folder to the section's own run (it has a test mark), the real one elsewhere
# shellcheck disable=SC2016  # the stand-in's own variables, expanded when it runs
printf '#!/bin/sh\n[ -n "${LV_FIXED:-}" ] && [ -n "${HERDR_GRAPH_TEST_RUN:-}" ] && { echo "$LV_FIXED"; exit 0; }\nPATH="%s" exec mktemp "$@"\n' "$PATH" >"$LV_TMP/bin/mktemp"
chmod +x "$LV_TMP/bin/mktemp"
printf 'check "real section ran" "ok" "ok"\n' >"$LV_P/tests/section-real.sh"
out="$(env -u HERDR_GRAPH_TEST_RUN PATH="$LV_TMP/bin:$PATH" LV_FIXED="$LV_TMP/fixed" HERDR_GRAPH_TEST_MAX_LOAD=0 HERDR_GRAPH_TEST_SPAWN_MS=1 HERDR_GRAPH_TEST_POOL="$LV_TMP/pool" \
    HERDR_GRAPH_TEST_REAL_STATE="$LV_TMP/fixed/section-real/herdr-graph" bash "$LV_P/tests/run-tests.sh" --jobs 1 real 2>&1)"
check "the section is refused" "FAIL section-real.sh: its state folder is the real one" "$out"
check_absent "and never runs" "real section ran" "$out"

# whatever a failed check left running: only processes whose command line holds a folder of this section
# shellcheck source=/dev/null
lv_stop() { local p; for p in $(lv_alive "$1"); do [ "$p" = none ] || (. "$PLUGIN/scripts/src/proc.sh"; kill_tree "$p"); done; }
for lv_d in "$LV_TMP" "$(cat "$LV_TMP/forget.dir" 2>/dev/null)" "$(cat "$LV_TMP/forgetrm.dir" 2>/dev/null)"; do [ -z "$lv_d" ] || lv_stop "$lv_d"; done
rm -rf "${LV_TMP:?}"
unset -f lv_run lv_alive lv_sum lv_waitgone lv_stop
