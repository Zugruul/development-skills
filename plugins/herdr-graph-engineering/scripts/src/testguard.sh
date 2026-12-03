#!/usr/bin/env bash
# src/testguard.sh -- sourced by src/common.sh, src/herdr.sh and src/coalesce.sh; not run by itself.
# A script that runs under the test suite (HERDR_GRAPH_TEST_RUN, set by tests/run-tests.sh) refuses
# the user's real state folder: tests/run-tests.sh records it in HERDR_GRAPH_TEST_REAL_STATE before
# it points HOME and XDG_STATE_HOME at a scratch folder, so a test that loses its scratch state
# (env -u XDG_STATE_HOME, a HOME put back) stops here and never writes a lane, a need or a steer
# into the real ~/.local/state/herdr-graph (Item 5). Outside the suite it does nothing.
if [ -n "${HERDR_GRAPH_TEST_RUN:-}" ] && [ -n "${HERDR_GRAPH_TEST_REAL_STATE:-}" ] &&
    [ "${XDG_STATE_HOME:-$HOME/.local/state}/herdr-graph" = "$HERDR_GRAPH_TEST_REAL_STATE" ]; then
    printf 'TEST GUARD: %s runs under the test suite against the real state folder %s; set XDG_STATE_HOME to a scratch folder\n' "${0##*/}" "$HERDR_GRAPH_TEST_REAL_STATE" >&2
    exit 97
fi
