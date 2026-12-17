#!/usr/bin/env bash
# section-ingestprofile.sh -- sourced by run-tests.sh; do not run standalone.
# An ingest lane whose adapter must run on an agent profile (setting profile: claude, codex or
# opencode), for a source that only an allowed account reaches (a connector of that account): the
# fetch picks the allowed profile for the source's marks (data-rules.sh pick), runs the adapter with
# the profile's env, HERDR_GRAPH_PROFILE and a fresh verify file, and keeps the items only when the
# client the adapter started verified that profile. No allowed profile, no mark, or no VERIFIED: the
# fetch fails and keeps nothing. Invented data only.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }
echo "== ingest: an adapter on an agent profile =="

IP_TMP="$(cd "$(mktemp -d)" && pwd -P)"
IP_REPO="$IP_TMP/repo" IP_FIX="$IP_TMP/fix" IP_BIN="$IP_TMP/bin" IP_CFG="$IP_TMP/config" IP_STATE="$IP_TMP/state"
IP_FILE="$IP_CFG/herdr-graph/data-rules.yaml"
mkdir -p "$IP_FIX" "$IP_BIN" "$IP_CFG/herdr-graph" "$IP_STATE"
git init -q -b main "$IP_REPO" && git -C "$IP_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
IP_ING="$IP_REPO/.git/herdr-graph/ingest"
for k in claude codex; do printf '#!/bin/sh\nexit 0\n' >"$IP_BIN/$k"; chmod +x "$IP_BIN/$k"; done
printf '{"agents": {}}' >"$IP_TMP/state.json"
# the stub adapter stands for a client started on the profile (claude -p): like the plugin's
# SessionStart hook, it writes the verify file with the result in $IP_FIX/verify-<instance>
# (VERIFIED by default, "none" writes no file); it records the env it got in env-<instance>, then
# prints items-<instance>.jsonl
cat >"$IP_FIX/adapter.sh" <<'EOF'
#!/bin/sh
d="$(dirname "$0")"
{ echo "CLAUDE_CONFIG_DIR=${CLAUDE_CONFIG_DIR-}"; echo "HERDR_GRAPH_PROFILE=${HERDR_GRAPH_PROFILE-}"
  echo "LANE_AGENT=${HERDR_GRAPH_LANE_AGENT-}"; echo "VERIFY_SET=${HERDR_GRAPH_VERIFY_FILE:+yes}"; } >"$d/env-$INGEST_INSTANCE"
m="$(cat "$d/verify-$INGEST_INSTANCE" 2>/dev/null || echo VERIFIED)"
if [ -n "${HERDR_GRAPH_VERIFY_FILE-}" ] && [ "$m" != none ]; then
    printf '{"result": "%s", "profile": "%s", "check": "claude-auth"}\n' "$m" "${HERDR_GRAPH_PROFILE-}" >"$HERDR_GRAPH_VERIFY_FILE"
fi
cat "$d/items-$INGEST_INSTANCE.jsonl" 2>/dev/null
EOF
IP_CMD="sh $IP_FIX/adapter.sh"
ipx() { local s="$1"; shift; (cd "$IP_REPO" && env -u HERDR_PANE_ID -u HERDR_TAB_ID -u HERDR_WORKSPACE_ID -u HERDR_GRAPH_IN_TICK -u HERDR_GRAPH_PROFILE -u HERDR_GRAPH_VERIFY_FILE -u HERDR_GRAPH_LANE_AGENT -u CLAUDE_CONFIG_DIR \
    HOME="$IP_TMP" XDG_CONFIG_HOME="$IP_CFG" XDG_STATE_HOME="$IP_STATE" PATH="$FIX/stub-herdr:$IP_BIN:$PATH" HERDR_STUB_DIR="$IP_TMP" HERDR_STUB_KINDS="claude, codex" \
    GRAPH_GH=/nonexistent NO_COLOR=1 HERDR_ENV=1 HERDR_GRAPH_INGEST_MIN_REFILL=0 bash "$PLUGIN/scripts/$s.sh" "$@" 2>&1); }
iptick() { (cd "$IP_REPO" && env -u HERDR_PANE_ID -u HERDR_GRAPH_PROFILE -u HERDR_GRAPH_VERIFY_FILE -u HERDR_GRAPH_LANE_AGENT -u CLAUDE_CONFIG_DIR HOME="$IP_TMP" XDG_CONFIG_HOME="$IP_CFG" XDG_STATE_HOME="$IP_STATE" \
    PATH="$FIX/stub-herdr:$IP_BIN:$PATH" HERDR_STUB_DIR="$IP_TMP" GRAPH_GH=/nonexistent NO_COLOR=1 HERDR_GRAPH_IN_TICK=1 HERDR_GRAPH_INGEST_MIN_REFILL=0 \
    bash "$PLUGIN/scripts/ingest.sh" tick --repo "$IP_REPO" "$@" 2>&1); }
ip_confirm() {
    local h
    h="$(yq -o=json '.' "$IP_FILE" | jq -S -c 'del(.confirmed)' | { if command -v sha256sum >/dev/null 2>&1; then sha256sum; else shasum -a 256; fi; } | cut -d' ' -f1)"
    H="sha256:$h" yq -i '.confirmed = {"at": "2026-12-08T09:12:44Z", "via": "terminal", "words": "test", "hash": strenv(H)}' "$IP_FILE"
    chmod 600 "$IP_FILE"
}
cat >"$IP_FILE" <<'EOF'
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
    may_handle: [phi, pii, baa]
marks:
  sources:
    clickup: [phi, pii, baa]
EOF
# the unmarked command source of the "no mark" case reads nothing marked: a confirmed declaration
IP_SHA="$(printf '%s' "$IP_CMD" | { if command -v sha256sum >/dev/null 2>&1; then sha256sum; else shasum -a 256; fi; } | cut -d' ' -f1)"
S="$IP_SHA" yq -i '.declared.sources."ing-um" = {"reads": "none", "cmd_sha256": strenv(S)}' "$IP_FILE"
ip_confirm
IP_ITEM='{"id":"86p001","qualified_id":"clickup:910:86p001","title":"Export button fails for Mrs. Jane Roewen","url":"https://app.clickup.com/t/86p001","body":"Contact jane.roewen@example.org. The export returns 500.","priority":2,"labels":["bug"],"updated_at":"2026-12-01T00:00:00Z","state":"open"}'
# ip_lane INSTANCE [--set KEY=VALUE]...: a clickup lane with the stub adapter, declared to read clickup
ip_lane() {
    local i="$1"; shift
    jq -c --arg i "86p-$i" '.id = $i | .qualified_id = "clickup:910:\($i)"' <<<"$IP_ITEM" >"$IP_FIX/items-$i.jsonl"
    ipx ingest new --repo "$IP_REPO" --source clickup --instance "$i" --command "$IP_CMD" --gate true --lane "ing-$i" "$@" >/dev/null
    ipx data-rules declare --source "ing-$i" --reads clickup --cmd "$IP_CMD" --words "it reads clickup" >/dev/null
}
ip_nbuf() { set -- "$IP_ING/clickup/$1/buffer"/*.json; if [ -e "$1" ]; then echo "$#"; else echo 0; fi; }

echo "-- the setting"
out="$(ipx ingest new --repo "$IP_REPO" --source clickup --instance bad --command "$IP_CMD" --gate true --lane ing-bad --set profile=enterprise)"; rc=$?
check "profile: a value other than off or a kind is refused" "BAD VALUE profile=enterprise" "$out"
check_rc "profile: a bad value exits 2" 2 "$rc"
ip_lane off
check_eq "profile: off by default" "off" "$(yq -r '.settings.profile' "$IP_ING/clickup/off/lane.yaml")"

echo "-- profile off: the adapter runs as before, on no profile"
out="$(ipx ingest fetch --repo "$IP_REPO" --lane ing-off)"
check "off: the fetch buffers the item" "FETCHED ing-off 1 new" "$out"
check "off: the adapter gets no profile" "HERDR_GRAPH_PROFILE=" "$(cat "$IP_FIX/env-off")"
check_absent "off: and no verify file" "VERIFY_SET=yes" "$(cat "$IP_FIX/env-off")"

echo "-- profile claude: the adapter runs on the allowed profile, and verifies it"
ip_lane ent --set profile=claude
out="$(ipx ingest fetch --repo "$IP_REPO" --lane ing-ent)"
check "claude: the fetch buffers the item" "FETCHED ing-ent 1 new" "$out"
env_ent="$(cat "$IP_FIX/env-ent")"
check "claude: the adapter runs on the enterprise profile" "HERDR_GRAPH_PROFILE=claude-enterprise" "$env_ent"
check "claude: with the profile's env, its ~ expanded" "CLAUDE_CONFIG_DIR=$IP_TMP/.claude-enterprise" "$env_ent"
check "claude: with a verify file" "VERIFY_SET=yes" "$env_ent"
check "claude: and no lane-agent mark" "LANE_AGENT=" "$env_ent"
b="$(cat "$IP_ING"/clickup/ent/buffer/*.json)"
check "claude: the item is still sanitized" '"sanitized": true' "$b"
check_absent "claude: no raw email in the buffer" "jane.roewen@example.org" "$b"
check_eq "claude: no verify file is left behind" "" "$(find "$IP_REPO/.git/herdr-graph" -name 'ingest-ing-ent*.json' 2>/dev/null)"

echo "-- the client did not verify the profile: nothing is kept"
ip_lane mis --set profile=claude
echo MISMATCH >"$IP_FIX/verify-mis"
out="$(ipx ingest fetch --repo "$IP_REPO" --lane ing-mis)"; rc=$?
check "mismatch: the fetch fails" "FETCH FAILED ing-mis" "$out"
check "mismatch: it says the profile is not verified" "profile claude-enterprise not verified (MISMATCH)" "$out"
check_rc "mismatch: exit 1" 1 "$rc"
check_eq "mismatch: nothing is buffered" "0" "$(ip_nbuf mis)"
ip_lane nov --set profile=claude
echo none >"$IP_FIX/verify-nov"
out="$(ipx ingest fetch --repo "$IP_REPO" --lane ing-nov)"
check "no verify file: the fetch fails" "profile claude-enterprise not verified (no verify file)" "$out"
check_eq "no verify file: nothing is buffered" "0" "$(ip_nbuf nov)"

echo "-- no allowed profile of the kind: the adapter never runs"
ip_lane cdx --set profile=codex
out="$(ipx ingest fetch --repo "$IP_REPO" --lane ing-cdx)"
check "codex: the fetch fails with no allowed profile" "NO ALLOWED PROFILE codex" "$out"
check_eq "codex: the adapter did not run" "no" "$([ -f "$IP_FIX/env-cdx" ] && echo yes || echo no)"
check_eq "codex: nothing is buffered" "0" "$(ip_nbuf cdx)"

echo "-- a source with no mark has no tags to pick a profile for"
printf '%s\n' "$IP_ITEM" >"$IP_FIX/items-um.jsonl"
ipx ingest new --repo "$IP_REPO" --source notes --instance um --command "$IP_CMD" --gate true --lane ing-um --set profile=claude >/dev/null
out="$(ipx ingest fetch --repo "$IP_REPO" --lane ing-um)"
check "no mark: the fetch fails and says why" "profile claude needs a marked source" "$out"
check_eq "no mark: the adapter did not run" "no" "$([ -f "$IP_FIX/env-um" ] && echo yes || echo no)"

echo "-- the tick fetches on the profile too"
ip_lane tk --set profile=claude
out="$(iptick --lane ing-tk)"
check "tick: it fetches the item on the profile" "DID ing-tk fetched 1 new" "$out"
check "tick: the adapter ran on the enterprise profile" "HERDR_GRAPH_PROFILE=claude-enterprise" "$(cat "$IP_FIX/env-tk" 2>/dev/null)"

echo "-- the ClickUp connector preset of monitors-extended is a built-in clickup source"
IP_CONN="$(yq -r '.command // ""' "$PLUGIN/../monitors-extended/ingest-presets/plugin-ingest-clickup-connector.yaml" 2>/dev/null)"
out="$(ipx ingest new --repo "$IP_REPO" --source github --instance cg --preset plugin-ingest-clickup-connector --command "x" --gate true --lane ing-cg)"
check "connector: another source may not take it" "BAD PRESET plugin-ingest-clickup-connector: it belongs to source clickup" "$out"
out="$(ipx ingest new --repo "$IP_REPO" --source clickup --instance cn --scope "list 920" --preset plugin-ingest-clickup-connector --command "$IP_CONN" \
    --gate true --lane ing-cn --set profile=claude)"
check "connector: a clickup lane takes it" "INGEST ing-cn clickup/cn" "$out"
# a stub claude for this case: like the plugin's hook it verifies the profile, then answers with one task
cat >"$IP_BIN/claude" <<'EOF'
#!/bin/sh
[ -z "${HERDR_GRAPH_VERIFY_FILE-}" ] || printf '{"result": "VERIFIED", "profile": "%s"}\n' "${HERDR_GRAPH_PROFILE-}" >"$HERDR_GRAPH_VERIFY_FILE"
echo '{"id":"86cn1","title":"Fix the export button","body":"The export returns 500.","priority":2,"labels":["bug"],"state":"open"}'
EOF
out="$(ipx ingest fetch --repo "$IP_REPO" --lane ing-cn)"
check_absent "connector: its own command needs no declaration" "UNDECLARED" "$out"
check "connector: it fetches through the stub client" "FETCHED ing-cn 1 new" "$out"
check "connector: the item is sanitized as a clickup item" '"sanitized": true' "$(cat "$IP_ING"/clickup/cn/buffer/*.json 2>/dev/null)"
ipx ingest set --repo "$IP_REPO" --lane ing-cn --key command --value "$IP_CONN # edited" >/dev/null
out="$(ipx ingest fetch --repo "$IP_REPO" --lane ing-cn)"
check "connector: an edited command is a command source again" "UNDECLARED SOURCE ing-cn" "$out"

for l in off ent mis nov cdx um tk cn; do ipx ingest stop --repo "$IP_REPO" --lane "ing-$l" >/dev/null 2>&1; done
rm -rf "${IP_TMP:?}"
