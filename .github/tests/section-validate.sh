#!/usr/bin/env bash
# section-validate.sh -- sourced by run-tests.sh; do not run standalone.
# shellcheck disable=SC2016  # the stub scripts expand their own $0 and $*
# .github/scripts/validate-changed.sh: the checks AGENTS.md asks for, for the paths a branch
# changed, in order, stopping at the first failure.
echo "== validate-changed =="
V_TMP="$(mktemp -d)"
V_R="$V_TMP/r"
vg() { git -C "$V_R" -c user.name=t -c user.email=t@t "$@"; }
git init -q -b main "$V_R"
mkdir -p "$V_R/.github/scripts" "$V_R/.github/tests" "$V_R/plugins/p1/tests" "$V_R/plugins/p1/scripts" "$V_R/archived" "$V_TMP/bin"
cp "$REPO/.github/scripts/validate-changed.sh" "$V_R/.github/scripts/"
# every command the script runs is a stub that logs its call
printf '#!/bin/sh\necho "$0 $*" >>"%s/calls"\n' "$V_TMP" >"$V_R/.github/tests/run-tests.sh"
cp "$V_R/.github/tests/run-tests.sh" "$V_R/.github/scripts/check-marketplaces.sh"
cp "$V_R/.github/tests/run-tests.sh" "$V_R/plugins/p1/tests/run-tests.sh"
printf '#!/bin/sh\n' >"$V_R/plugins/p1/scripts/a.sh"; printf '#!/bin/sh\n' >"$V_R/install-skills.sh"
printf '#!/bin/sh\necho "shellcheck $*" >>"%s/calls"\n' "$V_TMP" >"$V_TMP/bin/shellcheck"; chmod +x "$V_TMP/bin/shellcheck"
vg add -A && vg commit -qm init
vrun() { : >"$V_TMP/calls"; (cd "$V_R" && PATH="$V_TMP/bin:/usr/bin:/bin" bash .github/scripts/validate-changed.sh main 2>&1); }
vchange() { vg checkout -q -B "t-$1" main; echo "# $1" >>"$V_R/$2"; vg add -A; vg commit -qm "$1"; }
vchange plugin plugins/p1/scripts/a.sh
out="$(vrun)"; rc=$?
check_rc "a plugin change passes" 0 "$rc"
check "the always checks first" ".github/tests/run-tests.sh" "$(head -1 "$V_TMP/calls")"
check "then the plugin's suite" "plugins/p1/tests/run-tests.sh" "$(cat "$V_TMP/calls")"
check "and its shellcheck line" "shellcheck -x plugins/p1/scripts/a.sh" "$(cat "$V_TMP/calls")"
check "claude missing is a skip" "SKIP claude plugin validate: claude not installed" "$out"
check "it ends with the count" "PASS" "$out"
vchange gh .github/scripts/check-marketplaces.sh
out="$(vrun)"
check "a .github change: the repository's shellcheck line" "shellcheck -x .github/scripts/" "$(cat "$V_TMP/calls")"
check_absent "and no plugin suite" "plugins/p1/tests" "$(cat "$V_TMP/calls")"
vchange arch archived/x
check "archived/: a skip" "SKIP archived/: follow archived/AGENTS.md" "$(vrun)"
vg checkout -q -B t-none main
out="$(vrun)"
check "no change: only the always checks" "2" "$(wc -l <"$V_TMP/calls" | tr -d ' ')"
vchange red plugins/p1/scripts/a.sh
printf '#!/bin/sh\nexit 1\n' >"$V_R/plugins/p1/tests/run-tests.sh"
out="$(vrun)"; rc=$?
check_rc "a failing plugin suite fails" 1 "$rc"
check "with the FAIL line" "FAIL bash plugins/p1/tests/run-tests.sh" "$out"
rm "$V_TMP/bin/shellcheck"; git -C "$V_R" checkout -q -- .
vchange nosc .github/scripts/check-marketplaces.sh
out="$(vrun)"; rc=$?
check_rc "a missing shellcheck is a failure, not a skip" 1 "$rc"
rm -rf "$V_TMP"
unset -f vg vrun vchange
