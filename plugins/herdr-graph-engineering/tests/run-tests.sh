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
# every process the suite starts carries this mark; at exit the ones still alive (a timer loop, a
# detached gate) are stopped, so none of them outlives the scratch it was given
export HERDR_GRAPH_TEST_RUN="$TEST_STATE"
# shellcheck disable=SC2329  # the EXIT trap calls it
suite_exit() {
    local f p
    if [ -d /proc ]; then
        for f in /proc/[0-9]*/environ; do
            p="${f#/proc/}"; p="${p%/environ}"
            [ "$p" != "$$" ] || continue
            grep -qzxF "HERDR_GRAPH_TEST_RUN=$TEST_STATE" "$f" 2>/dev/null && kill "$p" 2>/dev/null
        done
    else
        pkill -f "$TEST_STATE" 2>/dev/null
    fi
    rm -rf "$TEST_STATE"
}
trap suite_exit EXIT
# a signal (Ctrl-C, timeout's TERM, a closed terminal) exits through the EXIT trap too, so no loop
# of this run outlives it; engine.sh loop also ends once this run's scratch folder is gone
trap 'exit 130' INT
trap 'exit 143' TERM
trap 'exit 129' HUP
mkdir -p "$TEST_STATE/home" "$TEST_STATE/config" "$TEST_STATE/data" "$TEST_STATE/cache"
export HOME="$TEST_STATE/home" XDG_CONFIG_HOME="$TEST_STATE/config" XDG_DATA_HOME="$TEST_STATE/data" \
    XDG_CACHE_HOME="$TEST_STATE/cache" XDG_STATE_HOME="$TEST_STATE"
# no herdr of the user's is reachable, even when a stub folder is gone: each PATH folder that holds
# a herdr is replaced by a scratch folder with the same tools but no herdr
SUITE_PATH="" n=0
while IFS= read -r dir; do
    [ -n "$dir" ] || continue
    if [ "$dir" != "$FIX/stub-herdr" ] && [ -e "$dir/herdr" ]; then
        n=$((n + 1)); mkdir -p "$TEST_STATE/path-$n"
        for t in "$dir"/*; do [ "${t##*/}" = herdr ] || ln -s "$t" "$TEST_STATE/path-$n/${t##*/}"; done
        dir="$TEST_STATE/path-$n"
    fi
    SUITE_PATH="$SUITE_PATH${SUITE_PATH:+:}$dir"
done < <(printf '%s\n' "$PATH" | tr ':' '\n')
# close-on-merge is on by default; the sections written before it expect a merged lane to wait for
# its release and close: off here, on again in section-closeonmerge.sh
export HERDR_GRAPH_CLOSE_ON_MERGE=off
# prune is on by default too; only section-prune.sh tests it
export HERDR_GRAPH_PRUNE=off
# auto-ask is on by default too; the sections written before it expect a question to only wait: off
# here, on again in section-autoask.sh
export HERDR_GRAPH_AUTO_ASK=off
# a tick starts the timer loop when none runs (engine.sh loop_ensure_for_facts): a loop of its own
# would tick the sections' lanes behind their backs; section-ticklock.sh tests it
export HERDR_GRAPH_NO_LOOP_ENSURE=1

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
# start.sh runs preflight.sh: no real install from the suite, and socat counts as present
# (section-preflight.sh sets its own stubs)
export GRAPH_SOCAT=true GRAPH_BREW=/nonexistent/brew GRAPH_APT_GET=/nonexistent/apt-get GRAPH_SUDO=/nonexistent/sudo
# nor the lanes of the checkout it is started in: status.sh and others also read the current
# folder's repository
cd "$TEST_STATE" || exit 1

# shellcheck source=plugins/herdr-graph-engineering/tests/_lib.sh
source "$HERE/_lib.sh"
# shellcheck source=plugins/herdr-graph-engineering/tests/_ghcache.sh
source "$HERE/_ghcache.sh"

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
