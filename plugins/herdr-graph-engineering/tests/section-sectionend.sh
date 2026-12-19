#!/usr/bin/env bash
# section-sectionend.sh -- sourced by run-tests.sh; do not run standalone.
# run-tests.sh fails a section that did not run to its last line: a bash syntax error, an early return
# or exit, a here-document with no end; and one that ran no check at all. It names the file, in each
# mode: --one, one section, all of them, in parallel and as a shard.
# Proof: a copy of the runner with fake sections.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

SE_TMP="$(mktemp -d)"
SE_T="$SE_TMP/plugin/tests"
mkdir -p "$SE_T"
ln -s "$PLUGIN/scripts" "$SE_TMP/plugin/scripts"
ln -s "$FIX" "$SE_T/fixtures"
cp "$PLUGIN/tests/run-tests.sh" "$PLUGIN/tests/_lib.sh" "$PLUGIN/tests/_ghcache.sh" "$SE_T/"
se_run() { env -u HERDR_GRAPH_TEST_JOBS -u HERDR_GRAPH_TEST_RUN HERDR_GRAPH_TEST_MAX_LOAD=0 HERDR_GRAPH_TEST_SPAWN_MS=1 HERDR_GRAPH_TEST_POOL="$SE_TMP/pool" bash "$SE_T/run-tests.sh" "$@" 2>&1; }
se_ok='check "a check that passes" "ok" "ok"'
printf '%s\n' "$se_ok" >"$SE_T/section-good.sh"
printf '%s\nif true; then\n  echo "no fi"\n' "$se_ok" >"$SE_T/section-syntax.sh"
printf '%s\nreturn 0\ncheck "never reached" "a" "b"\n' "$se_ok" >"$SE_T/section-return.sh"
printf '%s\nexit 0\ncheck "never reached" "a" "b"\n' "$se_ok" >"$SE_T/section-exit.sh"
printf '%s\nexec true\ncheck "never reached" "a" "b"\n' "$se_ok" >"$SE_T/section-exec.sh"
printf '%s\ncat >/dev/null <<EOT\ncheck "never reached" "a" "b"\n' "$se_ok" >"$SE_T/section-heredoc.sh"
printf 'echo "ok   a line that no check printed"\n' >"$SE_T/section-nocheck.sh"
# se_why NAME: the start of the FAIL line of that fake section
se_why() {
    case "$1" in
        syntax) echo "FAIL section-syntax.sh: syntax error: " ;;
        exit) echo "FAIL section-exit.sh: it stopped the run before its last line (exit 0)" ;;
        exec) echo "FAIL exec: section-exec.sh exited 0 with no result" ;;
        nocheck) echo "FAIL section-nocheck.sh: it ran no check" ;;
        *) echo "FAIL section-$1.sh: it ended before its last line" ;;
    esac
}

echo "== section end: one section =="
for s in syntax return exit heredoc nocheck; do
    out="$(se_run --one "$SE_T/section-$s.sh")"; rc=$?
    check_rc "--one, $s: exit 1" 1 "$rc"
    check "--one, $s: it names the file" "$(se_why "$s")" "$out"
    check_absent "--one, $s: never ALL PASS" "ALL PASS" "$out"
done
for s in syntax return exit exec heredoc nocheck; do
    out="$(se_run "$s")"; rc=$?
    check_rc "by name, $s: exit 1" 1 "$rc"
    check "by name, $s: it names the file" "$(se_why "$s")" "$out"
    check "by name, $s: one failure" "s 1 FAIL" "$(grep "^SECTION $s " <<<"$out")"
    check_absent "by name, $s: never ALL PASS" "ALL PASS" "$out"
done
check "a syntax error: the message has the line" "line " "$(se_run syntax | grep '^FAIL')"
out="$(se_run --one "$SE_T/section-good.sh")"; rc=$?
check_rc "--one, a complete section passes" 0 "$rc"
check_rc "by name, a complete section passes" 0 "$(se_run good >/dev/null; echo $?)"

echo "== section end: all sections, in parallel, as shards =="
for j in 1 3; do
    out="$(se_run --jobs "$j")"; rc=$?
    check_rc "all, $j at a time: exit 1" 1 "$rc"
    for s in syntax return exit exec heredoc nocheck; do check "all, $j at a time: $s" "$(se_why "$s")" "$out"; done
    check_rc "all, $j at a time: the complete section passes" 1 "$(grep -cE '^SECTION good [0-9.]+s ok$' <<<"$out")"
done
rm -f "$SE_T"/section-{return,exit,exec,heredoc,nocheck}.sh
out="$(se_run --shard 1/2; echo "exit $?")"; out2="$(se_run --shard 2/2; echo "exit $?")"
check_eq "shards: only the shard with the broken section fails" "exit 0 exit 1" "$(printf '%s\n%s\n' "$out" "$out2" | grep '^exit ' | sort | tr '\n' ' ' | sed 's/ $//')"
check "shards: it names the file" "$(se_why syntax)" "$out$out2"

rm -rf "${SE_TMP:?}"
unset -f se_run se_why
