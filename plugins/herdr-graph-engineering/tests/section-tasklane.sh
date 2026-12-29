#!/usr/bin/env bash
# section-tasklane.sh -- sourced by run-tests.sh; do not run standalone.
# The task lane type: non-programming work to do or fix something (a setup, a configuration, a model
# download, a broken tool). Its graph is written by its survey (section-taskgraph.sh); this section
# checks the lane type question, the gate policy, the preferred agents, a whole lane to DONE (never
# closed by itself; the task-reporter report's action items under NEEDS YOU) and the docs.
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
check "no gate and no pull request: the report is the done check" '["report"]' "$(jq -c '.done // []' <<<"$T_PJ")"
check "its when names non-programming work" "not a code change" "$(jq -r '.when // ""' <<<"$T_PJ")"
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
check "the step agent is in the impl group" "\"step-agent\": \"impl\"" "$(cat "$PLUGIN/scripts/src/prefs.sh")"
check "the checker is in the review group" "\"task-checker\": \"review\"" "$(cat "$PLUGIN/scripts/src/prefs.sh")"

echo "== task lane: a whole lane to DONE, never closed =="
jq -cn '{agents: {graph: {name: "graph", pane_id: "w1:p1", agent: "claude", agent_status: "working"},
    "claude-sv": {name: "claude-sv", pane_id: "w2:p1", agent: "claude", agent_status: "done", state_change_seq: 3, screen: "done"},
    "claude-chk": {name: "claude-chk", pane_id: "w3:p1", agent: "claude", agent_status: "done", state_change_seq: 3, screen: "done"},
    "claude-rep": {name: "claude-rep", pane_id: "w4:p1", agent: "claude", agent_status: "done", state_change_seq: 3, screen: "done"}}}' >"$T_TMP/state.json"
tx session set --key pane --value w1:p1 >/dev/null
tx session set --key orchestrator --value graph >/dev/null
tclaim() { # lane node ref [result]: the node's hook claim of this run
    local run
    run="$(tx lane show --repo "$T_REPO" --lane "$1" --json | jq -r --arg n "$2" '.nodes[$n].run')"
    mkdir -p "$T_DIR/claims/$1"
    jq -cn --arg r "$run" --arg ref "$3" --arg res "${4:-pass}" '{kind: "result", result: $res, ref: $ref, name: "", line: "", source: "stop-hook", run: $r, at: "2026-12-01T00:00:00Z"}' >"$T_DIR/claims/$1/$2.json"
}
T_WORK="$T_TMP/work" && mkdir -p "$T_WORK" && printf 'new cert' >"$T_WORK/cert.pem"
T_SV="$T_TMP/survey.md" T_CHK="$T_TMP/check.md" T_REP="$T_TMP/report.md"
printf '# Survey\n\nThe certificate expired.\n' >"$T_SV"
printf 'nodes:\n  renewed:\n    run: wait\n    until: { file: cert.pem }\n' >"$T_SV.graph.yaml"
printf 'check: pass\n\nThe new certificate is served.\n' >"$T_CHK"
cat >"$T_REP" <<'EOF'
# Renewed the expired TLS certificate

Changed: cert.pem. Undo: restore cert.pem.bak.

## Action items
- [user:access] other | Rotate the old key in the password manager | only the user has access | -
EOF
tx session autoclose on >/dev/null
tx lane new --repo "$T_REPO" --lane cert --pattern task --idea "renew the expired TLS certificate" --input "target=$T_WORK" --owner graph >/dev/null
tx lane node --repo "$T_REPO" --lane cert --node survey --status running --goal "survey" --agent claude-sv --output "$T_SV" >/dev/null
tclaim cert survey "$T_SV"
tx engine tick --repo "$T_REPO" --no-gh >/dev/null 2>&1
lj="$(tx lane show --repo "$T_REPO" --lane cert --json)"
check "the survey's pass is recorded and its graph put in" "done renewed" "$(jq -r '"\(.nodes.survey.status) \(.graph | keys_unsorted | map(select(. == "renewed")) | join(""))"' <<<"$lj")"
tx lane node --repo "$T_REPO" --lane cert --node approve --status "done" --result pass >/dev/null 2>&1
tx engine tick --repo "$T_REPO" --no-gh >/dev/null 2>&1
tx engine tick --repo "$T_REPO" --no-gh >/dev/null 2>&1
check "after the approval the written step runs and is done" "done pass" "$(tx lane show --repo "$T_REPO" --lane cert --json | jq -r '.nodes.renewed | "\(.status) \(.result)"')"
tx lane node --repo "$T_REPO" --lane cert --node verify --status running --goal "check it" --agent claude-chk --output "$T_CHK" >/dev/null
tclaim cert verify "$T_CHK"
tx engine tick --repo "$T_REPO" --no-gh >/dev/null 2>&1
check "the engine records the checker's pass with its report" "done pass" "$(tx lane show --repo "$T_REPO" --lane cert --json | jq -r '.nodes.verify | "\(.status) \(.result)"')"
tx lane node --repo "$T_REPO" --lane cert --node report --status running --goal "report" --agent claude-rep --output "$T_REP" >/dev/null
tclaim cert report "$T_REP"
out="$(tx engine tick --repo "$T_REPO" --no-gh 2>&1)"
lj="$(tx lane show --repo "$T_REPO" --lane cert --json)"
check "the lane is DONE" "done" "$(jq -r .state <<<"$lj")"
check "not closed under auto-close: the lane file stays" "yes" "$([ -f "$T_DIR/cert.yaml" ] && echo yes)"
check_absent "no close ran" "under auto-close" "$out"
needs="$(tx session show --json | jq -c '[.needs[] | select(.lane == "cert")]')"
check "the report's user action item is one NEEDS YOU entry" "1 action item from lane cert" "$(jq -r '.[0].title // ""' <<<"$needs")"
check "with the task report as its ref" "$T_REP" "$(jq -r '.[0].ref // ""' <<<"$needs")"

echo "== task lane: the docs =="
rt="$(cat "$PLUGIN/references/router.md")"
check "the router picks task for non-programming work" "| \`task\` |" "$rt"
check "the router gives task a branch of its own" "\`task\`: branch \`task/<lane>\`" "$rt"
check "the router never offers atomic for task" "Nor for \`monitor\`, \`design-report\` or \`task\`." "$rt"
check "the lane types page lists task" "| \`task\` |" "$(cat "$PLUGIN/docs/lane-types.md")"
check "the README names the task lane" "\`task\` pattern" "$(cat "$PLUGIN/README.md")"
check "the gate policy reference lists task with no gate" "| \`investigate\`, \`plan\`, \`review\`, \`adopt\`, \`task\` |" "$(cat "$PLUGIN/references/gate-policy.md")"

rm -rf "${T_TMP:?}"
