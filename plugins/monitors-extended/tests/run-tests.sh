#!/usr/bin/env bash
# run-tests.sh -- runs the plugins/monitors-extended test suite.
# Sets HERE/PLUGIN/FIX, sources _lib.sh (check/check_rc/check_absent), then
# sources every section-*.sh file. Exits nonzero if any check failed.
# Hermetic: scratch HOME and XDG folders, a stub `ps` for the process reads, no
# live Herdr, no network. The suite reads nothing outside plugins/monitors-extended.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck disable=SC2034  # PLUGIN is used by the section-*.sh files
PLUGIN="$(cd "$HERE/.." && pwd)"
# shellcheck disable=SC2034  # FIX is used by the section-*.sh files
FIX="$HERE/fixtures"
fails=0

# shellcheck source=plugins/monitors-extended/tests/_lib.sh
source "$HERE/_lib.sh"

# run-tests.sh [SECTION ...]: only those sections (section-SECTION.sh), else every section
if [ "$#" -gt 0 ]; then
    for name in "$@"; do
        [ -f "$HERE/section-$name.sh" ] || { echo "no section: $name" >&2; exit 2; }
        # shellcheck source=/dev/null
        source "$HERE/section-$name.sh"
    done
else
    for section in "$HERE"/section-*.sh; do
        # shellcheck source=/dev/null
        source "$section"
    done
fi

echo "---"
if [[ "$fails" -eq 0 ]]; then
    echo "ALL PASS"
    exit 0
else
    echo "$fails FAILURE(S)"
    exit 1
fi
