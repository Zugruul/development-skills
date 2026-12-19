#!/usr/bin/env bash
# section-panel-ci.sh -- sourced by run-tests.sh; do not run standalone.
# ci.yml runs the Node tests of the herdr-graph-engineering panel: one job with the type check and the
# whole suite, where a failed test fails the job.
echo "== panel tests in ci =="
P_JOB="$(yq -o=json '.jobs["panel-tests"]' "$REPO/.github/workflows/ci.yml")"
check "the job runs on ubuntu-latest" "ubuntu-latest" "$(jq -r '."runs-on"' <<<"$P_JOB")"
check "in the panel folder" "plugins/herdr-graph-engineering/panel" "$(jq -r '.defaults.run."working-directory"' <<<"$P_JOB")"
check "it installs, checks the types, then runs the whole suite" "npm ci,npm run typecheck,npm test" "$(jq -r '[.steps[]?.run // empty] | join(",")' <<<"$P_JOB")"
check "nothing skips the job or hides a failure" "[]" "$(jq -c '[.. | objects | select(has("continue-on-error") or has("if"))]' <<<"$P_JOB")"
unset P_JOB
