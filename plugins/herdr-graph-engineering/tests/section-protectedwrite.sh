#!/usr/bin/env bash
# section-protectedwrite.sh -- sourced by run-tests.sh; do not run standalone.
# Protected writes (references/data-rules.md, "Protected writes"): the orchestrator asks for one write
# to a marked source (a status change, a label, a comment from a template) through a protected lane.
# Each action kind must be on the source's allow-list in the confirmed rules (actions.<source>), which
# only the user's typed line in a terminal adds (allow-action is weakening). Every write is its own
# NEEDS YOU question: a standing fetch rule never skips it. A comment comes only from a template of the
# user's, with variables that hold ids and links only. Invented data only.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }
echo "== data rules: protected writes from the orchestrator =="

W_TMP="$(cd "$(mktemp -d)" && pwd -P)"
W_REPO="$W_TMP/repo" W_HOME="$W_TMP/home" W_CFG="$W_TMP/home/.config" W_BIN="$W_TMP/bin"
git init -q -b main "$W_REPO" && git -C "$W_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
W_DIR="$W_REPO/.git/herdr-graph"
mkdir -p "$W_BIN" "$W_HOME/.claude-enterprise" "$W_CFG/herdr-graph/action-templates"
for k in claude codex; do printf '#!/bin/sh\nexit 0\n' >"$W_BIN/$k"; chmod +x "$W_BIN/$k"; done
W_FILE="$W_CFG/herdr-graph/data-rules.yaml"
printf '{}' >"$W_TMP/state.json"
we() { local s="$1"; shift
    (cd "$W_REPO" && env -u HERDR_PANE_ID -u HERDR_GRAPH_LANE_AGENT -u HERDR_TAB_ID -u HERDR_WORKSPACE_ID -u HERDR_GRAPH_IN_TICK \
    -u CLAUDE_CONFIG_DIR -u HERDR_GRAPH_PROFILE -u HERDR_GRAPH_VERIFY_FILE HOME="$W_HOME" XDG_CONFIG_HOME="$W_CFG" XDG_STATE_HOME="$W_TMP/state" \
    PATH="$FIX/stub-herdr:$W_BIN:$PATH" HERDR_STUB_DIR="$W_TMP" HERDR_STUB_KINDS="claude, codex" GRAPH_GH=/nonexistent NO_COLOR=1 \
    HERDR_GRAPH_SESSION=dw-test HERDR_GRAPH_IN_TICK=1 bash "$PLUGIN/scripts/$s.sh" "$@" </dev/null); }
wl() { yq -r "$2" "$W_DIR/$1.yaml"; }
w_confirm() {
    local h
    h="$(yq -o=json '.' "$W_FILE" | jq -S -c 'del(.confirmed)' | { if command -v sha256sum >/dev/null 2>&1; then sha256sum; else shasum -a 256; fi; } | cut -d' ' -f1)"
    H="sha256:$h" yq -i '.confirmed = {"at": "2026-12-08T09:12:44Z", "via": "terminal", "words": "test", "hash": strenv(H)}' "$W_FILE"
    chmod 600 "$W_FILE"
}
cat >"$W_FILE" <<'EOF'
version: 1
answer: protected
orchestrator: blind
profiles:
  claude-enterprise:
    kind: claude
    env: {CLAUDE_CONFIG_DIR: "~/.claude-enterprise"}
    verify: {check: claude-auth, org_id: org-ent}
    may_handle: [phi, pii, baa]
marks:
  sources:
    clickup: [baa]
    tracker: [baa]
actions:
  clickup: [status, comment]
fetch_allow:
  protected-clickup-1:
    clickup: {words: "always", at: "2026-12-08T09:12:44Z"}
EOF
w_confirm
printf 'Work on this task is in pull request {pr}, lane {lane}.\n' >"$W_CFG/herdr-graph/action-templates/pr-link.md"

echo "-- a write that is on the allow-list asks the user, every time"
out="$(we data-rules protected-request --repo "$W_REPO" --source clickup --action status --item 86w001 --value "IN REVIEW" --why "its pull request is open" --workspace w-orch 2>&1)"; rc=$?
check_rc "write: exit 0" 0 "$rc"
check "write: a protected lane and its request, asked" "PROTECTED REQUEST protected-clickup-1 protected-clickup-1-dr1 asked" "$out"
check_eq "write: the request records the action" "status 86w001 IN REVIEW" "$(wl protected-clickup-1 '.data_requests[0].action | "\(.kind) \(.item) \(.value)"')"
check "write: the question says it writes upstream" "WRITE to clickup" "$(wl protected-clickup-1 '[.questions[] | select(.answer == null)][0].text')"
check_eq "write: a standing fetch rule does not skip a write" "asked" "$(wl protected-clickup-1 '.data_requests[0].state')"

echo "-- a write that is not on the allow-list is refused, no lane"
out="$(we data-rules protected-request --repo "$W_REPO" --source clickup --action label --item 86w001 --value "agent" --why "x" --workspace w-orch 2>&1)"; rc=$?
check "not allowed: refused" "ACTION NOT ALLOWED label on clickup" "$out"
check_rc "not allowed: exit 6" 6 "$rc"
out="$(we data-rules protected-request --repo "$W_REPO" --source tracker --action status --item t1 --value "Done" --why "x" --workspace w-orch 2>&1)"; rc=$?
check "no actions for the source: refused" "ACTION NOT ALLOWED status on tracker" "$out"
out="$(we data-rules protected-request --repo "$W_REPO" --source clickup --action delete --item 86w001 --value x --why "x" --workspace w-orch 2>&1)"; rc=$?
check "an action kind that does not exist: usage" "status, label or comment" "$out"
check_rc "an action kind that does not exist: exit 2" 2 "$rc"

echo "-- a comment only from a template, with ids and links"
out="$(we data-rules protected-request --repo "$W_REPO" --source clickup --action comment --item 86w001 --value "free text here" --why "x" --workspace w-orch 2>&1)"; rc=$?
check "comment: free text is refused" "a comment comes only from a template" "$out"
check_rc "comment: exit 2" 2 "$rc"
out="$(we data-rules protected-request --repo "$W_REPO" --source clickup --action comment --item 86w001 --value template:nope --why "x" --workspace w-orch 2>&1)"; rc=$?
check "comment: an unknown template is refused" "NO TEMPLATE nope" "$out"
out="$(we data-rules protected-request --repo "$W_REPO" --source clickup --action comment --item 86w001 --value template:pr-link --var pr=https://github.com/acme/app/pull/7 --var "lane=call jane@example.org" --why "x" --workspace w-orch 2>&1)"; rc=$?
check "comment: a variable with a protected value is refused" "PROTECTED TEXT" "$out"
check_absent "comment: never the value" "jane@example.org" "$out"
out="$(we data-rules protected-request --repo "$W_REPO" --source clickup --action comment --item 86w001 --value template:pr-link --var pr=https://github.com/acme/app/pull/7 --var lane=fix-export --why "link the work" --workspace w-orch 2>&1)"
check "comment: from the template, asked" "PROTECTED REQUEST protected-clickup-2 protected-clickup-2-dr1 asked" "$out"
check_eq "comment: the text is the filled template" "Work on this task is in pull request https://github.com/acme/app/pull/7, lane fix-export." "$(wl protected-clickup-2 '.data_requests[0].action.value')"

echo "-- the allow-list is the user's typed line, never a chat's words"
out="$(we data-rules allow-action --source clickup --action label --words "yes add it" 2>&1)"; rc=$?
check "allow-action: weakening from a chat is refused" "WEAKENING" "$out"
check_rc "allow-action: exit 6" 6 "$rc"
check_eq "allow-action: nothing is saved" "status,comment" "$(yq -r '.actions.clickup | join(",")' "$W_FILE")"

echo "-- the outcome of a write passes the sanitizer: ids, the action and the statuses only"
out="$(printf '%s\n' '{"id":"86w001","action":"status","ok":true,"before":"Doing","after":"In review","body":"Call jane@example.org"}' | env XDG_CONFIG_HOME="$W_CFG" HOME="$W_HOME" bash "$PLUGIN/scripts/data-rules.sh" sanitize --source clickup 2>&1)"
check "outcome: the action and ok stay" '"action":"status","ok":true' "$(jq -c '{action, ok}' <<<"$out" 2>/dev/null)"
check "outcome: the statuses before and after stay" '"before":"Doing","after":"In review"' "$(jq -c '{before, after}' <<<"$out" 2>/dev/null)"
check_absent "outcome: free text is still scrubbed" "jane@example.org" "$out"

echo "-- a lifecycle's writes: allowed once in a terminal, only while the lifecycle file writes the same"
mkdir -p "$W_CFG/herdr-graph/lifecycles" "$W_DIR/ingest/clickup/team/consumed"
cat >"$W_CFG/herdr-graph/lifecycles/work.yaml" <<'EOF'
name: work
tracker: clickup
stages:
  - {id: started, on: lane-started, status: Doing, by: plugin}
  - {id: review, on: review-started, status: In review, by: plugin}
EOF
we lane new --repo "$W_REPO" --lane fix-export --pattern solo --idea "fix the export" --gate true --owner graph >/dev/null
printf '{"lane":"fix-export","id":"86w001"}' >"$W_DIR/ingest/clickup/team/consumed/86w001.json"
out="$(we data-rules allow-lifecycle --source clickup --lifecycle work --words "yes let it write" 2>&1)"; rc=$?
check "allow-lifecycle: weakening from a chat is refused" "WEAKENING" "$out"
check_rc "allow-lifecycle: exit 6" 6 "$rc"
W_SHA="$(we lifecycle writes work --source clickup --sha)"
W_SHA="$W_SHA" yq -i '.lifecycle_writes.clickup.work = {"sha": strenv(W_SHA), "at": "2026-12-08T09:12:44Z"}' "$W_FILE"
w_confirm
out="$(we data-rules protected-request --repo "$W_REPO" --source clickup --lifecycle work --lane fix-export --action status --item 86w001 --value "In review" --why "lifecycle work: review" --workspace w-orch 2>&1)"
check "lifecycle write: allowed by the lifecycle rule, no question" "allowed by the lifecycle rule" "$out"
W_PL="$(sed -n 's/^PROTECTED REQUEST \([^ ]*\) .*/\1/p' <<<"$out")"
check_eq "lifecycle write: the request is allowed" "allowed lifecycle work" "$(wl "$W_PL" '.data_requests[0] | "\(.state) \(.by)"')"
out="$(we data-rules protected-request --repo "$W_REPO" --source clickup --lifecycle work --lane fix-export --action status --item 86w001 --value "Shipped" --why "x" --workspace w-orch 2>&1)"
check "lifecycle write: a value the lifecycle does not write is asked" "asked" "$out"
out="$(we data-rules protected-request --repo "$W_REPO" --source clickup --lifecycle work --lane fix-export --action status --item 86w999 --value "Doing" --why "x" --workspace w-orch 2>&1)"; rc=$?
check "lifecycle write: a task the lane does not work on is refused" "NOT LINKED 86w999" "$out"
check_rc "lifecycle write: exit 6" 6 "$rc"
yq -i '.stages += [{"id": "shipped", "on": "deployed", "status": "Shipped", "by": "me"}]' "$W_CFG/herdr-graph/lifecycles/work.yaml"
out="$(we data-rules protected-request --repo "$W_REPO" --source clickup --lifecycle work --lane fix-export --action status --item 86w001 --value "Doing" --why "x" --workspace w-orch 2>&1)"
check "lifecycle write: a changed lifecycle file asks again" "asked" "$out"

rm -rf "${W_TMP:?}"
