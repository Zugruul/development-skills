#!/usr/bin/env bash
# section-watchdog.sh -- sourced by run-tests.sh; do not run standalone.
# A watchdog subshell (sleep, then stop the step) prints nothing when it is stopped. kill_tree stops
# the sleep before the subshell itself; on a loaded machine the subshell can still run between the
# two, and bash then reports its killed sleep ("Terminated") on the subshell's stderr, which is the
# caller's: a tick's output (engine.sh lane_tick) or a run_limit caller's (src/proc.sh).
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

echo "== watchdog: a stopped watchdog prints nothing =="
# the race made certain: this kill_tree stops the children, waits, then the process itself
wd_run() {
    (
        # shellcheck source=/dev/null
        . "$PLUGIN/scripts/src/proc.sh"
        # shellcheck disable=SC2329  # run_limit calls it
        kill_tree() {
            local c
            for c in $(pgrep -P "$1" 2>/dev/null); do kill "$c" 2>/dev/null; done
            sleep 0.5
            kill "$1" 2>/dev/null
            return 0
        }
        run_limit 5 true
    ) 2>&1
}
check_eq "run_limit: a watchdog stopped after its sleep prints nothing" "" "$(wd_run)"
# the same shape anywhere in the scripts: a watchdog subshell in the background keeps its stderr
# away from the caller (redirected, or a trap that ends it in silence)
wd_bad="$(grep -nE '\( *sleep [^)]*\) *&' "$PLUGIN"/scripts/*.sh "$PLUGIN"/scripts/src/*.sh | grep -vE '2>/dev/null *&|2>&1 *&' | grep -v 'trap ' || true)"
check_eq "every watchdog subshell keeps its stderr from the caller" "" "$wd_bad"
unset -f wd_run
