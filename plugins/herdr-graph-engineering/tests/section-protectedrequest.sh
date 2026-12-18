#!/usr/bin/env bash
# section-protectedrequest.sh -- sourced by run-tests.sh; do not run standalone.
# A protected request from the orchestrator (references/data-rules.md, "Protected requests"): the
# orchestrator, on a profile that may not read a marked source, asks for data with no lane of its own.
# data-rules.sh protected-request makes a protected lane for it (pattern protected, marked with the
# source's tags, the orchestrator's workspace), and raises the usual data request; the fetch agent on
# the allowed profile writes the anonymized result, and on the hand-off the lane's node is done with the
# inbox file as its ref, so the orchestrator reads only that. Invented data only.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }
echo "== data rules: protected requests from the orchestrator =="

R_TMP="$(cd "$(mktemp -d)" && pwd -P)"
R_REPO="$R_TMP/repo" R_HOME="$R_TMP/home" R_CFG="$R_TMP/home/.config" R_BIN="$R_TMP/bin" R_FIX="$R_TMP/fix"
git init -q -b main "$R_REPO" && git -C "$R_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
R_DIR="$R_REPO/.git/herdr-graph"
mkdir -p "$R_BIN" "$R_FIX" "$R_HOME/.claude-enterprise" "$R_CFG/herdr-graph"
for k in claude codex; do printf '#!/bin/sh\nexit 0\n' >"$R_BIN/$k"; chmod +x "$R_BIN/$k"; done
R_FILE="$R_CFG/herdr-graph/data-rules.yaml"
# re: a script of the plugin, as the engine's own write (no tick runs behind the test's back)
re() { local s="$1"; shift
    (cd "$R_REPO" && env -u HERDR_PANE_ID -u HERDR_GRAPH_LANE_AGENT -u HERDR_TAB_ID -u HERDR_WORKSPACE_ID -u HERDR_GRAPH_IN_TICK \
    -u CLAUDE_CONFIG_DIR -u HERDR_GRAPH_PROFILE -u HERDR_GRAPH_VERIFY_FILE HOME="$R_HOME" XDG_CONFIG_HOME="$R_CFG" XDG_STATE_HOME="$R_TMP/state" \
    PATH="$FIX/stub-herdr:$R_BIN:$PATH" HERDR_STUB_DIR="$R_TMP" HERDR_STUB_KINDS="claude, codex" GRAPH_GH=/nonexistent NO_COLOR=1 \
    HERDR_GRAPH_RESTORE_WAIT=1 HERDR_GRAPH_SESSION=dr-test HERDR_GRAPH_IN_TICK=1 bash "$PLUGIN/scripts/$s.sh" "$@"); }
rl() { yq -r "$2" "$R_DIR/$1.yaml"; }
printf '{}' >"$R_TMP/state.json"
r_confirm() {
    local h
    h="$(yq -o=json '.' "$R_FILE" | jq -S -c 'del(.confirmed)' | { if command -v sha256sum >/dev/null 2>&1; then sha256sum; else shasum -a 256; fi; } | cut -d' ' -f1)"
    H="sha256:$h" yq -i '.confirmed = {"at": "2026-12-08T09:12:44Z", "via": "terminal", "words": "test", "hash": strenv(H)}' "$R_FILE"
    chmod 600 "$R_FILE"
}
r_rules() { # protected: claude-enterprise may handle pii and baa; clickup is marked baa, ehr phi (no profile)
    cat >"$R_FILE" <<'EOF'
version: 1
answer: protected
orchestrator: blind
profiles:
  claude-default:
    kind: claude
    env: {}
    verify: {check: claude-auth, org_id: org-team}
    may_handle: []
  claude-enterprise:
    kind: claude
    env: {CLAUDE_CONFIG_DIR: "~/.claude-enterprise"}
    verify: {check: claude-auth, org_id: org-ent}
    may_handle: [pii, baa]
marks:
  sources:
    clickup: [baa]
    ehr: [phi]
EOF
    r_confirm
}
r_none() { printf 'version: 1\nanswer: none\norchestrator: blind\nmarks:\n  sources:\n    clickup: [baa]\n' >"$R_FILE"; r_confirm; }
r_rules
# rp: data-rules.sh in the fetch agent's session on profile P
rp() { local p="$1"; shift; (cd "$R_REPO" && env -u HERDR_PANE_ID HERDR_GRAPH_IN_TICK=1 HERDR_GRAPH_LANE_AGENT=1 HOME="$R_HOME" XDG_CONFIG_HOME="$R_CFG" XDG_STATE_HOME="$R_TMP/state" \
    PATH="$FIX/stub-herdr:$R_BIN:$PATH" HERDR_STUB_DIR="$R_TMP" GRAPH_GH=/nonexistent NO_COLOR=1 HERDR_GRAPH_SESSION=dr-test HERDR_GRAPH_PROFILE="$p" \
    bash "$PLUGIN/scripts/data-rules.sh" "$@"); }
printf '%s\n' '{"id":"86p001","title":"Export fails on the reports page","body":"The export returns 500.","status":"Doing","state":"open"}' >"$R_FIX/raw.jsonl"
plane() { find "$R_DIR" -maxdepth 1 -name 'protected-*.yaml' 2>/dev/null | sed 's|.*/||; s/\.yaml$//' | sort; }

echo "-- a request with no lane becomes a protected lane"
out="$(re data-rules protected-request --repo "$R_REPO" --source clickup --what "the open tasks of list 901: ids, status, a summary" --why "plan the next work" --workspace w-orch 2>&1)"; rc=$?
check_rc "request: exit 0" 0 "$rc"
check "request: a protected lane and its data request" "PROTECTED REQUEST protected-clickup-1 protected-clickup-1-dr1 asked" "$out"
check_eq "request: the lane runs the protected pattern" "protected" "$(rl protected-clickup-1 '.pattern')"
check_eq "request: the lane carries the source's tags" "baa" "$(rl protected-clickup-1 '.data.tags | join(",")')"
check_eq "request: its fetch runs in the orchestrator's workspace" "w-orch" "$(rl protected-clickup-1 '.workspace')"
check_eq "request: one data request, asked" "asked" "$(rl protected-clickup-1 '.data_requests[0].state')"
check_eq "request: on the lane's node" "request" "$(rl protected-clickup-1 '.data_requests[0].node')"
check_eq "request: the user decides it in NEEDS YOU" "data-request" "$(rl protected-clickup-1 '[.questions[] | select(.answer == null)][0].kind')"

echo "-- nothing protected to ask: no lane"
out="$(re data-rules protected-request --repo "$R_REPO" --source notes --what "the open notes" --why "a summary" --workspace w-orch 2>&1)"; rc=$?
check "unmarked: read it directly" "DATA DIRECT notes" "$out"
check_rc "unmarked: exit 0" 0 "$rc"
out="$(re data-rules protected-request --repo "$R_REPO" --source ehr --what "record counts" --why "a summary" --workspace w-orch 2>&1)"; rc=$?
check "no profile: nothing is asked" "NO PROFILE" "$out"
check_rc "no profile: exit 6" 6 "$rc"
out="$(re data-rules protected-request --repo "$R_REPO" --source clickup --what "the task of jane.roewen@example.org" --why "x" --workspace w-orch 2>&1)"; rc=$?
check "protected text: refused" "PROTECTED TEXT" "$out"
check_rc "protected text: exit 6" 6 "$rc"
check_absent "protected text: never the value" "jane.roewen" "$out"
check_eq "no lane for any of them" "protected-clickup-1" "$(plane | tr '\n' ' ' | sed 's/ $//')"
r_none
out="$(re data-rules protected-request --repo "$R_REPO" --source clickup --what "the open tasks" --why "x" --workspace w-orch 2>&1)"
check "rules none: read it directly" "DATA DIRECT clickup" "$out"
r_rules

echo "-- the hand-off finishes the lane's node with the inbox file"
re data-rules allow --repo "$R_REPO" --lane protected-clickup-1 --id protected-clickup-1-dr1 --words "yes" >/dev/null 2>&1
rp claude-enterprise fetch-write --repo "$R_REPO" --lane protected-clickup-1 --id protected-clickup-1-dr1 <"$R_FIX/raw.jsonl" >/dev/null 2>&1
IB="$R_DIR/inbox/protected-clickup-1-dr1.json"
out="$(re fetch handoff --repo "$R_REPO" --lane protected-clickup-1 --id protected-clickup-1-dr1 2>&1)"
check "handoff: checked" "HANDOFF protected-clickup-1-dr1" "$out"
check_eq "handoff: the node is done" "done" "$(rl protected-clickup-1 '.nodes.request.status')"
check_eq "handoff: it passed" "pass" "$(rl protected-clickup-1 '.nodes.request.result')"
check_eq "handoff: its ref is the inbox file" "$IB" "$(rl protected-clickup-1 '.nodes.request.ref')"

echo "-- a denied request fails the node, with nothing fetched"
re data-rules protected-request --repo "$R_REPO" --source clickup --what "the closed tasks of list 901: ids" --why "a report" --workspace w-orch >/dev/null 2>&1
re data-rules deny --repo "$R_REPO" --lane protected-clickup-2 --id protected-clickup-2-dr1 --words "no" >/dev/null 2>&1
re fetch deliver --repo "$R_REPO" --lane protected-clickup-2 >/dev/null 2>&1
check_eq "deny: the node is done" "done" "$(rl protected-clickup-2 '.nodes.request.status')"
check_eq "deny: it failed" "fail" "$(rl protected-clickup-2 '.nodes.request.result')"
check "deny: its ref says why" "denied by the user" "$(rl protected-clickup-2 '.nodes.request.ref')"

echo "-- the fetch agent's role: a vendor CLI read-only"
check "fetcher: a vendor CLI runs only its read commands, with its read-only flag" "read-only flag" "$(cat "$PLUGIN/roles/fetcher.md")"

rm -rf "${R_TMP:?}"
