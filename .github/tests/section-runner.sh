#!/usr/bin/env bash
# section-runner.sh -- sourced by run-tests.sh; do not run standalone.
# shellcheck disable=SC2016  # the section text expands in the copied suite
# run-tests.sh itself: an assertion that cannot run (an undefined helper) fails the suite.
echo "== runner =="
R_TMP="$(mktemp -d)"
cp "$REPO/.github/tests/run-tests.sh" "$R_TMP/"
printf '#!/usr/bin/env bash\nno_such_assertion "a check" "x" "y"\n' >"$R_TMP/section-a.sh"
out="$(bash "$R_TMP/run-tests.sh" 2>&1)"; rc=$?
check_rc "an undefined assertion fails the suite" 1 "$rc"
check "and names the missing command" "no_such_assertion" "$out"
printf '#!/usr/bin/env bash\nout="$(no_such_assertion x)"\n' >"$R_TMP/section-a.sh"
out="$(bash "$R_TMP/run-tests.sh" 2>&1)"; rc=$?
check_rc "also inside a command substitution" 1 "$rc"
printf '#!/usr/bin/env bash\ncheck_absent "absent" "zz" "abc"\n' >"$R_TMP/section-a.sh"
out="$(bash "$R_TMP/run-tests.sh" 2>&1)"; rc=$?
check_rc "check_absent is defined" 0 "$rc"
printf '#!/usr/bin/env bash\ncheck_absent "absent" "b" "abc"\n' >"$R_TMP/section-a.sh"
out="$(bash "$R_TMP/run-tests.sh" 2>&1)"; rc=$?
check_rc "and a found text fails it" 1 "$rc"
rm -rf "$R_TMP"
