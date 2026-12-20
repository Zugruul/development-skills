#!/usr/bin/env bash
# run-tests.sh -- runs the plugins/ui-design test suite.
# Sets HERE/PLUGIN/FIX, sources _lib.sh (check/check_rc/check_absent), then
# sources every section-*.sh file (or only the sections named as arguments,
# e.g. `run-tests.sh ui-hub lint`). Exits nonzero if any check failed.
# Hermetic: a stub `socat` on PATH stands in for the real listener and the hub's
# request handler is driven with raw HTTP on stdin, so the suite never binds a
# port and needs no network. This plugin is standalone: the suite reads nothing
# outside plugins/ui-design.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck disable=SC2034  # PLUGIN is used by the section-*.sh files
PLUGIN="$(cd "$HERE/.." && pwd)"
# shellcheck disable=SC2034  # FIX is used by the section-*.sh files
FIX="$HERE/fixtures"
fails=0
# The ui-mode index stays off for every section but section-ui-index.sh, which turns
# it on with its own state and transport: no test reaches the index on port 4747.
export UI_INDEX_OFF=1
UI_INDEX_STATE="$(mktemp -d)/index"; export UI_INDEX_STATE
export UI_INDEX_PORT=4747 UI_INDEX_AUTOSTART=0 UI_INDEX_KEEPALIVE=0 UI_INDEX_SEND=false

# shellcheck source=plugins/ui-design/tests/_lib.sh
source "$HERE/_lib.sh"

# With arguments, run only those sections: `run-tests.sh ui-hub lint` sources
# section-ui-hub.sh and section-lint.sh. A name with no section file fails.
sections=()
if [[ $# -gt 0 ]]; then
    for name in "$@"; do
        name="${name#section-}"; name="${name%.sh}"
        if [[ -f "$HERE/section-$name.sh" ]]; then sections+=("$HERE/section-$name.sh")
        else echo "FAIL no test section named $name"; fails=$((fails + 1)); fi
    done
else
    sections=("$HERE"/section-*.sh)
fi
for section in ${sections[@]+"${sections[@]}"}; do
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
