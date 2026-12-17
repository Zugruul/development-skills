#!/usr/bin/env bash
# section-prthreads.sh -- sourced by run-tests.sh; do not run standalone.
# pr-threads.sh with more review text than one argument of a command can hold (128 KiB on Linux).
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

PT_TMP="$(mktemp -d)"
PT_PR="https://github.com/o/r/pull/5"
jq -n '[range(300) | {id: ., path: "a.sh", line: ., body: ("long words " * 100)}]' >"$PT_TMP/comments.json"
jq -n '[range(200) | {id: ., state: "COMMENTED", body: ("long words " * 100)}]' >"$PT_TMP/reviews.json"
# two pages, as gh --paginate prints them: one array after the other
cat >"$PT_TMP/gh" <<GH
#!/bin/sh
case "\$*" in
    *pulls/5/comments*) cat "$PT_TMP/comments.json"; echo '[{"id": 999, "path": "last.sh", "line": 1, "body": "end"}]' ;;
    *pulls/5/reviews*) cat "$PT_TMP/reviews.json" ;;
    *) exit 1 ;;
esac
GH
chmod +x "$PT_TMP/gh"

echo "== pr-threads: a pull request with many review comments =="
check_eq "the comments are longer than one argument may be" "yes" "$([ "$(wc -c <"$PT_TMP/comments.json")" -gt 200000 ] && echo yes || echo no)"
out="$(XDG_STATE_HOME="$PT_TMP/state" XDG_CONFIG_HOME="$PT_TMP/config" GRAPH_GH="$PT_TMP/gh" bash "$PLUGIN/scripts/pr-threads.sh" --pr "$PT_PR" --out "$PT_TMP/out/t.json" 2>&1)"; rc=$?
check_rc "it ends well" 0 "$rc"
check "every review and comment is counted" "THREADS $PT_PR $PT_TMP/out/t.json (200 reviews, 301 comments)" "$out"
check_eq "and is in the file, the last page too" "200 301 last.sh $PT_PR" "$(jq -r '"\(.reviews | length) \(.comments | length) \(.comments[-1].path) \(.pr)"' "$PT_TMP/out/t.json")"
check_eq "no other file stays beside it" "t.json" "$(cd "$PT_TMP/out" && find . -type f | sed 's|^\./||')"

rm -rf "${PT_TMP:?}"
