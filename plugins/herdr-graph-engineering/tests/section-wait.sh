#!/usr/bin/env bash
# section-wait.sh -- sourced by run-tests.sh; do not run standalone.
# wait.sh: the one safe wait of a lane agent (item 33). It waits on a pid or on a file, always with a
# time limit, and never finds itself: a `pgrep -f <path>` loop matched its own shell and ran to the
# tool's limit, and an `until grep` loop had no limit at all. Every role names it.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

W_TMP="$(mktemp -d)"
ww() { bash "$PLUGIN/scripts/wait.sh" "$@" 2>&1; }

echo "== wait: a time limit is required =="
out="$(ww --file "$W_TMP/x")"; rc=$?
check_rc "no --timeout: refused" 2 "$rc"
check "and says why" "--timeout" "$out"
out="$(ww --timeout 5)"; rc=$?
check_rc "nothing to wait on: refused" 2 "$rc"
out="$(ww --timeout abc --file "$W_TMP/x")"; rc=$?
check_rc "a timeout that is not whole seconds: refused" 2 "$rc"

echo "== wait: a condition that holds ends at once =="
: >"$W_TMP/done"
out="$(ww --timeout 30 --file "$W_TMP/done")"; rc=$?
check_rc "an existing file: exit 0" 0 "$rc"
check "and says so" "DONE file $W_TMP/done" "$out"
printf 'line\nALL PASS\n' >"$W_TMP/log"
out="$(ww --timeout 30 --file "$W_TMP/log" --contains "ALL PASS")"; rc=$?
check_rc "a file that holds the text: exit 0" 0 "$rc"
out="$(ww --timeout 30 --gone "$W_TMP/none")"; rc=$?
check_rc "a file that is already gone: exit 0" 0 "$rc"
out="$(ww --timeout 30 --pid 999999999)"; rc=$?
check_rc "a pid that does not run: exit 0" 0 "$rc"

echo "== wait: a condition that never holds stops at the limit =="
out="$(ww --timeout 1 --every 1 --file "$W_TMP/never")"; rc=$?
check_rc "a missing file: exit 124 at the limit" 124 "$rc"
check "and says it stopped" "TIMEOUT wait.sh: file $W_TMP/never not there after 1 s" "$out"
out="$(ww --timeout 1 --every 1 --file "$W_TMP/log" --contains "NEVER")"; rc=$?
check_rc "a file without the text: exit 124" 124 "$rc"
sleep 300 &
W_PID=$!
out="$(ww --timeout 1 --every 1 --pid "$W_PID")"; rc=$?
check_rc "a pid that runs on: exit 124" 124 "$rc"
check "and names the pid" "pid $W_PID still runs after 1 s" "$out"

echo "== wait: the condition met while it waits ends the wait =="
( sleep 1; : >"$W_TMP/later" ) &
out="$(ww --timeout 120 --every 1 --file "$W_TMP/later")"; rc=$?
check_rc "a file written later: exit 0 (well before the limit)" 0 "$rc"
kill "$W_PID" 2>/dev/null
wait "$W_PID" 2>/dev/null
out="$(ww --timeout 120 --every 1 --pid "$W_PID")"; rc=$?
check_rc "a pid that ended: exit 0" 0 "$rc"

echo "== wait: it never matches its own command line =="
# the path to wait on is in wait.sh's own arguments: a pgrep -f on it would find wait.sh itself
check_absent "wait.sh has no pgrep" "pgrep" "$(grep -v '^#' "$PLUGIN/scripts/wait.sh")"

echo "== wait: every role names it =="
for r in "$PLUGIN"/roles/*.md; do
    check "role $(basename "$r" .md): waits with wait.sh and a time limit" "{scripts}/wait.sh --timeout" "$(cat "$r")"
    check "role $(basename "$r" .md): never pgrep -f on its own path" "never \`pgrep -f\`" "$(cat "$r")"
done

rm -rf "${W_TMP:?}"
unset -f ww
