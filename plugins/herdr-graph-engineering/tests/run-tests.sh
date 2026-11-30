#!/usr/bin/env bash
# run-tests.sh -- runs the plugins/herdr-graph-engineering test suite.
# Sets HERE/PLUGIN/FIX, sources _lib.sh (check/check_rc/check_absent), then
# sources every section-*.sh file. Exits nonzero if any check failed.
# Hermetic: a stub `herdr` on PATH stands in for the real one, so the suite
# never touches a live Herdr session and passes where herdr is not installed.
# The suite reads nothing outside plugins/herdr-graph-engineering.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck disable=SC2034  # PLUGIN is used by the section-*.sh files
PLUGIN="$(cd "$HERE/.." && pwd)"
# shellcheck disable=SC2034  # FIX is used by the section-*.sh files
FIX="$HERE/fixtures"
fails=0
# Nothing of the user's is read or changed: a scratch HOME and every XDG folder, removed on exit
# (the user's patterns, roles, lane registry, sessions and plugin state stay out of reach).
TEST_STATE="$(mktemp -d)"
trap 'rm -rf "$TEST_STATE"' EXIT
mkdir -p "$TEST_STATE/home" "$TEST_STATE/config" "$TEST_STATE/data" "$TEST_STATE/cache"
export HOME="$TEST_STATE/home" XDG_CONFIG_HOME="$TEST_STATE/config" XDG_DATA_HOME="$TEST_STATE/data" \
    XDG_CACHE_HOME="$TEST_STATE/cache" XDG_STATE_HOME="$TEST_STATE"
SUITE_PATH="$PATH"
# No real termaid in the suite: only a section that points at its stub renders boxes.
export GRAPH_MERMAID_BIN=/nonexistent

# no call, from any section, may reach a real herdr: the stub is first on PATH
export PATH="$FIX/stub-herdr:$SUITE_PATH" HERDR_STUB_DIR="$TEST_STATE/herdr-stub"
mkdir -p "$HERDR_STUB_DIR"
unset HERDR_SOCKET_PATH
# nor the real gh: the engine reads pull requests through GRAPH_GH; a section that wants gh
# answers points it (or PATH) at the stub with its own GH_STUB_DIR
export GRAPH_GH="$FIX/stub-gh/gh" GH_STUB_DIR="$TEST_STATE/gh-stub"
mkdir -p "$GH_STUB_DIR"
# nor the Herdr config of the user (the panel footer names the shortcut it binds)
export HERDR_CONFIG_PATH="$TEST_STATE/herdr-config.toml"
# nor the lanes of the checkout it is started in: status.sh and others also read the current
# folder's repository
cd "$TEST_STATE" || exit 1

# shellcheck source=plugins/herdr-graph-engineering/tests/_lib.sh
source "$HERE/_lib.sh"

# each section gets its own state folder: lane.sh keeps a registry of repositories there
for section in "$HERE"/section-*.sh; do
    name="${section##*/}"
    export XDG_STATE_HOME="$TEST_STATE/${name%.sh}"
    # a section may unset or move these: each section starts from the scratch again, the stub first
    export HOME="$TEST_STATE/home" XDG_CONFIG_HOME="$TEST_STATE/config" XDG_DATA_HOME="$TEST_STATE/data" \
        XDG_CACHE_HOME="$TEST_STATE/cache" PATH="$FIX/stub-herdr:$SUITE_PATH"
    if [ "$(command -v herdr)" != "$FIX/stub-herdr/herdr" ]; then
        echo "FAIL $name: herdr is not the stub ($(command -v herdr))"; fails=$((fails + 1)); continue
    fi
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
