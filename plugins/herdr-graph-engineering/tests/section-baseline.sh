#!/usr/bin/env bash
# section-baseline.sh -- sourced by run-tests.sh; do not run standalone.
# One shared baseline per main commit (baseline.sh): the gate command runs once on that commit,
# its FAIL list is kept outside the repository (the user's cache folder, by repository, commit
# and command), every lane reuses it, and a gate log is compared with it.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }
echo "== baseline: one suite run per main commit, shared =="

B_TMP="$(cd "$(mktemp -d)" && pwd -P)"
B_REPO="$B_TMP/repo" B_CACHE="$B_TMP/cache" B_COUNT="$B_TMP/runs"
git init -q -b main "$B_REPO"
# the "suite": one FAIL line per line of fails.txt, with a run-specific temp path in its detail
printf 'old one\nold two\n' >"$B_REPO/fails.txt"
B_CMD="echo run >>$B_COUNT; printf 'ok   fine\n'; while read -r t; do printf 'FAIL %s — got: %s/x\n' \"\$t\" \"\$(mktemp -d)\"; done <fails.txt; exit 1"
git -C "$B_REPO" add fails.txt && git -C "$B_REPO" -c user.name=t -c user.email=t@t commit -q -m one
B_SHA1="$(git -C "$B_REPO" rev-parse HEAD)"
bl() { (cd "$B_REPO" && XDG_CACHE_HOME="$B_CACHE" bash "$PLUGIN/scripts/baseline.sh" "$@"); }

out="$(bl run --repo "$B_REPO" --ref main --cmd "$B_CMD" 2>&1)"; rc=$?
check_rc "a first run on a commit runs the command" 0 "$rc"
check "it says the commit, the exit and the count" "BASELINE $B_SHA1 EXIT=1 2 FAIL:" "$out"
B_FILE="$(sed -n 's/^BASELINE .* FAIL: //p' <<<"$out")"
check "the list is kept in the user's cache folder" "$B_CACHE/herdr-graph/baselines/" "$B_FILE"
check_absent "never inside the repository" "$B_REPO" "$B_FILE"
check "it names each failed test" "old one" "$(cat "$B_FILE" 2>/dev/null)"
check_absent "without the run's own detail" "got:" "$(cat "$B_FILE" 2>/dev/null)"
check "the checkout is left as it was" "" "$(git -C "$B_REPO" status --porcelain)"
check_rc "the command ran once" 1 "$(wc -l <"$B_COUNT" | tr -d ' ')"

out="$(bl run --repo "$B_REPO" --ref main --cmd "$B_CMD" 2>&1)"
check "the same commit again: the kept list" "BASELINE CACHED $B_SHA1 2 FAIL: $B_FILE" "$out"
check_rc "and the command does not run again" 1 "$(wc -l <"$B_COUNT" | tr -d ' ')"
check "show prints it without running" "$B_FILE" "$(bl show --repo "$B_REPO" --ref main --cmd "$B_CMD" 2>&1)"
check "another command is another baseline" "BASELINE $B_SHA1 EXIT=" "$(bl run --repo "$B_REPO" --ref main --cmd "$B_CMD # other" 2>&1)"

echo "== baseline: two lanes at once share one run =="
printf 'old one\n' >"$B_REPO/fails.txt"
git -C "$B_REPO" -c user.name=t -c user.email=t@t commit -q -am two
B_SHA2="$(git -C "$B_REPO" rev-parse HEAD)"
: >"$B_COUNT"
( bl run --repo "$B_REPO" --ref "$B_SHA2" --cmd "sleep 2; $B_CMD" >"$B_TMP/p1" 2>&1 & bl run --repo "$B_REPO" --ref "$B_SHA2" --cmd "sleep 2; $B_CMD" >"$B_TMP/p2" 2>&1 & wait )
check_rc "the command ran once for both" 1 "$(wc -l <"$B_COUNT" | tr -d ' ')"
check "both have the list" "$B_SHA2 1 FAIL" "$(cat "$B_TMP/p1") $(cat "$B_TMP/p2")"

echo "== baseline: a gate log against main =="
git -C "$B_REPO" checkout -q -b lane "$B_SHA1"
printf 'ok   fine\nFAIL old one — got: /tmp/tmp.abc/x\nFAIL brand new — got: 1\n' >"$B_TMP/gate.log"
out="$(bl compare --repo "$B_REPO" --ref main --cmd "$B_CMD" --log "$B_TMP/gate.log" --exit 1 2>&1)"; rc=$?
check_rc "a new failure: exit 1" 1 "$rc"
check "it names the new failure" "NEW FAIL brand new" "$out"
check_absent "not one main has too" "NEW FAIL old one" "$out"
check "a summary against the branch's main commit" "VS MAIN $B_SHA1: 1 new FAIL, 1 also on main, 1 fixed" "$out"
printf 'FAIL old one — got: 2\n' >"$B_TMP/gate.log"
check_rc "only failures main has too: exit 0" 0 "$(bl compare --repo "$B_REPO" --ref main --cmd "$B_CMD" --log "$B_TMP/gate.log" --exit 1 >/dev/null 2>&1; echo $?)"
out="$(bl compare --repo "$B_REPO" --ref main --cmd "other cmd" --log "$B_TMP/gate.log" --exit 1 2>&1)"; rc=$?
check_rc "no baseline for that commit and command: exit 3" 3 "$rc"
check "it says how to make one" "NO BASELINE $B_SHA1: baseline.sh run --repo" "$out"

echo "== baseline: no false all-clear =="
out="$(bl compare --repo "$B_REPO" --ref main --cmd "$B_CMD" --log "$B_TMP/missing.log" --exit 1 2>&1)"; rc=$?
check_rc "a missing log: exit 1" 1 "$rc"
check "it says the log cannot be read" "NO LOG: $B_TMP/missing.log" "$out"
check_absent "and reports no comparison" "new FAIL" "$out"
printf 'FAIL old one\n' >"$B_TMP/locked.log"; chmod 000 "$B_TMP/locked.log"
if [ -r "$B_TMP/locked.log" ]; then echo "ok   an unreadable log (skipped: running as root)"; else
    out="$(bl compare --repo "$B_REPO" --ref main --cmd "$B_CMD" --log "$B_TMP/locked.log" --exit 1 2>&1)"; rc=$?
    check_rc "an unreadable log: exit 1" 1 "$rc"
    check "it says the log cannot be read" "NO LOG: $B_TMP/locked.log" "$out"
fi
chmod 600 "$B_TMP/locked.log"
printf 'ok   fine\nsomething crashed\n' >"$B_TMP/crash.log"
out="$(bl compare --repo "$B_REPO" --ref main --cmd "$B_CMD" --log "$B_TMP/crash.log" --exit 2 2>&1)"; rc=$?
check_rc "a failed gate with no FAIL lines: exit 4" 4 "$rc"
check "it says unknown and to read the log" "VS MAIN $B_SHA1: unknown (the gate failed, EXIT=2, with no FAIL line; read $B_TMP/crash.log)" "$out"
check_absent "not 0 new FAIL" "0 new FAIL" "$out"
check_rc "a passed gate with no FAIL lines: exit 0" 0 "$(bl compare --repo "$B_REPO" --ref main --cmd "$B_CMD" --log "$B_TMP/crash.log" --exit 0 >/dev/null 2>&1; echo $?)"
out="$(bl compare --repo "$B_REPO" --ref main --cmd "$B_CMD" --log "$B_TMP/gate.log" 2>&1)"; rc=$?
check_rc "compare without --exit: a usage error, exit 2" 2 "$rc"
check_absent "it never guesses from the log" "VS MAIN" "$out"
printf 'ok   fine\nSegmentation fault (core dumped)\n' >"$B_TMP/partial.log"
out="$(bl compare --repo "$B_REPO" --ref main --cmd "$B_CMD" --log "$B_TMP/partial.log" --exit 2 2>&1)"; rc=$?
check_rc "an ok line, then a crash (EXIT=2): exit 4" 4 "$rc"
check "it says unknown" "VS MAIN $B_SHA1: unknown (the gate failed, EXIT=2, with no FAIL line; read $B_TMP/partial.log)" "$out"
check "the implementer's compare line passes the gate exit code" '--log <your gate log> --exit <gate exit code>' "$(cat "$PLUGIN/roles/implementer.md")"
check "gate.sh passes its exit code" "--exit \"\$code\"" "$(cat "$PLUGIN/scripts/gate.sh")"
echo "== baseline: the gate and the instructions use it =="
check "gate.sh compares a failed run with main" "baseline.sh\" compare" "$(cat "$PLUGIN/scripts/gate.sh")"
check "the implementer reuses the baseline" "baseline.sh" "$(cat "$PLUGIN/roles/implementer.md")"
check "running.md's compare line passes the gate exit code" "baseline.sh compare ... --exit <gate exit code>" "$(cat "$PLUGIN/references/running.md")"
check "running.md names the shared baseline" "**One baseline per main commit.**" "$(cat "$PLUGIN/references/running.md")"
rm -rf "$B_TMP"
unset -f bl
# DIAG (temporary): which mkdir and find, and does a mkdir race give two successes here
echo "DIAG mkdir: $(mkdir --version 2>&1 | head -1) | find: $(find --version 2>&1 | head -1) | $(readlink -f "$(command -v mkdir)")"
B_P="$(mktemp -d)" both=0; B_D="$B_P/probe"
for i in $(seq 200); do
    rm -rf "${B_D:?}"; : >"$B_P/r"
    ( mkdir "$B_D" 2>/dev/null && echo a >>"$B_P/r" & mkdir "$B_D" 2>/dev/null && echo b >>"$B_P/r" & wait )
    [ "$(wc -l <"$B_P/r" | tr -d ' ')" -lt 2 ] || both=$((both + 1))
done
echo "DIAG mkdir race: both succeeded in $both of 200"
rm -rf "${B_P:?}"
