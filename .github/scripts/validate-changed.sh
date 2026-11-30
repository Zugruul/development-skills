#!/usr/bin/env bash
# validate-changed.sh -- run the checks AGENTS.md asks for, for the paths this branch changed.
# Usage: validate-changed.sh [BASE]   (default origin/main; the paths are git diff BASE...HEAD)
# In order, stopping at the first failure with "FAIL <command>" and exit 1:
#   always: .github/tests/run-tests.sh and .github/scripts/check-marketplaces.sh;
#   a path under .github/ or install-skills.sh: shellcheck of the repository's scripts;
#   each plugins/<name>/ touched: its tests/run-tests.sh, its shellcheck line, and
#   claude plugin validate when claude is installed (else a SKIP line);
#   archived/: a SKIP line (archived/AGENTS.md has its own checks).
# A missing shellcheck is a failure, not a skip. Prints "PASS <n> checks" at the end.
set -uo pipefail
base="${1:-origin/main}"
cd "$(git rev-parse --show-toplevel)" || exit 2
paths="$(git diff --name-only "$base...HEAD")" || { echo "FAIL git diff --name-only $base...HEAD"; exit 1; }
n=0
run() { # command...
    echo "RUN $*"
    "$@" || { echo "FAIL $*"; exit 1; }
    n=$((n + 1))
}
run bash .github/tests/run-tests.sh
run bash .github/scripts/check-marketplaces.sh
if grep -qE '^(\.github/|install-skills\.sh$)' <<<"$paths"; then
    command -v shellcheck >/dev/null 2>&1 || { echo "FAIL shellcheck: not installed"; exit 1; }
    run shellcheck -x .github/scripts/*.sh .github/tests/*.sh install-skills.sh
fi
while IFS= read -r p; do
    [ -n "$p" ] || continue
    [ -d "plugins/$p" ] || continue
    [ ! -f "plugins/$p/tests/run-tests.sh" ] || run bash "plugins/$p/tests/run-tests.sh"
    files=()
    for f in plugins/"$p"/scripts/*.sh plugins/"$p"/scripts/src/*.sh plugins/"$p"/tests/*.sh plugins/"$p"/tests/fixtures/stub-*/*; do
        [ -f "$f" ] && files+=("$f")
    done
    if [ ${#files[@]} -gt 0 ]; then
        command -v shellcheck >/dev/null 2>&1 || { echo "FAIL shellcheck: not installed"; exit 1; }
        run shellcheck -x "${files[@]}"
    fi
    if command -v claude >/dev/null 2>&1; then run claude plugin validate "plugins/$p"
    else echo "SKIP claude plugin validate: claude not installed"; fi
done < <(sed -n 's|^plugins/\([^/]*\)/.*|\1|p' <<<"$paths" | sort -u)
! grep -q '^archived/' <<<"$paths" || echo "SKIP archived/: follow archived/AGENTS.md"
echo "PASS $n checks"
