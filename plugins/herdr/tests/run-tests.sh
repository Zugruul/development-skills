#!/usr/bin/env bash
# run-tests.sh -- runs the plugins/herdr test suite.
# Sets HERE/PLUGIN/FIX, sources _lib.sh (check/check_rc/check_absent), then
# sources every section-*.sh file. Exits nonzero if any check failed.
# Hermetic: a stub `herdr` on PATH stands in for the real one, so the suite
# never touches a live Herdr session and passes where herdr is not installed.
# This plugin is standalone: the suite reads nothing outside plugins/herdr.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck disable=SC2034  # PLUGIN is used by the section-*.sh files
PLUGIN="$(cd "$HERE/.." && pwd)"
# shellcheck disable=SC2034  # FIX is used by the section-*.sh files
FIX="$HERE/fixtures"
fails=0
# No herdr of the user's is found off PATH (herdr_bin in scripts/src/herdr.sh): not the binary
# Herdr passes to its panes, not an explicit HERDR_BIN, not a Windows install folder, and not
# ~/.local/bin (HOME is a scratch folder, removed on exit).
RT_HOME="$(mktemp -d "${TMPDIR:-/tmp}/herdr-tests-home.XXXXXX")"
trap 'rm -rf "${RT_HOME:?}"' EXIT
export HOME="$RT_HOME"
unset HERDR_BIN HERDR_BIN_PATH LOCALAPPDATA USERPROFILE

# shellcheck source=plugins/herdr/tests/_lib.sh
source "$HERE/_lib.sh"

for section in "$HERE"/section-*.sh; do
    # shellcheck source=/dev/null
    source "$section"
done

echo "---"
if [[ "$fails" -eq 0 ]]; then
    echo "ALL PASS"
    exit 0
else
    echo "$fails FAILURE(S)"
    exit 1
fi
