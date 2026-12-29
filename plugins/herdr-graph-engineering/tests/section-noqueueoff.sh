#!/usr/bin/env bash
# section-noqueueoff.sh -- sourced by run-tests.sh; do not run standalone.
# With AFK off the engine queues nothing for the user: each question is a DO ... decide line or is done (_noqueue.sh).
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

# shellcheck source=plugins/herdr-graph-engineering/tests/_noqueue.sh
. "$HERE/_noqueue.sh"

necases off
ne_end
