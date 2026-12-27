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
# re: a script of the plugin. Every one but engine runs as the engine's own write (HERDR_GRAPH_IN_TICK):
# no tick runs behind the test's back (a tick would start an allowed fetch itself)
re() { local s="$1" tk=HERDR_GRAPH_IN_TICK=1; shift; [ "$s" != engine ] || tk=R_ENGINE=1
    (cd "$R_REPO" && env -u HERDR_PANE_ID -u HERDR_GRAPH_LANE_AGENT -u HERDR_TAB_ID -u HERDR_WORKSPACE_ID -u HERDR_GRAPH_IN_TICK \
    -u CLAUDE_CONFIG_DIR -u HERDR_GRAPH_PROFILE -u HERDR_GRAPH_VERIFY_FILE HOME="$R_HOME" XDG_CONFIG_HOME="$R_CFG" XDG_STATE_HOME="$R_TMP/state" \
    PATH="$FIX/stub-herdr:$R_BIN:$PATH" HERDR_STUB_DIR="$R_TMP" HERDR_STUB_KINDS="claude, codex" GRAPH_GH=/nonexistent NO_COLOR=1 \
    HERDR_GRAPH_RESTORE_WAIT=1 HERDR_GRAPH_SESSION=dr-test "$tk" bash "$PLUGIN/scripts/$s.sh" "$@"); }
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
rlane() { # lane: a lane whose node impl runs with agent claude-<lane>-impl (pane w-<lane>:p1), on claude-default
    re lane new --repo "$R_REPO" --lane "$1" --pattern solo --idea "build the $1 thing" --gate true --branch "feat/$1" >/dev/null 2>&1
    rq own --repo "$R_REPO" --lane "$1" --kind worktree --id x --workspace "w-$1" --path "$R_REPO" >/dev/null
    local e
    e="$(rq own --repo "$R_REPO" --lane "$1" --kind agent --intent --id "claude-$1-impl" | awk '/^ENTRY/ {print $2}')"
    rq own --repo "$R_REPO" --lane "$1" --kind agent --entry "$e" --id "claude-$1-impl" --pane "w-$1:p1" --profile claude-default >/dev/null
    rq node --repo "$R_REPO" --lane "$1" --node impl --status running --agent "claude-$1-impl" --tab "w-$1:t1" --kind claude --goal "build it" >/dev/null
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
check "AFK: it is for the user" "FOR THE USER" "$out"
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

echo "-- fetch-write: the fetcher writes only the anonymized result to the inbox"
# rp: data-rules.sh in a session of profile P (the fetch agent's env)
rp() { local p="$1"; shift; (cd "$R_REPO" && env -u HERDR_PANE_ID HERDR_GRAPH_IN_TICK=1 HERDR_GRAPH_LANE_AGENT=1 HOME="$R_HOME" XDG_CONFIG_HOME="$R_CFG" XDG_STATE_HOME="$R_TMP/state" \
    PATH="$FIX/stub-herdr:$R_BIN:$PATH" HERDR_STUB_DIR="$R_TMP" GRAPH_GH=/nonexistent NO_COLOR=1 HERDR_GRAPH_SESSION=dr-test HERDR_GRAPH_PROFILE="$p" \
    bash "$PLUGIN/scripts/data-rules.sh" "$@"); }
R_ITEM='{"id":"86c1x2","qualified_id":"clickup:901:86c1x2","title":"Intake form fails for Mrs. Jane Roewen","url":"https://app.clickup.com/t/86c1x2","body":"Patient: Jane Roewen, email jane.roewen@example.org, phone (555) 201-7788, record 44719023. The Portal Service returns 500 when saving.","priority":2,"labels":["intake","bug"],"state":"open","custom_fields":[{"name":"Diagnosis","value":"Chronic xerodermia"}],"creator":{"username":"jdoe","email":"jdoe@example.org"}}'
R_REFUSED='{"id":"86c9z9","title":"Follow up on the chronic Xerodermia case","body":"See the record.","state":"open","custom_fields":[{"name":"Diagnosis","value":"Chronic xerodermia"}]}'
printf '%s\n%s\n' "$R_ITEM" "$R_REFUSED" >"$R_FIX/raw.jsonl"
R_RAW=("Jane" "Roewen" "jane.roewen@example.org" "201-7788" "44719023" "xerodermia" "jdoe@example.org")
r_leaks() { # LABEL: no file outside the fixtures holds a raw value
    local v hits
    for v in "${R_RAW[@]}"; do
        hits="$(grep -rIl -i -F -- "$v" "$R_TMP" 2>/dev/null | sed "s|^$R_TMP/||" | grep -v '^fix/' | tr '\n' ' ')"
        check_eq "$1: no file holds $v" "" "$hits"
    done
}
rlane d1
re data-rules request --repo "$R_REPO" --lane d1 --node impl --source clickup --what "task 86c1x2 and 86c9z9: all fields" --why "the intake bug" >/dev/null 2>&1
out="$(rp claude-enterprise fetch-write --repo "$R_REPO" --lane d1 --id d1-dr1 <"$R_FIX/raw.jsonl" 2>&1)"; rc=$?
check_rc "fetch-write: a request not allowed yet is refused" 6 "$rc"
re data-rules allow --repo "$R_REPO" --lane d1 --id d1-dr1 --words "yes" >/dev/null 2>&1
out="$(rp claude-default fetch-write --repo "$R_REPO" --lane d1 --id d1-dr1 <"$R_FIX/raw.jsonl" 2>&1)"; rc=$?
check_rc "fetch-write: a session whose profile may not read the source is refused" 6 "$rc"
check_absent "fetch-write: refused: no inbox file" "d1-dr1" "$(ls "$R_DIR/inbox" 2>/dev/null)"
out="$(rp claude-enterprise fetch-write --repo "$R_REPO" --lane d1 --id d1-dr1 <"$R_FIX/raw.jsonl" 2>&1)"; rc=$?
check_rc "fetch-write: exit 0" 0 "$rc"
check "fetch-write: written to the inbox" "WRITTEN d1-dr1 $R_DIR/inbox/d1-dr1.json" "$out"
IB="$R_DIR/inbox/d1-dr1.json"
check_eq "fetch-write: the header names the source" "clickup" "$(jq -r .header.source "$IB")"
check_eq "fetch-write: the header names the request" "d1-dr1" "$(jq -r .header.request "$IB")"
check "fetch-write: the header has the time" "T" "$(jq -r .header.at "$IB")"
check "fetch-write: the header names the fields dropped" "custom_fields" "$(jq -r '.header.fields_dropped | join(",")' "$IB")"
check "fetch-write: the header names the placeholders used" "[email]" "$(jq -r '.header.placeholders | join(",")' "$IB")"
check_eq "fetch-write: the header names the refused items, ids only" "86c9z9" "$(jq -r '.header.refused | join(",")' "$IB")"
check_eq "fetch-write: the items" "2" "$(jq -r '.items | length' "$IB")"
check "fetch-write: the free text stays, with placeholders" "Portal Service returns 500" "$(jq -r '.items[0].body' "$IB")"
# shellcheck disable=SC2012  # the mode letters of one file
check_eq "fetch-write: the inbox file is mode 600" "-rw-------" "$(ls -ln "$IB" | cut -c1-10)"
check_eq "fetch-write: the request is written" "written" "$(rl d1 '.data_requests[0].state')"
r_leaks "fetch-write"
out="$(re data-rules sanitize --check <"$IB" 2>&1)"; rc=$?
check_rc "sanitize --check: the inbox file passes" 0 "$rc"
out="$(printf 'call Jane at (555) 201-7788\n' | re data-rules sanitize --check 2>&1)"; rc=$?
check_rc "sanitize --check: a phone number fails" 3 "$rc"
check "sanitize --check: it names the kind" "[phone]" "$out"
check_absent "sanitize --check: never the value" "201-7788" "$out"

echo "-- handoff: the inbox file is checked again before the lane gets it"
out="$(re data-rules handoff --repo "$R_REPO" --lane d1 --id d1-dr1 2>&1)"; rc=$?
check_rc "handoff: exit 0" 0 "$rc"
check "handoff: checked" "HANDOFF d1-dr1 $IB" "$out"
check_eq "handoff: the request is handed over" "handed-over" "$(rl d1 '.data_requests[0].state')"
check "handoff: the lane is told the path" "$IB" "$(rl d1 '.data_requests[0].tell')"
check "handoff: and the header" "fields dropped" "$(rl d1 '.data_requests[0].tell')"
check_absent "handoff: the protected fetch folder is gone" "d1-dr1" "$(ls "$R_DIR/protected/fetch" 2>/dev/null)"
r_leaks "handoff"
rlane d2
re data-rules request --repo "$R_REPO" --lane d2 --node impl --source clickup --what "task 86c1x2: all fields" --why "the bug" >/dev/null 2>&1
re data-rules allow --repo "$R_REPO" --lane d2 --id d2-dr1 --words "yes" >/dev/null 2>&1
printf '%s\n' "$R_ITEM" | rp claude-enterprise fetch-write --repo "$R_REPO" --lane d2 --id d2-dr1 >/dev/null 2>&1
# a raw value put in the file after the write (a dropped field's value, no PII shape)
jq -c '.items[0].note = "chronic xerodermia"' "$R_DIR/inbox/d2-dr1.json" >"$R_TMP/x.json" && cat "$R_TMP/x.json" >"$R_DIR/inbox/d2-dr1.json" && rm -f "$R_TMP/x.json"
out="$(re data-rules handoff --repo "$R_REPO" --lane d2 --id d2-dr1 2>&1)"; rc=$?
check_rc "handoff: a raw value of the fetch in the file is refused" 6 "$rc"
check "handoff: it says why" "RAW VALUE" "$out"
check_absent "handoff: never the value" "xerodermia" "$out"
check_eq "handoff: the request failed" "failed" "$(rl d2 '.data_requests[0].state')"
check_absent "handoff: the lane is not given the file" "inbox" "$(rl d2 '.data_requests[0].tell')"

echo "-- fetch.sh start: the fetch agent on the allowed profile, its brief after its own check"
cat >"$R_BIN/claude" <<'STUB'
#!/usr/bin/env bash
[ "$1 $2" = "auth status" ] || exit 0
case "${CLAUDE_CONFIG_DIR:-}" in
    */.claude-enterprise) printf '{"loggedIn":true,"apiProvider":"firstParty","orgId":"org-ent"}\n' ;;
    *) printf '{"loggedIn":true,"apiProvider":"firstParty","orgId":"org-team"}\n' ;;
esac
STUB
chmod +x "$R_BIN/claude"
export HERDR_STUB_ON_START="bash '$PLUGIN/scripts/data-rules.sh' verify --self"
r_agent() { # lane: the requesting agent, idle in its pane
    jq -n --arg l "$1" '{agents: {("claude-\($l)-impl"): {name: "claude-\($l)-impl", pane_id: "w-\($l):p1", tab_id: "w-\($l):t1", workspace_id: "w-\($l)", agent: "claude", agent_status: "idle", state_change_seq: 1, screen: ""}}}'
}
last_prompt() { jq -r --arg a "$1" '.agents[$a].last_prompt // ""' "$R_TMP/state.json"; }
rlane e1
rst "$(r_agent e1)"
re data-rules request --repo "$R_REPO" --lane e1 --node impl --source clickup --what "task 86c1x2: all fields" --why "the intake bug" >/dev/null 2>&1
out="$(re fetch start --repo "$R_REPO" --lane e1 --id e1-dr1 2>&1)"; rc=$?
check_rc "start: a request not allowed yet starts nothing" 6 "$rc"
check_absent "start: not allowed: no agent start" "agent start" "$(cat "$R_TMP/calls.log")"
re data-rules allow --repo "$R_REPO" --lane e1 --id e1-dr1 --words "yes, fetch it" >/dev/null 2>&1
out="$(re fetch start --repo "$R_REPO" --lane e1 --id e1-dr1 2>&1)"; rc=$?
check_rc "start: exit 0" 0 "$rc"
check "start: started" "STARTED FETCH e1-dr1 claude-e1-dr1-fetch" "$out"
calls="$(cat "$R_TMP/calls.log")"
check "start: its own tab in the lane's workspace" "tab create --workspace w-e1" "$calls"
check "start: on the allowed profile's env" "--env CLAUDE_CONFIG_DIR=$R_HOME/.claude-enterprise" "$calls"
check "start: the session knows its profile" "--env HERDR_GRAPH_PROFILE=claude-enterprise" "$calls"
check "start: the fetch agent carries the lane-agent sign" "--env HERDR_GRAPH_LANE_AGENT=1" "$calls"
check "start: the fetcher agent" "agent start claude-e1-dr1-fetch --kind claude" "$calls"
check_eq "start: the request is fetching" "fetching" "$(rl e1 '.data_requests[0].state')"
check_eq "start: the lane owns the fetch agent, with its profile" "claude-enterprise" "$(rl e1 '.owned[] | select(.name == "claude-e1-dr1-fetch") | .profile')"
fb="$(last_prompt claude-e1-dr1-fetch)"
check "start: the brief is the fetcher role" "fetch-write --repo $R_REPO --lane e1 --id e1-dr1" "$fb"
check "start: the brief names what" "task 86c1x2: all fields" "$fb"
check_absent "start: the requesting agent got nothing yet" "e1-dr1" "$(last_prompt claude-e1-impl)"

echo "-- the hand-off: the requesting agent gets one prompt with the path; the fetch agent goes"
rp claude-enterprise fetch-write --repo "$R_REPO" --lane e1 --id e1-dr1 <"$R_FIX/raw.jsonl" >/dev/null 2>&1
: >"$R_TMP/calls.log"
out="$(re fetch tick --repo "$R_REPO" --lane e1 2>&1)"; rc=$?
check_rc "tick: exit 0" 0 "$rc"
check "tick: handed over" "HANDOFF e1-dr1" "$out"
check "tick: the requesting agent is told" "TOLD e1-dr1 claude-e1-impl" "$out"
check "hand-off: the prompt holds the inbox path" "$R_DIR/inbox/e1-dr1.json" "$(last_prompt claude-e1-impl)"
check "hand-off: and the header" "fields dropped" "$(last_prompt claude-e1-impl)"
check_eq "hand-off: one prompt to the requesting agent" "1" "$(grep -c '^agent prompt claude-e1-impl' "$R_TMP/calls.log")"
check "hand-off: the fetch agent is stopped at once" "pane close" "$(cat "$R_TMP/calls.log")"
check_eq "hand-off: the request is handed over" "handed-over" "$(rl e1 '.data_requests[0].state')"
check "hand-off: told" "T" "$(rl e1 '.data_requests[0].told_at')"
out="$(re fetch tick --repo "$R_REPO" --lane e1 2>&1)"
check_eq "hand-off: a second tick tells nothing again" "1" "$(grep -c '^agent prompt claude-e1-impl' "$R_TMP/calls.log")"
r_leaks "after the hand-off (every file the fetch wrote)"
check "audit: the fetch and the hand-off are decide.sh records" "e1-dr1 handed over" "$(re decide list 2>&1)"

echo "-- deny: no fetch; the lane is told"
rlane e2
rst "$(r_agent e2)"
re data-rules request --repo "$R_REPO" --lane e2 --node impl --source clickup --what "task 86c1x2: status" --why "the bug" >/dev/null 2>&1
re data-rules deny --repo "$R_REPO" --lane e2 --id e2-dr1 --words "no" >/dev/null 2>&1
out="$(re fetch tick --repo "$R_REPO" --lane e2 2>&1)"
check "deny: the lane gets denied by the user" "denied by the user" "$(last_prompt claude-e2-impl)"
check_absent "deny: no fetch" "agent start" "$(cat "$R_TMP/calls.log")"

echo "-- rules none: the lane gets the direct-read answer"
r_none
rlane e3
rst "$(r_agent e3)"
re data-rules request --repo "$R_REPO" --lane e3 --node impl --source clickup --what "task 86c1x2" --why "context" >/dev/null 2>&1
re fetch deliver --repo "$R_REPO" --lane e3 >/dev/null 2>&1
check "none: the agent is told to read the source directly" "rules none: read the source directly" "$(last_prompt claude-e3-impl)"
check_absent "none: no fetch" "agent start" "$(cat "$R_TMP/calls.log")"
r_rules

echo "-- a fetch agent that does not verify its profile is stopped; the request fails"
rlane e4
rst "$(r_agent e4)"
re data-rules request --repo "$R_REPO" --lane e4 --node impl --source clickup --what "task 1: status" --why "the bug" >/dev/null 2>&1
re data-rules allow --repo "$R_REPO" --lane e4 --id e4-dr1 --words "yes" >/dev/null 2>&1
out="$(HERDR_STUB_ON_START=true HERDR_GRAPH_VERIFY_WAIT=1 re fetch start --repo "$R_REPO" --lane e4 --id e4-dr1 2>&1)"; rc=$?
check_rc "not verified: exit 6" 6 "$rc"
check "not verified: said" "NOT VERIFIED e4-dr1" "$out"
check_eq "not verified: the request failed" "failed" "$(rl e4 '.data_requests[0].state')"
check "not verified: the fetch agent is stopped" "pane close" "$(cat "$R_TMP/calls.log")"
check_absent "not verified: no brief" "fetch-write" "$(last_prompt claude-e4-dr1-fetch)"
check "not verified: the user gets one NEEDS YOU item" "Data request failed: e4-dr1" "$(re session show --json 2>/dev/null | jq -r '[(.needs // [])[].title] | join(",")')"

echo "-- a fetch that fetch-write refuses: the fetch agent goes and the user gets the item (review 1, finding 2)"
rlane f1
rst "$(r_agent f1)"
re data-rules request --repo "$R_REPO" --lane f1 --node impl --source clickup --what "task 86c1x2: status" --why "the bug" >/dev/null 2>&1
re data-rules allow --repo "$R_REPO" --lane f1 --id f1-dr1 --words "yes" >/dev/null 2>&1
re fetch start --repo "$R_REPO" --lane f1 --id f1-dr1 >/dev/null 2>&1
check_eq "refused: the fetch runs" "fetching" "$(rl f1 '.data_requests[0].state')"
# a long number left in the result (here the item's own id) is a PII shape for the check: nothing is written
out="$(printf '%s\n' '{"id":"90123456","title":"Status of the task","state":"open"}' | rp claude-enterprise fetch-write --repo "$R_REPO" --lane f1 --id f1-dr1 2>&1)"; rc=$?
check_rc "refused: fetch-write exits 6" 6 "$rc"
check_eq "refused: the request failed" "failed" "$(rl f1 '.data_requests[0].state')"
: >"$R_TMP/calls.log"
re fetch tick --repo "$R_REPO" --lane f1 >/dev/null 2>&1
check "refused: the tick stops the fetch agent" "pane close" "$(cat "$R_TMP/calls.log")"
check "refused: once (fetcher_stopped_at)" "T" "$(rl f1 '.data_requests[0].fetcher_stopped_at')"
check "refused: the user gets one NEEDS YOU item" "Data request failed: f1-dr1" "$(re session show --json 2>/dev/null | jq -r '[(.needs // [])[].title] | join(",")')"
: >"$R_TMP/calls.log"
re fetch tick --repo "$R_REPO" --lane f1 >/dev/null 2>&1
check_absent "refused: a second tick stops nothing again" "pane close" "$(cat "$R_TMP/calls.log")"
check_eq "refused: and adds no second item" "1" "$(re session show --json 2>/dev/null | jq '[(.needs // [])[] | select(.title == "Data request failed: f1-dr1")] | length')"

echo "-- the hash check reads every word: no cap (review 1, finding 4)"
rlane h1
rst "$(r_agent h1)"
re data-rules request --repo "$R_REPO" --lane h1 --node impl --source clickup --what "tasks: titles" --why "the bug" >/dev/null 2>&1
re data-rules allow --repo "$R_REPO" --lane h1 --id h1-dr1 --words "yes" >/dev/null 2>&1
re fetch start --repo "$R_REPO" --lane h1 --id h1-dr1 >/dev/null 2>&1
# 4500 dropped raw words (a field off the allow-list), and one more that sorts after all of them
jq -cn '{id: "86c1x2", title: "Status", state: "open", notes: ([range(0; 4500)] | map("word\(1000000 + . | tostring | .[1:] | gsub("0"; "a") | gsub("1"; "b") | gsub("2"; "c") | gsub("3"; "d") | gsub("4"; "e") | gsub("5"; "f") | gsub("6"; "g") | gsub("7"; "h") | gsub("8"; "i") | gsub("9"; "j"))") | join(" ")) + " zzzzlastword"}' >"$R_FIX/many.jsonl"
rp claude-enterprise fetch-write --repo "$R_REPO" --lane h1 --id h1-dr1 <"$R_FIX/many.jsonl" >/dev/null 2>&1
rn="$(wc -l <"$R_DIR/protected/fetch/h1-dr1/raw.sha" 2>/dev/null | tr -d ' ')"
check_eq "no cap: more than 4000 raw words are hashed" "yes" "$(if [ "${rn:-0}" -gt 4500 ]; then echo yes; else echo "no: ${rn:-0}"; fi)"
check_eq "no cap: the hash folder goes" "" "$(find "$R_DIR/protected/fetch/h1-dr1" -name 'hash.*' 2>/dev/null)"
# the last raw word, put into the inbox file by hand, is found
jq '.items[0].title = "zzzzlastword"' "$R_DIR/inbox/h1-dr1.json" >"$R_TMP/h1.json" && cat "$R_TMP/h1.json" >"$R_DIR/inbox/h1-dr1.json"
out="$(re data-rules handoff --repo "$R_REPO" --lane h1 --id h1-dr1 2>&1)"; rc=$?
check_rc "no cap: a raw word past 4000 stops the hand-off" 6 "$rc"
check "no cap: said" "RAW VALUE" "$out"

echo "-- the engine: a NEED DATA ask becomes a request"
rlane e5
rst "$(jq -n '{agents: {"claude-e5-impl": {name: "claude-e5-impl", pane_id: "w-e5:p1", tab_id: "w-e5:t1", workspace_id: "w-e5", agent: "claude", agent_status: "idle", state_change_seq: 2,
    screen: "❯ do the task\n⏺ I need the task fields.\n\n⏺ NEED DATA: clickup | task 86c1x2: status, labels | the intake bug\n\n  NODE impl RESULT: question\n\n❯ "}}}')"
# the agent's Stop hook claim of this run (scripts/hook.sh): a question with the NEED DATA ask
mkdir -p "$R_DIR/claims/e5"
jq -cn --arg r "$(rl e5 '.nodes.impl.run')" '{kind: "result", result: "question", ref: "", ask: "NEED DATA: clickup | task 86c1x2: status, labels | the intake bug",
    name: "", line: "NODE impl RESULT: question", source: "stop-hook", run: $r, at: "2026-12-09T00:00:00Z"}' >"$R_DIR/claims/e5/impl.json"
out="$(re engine tick --repo "$R_REPO" --lane e5 --no-gh 2>&1)"
check "engine: the request is recorded" "data request" "$out"
check_eq "engine: one NEEDS YOU item of kind data-request" "1" "$(needs_q e5)"
check_eq "engine: the request's what" "task 86c1x2: status, labels" "$(rl e5 '.data_requests[0].what')"
re engine tick --repo "$R_REPO" --lane e5 --no-gh >/dev/null 2>&1
check_eq "engine: a second tick asks nothing more" "1" "$(rl e5 '[.data_requests[]] | length')"

echo "-- the view: the lane's data requests, ids only, and its node waits for data"
ve="$(jq -c '.[] | select(.lane == "e5")' "$R_DIR/view.json" 2>/dev/null)"
check_eq "view: the request (id, node, source, state)" '[{"id":"e5-dr1","node":"impl","source":"clickup","state":"asked"}]' "$(jq -c '.data_requests' <<<"$ve")"
check "view: the lane waits for data" "waits for data e5-dr1" "$(jq -r '.next_step.waits_for // ""' <<<"$ve")"
check_absent "view: no what or why of the request" "task 86c1x2" "$(jq -c '.data_requests' <<<"$ve")"
check_eq "view: the recorded NEED DATA ask is no live ask too (one NEEDS YOU item)" "0" "$(jq '[.asks[] | select(.text | startswith("NEED DATA:"))] | length' <<<"$ve")"
check_absent "view: nor in the lane's question line" "NEED DATA" "$(jq -r '.question' <<<"$ve")"
# a standing rule allows with no question: the node keeps running and its screen still holds the ask
re data-rules allow-fetch --lane s1 --source clickup --words "always fetch clickup for s1" >/dev/null 2>&1
rlane s1
re data-rules request --repo "$R_REPO" --lane s1 --node impl --line "NEED DATA: clickup | task 86c1x2: status | the bug" >/dev/null 2>&1
rst "$(jq -n '{agents: {"claude-s1-impl": {name: "claude-s1-impl", pane_id: "w-s1:p1", tab_id: "w-s1:t1", workspace_id: "w-s1", agent: "claude", agent_status: "idle", state_change_seq: 2,
    screen: "❯ do the task\n⏺ NEED DATA: clickup | task 86c1x2: status | the bug\n\n  NODE impl RESULT: question\n\n❯ "}}}')"
mkdir -p "$R_DIR/claims/s1"
jq -cn --arg r "$(rl s1 '.nodes.impl.run')" '{kind: "result", result: "question", ref: "", ask: "NEED DATA: clickup | task 86c1x2: status | the bug",
    name: "", line: "NODE impl RESULT: question", source: "stop-hook", run: $r, at: "2026-12-09T00:00:00Z"}' >"$R_DIR/claims/s1/impl.json"
re engine tick --repo "$R_REPO" --lane s1 --no-gh >/dev/null 2>&1
ve="$(jq -c '.[] | select(.lane == "s1")' "$R_DIR/view.json" 2>/dev/null)"
check_eq "view: a standing-rule request is no live ask either" "0" "$(jq '[.asks[] | select(.text | startswith("NEED DATA:"))] | length' <<<"$ve")"
check_absent "view: and its lane needs nothing from the user" "NEED DATA" "$(jq -r '.question' <<<"$ve")"
check "view: the standing-rule lane waits for data" "waits for data s1-dr1" "$(jq -r '.next_step.waits_for // ""' <<<"$ve")"
check_eq "view: the entry matches the contract (lane)" "" "$(jq -r --slurpfile s "$PLUGIN/references/view.schema.json" --arg def lane -f "$PLUGIN/tests/view-schema.jq" <<<"$ve" 2>&1)"
check_rc "view: the schema names data_requests" 0 "$(jq -e '."$defs".lane.properties.data_requests' "$PLUGIN/references/view.schema.json" >/dev/null 2>&1; echo $?)"
check "view: the contract names data_requests" "data_requests" "$(cat "$PLUGIN/references/view-contract.md")"

echo "-- the guard: a lane agent never decides a data request"
gin() { jq -cn --arg c "$1" '{tool_name: "Bash", tool_input: {command: $c}}'; }
for c in "bash data-rules.sh allow --lane e1 --id e1-dr1 --words yes" "bash data-rules.sh deny --lane e1 --id e1-dr1 --words no" \
    "bash data-rules.sh allow-fetch --lane e1 --source clickup --words always" "bash data-rules.sh handoff --lane e1 --id e1-dr1"; do
    out="$(gin "$c" | env XDG_CONFIG_HOME="$R_CFG" HOME="$R_HOME" HERDR_GRAPH_PROFILE=claude-default HERDR_GRAPH_VERIFY_FILE="$R_TMP/v.json" bash "$PLUGIN/scripts/data-rules.sh" guard 2>&1)"; rc=$?
    check_rc "guard: a lane agent may not run: ${c#bash data-rules.sh }" 2 "$rc"
done
out="$(gin "bash data-rules.sh allow --lane e1 --id e1-dr1" | env -u HERDR_GRAPH_VERIFY_FILE -u HERDR_GRAPH_PROFILE -u HERDR_GRAPH_LANE_AGENT XDG_CONFIG_HOME="$R_CFG" HOME="$R_HOME" bash "$PLUGIN/scripts/data-rules.sh" guard 2>&1)"; rc=$?
check_rc "guard: an allow without the user's words is denied" 2 "$rc"
out="$(gin "bash data-rules.sh allow --lane e1 --id e1-dr1 --words \"yes, fetch it\"" | env -u HERDR_GRAPH_VERIFY_FILE -u HERDR_GRAPH_PROFILE -u HERDR_GRAPH_LANE_AGENT XDG_CONFIG_HOME="$R_CFG" HOME="$R_HOME" bash "$PLUGIN/scripts/data-rules.sh" guard 2>&1)"; rc=$?
check_rc "guard: the orchestrator's allow with the user's words runs" 0 "$rc"
out="$(gin "printf x | bash data-rules.sh fetch-write --lane e1 --id e1-dr1" | env XDG_CONFIG_HOME="$R_CFG" HOME="$R_HOME" HERDR_GRAPH_PROFILE=claude-enterprise HERDR_GRAPH_VERIFY_FILE="$R_TMP/v.json" bash "$PLUGIN/scripts/data-rules.sh" guard 2>&1)"; rc=$?
check_rc "guard: the fetch agent's fetch-write runs" 0 "$rc"
# review 1, finding 1: a lane agent with no profile (no verify file) carries the mark HERDR_GRAPH_LANE_AGENT
# ga CALL: the guard in a lane agent's session with the mark and no verify file
ga() { gin "$1" | env -u HERDR_GRAPH_VERIFY_FILE -u HERDR_GRAPH_PROFILE HERDR_GRAPH_LANE_AGENT=1 XDG_CONFIG_HOME="$R_CFG" HOME="$R_HOME" bash "$PLUGIN/scripts/data-rules.sh" guard 2>&1; }
for c in "bash data-rules.sh allow --lane e1 --id e1-dr1 --words ok" "bash data-rules.sh deny --lane e1 --id e1-dr1 --words no" \
    "bash data-rules.sh allow-fetch --lane e1 --source clickup --words always" "bash data-rules.sh handoff --lane e1 --id e1-dr1" \
    "bash lane.sh data-request --lane e1 --request {\"id\":\"e1-dr1\",\"state\":\"allowed\"} --text x" "bash scripts/fetch.sh start --lane e1 --id e1-dr1" \
    "bash fetch.sh tick --lane e1" "env -u HERDR_GRAPH_LANE_AGENT bash x.sh" "unset HERDR_GRAPH_LANE_AGENT; bash x.sh" "HERDR_GRAPH_LANE_AGENT=0 bash x.sh" \
    "HERDR_GRAPH_DR_INTERNAL=1 bash lane.sh note --lane e1 --text x"; do
    out="$(ga "$c")"; rc=$?
    check_rc "guard: a lane agent with no profile may not run: $c" 2 "$rc"
done
out="$(ga "bash data-rules.sh request --lane e1 --source clickup --what \"task 1\" --why \"the bug\"")"; rc=$?
check_rc "guard: a lane agent may still ask (request)" 0 "$rc"
out="$(ga "sed -n 1,20p scripts/fetch.sh")"; rc=$?
check_rc "guard: reading fetch.sh is no fetch step" 0 "$rc"
out="$(gin "bash fetch.sh tick --lane e1" | env -u HERDR_GRAPH_VERIFY_FILE -u HERDR_GRAPH_PROFILE -u HERDR_GRAPH_LANE_AGENT XDG_CONFIG_HOME="$R_CFG" HOME="$R_HOME" bash "$PLUGIN/scripts/data-rules.sh" guard 2>&1)"; rc=$?
check_rc "guard: the orchestrator runs fetch.sh" 0 "$rc"
# the second check behind the guard: the scripts refuse a lane agent themselves
la() { local s="$1"; shift; (cd "$R_REPO" && env -u HERDR_GRAPH_VERIFY_FILE HERDR_GRAPH_LANE_AGENT=1 HERDR_GRAPH_IN_TICK=1 HOME="$R_HOME" XDG_CONFIG_HOME="$R_CFG" XDG_STATE_HOME="$R_TMP/state" \
    PATH="$FIX/stub-herdr:$R_BIN:$PATH" HERDR_STUB_DIR="$R_TMP" HERDR_GRAPH_SESSION=dr-test bash "$PLUGIN/scripts/$s" "$@" 2>&1); }
rlane g1
re data-rules request --repo "$R_REPO" --lane g1 --node impl --source clickup --what "task 1: status" --why "the bug" >/dev/null 2>&1
out="$(la data-rules.sh allow --repo "$R_REPO" --lane g1 --id g1-dr1 --words ok)"; rc=$?
check_rc "lane agent: data-rules.sh allow exits 6" 6 "$rc"
check "lane agent: said" "LANE AGENT" "$out"
for s in "data-rules.sh deny --repo $R_REPO --lane g1 --id g1-dr1 --words no" "data-rules.sh allow-fetch --lane g1 --source clickup --words always" \
    "data-rules.sh handoff --repo $R_REPO --lane g1 --id g1-dr1" "fetch.sh start --repo $R_REPO --lane g1 --id g1-dr1" "fetch.sh tick --repo $R_REPO --lane g1"; do
    # shellcheck disable=SC2086  # the words of the call
    out="$(la $s)"; rc=$?
    check_rc "lane agent: ${s%% --repo*} exits 6" 6 "$rc"
done
out="$(la lane.sh data-request --repo "$R_REPO" --lane g1 --request '{"id":"g1-dr1","state":"allowed"}' --text x)"; rc=$?
check_rc "lane agent: lane.sh data-request exits 6" 6 "$rc"
check_eq "lane agent: the request is still asked" "asked" "$(rl g1 '.data_requests[0].state')"

echo "-- the guard reads only the subcommand, never a word inside a value (review 1, finding 3)"
go() { gin "$1" | env -u HERDR_GRAPH_VERIFY_FILE -u HERDR_GRAPH_PROFILE -u HERDR_GRAPH_LANE_AGENT XDG_CONFIG_HOME="$R_CFG" HOME="$R_HOME" bash "$PLUGIN/scripts/data-rules.sh" guard 2>&1; }
out="$(go "bash data-rules.sh request --lane e1 --source clickup --what \"the allow list fields of task 12\" --why triage")"; rc=$?
check_rc "subcommand: a request whose what holds allow runs" 0 "$rc"
out="$(go "bash data-rules.sh sanitize --text --own deny")"; rc=$?
check_rc "subcommand: sanitize --own deny runs" 0 "$rc"
out="$(ga "bash data-rules.sh request --lane e1 --source clickup --what \"the handoff step\" --why \"deny list\"")"; rc=$?
check_rc "subcommand: a lane agent's request with those words runs" 0 "$rc"
out="$(go "bash /x/data-rules.sh allow --lane e1 --id e1-dr1")"; rc=$?
check_rc "subcommand: the orchestrator's allow without words is still denied" 2 "$rc"

echo "-- an engine run from a lane agent's session is no lane agent (review 2, finding 6)"
# rm_: a script of the plugin in a lane agent's session: the mark and a verify file in its env
rm_() { local s="$1"; shift
    (cd "$R_REPO" && env -u HERDR_PANE_ID -u HERDR_TAB_ID -u HERDR_WORKSPACE_ID -u HERDR_GRAPH_IN_TICK -u CLAUDE_CONFIG_DIR \
    HERDR_GRAPH_LANE_AGENT=1 HERDR_GRAPH_PROFILE=claude-default HERDR_GRAPH_VERIFY_FILE="$R_TMP/vm.json" HOME="$R_HOME" XDG_CONFIG_HOME="$R_CFG" XDG_STATE_HOME="$R_TMP/state" \
    PATH="$FIX/stub-herdr:$R_BIN:$PATH" HERDR_STUB_DIR="$R_TMP" HERDR_STUB_KINDS="claude, codex" GRAPH_GH=/nonexistent NO_COLOR=1 \
    HERDR_GRAPH_SESSION=dr-test R_ENGINE=1 bash "$PLUGIN/scripts/$s.sh" "$@" 2>&1); }
rlane m1
rst "$(r_agent m1)"
re data-rules request --repo "$R_REPO" --lane m1 --node impl --source clickup --what "task 7: status" --why "the bug" >/dev/null 2>&1
re data-rules allow --repo "$R_REPO" --lane m1 --id m1-dr1 --words "yes, fetch it" >/dev/null 2>&1
: >"$R_TMP/calls.log"
out="$(rm_ engine tick --repo "$R_REPO" --lane m1 --no-gh)"
check_absent "engine tick with the mark: fetch.sh is not refused" "LANE AGENT" "$out"
check "engine tick with the mark: the allowed fetch starts" "agent start claude-m1-dr1-fetch" "$(cat "$R_TMP/calls.log")"
check_eq "engine tick with the mark: the request is fetching" "fetching" "$(rl m1 '.data_requests[0].state')"
# the engine clears the mark at its entry, so its loop and every tick it starts are clean too
check "engine: clears the mark at its entry" "unset HERDR_GRAPH_LANE_AGENT HERDR_GRAPH_VERIFY_FILE" "$(sed -n '/^set -uo pipefail/,/^HERE=/p' "$PLUGIN/scripts/engine.sh")"

echo "-- every path that resumes a lane agent gives it the mark (review 2, finding 5)"
# restore.sh: the agent resumes in a new tab with the mark, never in the root pane of the workspace
rlane n1
git -C "$R_REPO" branch feat/n1 >/dev/null 2>&1
rst "$(jq -n --arg c "$R_TMP/wt-n1" '{agents: {a: {name: "claude-n1-impl", pane_id: "w-n1:p1", workspace_id: "w-n1", agent: "claude", agent_status: "idle", cwd: $c, agent_session: {kind: "id", value: "sess-n1"}}}}')"
rq agents --repo "$R_REPO" --lane n1 >/dev/null
lane_close_fixture re "$R_REPO" n1 >/dev/null 2>&1
rst '{}'
out="$(re restore --repo "$R_REPO" --lane n1)"
calls="$(cat "$R_TMP/calls.log")"
check "restore: the agent is restored" "AGENT claude-n1-impl" "$out"
check "restore: its own tab carries the mark" "--label claude-n1-impl --no-focus --env HERDR_GRAPH_LANE_AGENT=1" "$calls"
tp="$(jq -r '.last_pane // ""' "$R_TMP/state.json")"
check "restore: the agent starts in that tab's pane" "agent start claude-n1-impl --kind claude --pane $tp " "$calls"
check_eq "restore: that pane has the mark" "1" "$(jq -r --arg p "$tp" '.pane_list[] | select(.pane_id == $p) | .env.HERDR_GRAPH_LANE_AGENT // ""' "$R_TMP/state.json")"
check_eq "restore: the lane owns that tab" "1" "$(yq -r '[(.owned // [])[] | select(.kind == "tab" and .status == "owned")] | length' "$R_DIR/n1.yaml")"
# reopen.sh --pane P: a new tab with the mark in P's workspace, never P itself
rlane o1
rst "$(jq -n '{agents: {a: {name: "claude-o1-impl", pane_id: "w-o1:p1", workspace_id: "w-o1", agent: "claude", agent_status: "idle", agent_session: {kind: "id", value: "sess-o1"}}}}')"
rq agents --repo "$R_REPO" --lane o1 >/dev/null
rst '{"pane_list": [{"pane_id": "w-mine:p1", "tab_id": "w-mine:t1", "workspace_id": "w-mine"}], "agents": {}}'
out="$(re reopen --repo "$R_REPO" --lane o1 --agent claude-o1-impl --pane w-mine:p1)"
calls="$(cat "$R_TMP/calls.log")"
check "reopen --pane: a tab with the mark in that pane's workspace" "tab create --workspace w-mine" "$calls"
check "reopen --pane: with the mark" "--env HERDR_GRAPH_LANE_AGENT=1" "$calls"
check_absent "reopen --pane: never in the given pane itself" "--pane w-mine:p1 " "$(grep '^agent start' <<<"$calls")"
unset -f rm_
unset HERDR_STUB_ON_START
