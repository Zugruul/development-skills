#!/usr/bin/env bash
# section-forks.sh -- sourced by run-tests.sh; do not run standalone.
# Every script start sources the helpers of src/: what they run at source time runs for each of the
# thousands of script starts a day. A helper finds its folder with a builtin (${BASH_SOURCE[0]%/*}),
# never with $(dirname ...), a subshell and a process each.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

echo "== forks: the sourced helpers find their folder without a process =="
# shellcheck disable=SC2016  # the text searched for
out="$(grep -n 'dirname "${BASH_SOURCE\[0\]}"' "$PLUGIN"/scripts/src/*.sh | sed "s#^$PLUGIN/##")"
check "no \$(dirname \"\${BASH_SOURCE[0]}\") in scripts/src" "[]" "[$out]"
out="$( (cd "$PLUGIN/scripts" && bash -c '. src/common.sh && printf "%s\n" "$PLUGIN_ROOT"') 2>&1)"
check "a relative source path still finds the plugin root" "$(cd "$PLUGIN" && pwd)" "$out"
