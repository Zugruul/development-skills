#!/usr/bin/env bash
# shellcheck disable=SC2016  # single quotes: literal Markdown and jq text
# section-graphhealth.sh -- sourced by run-tests.sh; do not run standalone.
# The read kind graph: health of monitor.sh probe: one stable JSON object (version 1) with the
# engine loop count, the tick lock (held, age, pid), the last loop tick, the view age, the load,
# the CPU count and the engine's memory. Read-only, through the guard, no file layout in the probe.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

GH_TMP="$(mktemp -d)"
GH_REPO="$GH_TMP/repo"
git init -q -b main "$GH_REPO" && git -C "$GH_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
GH_DIR="$GH_REPO/.git/herdr-graph"
mkdir -p "$GH_DIR" "$GH_TMP/bin" "$GH_TMP/state/herdr-graph"
# a stub ps: pid, ppid, resident KB, args. One top-level loop (101) with a child (105), a tick, a
# loop of another user's shape is not here; vim is no engine process.
cat >"$GH_TMP/bin/ps" <<'EOF'
#!/usr/bin/env bash
# ps ... -p PID with e or -E: that process's args and environment. 104 is a test run's loop with
# GH_TEST_LOOP (HERDR_GRAPH_TEST_RUN), a loop on another state folder with GH_STATE_LOOP.
case " $* " in
*" -p "*)
    pid="${!#}"
    case "$pid" in
    104) if [ -n "${GH_TEST_LOOP:-}" ]; then printf 'bash /q/scripts/engine.sh loop HOME=/h HERDR_GRAPH_TEST_RUN=/tmp/t\n'
         elif [ -n "${GH_STATE_LOOP:-}" ]; then printf 'bash /q/scripts/engine.sh loop HOME=/h XDG_STATE_HOME=/tmp/t/state\n'
         else printf 'bash /q/scripts/engine.sh loop HOME=/h\n'; fi ;;
    *) printf 'bash /p/scripts/engine.sh loop HOME=/h XDG_STATE_HOME=%s\n' "$XDG_STATE_HOME" ;;
    esac
    exit 0 ;;
esac
printf '%s\n' " 101 1 2048 bash /p/scripts/engine.sh loop" " 105 101 1024 bash /p/scripts/engine.sh loop" \
    " 102 1 3072 bash /p/scripts/engine.sh tick --act" " 103 1 500 vim notes"
[ -z "${GH_TWO_LOOPS:-}" ] || printf '%s\n' " 104 1 2048 bash /q/scripts/engine.sh loop"
EOF
chmod +x "$GH_TMP/bin/ps"
gh_mon() { (cd "$GH_REPO" && env -u HERDR_PANE_ID XDG_CONFIG_HOME="$GH_TMP/config" XDG_STATE_HOME="$GH_TMP/state" PATH="$GH_TMP/bin:$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$GH_TMP" NO_COLOR=1 bash "$PLUGIN/scripts/monitor.sh" "$@"); }
gh_val() { gh_mon probe --repo "$GH_REPO" --read "graph: health" 2>/dev/null | jq -c '.value | fromjson? // .'; }
printf '{"agents": {}}' >"$GH_TMP/state.json"

echo "== graph: health: the guard =="
check "the guard allows it" "ALLOWED graph: health" "$(gh_mon guard --repo "$GH_REPO" --cmd "graph: health" 2>&1)"
out="$(gh_mon guard --repo "$GH_REPO" --cmd "graph: lanes" 2>&1)"; rc=$?
check_rc "another graph: read is refused" 6 "$rc"
check "the refusal names the one kind" "graph: health" "$out"
check "allow needs no rule for it" "ALLOWED graph: health" "$(gh_mon allow --repo "$GH_REPO" --cmd "graph: health" --words "yes" 2>&1)"
check_absent "allow wrote no rule" "graph:" "$(cat "$GH_REPO/.herdr-graph/settings.yaml" 2>/dev/null)"
line="$(gh_mon probe --repo "$GH_REPO" --read "graph: other" 2>/dev/null)"
check "a probe of another graph: read is refused" '"state":"refused"' "$line"

echo "== graph: health: nothing running, nothing written =="
before="$(find "$GH_DIR" "$GH_TMP/state" -exec cksum {} + 2>/dev/null | sort)"
v="$(gh_val)"
check "a JSON object" "object" "$(jq -r type <<<"$v")"
check "version 1" '"version":1' "$v"
check "one top-level loop (its child is no loop of its own)" '"loops":1' "$v"
check "the lock is free" '"tick_lock_held":false' "$v"
check "a free lock has no age" '"lock_age_s":null' "$v"
check "no loop tick yet" '"last_tick":null' "$v"
check "no view yet" '"view_age_s":null' "$v"
check "one live loop, no test loop" '"live_loops":1,' "$v"
check "no test loop" '"test_loops":0' "$v"
check "the engine's memory in MB (6144 KB)" '"engine_rss_mb":6' "$v"
check "the engine's processes" '"engine_procs":3' "$v"
check "load1 is a number" "number" "$(jq -r '.load1 | type' <<<"$v")"
check "load5 and load15 too" "number number" "$(jq -r '"\(.load5 | type) \(.load15 | type)"' <<<"$v")"
check "the CPU count" "number" "$(jq -r '.cpus | type' <<<"$v")"
check "no panel crash yet" '"panel_crash":null,"panel_crash_epoch":null' "$v"
check "no tick timing yet" '"tick_ms":null' "$v"
check "every key of the contract" '["cpus","engine_procs","engine_rss_mb","last_tick","last_tick_epoch","live_loops","load1","load15","load5","lock_age_s","lock_pid","loops","panel_crash","panel_crash_epoch","self_update_epoch","test_loops","tick_at","tick_lock_held","tick_ms","tick_phases","tick_scope","tick_slowest","tick_wait_ms","time","version","view_age_s"]' "$(jq -c 'keys' <<<"$v")"
check_eq "the read writes nothing" "$before" "$(find "$GH_DIR" "$GH_TMP/state" -exec cksum {} + 2>/dev/null | sort)"

echo "== graph: health: a held lock, a view, a loop tick =="
now="$(date +%s)"
mkdir -p "$GH_DIR/.tick" && echo 4242 >"$GH_DIR/.tick/pid"
touch_at "$((now - 300))" "$GH_DIR/.tick"
printf '[]' >"$GH_DIR/view.json" && touch_at "$((now - 120))" "$GH_DIR/view.json"
echo "$((now - 60))" >"$GH_TMP/state/herdr-graph/loop.tick-at"
v="$(gh_val)"
check "the lock is held" '"tick_lock_held":true' "$v"
check "by its pid" '"lock_pid":4242' "$v"
check "for its age (300 s)" "true" "$(jq -r '.lock_age_s >= 300 and .lock_age_s < 330' <<<"$v")"
check "the view's age (120 s)" "true" "$(jq -r '.view_age_s >= 120 and .view_age_s < 150' <<<"$v")"
check "the last loop tick in epoch s" "\"last_tick_epoch\":$((now - 60))" "$v"
check "and in UTC" "$(utc_at "$((now - 60))")" "$(jq -r .last_tick <<<"$v")"
check "two loops are counted" '"loops":2' "$(GH_TWO_LOOPS=1 gh_val)"
check "two live loops are counted" '"live_loops":2,' "$(GH_TWO_LOOPS=1 gh_val)"
v="$(GH_TWO_LOOPS=1 GH_TEST_LOOP=1 gh_val)"
check "a test run's loop (HERDR_GRAPH_TEST_RUN) is no live loop" '"live_loops":1,' "$v"
check "it counts as a test loop" '"test_loops":1' "$v"
check "loops still counts every top-level loop" '"loops":2,' "$v"
check "a loop on another state folder is no live loop" '"live_loops":1,' "$(GH_TWO_LOOPS=1 GH_STATE_LOOP=1 gh_val)"

echo "== graph: health: the last self-update =="
check "no self-update yet" '"self_update_epoch":null' "$(gh_val)"
mkdir -p "$GH_TMP/state/herdr-graph/sessions" && echo 1 >"$GH_TMP/state/herdr-graph/sessions/reload.want"
touch_at "$((now - 30))" "$GH_TMP/state/herdr-graph/sessions/reload.want"
check "the last self-update that changed a plugin (reload.want) in epoch s" "\"self_update_epoch\":$((now - 30))" "$(gh_val)"
rm -f "$GH_TMP/state/herdr-graph/sessions/reload.want"

echo "== graph: health: the graph panel's last crash record =="
# a real crash log (panel/src/source/crash-log.ts and panel-ink.sh record_crash): the panel's own
# entry (ISO time with ms), then the launcher's; each entry ends with a blank line
printf '%s\n' "=== 2026-11-30T00:50:00Z panel-ink.sh: node exit 1 pid 7 mode panel" "last 50 lines of stderr:" "old error" "" \
    "=== 2026-11-30T00:53:20.123Z uncaughtException pid 8 version 1.2.3 mode data" "last action: click lane x" \
    "TypeError: x is not a function" "    at render (panel.mjs:9:1)" "" \
    "=== 2026-11-30T00:55:00Z panel-ink.sh: node exit 1 pid 8 mode data" "last 50 lines of stderr:" \
    "TypeError: x is not a function" "    at render (panel.mjs:9:1)" "" >"$GH_TMP/state/herdr-graph/panel-crash.log"
v="$(gh_val)"
check "the newest record's time in epoch s" '"panel_crash_epoch":1796000100' "$v"
check_eq "the newest record whole, without its blank line" "$(printf '%s\n' "=== 2026-11-30T00:55:00Z panel-ink.sh: node exit 1 pid 8 mode data" "last 50 lines of stderr:" "TypeError: x is not a function" "    at render (panel.mjs:9:1)")" "$(jq -r .panel_crash <<<"$v")"
check_absent "not an older record" "old error" "$(jq -r .panel_crash <<<"$v")"
# the panel's own entry is the newest when the launcher logs none (its time has milliseconds)
head -n 9 "$GH_TMP/state/herdr-graph/panel-crash.log" >"$GH_TMP/pc" && mv -f "$GH_TMP/pc" "$GH_TMP/state/herdr-graph/panel-crash.log"
v="$(gh_val)"
check "the panel's own entry: its time without the milliseconds" '"panel_crash_epoch":1796000000' "$v"
check "the panel's own entry: its stack" "uncaughtException pid 8" "$(jq -r .panel_crash <<<"$v")"
rm -f "$GH_TMP/state/herdr-graph/panel-crash.log"

echo "== graph: health: a parse and a test on it =="
line="$(gh_mon probe --repo "$GH_REPO" --name lock --read "graph: health" --parse 'jq:.lock_age_s // 0' --test '<= 120' 2>/dev/null)"
check "a lock held past the bar fails" '"state":"fail"' "$line"
line="$(gh_mon probe --repo "$GH_REPO" --name loops --read "graph: health" --parse 'jq:.loops' --test '== 1' 2>/dev/null)"
check "one loop passes" '"state":"ok"' "$line"
rm -rf "${GH_DIR:?}/.tick"
line="$(gh_mon probe --repo "$GH_REPO" --name lock2 --read "graph: health" --parse 'jq:.lock_age_s // 0' --test '<= 120' 2>/dev/null)"
check "a free lock passes as 0" '"value":"0"' "$line"

echo "== graph: health: documented as a stable contract =="
M_DOC="$(cat "$PLUGIN"/references/monitor/*.md)"
check "monitor.md names the read kind" '`graph: health`' "$M_DOC"
check "monitor.md gives the contract's version" '"version": 1' "$M_DOC"
check "monitor.md says it is stable" "stable contract" "$M_DOC"
gh_ex="$(awk '/^## The read kind graph: health/ {s = 1} s && /^```json/ {j = 1; next} j && /^```/ {exit} j' <<<"$M_DOC")"
check "the contract example is one JSON object with every key" '["cpus","engine_procs","engine_rss_mb","last_tick","last_tick_epoch","live_loops","load1","load15","load5","lock_age_s","lock_pid","loops","panel_crash","panel_crash_epoch","self_update_epoch","test_loops","tick_at","tick_lock_held","tick_ms","tick_phases","tick_scope","tick_slowest","tick_wait_ms","time","version","view_age_s"]' "$(jq -c keys <<<"$gh_ex" 2>&1)"
check "the example's last_tick_epoch is its last_tick" "true" "$(jq -r '(.last_tick | fromdateiso8601) == .last_tick_epoch' <<<"$gh_ex" 2>&1)"
check "the example's ages are not after its time" "true" "$(jq -r '(.time | fromdateiso8601) as $t | ($t - .lock_age_s) <= $t and (.last_tick | fromdateiso8601) <= $t and .view_age_s >= 0' <<<"$gh_ex" 2>&1)"
check "monitor.sh usage names it" "graph: health" "$(sed -n 1,60p "$PLUGIN/scripts/monitor.sh")"

# every loop this section started, by its path, until none is left (run-tests.sh: LEFTOVER)
stop_loops
rm -rf "${GH_TMP:?}"
