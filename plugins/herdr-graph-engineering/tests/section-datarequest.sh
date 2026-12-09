#!/usr/bin/env bash
# section-datarequest.sh -- sourced by run-tests.sh; do not run standalone.
# Data requests (references/data-rules.md, "Data requests"): a lane whose profile may not read a marked
# source asks for the data (NEED DATA, data-rules.sh request). The request is one NEEDS YOU item of kind
# data-request that only the user decides (never AFK). On allow, a fetcher agent on an allowed profile
# fetches, anonymizes (data-rules.sh fetch-write) and the orchestrator hands the inbox file over
# (fetch.sh handoff). With the rules none no request is needed. Invented data only.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }
echo "== data rules: data requests and the fetch agent =="

R_TMP="$(cd "$(mktemp -d)" && pwd -P)"
R_REPO="$R_TMP/repo" R_HOME="$R_TMP/home" R_CFG="$R_TMP/home/.config" R_BIN="$R_TMP/bin" R_FIX="$R_TMP/fix"
git init -q -b main "$R_REPO" && git -C "$R_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
R_DIR="$R_REPO/.git/herdr-graph"
mkdir -p "$R_BIN" "$R_FIX" "$R_HOME/.claude-enterprise" "$R_CFG/herdr-graph"
for k in claude codex; do printf '#!/bin/sh\nexit 0\n' >"$R_BIN/$k"; chmod +x "$R_BIN/$k"; done
R_FILE="$R_CFG/herdr-graph/data-rules.yaml"
re() { local s="$1"; shift; (cd "$R_REPO" && env -u HERDR_PANE_ID -u HERDR_TAB_ID -u HERDR_WORKSPACE_ID -u HERDR_GRAPH_IN_TICK \
    -u CLAUDE_CONFIG_DIR -u HERDR_GRAPH_PROFILE -u HERDR_GRAPH_VERIFY_FILE HOME="$R_HOME" XDG_CONFIG_HOME="$R_CFG" XDG_STATE_HOME="$R_TMP/state" \
    PATH="$FIX/stub-herdr:$R_BIN:$PATH" HERDR_STUB_DIR="$R_TMP" HERDR_STUB_KINDS="claude, codex" GRAPH_GH=/nonexistent NO_COLOR=1 \
    HERDR_GRAPH_RESTORE_WAIT=1 HERDR_GRAPH_SESSION=dr-test bash "$PLUGIN/scripts/$s.sh" "$@"); }
rl() { yq -r "$2" "$R_DIR/$1.yaml"; }
# rq: lane.sh as the engine's own write (no tick starts a node behind the test's back)
rq() { (cd "$R_REPO" && env HOME="$R_HOME" XDG_CONFIG_HOME="$R_CFG" XDG_STATE_HOME="$R_TMP/state" PATH="$FIX/stub-herdr:$R_BIN:$PATH" HERDR_STUB_DIR="$R_TMP" HERDR_GRAPH_IN_TICK=1 HERDR_GRAPH_SESSION=dr-test bash "$PLUGIN/scripts/lane.sh" "$@"); }
rst() { printf '%s' "$1" >"$R_TMP/state.json"; : >"$R_TMP/calls.log"; }
rst '{}'
r_confirm() {
    local h
    h="$(yq -o=json '.' "$R_FILE" | jq -S -c 'del(.confirmed)' | { if command -v sha256sum >/dev/null 2>&1; then sha256sum; else shasum -a 256; fi; } | cut -d' ' -f1)"
    H="sha256:$h" yq -i '.confirmed = {"at": "2026-12-08T09:12:44Z", "via": "terminal", "words": "test", "hash": strenv(H)}' "$R_FILE"
    chmod 600 "$R_FILE"
}
r_rules() { # protected: claude-enterprise may handle pii and baa, claude-default nothing; clickup is marked baa, sentry pii, ehr phi (no profile)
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
  vendors:
    sentry:
      tags: [pii]
      match: {hosts: [sentry.io], mcp: [sentry], commands: [sentry-cli]}
EOF
    r_confirm
}
r_none() { printf 'version: 1\nanswer: none\norchestrator: blind\nmarks:\n  sources:\n    clickup: [baa]\n' >"$R_FILE"; r_confirm; }
r_rules
rlane() { # lane: a lane whose node impl runs with agent claude-<lane>-impl (pane w-<lane>:p12), on claude-default
    re lane new --repo "$R_REPO" --lane "$1" --pattern solo --idea "build the $1 thing" --gate true --branch "feat/$1" >/dev/null 2>&1
    rq own --repo "$R_REPO" --lane "$1" --kind worktree --id x --workspace "w-$1" --path "$R_REPO" >/dev/null
    local e
    e="$(rq own --repo "$R_REPO" --lane "$1" --kind agent --intent --id "claude-$1-impl" | awk '/^ENTRY/ {print $2}')"
    rq own --repo "$R_REPO" --lane "$1" --kind agent --entry "$e" --id "claude-$1-impl" --pane "w-$1:p12" --profile claude-default >/dev/null
    rq node --repo "$R_REPO" --lane "$1" --node impl --status running --agent "claude-$1-impl" --tab "w-$1:t2" --kind claude --goal "build it" >/dev/null
}
needs_q() { rl "$1" "[(.questions // [])[] | select(.kind == \"data-request\" and .answer == null)] | length"; }

echo "-- request: a lane on a profile without the tags asks for a marked source"
rlane a1
out="$(re data-rules request --repo "$R_REPO" --lane a1 --node impl --source clickup --what "task 86c1x2: status, labels, custom field ids" --why "the intake bug needs the field ids" 2>&1)"; rc=$?
check_rc "request: exit 0" 0 "$rc"
check "request: it is asked, with its id" "DATA REQUEST a1-dr1 asked" "$out"
check_eq "request: one NEEDS YOU item of kind data-request" "1" "$(needs_q a1)"
q="$(rl a1 '.questions[] | select(.kind == "data-request") | tojson')"
check "request: the item names the source" "clickup" "$(jq -r .text <<<"$q")"
check "request: the item names what" "task 86c1x2" "$(jq -r .text <<<"$q")"
check "request: the item names why" "the intake bug needs the field ids" "$(jq -r .text <<<"$q")"
check "request: the item names the profile that would fetch" "claude-enterprise" "$(jq -r .text <<<"$q")"
check "request: the item names the anonymizer rules" "allow-list" "$(jq -r .text <<<"$q")"
check_eq "request: the options" '["Allow once (Recommended)","Deny"]' "$(jq -c .options <<<"$q")"
check_eq "request: the question's source is the request id" "a1-dr1" "$(jq -r .source <<<"$q")"
check_eq "request: the lane records the request" "asked" "$(rl a1 '.data_requests[] | select(.id == "a1-dr1") | .state')"
check_eq "request: with the source's tags" "baa" "$(rl a1 '.data_requests[] | select(.id == "a1-dr1") | .tags | join(",")')"
check "request: one history line" "data request a1-dr1" "$(rl a1 '.history | join("\n")')"
check "request: one decide.sh record, ids only" "a1-dr1" "$(re decide list 2>&1)"
check_absent "request: no fetcher starts before an allow" "agent start" "$(cat "$R_TMP/calls.log")"
out="$(re data-rules request --repo "$R_REPO" --lane a1 --node impl --source clickup --what "task 86c1x2: status, labels, custom field ids" --why "the intake bug needs the field ids" 2>&1)"
check "request: the same request again is the same one" "a1-dr1" "$out"
check_eq "request: still one item" "1" "$(needs_q a1)"

echo "-- request: the NEED DATA line"
rlane a2
out="$(re data-rules request --repo "$R_REPO" --lane a2 --node impl --line "NEED DATA: sentry | issue 4410 events: count, release | the crash rate per release" 2>&1)"; rc=$?
check_rc "line: exit 0" 0 "$rc"
check "line: asked" "DATA REQUEST a2-dr1 asked" "$out"
check_eq "line: the vendor's tags" "pii" "$(rl a2 '.data_requests[0].tags | join(",")')"
check_eq "line: what" "issue 4410 events: count, release" "$(rl a2 '.data_requests[0].what')"
out="$(re data-rules request --repo "$R_REPO" --lane a2 --node impl --line "NEED DATA: sentry and more" 2>&1)"; rc=$?
check_rc "line: a line without three parts is a usage error" 2 "$rc"

echo "-- request: a request whose text holds a protected value is refused"
rlane a3
out="$(re data-rules request --repo "$R_REPO" --lane a3 --node impl --source clickup --what "the task of Mrs. Jane Roewen, jane.roewen@example.org" --why "to fix it" 2>&1)"; rc=$?
check_rc "protected text: exit 6" 6 "$rc"
check "protected text: refused" "PROTECTED TEXT" "$out"
check_absent "protected text: the value is not echoed" "Roewen" "$out"
check_eq "protected text: no NEEDS YOU item" "0" "$(needs_q a3)"
check_absent "protected text: no file of the lane folder holds the value" "Roewen" "$(grep -rIl -F Roewen "$R_DIR" 2>/dev/null)"
check_eq "protected text: the refusal is recorded, ids only" "refused" "$(rl a3 '.data_requests[0].state')"
out="$(re data-rules request --repo "$R_REPO" --lane a3 --node impl --source 'clickup Jane' --what x --why y 2>&1)"; rc=$?
check_rc "a source that is no name is a usage error" 2 "$rc"

echo "-- request: a source with no mark is read directly"
out="$(re data-rules request --repo "$R_REPO" --lane a3 --node impl --source github --what "issue 12" --why "context" 2>&1)"; rc=$?
check_rc "no mark: exit 0" 0 "$rc"
check "no mark: read it directly" "DATA DIRECT" "$out"
check_eq "no mark: no item" "0" "$(needs_q a3)"

echo "-- request: rules none"
r_none
rlane n1
out="$(re data-rules request --repo "$R_REPO" --lane n1 --node impl --source clickup --what "task 86c1x2" --why "context" 2>&1)"; rc=$?
check_rc "none: exit 0" 0 "$rc"
check "none: the direct-read answer" "rules none: read the source directly" "$out"
check_eq "none: no NEEDS YOU item" "0" "$(needs_q n1)"
check_eq "none: the request is recorded as direct" "direct" "$(rl n1 '.data_requests[0].state')"
rm -f "$R_FILE"
out="$(re data-rules request --repo "$R_REPO" --lane n1 --node impl --source clickup --what "task 1" --why "context" 2>&1)"; rc=$?
check_rc "missing rules: exit 3" 3 "$rc"
check "missing rules: set them first" "Set the data rules" "$out"
r_rules

echo "-- the question: only data-rules.sh answers it, never AFK"
out="$(rq answer --repo "$R_REPO" --lane a1 --id "$(jq -r .id <<<"$q")" --text "Allow once" 2>&1)"; rc=$?
check_rc "answer: lane.sh answer is refused" 6 "$rc"
check "answer: it says how to decide" "data-rules.sh allow" "$out"
out="$(rq answer --repo "$R_REPO" --lane a1 --id "$(jq -r .id <<<"$q")" --by afk --text "Allow once" 2>&1)"; rc=$?
check_rc "answer: an AFK answer is refused" 6 "$rc"
check_eq "answer: the item stays" "1" "$(needs_q a1)"

echo "-- allow and deny: only with the user's words, never under AFK"
r_rules
rlane b1
re data-rules request --repo "$R_REPO" --lane b1 --node impl --source clickup --what "task 86c1x2: status" --why "the bug" >/dev/null 2>&1
out="$(re data-rules allow --repo "$R_REPO" --lane b1 --id b1-dr1 2>&1)"; rc=$?
check_rc "allow: no words is refused" 6 "$rc"
check "allow: it asks for the words" "NO WORDS" "$out"
re session afk on >/dev/null 2>&1
out="$(re data-rules allow --repo "$R_REPO" --lane b1 --id b1-dr1 --words "yes, fetch it" 2>&1)"; rc=$?
check_rc "AFK: an allow waits" 6 "$rc"
check "AFK: tier 3" "TIER 3" "$out"
check_eq "AFK: the request still waits" "asked" "$(rl b1 '.data_requests[0].state')"
check_eq "AFK: the item stays" "1" "$(needs_q b1)"
check_absent "AFK: nothing starts" "agent start" "$(cat "$R_TMP/calls.log")"
out="$(re decide add --tier 1 --class answer --lane b1 --repo "$R_REPO" --what "allow b1-dr1" --why x --source "the user said" --reversible no --undo none 2>&1)"
out="$(rq answer --repo "$R_REPO" --lane b1 --id "$(rl b1 '.data_requests[0].question')" --by afk --text "Allow once" 2>&1)"; rc=$?
check_rc "AFK: no AFK answer of the question" 6 "$rc"
re session afk off >/dev/null 2>&1
out="$(re data-rules allow --repo "$R_REPO" --lane b1 --id b1-dr1 --words "yes, fetch the status of that task" 2>&1)"; rc=$?
check_rc "allow: exit 0" 0 "$rc"
check "allow: allowed, on the allowed profile" "ALLOWED b1-dr1: profile claude-enterprise" "$out"
check_eq "allow: the request is allowed" "allowed" "$(rl b1 '.data_requests[0].state')"
check_eq "allow: with the user's words" "yes, fetch the status of that task" "$(rl b1 '.data_requests[0].words')"
check_eq "allow: the item is answered" "0" "$(needs_q b1)"
check "allow: the history has the words" "allowed once by the user: yes, fetch the status of that task" "$(rl b1 '.history | join("\n")')"
check "allow: a decide.sh record" "b1-dr1 allowed once by the user" "$(re decide list 2>&1)"
out="$(re data-rules allow --repo "$R_REPO" --lane b1 --id b1-dr1 --words "again" 2>&1)"; rc=$?
check_rc "allow: a decided request is not decided again" 6 "$rc"
rlane b2
re data-rules request --repo "$R_REPO" --lane b2 --node impl --source clickup --what "task 86c1x2: status" --why "the bug" >/dev/null 2>&1
out="$(re data-rules deny --repo "$R_REPO" --lane b2 --id b2-dr1 --words "no, not this data" 2>&1)"; rc=$?
check_rc "deny: exit 0" 0 "$rc"
check "deny: denied" "DENIED b2-dr1" "$out"
check_eq "deny: the request is denied" "denied" "$(rl b2 '.data_requests[0].state')"
check "deny: the lane will be told" "denied by the user" "$(rl b2 '.data_requests[0].tell')"
check_eq "deny: the item is answered" "0" "$(needs_q b2)"
check "deny: a decide.sh record with the words" "b2-dr1 denied by the user: no, not this data" "$(re decide list 2>&1)"

echo "-- no allowed profile: NO PROFILE, nothing fetched"
rlane c1
out="$(re data-rules request --repo "$R_REPO" --lane c1 --node impl --source ehr --what "record ids 1 to 3: fields" --why "the import" 2>&1)"
check "no profile: the item says the fetch would fail" "NO PROFILE" "$(rl c1 '.questions[-1].text')"
out="$(re data-rules allow --repo "$R_REPO" --lane c1 --id c1-dr1 --words "yes" 2>&1)"; rc=$?
check_rc "no profile: exit 6" 6 "$rc"
check "no profile: NO PROFILE" "NO PROFILE c1-dr1" "$out"
check_eq "no profile: the request failed" "failed" "$(rl c1 '.data_requests[0].state')"
check "no profile: the lane will be told" "NO PROFILE" "$(rl c1 '.data_requests[0].tell')"

echo "-- allow-fetch: a standing rule only from the user's own command"
out="$(re data-rules allow-fetch --lane c2 --source clickup 2>&1)"; rc=$?
check_rc "allow-fetch: no words and no terminal is refused" 6 "$rc"
re session afk on >/dev/null 2>&1
out="$(re data-rules allow-fetch --lane c2 --source clickup --words "always fetch clickup for c2" 2>&1)"; rc=$?
check_rc "allow-fetch: never under AFK" 6 "$rc"
re session afk off >/dev/null 2>&1
out="$(re data-rules allow-fetch --lane c2 --source clickup --words "always fetch clickup for c2" 2>&1)"; rc=$?
check_rc "allow-fetch: exit 0" 0 "$rc"
check "allow-fetch: saved" "STANDING FETCH c2 clickup" "$out"
check_eq "allow-fetch: the rules stay confirmed" "protected" "$(re data-rules status --json 2>/dev/null | jq -r .state)"
rlane c2
out="$(re data-rules request --repo "$R_REPO" --lane c2 --node impl --source clickup --what "task 86c1x2: status" --why "the bug" 2>&1)"
check "allow-fetch: the request is allowed at once" "allowed by the standing rule" "$out"
check_eq "allow-fetch: no question" "0" "$(needs_q c2)"
out="$(re data-rules request --repo "$R_REPO" --lane c2 --node impl --source sentry --what "issue 4410" --why "the crash" 2>&1)"
check "allow-fetch: only for that source" "asked" "$out"
