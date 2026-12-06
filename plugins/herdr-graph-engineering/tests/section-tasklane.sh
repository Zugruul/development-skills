#!/usr/bin/env bash
# section-tasklane.sh -- sourced by run-tests.sh; do not run standalone.
# The task lane type: non-programming work to do or fix something (a setup, a configuration, an
# account, a file chore, a broken tool). A task-doer does it and reports what it did; a read-only
# task-checker checks the outcome (fail goes back to the doer, up to 2). No gate, no pull request:
# the report check makes it DONE, and it never closes by itself. The engine records each pass
# whose report exists, and handles the doer report's action items like an investigator's.
# shellcheck disable=SC2016  # the backticks are text in the docs
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

T_TMP="$(mktemp -d)"
T_REPO="$T_TMP/repo"
git init -q -b main "$T_REPO" && git -C "$T_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
tx() { local s="$1"; shift; (cd "$T_REPO" && env -u HERDR_PANE_ID -u HERDR_PLUGIN_ID PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$T_TMP" HERDR_ENV=1 NO_COLOR=1 XDG_CONFIG_HOME="$T_TMP/config" bash "$PLUGIN/scripts/$s.sh" "$@"); }
T_DIR="$T_REPO/.git/herdr-graph"

echo "== task lane: the pattern =="
T_PAT="$PLUGIN/patterns/task.yaml"
check "the task pattern ships" "yes" "$([ -f "$T_PAT" ] && echo yes || echo no)"
check "it is a valid pattern" "PATTERN OK" "$(XDG_CONFIG_HOME=/nonexistent bash "$PLUGIN/scripts/check-pattern.sh" "$T_PAT" 2>&1)"
T_PJ="$(yq -o=json '.' "$T_PAT" 2>/dev/null || echo '{}')"
check "the graph: a doer, then a read-only checker" "task:task-doer:read: check:task-checker:read:task" \
    "$(jq -r '[.nodes // {} | to_entries[] | "\(.key):\(.value.agent // "?"):\(.value.access // "?"):\(.value.needs // [] | join(","))"] | join(" ")' <<<"$T_PJ")"
check "a failed check goes back to the doer, up to 2" "task fail 2" "$(jq -r '.nodes.check.retry // {} | "\(.to) \(.on) \(.max)"' <<<"$T_PJ")"
check "no gate and no pull request: the report is the done check" '["report"]' "$(jq -c '.done // []' <<<"$T_PJ")"
check "its when names non-programming work" "not a code change" "$(jq -r '.when // ""' <<<"$T_PJ")"
for r in task-doer task-checker; do
    check "role $r ships" "yes" "$([ -f "$PLUGIN/roles/$r.md" ] && echo yes || echo no)"
done
check "the doer asks before an action that is hard to undo or reaches other people" "NEED DECISION:" "$(cat "$PLUGIN/roles/task-doer.md" 2>/dev/null)"
check "the doer writes action items the engine reads" "## Action items" "$(cat "$PLUGIN/roles/task-doer.md" 2>/dev/null)"
check "the checker changes nothing" "Change nothing" "$(cat "$PLUGIN/roles/task-checker.md" 2>/dev/null)"

echo "== task lane: the lane type question =="
lto="$(XDG_CONFIG_HOME="$T_TMP/config" bash "$PLUGIN/scripts/lane-types.sh" --recommend task --repo "$T_REPO" 2>&1)"
check "a recommended task is first" "task" "$(sed -n 1p <<<"$lto" | cut -f1)"
check "atomic is never offered with task" "0" "$(cut -f1 <<<"$lto" | grep -cx atomic)"
lto="$(XDG_CONFIG_HOME="$T_TMP/config" bash "$PLUGIN/scripts/lane-types.sh" --recommend solo --repo "$T_REPO" 2>&1)"
check "task comes after the changing patterns and design-report, before the reading ones" "preview design-report task investigate" \
    "$(cut -f1 <<<"$lto" | grep -xE 'preview|design-report|task|investigate' | tr '\n' ' ' | sed 's/ $//')"
check "it is labelled with its bare name" "$(printf 'task\ttask\tplugin')" "$(grep "^task	" <<<"$lto" | cut -f1-3)"

echo "== task lane: gate policy and preferred agents =="
gp="$(tx session setting gate-policy status 2>&1)"
check "the gate policy table lists task with no gate and no pull request" "  task        local: no gate             remote: no PR            (default)" "$gp"
check "the doer is in the impl group" "\"task-doer\": \"impl\"" "$(cat "$PLUGIN/scripts/src/prefs.sh")"
check "the checker is in the review group" "\"task-checker\": \"review\"" "$(cat "$PLUGIN/scripts/src/prefs.sh")"

echo "== task lane: the engine records each pass and ends DONE, never closed =="
jq -cn '{agents: {graph: {name: "graph", pane_id: "w1:p1", agent: "claude", agent_status: "working"},
    "claude-doer": {name: "claude-doer", pane_id: "w2:p1", agent: "claude", agent_status: "done", state_change_seq: 3, screen: "done"},
    "claude-chk": {name: "claude-chk", pane_id: "w3:p1", agent: "claude", agent_status: "done", state_change_seq: 3, screen: "done"}}}' >"$T_TMP/state.json"
tx session set --key pane --value w1:p1 >/dev/null
tx session set --key orchestrator --value graph >/dev/null
tclaim() { # lane node ref [result]: the node's hook claim of this run
    local run
    run="$(tx lane show --repo "$T_REPO" --lane "$1" --json | jq -r --arg n "$2" '.nodes[$n].run')"
    mkdir -p "$T_DIR/claims/$1"
    jq -cn --arg r "$run" --arg ref "$3" --arg res "${4:-pass}" '{kind: "result", result: $res, ref: $ref, name: "", line: "", source: "stop-hook", run: $r, at: "2026-12-01T00:00:00Z"}' >"$T_DIR/claims/$1/$2.json"
}
T_DONE="$T_TMP/task-report.md"
cat >"$T_DONE" <<'EOF'
# Renewed the expired TLS certificate

Done: the certificate is renewed and served.

## Action items
- [user] other | Rotate the old key in the password manager | only the user has access | -
EOF
T_CHK="$T_TMP/check-report.md"
printf '# Check\n\npass: the new certificate is served, valid until 2027-03-06.\n' >"$T_CHK"
tx session autoclose on >/dev/null
tx lane new --repo "$T_REPO" --lane cert --pattern task --idea "renew the expired TLS certificate" --owner graph >/dev/null
tx lane node --repo "$T_REPO" --lane cert --node task --status running --goal "renew it" --agent claude-doer --output "$T_DONE" >/dev/null
tclaim cert task "$T_DONE"
out="$(tx engine tick --repo "$T_REPO" --no-gh 2>&1)"
check "the engine records the doer's pass with its report" "DID cert recorded task pass $T_DONE" "$out"
tx lane node --repo "$T_REPO" --lane cert --node check --status running --goal "check it" --agent claude-chk --output "$T_CHK" >/dev/null
tclaim cert check "$T_CHK"
out="$(tx engine tick --repo "$T_REPO" --no-gh 2>&1)"
check "the engine records the checker's pass with its report" "DID cert recorded check pass $T_CHK" "$out"
lj="$(tx lane show --repo "$T_REPO" --lane cert --json)"
check "the lane is DONE" "done" "$(jq -r .state <<<"$lj")"
check "not closed under auto-close: the lane file stays" "yes" "$([ -f "$T_DIR/cert.yaml" ] && echo yes)"
check_absent "no close ran" "under auto-close" "$out"
needs="$(tx session show --json | jq -c '[.needs[] | select(.lane == "cert")]')"
check "the doer report's user action item is one NEEDS YOU entry" "1 action item from lane cert" "$(jq -r '.[0].title // ""' <<<"$needs")"
check "with the doer report as its ref" "$T_DONE" "$(jq -r '.[0].ref // ""' <<<"$needs")"

echo "== task lane: the docs =="
rt="$(cat "$PLUGIN/references/router.md")"
check "the router picks task for non-programming work" "| \`task\` |" "$rt"
check "the router gives task a branch of its own" "\`task\`: branch \`task/<lane>\`" "$rt"
check "the router never offers atomic for task" "Nor for \`monitor\`, \`design-report\` or \`task\`." "$rt"
check "the lane types page lists task" "| \`task\` |" "$(cat "$PLUGIN/docs/lane-types.md")"
check "the README names the task lane" "\`task\` pattern" "$(cat "$PLUGIN/README.md")"
check "the gate policy reference lists task with no gate" "| \`investigate\`, \`plan\`, \`review\`, \`adopt\`, \`task\` |" "$(cat "$PLUGIN/references/gate-policy.md")"

rm -rf "${T_TMP:?}"
