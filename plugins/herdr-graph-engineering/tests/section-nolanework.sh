#!/usr/bin/env bash
# section-nolanework.sh -- sourced by run-tests.sh; do not run standalone.
# The orchestrator never runs tests, gates, builds or other long commands in a lane checkout: the
# rule is written where it decides (no hook enforces it: no PreToolUse hook runs for Bash).
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

echo "== no lane work in the orchestrator: the rule is written =="
NL_SKILL="$(cat "$PLUGIN/skills/orchestrate/SKILL.md")"
check "the orchestrate skill has the rule" "9. **You never run lane work yourself.**" "$NL_SKILL"
check "it names the test commands" "\`tests/run-tests.sh\`, \`npm test\`" "$NL_SKILL"
check "it delegates to the lane's agent or a new one" "or to a new agent (a temporary \`investigate\` lane)" "$NL_SKILL"
check "a missed section goes to the gate" "lane.sh set --key gate" "$NL_SKILL"
NL_RUN="$(cat "$PLUGIN/references/running.md")"
check "running.md: never check a failure yourself" "**Never check a failure yourself.**" "$NL_RUN"
check "running.md: a flaky failure is a gate retry" "A failure that looks flaky is a retry of the gate node" "$NL_RUN"
check "gate-policy.md: the orchestrator runs no gate" "The orchestrator never runs tests, gates, builds or package managers in a lane checkout." "$(cat "$PLUGIN/references/gate-policy.md")"
check "the AFK tier table: retry, never a manual run" "never run tests, gates, builds or package managers in a lane checkout yourself" "$(cat "$PLUGIN/skills/settings/SKILL.md")"
