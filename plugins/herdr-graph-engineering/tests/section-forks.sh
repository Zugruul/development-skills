#!/usr/bin/env bash
# section-forks.sh -- sourced by run-tests.sh; do not run standalone.
# Every script start sources the helpers of src/: what they run at source time runs for each of the
# thousands of script starts a day. A helper finds its folder with a builtin (${BASH_SOURCE[0]%/*}),
# never with $(dirname ...), a subshell and a process each.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

echo "== forks: the sourced helpers find their folder without a process =="
# shellcheck disable=SC2016  # the text searched for
out="$(grep -n 'dirname "${BASH_SOURCE\[0\]}"' "$PLUGIN"/scripts/src/*.sh | sed "s#^$PLUGIN/##")"
check_eq "no \$(dirname \"\${BASH_SOURCE[0]}\") in scripts/src" "[]" "[$out]"
out="$( (cd "$PLUGIN/scripts" && bash -c '. src/common.sh && printf "%s\n" "$PLUGIN_ROOT"') 2>&1)"
check_eq "a relative source path still finds the plugin root" "$(cd "$PLUGIN" && pwd)" "$out"

echo "== forks: a lane's JSON never goes on a command line (Linux: 128 KiB per argument) =="
# a long-running lane's notes and history pass 128 KiB: jq --argjson with it fails with E2BIG and
# the step silently does nothing; give it on stdin or with --slurpfile <(printf ...)
# shellcheck disable=SC2016  # the text searched for
out="$(grep -nE -- '--argjson [A-Za-z_]+ "\$(lj|l)"' "$PLUGIN"/scripts/*.sh "$PLUGIN"/scripts/src/*.sh | sed "s#^$PLUGIN/##")"
check_eq "no --argjson with a lane's JSON (\$lj, \$l)" "[]" "[$out]"
