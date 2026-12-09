#!/usr/bin/env bash
# section-filehygiene.sh -- sourced by run-tests.sh; do not run standalone.
# Files of the lane folder and the state folder do not grow without a limit (F6, F7):
# - <lane folder>/loop.log gets one "tick lock held" line per holder, not one per request, and both
#   loop logs keep at most their last 1000 lines (log_trim);
# - a tick removes its own .tick-out.* and .lane-tick.* files when it is stopped (a trap), and every
#   tick removes such files older than 1 h (a tick killed with SIGKILL runs no trap).
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

FH_TMP="$(cd "$(mktemp -d)" && pwd -P)"
# shellcheck source=/dev/null
fhl() { (. "$PLUGIN/scripts/src/common.sh"; . "$PLUGIN/scripts/src/ticklock.sh"; "$@"); }

echo "== filehygiene: one 'tick lock held' line per holder =="
D="$FH_TMP/d1"
mkdir -p "$D"
sleep 60 & h1=$!
mkdir -p "$D/.tick" && echo "$h1" >"$D/.tick/pid"
for _ in 1 2 3 4 5; do fhl tick_request "$D" >/dev/null; done
check_eq "five requests while one holder holds the lock: one line" "1" "$(grep -c 'tick lock held' "$D/loop.log" 2>/dev/null)"
sleep 60 & h2=$!
echo "$h2" >"$D/.tick/pid"
fhl tick_request "$D" >/dev/null
check_eq "a new holder: one more line" "2" "$(grep -c 'tick lock held' "$D/loop.log" 2>/dev/null)"
check "it names the new holder" "tick lock held by $h2" "$(tail -1 "$D/loop.log")"
kill "$h1" "$h2" 2>/dev/null; wait "$h1" "$h2" 2>/dev/null

echo "== filehygiene: the loop logs keep their last 1000 lines =="
D="$FH_TMP/d2"
mkdir -p "$D"
seq 1 5000 | sed 's/^/old line /' >"$D/loop.log"
sleep 60 & h3=$!
mkdir -p "$D/.tick" && echo "$h3" >"$D/.tick/pid"
fhl tick_request "$D" >/dev/null
n="$(wc -l <"$D/loop.log" | tr -d ' ')"
check "a lane folder's loop.log of 5000 lines: at most 1000 after the next line ($n)" "trimmed" "$([ "$n" -le 1000 ] && echo trimmed || echo "$n lines")"
check "the newest line stays" "tick lock held by $h3" "$(tail -1 "$D/loop.log")"
check "the oldest lines go" "absent" "$(grep -q '^old line 1$' "$D/loop.log" && echo present || echo absent)"
kill "$h3" 2>/dev/null; wait "$h3" 2>/dev/null
check "the state folder's loop.log is trimmed by the same rule (engine.sh loop_log)" "log_trim" "$(sed -n '/^loop_log() {/,/^}/p; /^loop_backoff() {/,/^}/p' "$PLUGIN/scripts/engine.sh")"

echo "== filehygiene: a tick removes old .tick-out and .lane-tick files =="
FH_REPO="$FH_TMP/repo"
git init -q -b main "$FH_REPO" && git -C "$FH_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
printf '{}' >"$FH_TMP/state.json"
fht() { (cd "$FH_REPO" && env -u HERDR_GRAPH_EVENT -u HERDR_GRAPH_IN_TICK PATH="${FH_PATH:-$FIX/stub-herdr}:$PATH" HERDR_STUB_DIR="$FH_TMP" HERDR_GRAPH_NO_SIGNAL=1 HERDR_GRAPH_NO_LOOP_ENSURE=1 GRAPH_GH=/nonexistent \
    bash "$PLUGIN/scripts/$1.sh" "${@:2}" </dev/null 2>&1); }
fht lane new --repo "$FH_REPO" --lane a --pattern solo --idea x --gate true >/dev/null
FH_DIR="$FH_REPO/.git/herdr-graph"
old="$(date -d '-2 hours' +%Y%m%d%H%M.%S 2>/dev/null || date -v-2H +%Y%m%d%H%M.%S)"
for x in .tick-out.OLD001 .lane-tick.OLD002 .lane-tick.OLD002.late .lane-tick.OLD002.lines; do : >"$FH_DIR/$x"; touch -t "$old" "$FH_DIR/$x"; done
: >"$FH_DIR/.tick-out.NEW003"
fht engine tick --repo "$FH_REPO" --no-gh >/dev/null
check_eq "files older than 1 h are gone" "" "$(for x in "$FH_DIR"/.*OLD00* "$FH_DIR"/*OLD00*; do [ -e "$x" ] && echo "$x"; done)"
check "a fresh one stays (a running tick's)" ".tick-out.NEW003" "$(cd "$FH_DIR" && ls -a)"
rm -f "$FH_DIR/.tick-out.NEW003"

echo "== filehygiene: a tick stopped by a signal removes its own temporary files =="
# a slow herdr: the tick is still running when the signal comes
mkdir -p "$FH_TMP/slow"
printf '#!/usr/bin/env bash\nsleep 1\nexec "%s" "$@"\n' "$FIX/stub-herdr/herdr" >"$FH_TMP/slow/herdr"
chmod +x "$FH_TMP/slow/herdr"
(FH_PATH="$FH_TMP/slow:$FIX/stub-herdr" HERDR_GRAPH_TICK_SKIP_MAX=0 fht engine tick --repo "$FH_REPO" --no-gh >/dev/null) &
end=$((SECONDS + 30))
while [ "$SECONDS" -lt "$end" ] && ! ls "$FH_DIR"/.tick-out.* >/dev/null 2>&1; do sleep 0.1; done
tp="$(ps -A -o pid=,args= | awk -v r="$FH_REPO" 'index($0, "engine.sh tick --repo " r) && !/awk/ {print $1; exit}')"
check "the tick runs and has its output file" "running" "$([ -n "$tp" ] && ls "$FH_DIR"/.tick-out.* >/dev/null 2>&1 && echo running || echo "not: pid=$tp")"
[ -z "$tp" ] || kill -TERM "$tp" 2>/dev/null
end=$((SECONDS + 30))
while [ "$SECONDS" -lt "$end" ] && [ -n "$tp" ] && kill -0 "$tp" 2>/dev/null; do sleep 0.1; done
wait 2>/dev/null
check_eq "after SIGTERM no .tick-out or .lane-tick file is left" "" "$(for x in "$FH_DIR"/.tick-out.* "$FH_DIR"/.lane-tick.*; do [ -e "$x" ] && echo "$x"; done)"

# every loop this section started, by its path, until none is left (run-tests.sh: LEFTOVER)
stop_loops
rm -rf "${FH_TMP:?}"
unset -f fhl fht
