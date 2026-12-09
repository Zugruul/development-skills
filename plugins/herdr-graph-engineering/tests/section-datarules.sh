#!/usr/bin/env bash
# section-datarules.sh -- sourced by run-tests.sh; do not run standalone.
# Data rules, phase 1 (read only): the machine's rule file, its four states (missing, unconfirmed,
# none, protected), the content hash, the built-in vendor list, profile checks, declarations keyed
# by the content hash of what they were confirmed for, and the detection of agent profiles with
# stub claude, codex and opencode. Nothing here writes the rule file.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }
echo "== data rules: states, hash, checks, declarations, profile detection =="

DR_TMP="$(cd "$(mktemp -d)" && pwd -P)"
DR_HOME="$DR_TMP/home" DR_XDG="$DR_TMP/home/.config" DR_BIN="$DR_TMP/bin" DR_STUB="$DR_TMP/stub"
mkdir -p "$DR_HOME" "$DR_XDG" "$DR_BIN" "$DR_STUB"
DR_FILE="$DR_XDG/herdr-graph/data-rules.yaml"

# stub claude: `claude auth status --json` prints $DR_STUB/claude-<config folder name>.json (the
# normal login, no CLAUDE_CONFIG_DIR: claude-default.json); a Bedrock session prints its own answer
cat >"$DR_BIN/claude" <<'EOF'
#!/usr/bin/env bash
[ "$1 $2" = "auth status" ] || exit 2
if [ "${CLAUDE_CODE_USE_BEDROCK:-}" = 1 ]; then
    printf '{"loggedIn":true,"authMethod":"third_party","apiProvider":"bedrock"}\n'; exit 0
fi
n=default; [ -z "${CLAUDE_CONFIG_DIR:-}" ] || n="$(basename "$CLAUDE_CONFIG_DIR")"
f="$DR_STUB/claude-$n.json"
if [ -f "$f" ]; then cat "$f"; else printf '{"loggedIn":false,"authMethod":"none","apiProvider":"firstParty"}\n'; exit 1; fi
EOF
# stub codex: `codex login status` prints $DR_STUB/codex-login.txt (on stderr, as the real one may)
cat >"$DR_BIN/codex" <<'EOF'
#!/usr/bin/env bash
[ "$1 $2" = "login status" ] || exit 2
printf 'WARNING: a warning line the real codex prints\n' >&2
cat "$DR_STUB/codex-login.txt" >&2
EOF
# stub opencode: `opencode providers list` prints $DR_STUB/opencode-providers.txt (with colour codes)
cat >"$DR_BIN/opencode" <<'EOF'
#!/usr/bin/env bash
[ "$1 $2" = "providers list" ] || exit 2
cat "$DR_STUB/opencode-providers.txt"
EOF
chmod +x "$DR_BIN/claude" "$DR_BIN/codex" "$DR_BIN/opencode"

# dr ARGS: data-rules.sh in the scratch home, with the stubs first on PATH
dr() {
    env -u CLAUDE_CONFIG_DIR -u CODEX_HOME -u CLAUDE_CODE_USE_BEDROCK -u CLAUDE_CODE_USE_VERTEX -u AWS_PROFILE -u AWS_REGION \
        HOME="$DR_HOME" XDG_CONFIG_HOME="$DR_XDG" DR_STUB="$DR_STUB" PATH="$DR_BIN:$PATH" \
        bash "$PLUGIN/scripts/data-rules.sh" "$@" 2>&1
}
dr_sha() { # stdin -> sha256 hex
    if command -v sha256sum >/dev/null 2>&1; then sha256sum | cut -d' ' -f1; else shasum -a 256 | cut -d' ' -f1; fi
}
dr_confirm() { # write confirmed.hash for the file as it stands: the canonical content, computed here
    local h
    h="$(yq -o=json '.' "$DR_FILE" | jq -S -c 'del(.confirmed)' | dr_sha)"
    H="sha256:$h" yq -i '.confirmed = {"at": "2026-12-08T09:12:44Z", "via": "terminal", "words": "test", "hash": strenv(H)}' "$DR_FILE"
    chmod 600 "$DR_FILE"
}

echo "-- state missing: no file"
out="$(dr status)"; rc=$?
check "no file: state missing" "STATE missing" "$out"
check_rc "no file: status exits 3" 3 "$rc"
check "no file: says what to do" "Set the data rules for this computer" "$out"
check "no file: the built-in vendors count as marked with every tag" "MARK vendor datadog phi,pii,baa (built-in, until the rules are set)" "$out"
check "no file: jira is in the built-in list" "MARK vendor jira phi,pii,baa" "$out"
check_rc "status creates no file" 1 "$([ -e "$DR_FILE" ] && echo 0 || echo 1)"
out="$(dr check --vendor datadog)"
check "missing: datadog is marked with every tag" "MARK vendor datadog phi,pii,baa" "$out"
out="$(dr check --source clickup)"
check "missing: a built-in name is marked as a source too" "MARK source clickup phi,pii,baa" "$out"
check "missing: an unknown vendor has no mark" "MARK vendor acmelogs none" "$(dr check --vendor acmelogs)"
out="$(dr check --profile claude-default --tags baa)"; rc=$?
check "missing: no profile may handle a tag" "DENIED claude-default" "$out"
check "missing: the reason names the state" "state missing" "$out"
check_rc "missing: a denied check exits 6" 6 "$rc"
out="$(dr check --profile claude-default --tags none)"; rc=$?
check "missing: work with no mark is allowed" "ALLOWED claude-default" "$out"
check_rc "missing: allowed exits 0" 0 "$rc"
out="$(dr check --declared sources --key ingest-x --read 'bash read.sh')"; rc=$?
check "missing: no declaration applies" "UNDECLARED SOURCE ingest-x" "$out"
check_rc "missing: undeclared exits 6" 6 "$rc"
check "status --json gives the state" "missing" "$(dr status --json | jq -r '.state')"

echo "-- state missing: a file that does not parse, an unknown version, a bad value"
mkdir -p "$(dirname "$DR_FILE")"
printf 'version: [1\n' >"$DR_FILE"
out="$(dr status)"
check "a file that does not parse: missing" "STATE missing" "$out"
check "the reason says it does not parse" "does not parse" "$out"
printf 'version: 2\nanswer: none\n' >"$DR_FILE"
check "an unknown version: missing" "unknown version" "$(dr status)"
printf 'version: 1\nanswer: maybe\n' >"$DR_FILE"
check "answer not none or protected: missing" "STATE missing" "$(dr status)"
printf 'version: 1\nanswer: protected\nprofiles:\n  p: {kind: claude, env: {}, verify: {check: claude-auth}, may_handle: [pci]}\n' >"$DR_FILE"
out="$(dr status)"
check "an unknown tag: missing" "STATE missing" "$out"
check "the reason names the tag" "unknown tag pci" "$out"
printf 'version: 1\nanswer: none\nmarks:\n  sources: {jira//acme: [phi]}\n' >"$DR_FILE"
out="$(dr status)"
check "a mark name with an empty part: missing" "STATE missing" "$out"
check "the reason names the bad name" "name jira//acme is not" "$out"

echo "-- state protected"
cat >"$DR_FILE" <<'EOF'
version: 1
answer: protected
orchestrator: blind
profiles:
  claude-default:
    kind: claude
    env: {}
    verify: {check: claude-auth, org_id: "org-team"}
    may_handle: []
  claude-enterprise:
    kind: claude
    env: {CLAUDE_CONFIG_DIR: "$HOME/.claude-enterprise"}
    verify: {check: claude-auth, org_id: "org-ent"}
    may_handle: [phi, pii, baa]
  opencode-bedrock:
    kind: opencode
    env: {AWS_PROFILE: "work"}
    args: ["-m", "amazon-bedrock/model"]
    verify: {check: opencode-provider, provider: amazon-bedrock}
    may_handle: [baa]
  odd-one:
    kind: claude
    env: {}
    verify: {check: crystal-ball}
    may_handle: [phi, pii, baa]
marks:
  sources:
    clickup: [baa]
    jira/acme: [phi, pii]
  vendors:
    datadog:
      tags: [baa]
      match: {hosts: ["datadoghq.com"], mcp: ["datadog"], commands: ["datadog-ci"]}
    acmelogs:
      tags: [pii]
      match: {hosts: ["logs.acme.example"]}
declared:
  sources:
    ingest-notes: {reads: none, cmd_sha256: "SRC_HASH"}
    ingest-old: none
  probes:
    monitor-build/ci-queue: {reads: none, cmd_sha256: "PROBE_HASH"}
  releases:
    monitor-slo/slo-checkout: {vendor: datadog, labels: [checkout, availability, target], read_sha256: "REL_HASH"}
EOF
SRC_HASH="$(printf '%s' 'bash notes.sh --since 1d' | dr_sha)"
PROBE_HASH="$(printf '%s' 'ci-queue --json' | dr_sha)"
REL_HASH="$(printf '%s' 'datadog-ci slo get checkout' | dr_sha)"
sed -i.bak -e "s/SRC_HASH/$SRC_HASH/" -e "s/PROBE_HASH/$PROBE_HASH/" -e "s/REL_HASH/$REL_HASH/" "$DR_FILE" && rm -f "$DR_FILE.bak"
dr_confirm
out="$(dr status)"; rc=$?
check "confirmed with profiles: state protected" "STATE protected" "$out"
check_rc "protected: status exits 0" 0 "$rc"
check "status names the file with ~ for the home folder" "FILE ~/" "$(dr status)"
check "status prints the confirmation" "CONFIRMED 2026-12-08T09:12:44Z via terminal" "$out"
check "status lists an allowed profile" "PROFILE claude-enterprise claude may handle phi,pii,baa" "$out"
check "status lists a profile that may handle nothing" "PROFILE claude-default claude may handle nothing" "$out"
check "status says an unknown verify check is never allowed" "PROFILE odd-one claude verify crystal-ball unknown: never allowed" "$out"
check "status lists the confirmed marks" "MARK vendor datadog baa" "$out"
check_absent "protected: the built-in list does not add marks" "MARK vendor sentry" "$out"
check "status warns of a declaration with no content hash" "WARNING declared sources ingest-old has no cmd_sha256: it never applies" "$out"
out="$(dr hash)"; rc=$?
check_rc "hash with no --read: usage, exit 2 (no command prints the value confirmed.hash must hold)" 2 "$rc"
check_absent "hash with no --read prints no file hash" "$(yq -r '.confirmed.hash' "$DR_FILE" | sed 's/^sha256://')" "$out"
check_eq "hash --read gives the hex sha256 of the text" "$SRC_HASH" "$(dr hash --read 'bash notes.sh --since 1d')"
check "status --json: a profile in force is allowed" "true" "$(dr status --json | jq -r '.profiles[] | select(.name == "claude-enterprise") | .allowed')"
check "status --json: a profile with an unknown verify check is not allowed" "false" "$(dr status --json | jq -r '.profiles[] | select(.name == "odd-one") | .allowed')"
check "status --json: a declaration in force is allowed" "true" "$(dr status --json | jq -r '.declared[] | select(.key == "ingest-notes") | .allowed')"
check "status --json: a declaration with no hash is not allowed" "false" "$(dr status --json | jq -r '.declared[] | select(.key == "ingest-old") | .allowed')"
out="$(dr check --profile claude-enterprise --tags phi,baa)"; rc=$?
check "an allowed profile may handle its tags" "ALLOWED claude-enterprise" "$out"
check_rc "allowed exits 0" 0 "$rc"
out="$(dr check --profile opencode-bedrock --tags pii,baa)"; rc=$?
check "a tag the profile does not cover is denied" "DENIED opencode-bedrock" "$out"
check "the reason names the missing tag" "pii" "$out"
check_rc "denied exits 6" 6 "$rc"
check "a profile that may handle nothing is denied" "DENIED claude-default" "$(dr check --profile claude-default --tags baa)"
out="$(dr check --profile odd-one --tags baa)"
check "an unknown verify check is denied" "DENIED odd-one" "$out"
check "the reason names the verify check" "verify check crystal-ball" "$out"
check "an unknown profile is denied" "DENIED nobody" "$(dr check --profile nobody --tags baa)"
check "a source mark" "MARK source clickup baa" "$(dr check --source clickup)"
check "a source instance adds its own mark to the slug's" "MARK source jira/acme phi,pii" "$(dr check --source jira/acme)"
check "a source with no mark" "MARK source github none" "$(dr check --source github)"
check "a vendor mark" "MARK vendor acmelogs pii" "$(dr check --vendor acmelogs)"
out="$(dr check --declared sources --key ingest-notes --read 'bash notes.sh --since 1d')"; rc=$?
check "a source declaration applies to the command it was confirmed for" "DECLARED sources ingest-notes reads none" "$out"
check_rc "declared exits 0" 0 "$rc"
out="$(dr check --declared sources --key ingest-notes --read 'bash clickup-pull.sh')"; rc=$?
check "the same lane name with another command: the declaration does not apply" "UNDECLARED SOURCE ingest-notes" "$out"
check "the reason says the command changed" "not the command it was confirmed for" "$out"
check_rc "undeclared exits 6" 6 "$rc"
check "a declaration with no content hash never applies" "UNDECLARED SOURCE ingest-old" "$(dr check --declared sources --key ingest-old --read 'x')"
check "a lane with no entry is undeclared" "UNDECLARED SOURCE ingest-new" "$(dr check --declared sources --key ingest-new --read 'x')"
check "a probe declaration applies to its command" "DECLARED probes monitor-build/ci-queue reads none" "$(dr check --declared probes --key monitor-build/ci-queue --read 'ci-queue --json')"
check "a probe whose command changed is undeclared" "UNDECLARED PROBE monitor-build/ci-queue" "$(dr check --declared probes --key monitor-build/ci-queue --read 'ci-queue --all')"
check "a release applies to its read, with its vendor and labels" "DECLARED releases monitor-slo/slo-checkout vendor datadog labels checkout,availability,target" "$(dr check --declared releases --key monitor-slo/slo-checkout --read 'datadog-ci slo get checkout')"
check "a release whose read changed is undeclared" "UNDECLARED RELEASE monitor-slo/slo-checkout" "$(dr check --declared releases --key monitor-slo/slo-checkout --read 'datadog-ci slo get checkout --group-by user')"
check "status lists a declaration" "DECLARED releases monitor-slo/slo-checkout vendor datadog labels checkout,availability,target" "$(dr status)"
check "status --json lists the profiles" "claude-enterprise" "$(dr status --json | jq -r '.profiles[].name')"
out="$(dr profiles)"
check "profiles lists the file's profiles" "PROFILE opencode-bedrock opencode may handle baa" "$out"
chmod 644 "$DR_FILE"
check "a file others may read: a warning" "WARNING the file mode is" "$(dr status)"
chmod 600 "$DR_FILE"
DR_SUM="$(cksum <"$DR_FILE")"
dr status >/dev/null; dr check --profile claude-enterprise --tags baa >/dev/null; dr check --declared sources --key ingest-notes --read x >/dev/null
check_eq "status and check never change the file" "$DR_SUM" "$(cksum <"$DR_FILE")"

echo "-- state unconfirmed"
cp "$DR_FILE" "$DR_TMP/confirmed.yaml"
yq -i '.profiles["claude-default"].may_handle = ["phi", "pii", "baa"]' "$DR_FILE"
out="$(dr status)"; rc=$?
check "a hand edit: state unconfirmed" "STATE unconfirmed" "$out"
check_rc "unconfirmed: status exits 3" 3 "$rc"
check "unconfirmed: says to confirm again" "The data rules changed. Confirm them again." "$out"
check "unconfirmed: status says a profile is not allowed yet" "PROFILE claude-enterprise claude may handle phi,pii,baa in the file: not allowed until the rules are confirmed" "$out"
check "unconfirmed: the hand-added tag is not allowed either" "PROFILE claude-default claude may handle phi,pii,baa in the file: not allowed until the rules are confirmed" "$out"
check "unconfirmed: profiles says a profile is not allowed yet" "PROFILE claude-enterprise claude may handle phi,pii,baa in the file: not allowed until the rules are confirmed" "$(dr profiles)"
check "unconfirmed: status says a declaration is not in force" "DECLARED sources ingest-notes reads none (not in force until the rules are confirmed)" "$out"
check "unconfirmed: the answer is not in force" "ANSWER protected (in the file: not in force until the rules are confirmed)" "$out"
check "unconfirmed: the orchestrator mode is not in force" "ORCHESTRATOR blind (in the file: not in force until the rules are confirmed)" "$out"
check "unconfirmed: the confirmation was for other content" "CONFIRMED 2026-12-08T09:12:44Z via terminal (for other content: the rules changed since)" "$out"
check "protected: the answer line has no note" "ANSWER protected
ORCHESTRATOR blind
CONFIRMED 2026-12-08T09:12:44Z via terminal
PROFILE" "$(cp "$DR_FILE" "$DR_TMP/edited.yaml"; cp "$DR_TMP/confirmed.yaml" "$DR_FILE"; dr status; cp "$DR_TMP/edited.yaml" "$DR_FILE")"
check "unconfirmed: status --json allows no profile" "false" "$(dr status --json | jq -r '[.profiles[].allowed] | unique | map(tostring) | join(",")')"
check "unconfirmed: status --json allows no declaration" "false" "$(dr status --json | jq -r '[.declared[].allowed] | unique | map(tostring) | join(",")')"
out="$(dr check --profile claude-default --tags baa)"; rc=$?
check "unconfirmed: the hand-added tag does not allow" "DENIED claude-default" "$out"
check_rc "unconfirmed: denied exits 6" 6 "$rc"
check "unconfirmed: even an earlier allowed profile is denied" "DENIED claude-enterprise" "$(dr check --profile claude-enterprise --tags baa)"
check "unconfirmed: no declaration applies" "UNDECLARED SOURCE ingest-notes" "$(dr check --declared sources --key ingest-notes --read 'bash notes.sh --since 1d')"
cp "$DR_TMP/confirmed.yaml" "$DR_FILE"
yq -i 'del(.marks.vendors.datadog)' "$DR_FILE"
check "unconfirmed with a hand-removed mark: the built-in list still marks it" "MARK vendor datadog phi,pii,baa" "$(dr check --vendor datadog)"
check "unconfirmed: the file's other marks still count" "MARK vendor acmelogs pii" "$(dr check --vendor acmelogs)"
check_absent "unconfirmed: the file's own mark is not called built-in" "MARK vendor acmelogs pii (built-in" "$(dr status)"
check "unconfirmed: sentry from the built-in list" "MARK vendor sentry phi,pii,baa" "$(dr check --vendor sentry)"
cp "$DR_TMP/confirmed.yaml" "$DR_FILE"
yq -i 'del(.confirmed)' "$DR_FILE"
out="$(dr status)"
check "a file never confirmed: unconfirmed" "STATE unconfirmed" "$out"
check_absent "no confirmed block: status does not say the rules changed" "the rules changed" "$out"
check_absent "no confirmed block: NEXT does not say the rules changed" "The data rules changed" "$out"
check "no confirmed block: NEXT says to confirm them" "NEXT The data rules were never confirmed. Confirm them." "$out"
check "no confirmed block: status --json reason_code never" "never" "$(dr status --json | jq -r '.reason_code')"
yq -i '.confirmed = {"at": "2026-12-08T09:12:44Z", "via": "terminal"}' "$DR_FILE"
out="$(dr status)"
check_absent "a confirmed block without hash: status does not say the rules changed" "the rules changed" "$out"
check "a confirmed block without hash: CONFIRMED says it has no hash" "CONFIRMED 2026-12-08T09:12:44Z via terminal (not confirmed: the file has no confirmed.hash)" "$out"
check "a confirmed block without hash: NEXT says to confirm them" "NEXT The data rules were never confirmed. Confirm them." "$out"
cp "$DR_TMP/confirmed.yaml" "$DR_FILE"
yq -i '.confirmed.hash = "sha256:0000"' "$DR_FILE"
out="$(dr status)"
check "a wrong hash: unconfirmed" "STATE unconfirmed" "$out"
check "a wrong hash: NEXT says the rules changed" "NEXT The data rules changed. Confirm them again." "$out"
check "a wrong hash: status --json reason_code changed" "changed" "$(dr status --json | jq -r '.reason_code')"

echo "-- state none"
printf 'version: 1\nanswer: none\norchestrator: blind\n' >"$DR_FILE"
dr_confirm
out="$(dr status)"; rc=$?
check "answer none, confirmed: state none" "STATE none" "$out"
check_rc "none: status exits 0" 0 "$rc"
out="$(dr check --profile claude-default --tags pii)"; rc=$?
check "none: no profile may handle a tag" "DENIED claude-default" "$out"
check "none: the reason says answer none" "answer none" "$out"
check_rc "none: denied exits 6" 6 "$rc"
check "none: unmarked work is allowed" "ALLOWED claude-default" "$(dr check --profile claude-default --tags none)"
check "none: the built-in list adds no mark" "MARK vendor datadog none" "$(dr check --vendor datadog)"

echo "-- profiles --detect"
mkdir -p "$DR_HOME/.claude-enterprise" "$DR_HOME/.claude-empty" "$DR_HOME/.codex"
printf '{}\n' >"$DR_HOME/.claude.json"
printf '{}\n' >"$DR_HOME/.claude-enterprise/.claude.json"
printf '{"loggedIn":true,"authMethod":"claude.ai","apiProvider":"firstParty","email":"someone@example.com","orgId":"org-team","orgName":"Example Team","subscriptionType":"team"}\n' >"$DR_STUB/claude-default.json"
printf '{"loggedIn":true,"authMethod":"claude.ai","apiProvider":"firstParty","email":"someone@example.com","orgId":"org-ent","orgName":"Example Ent","subscriptionType":"enterprise"}\n' >"$DR_STUB/claude-.claude-enterprise.json"
printf '[profiles.work]\nmodel = "x"\n' >"$DR_HOME/.codex/config.toml"
printf 'model = "y"\n' >"$DR_HOME/.codex/bedrock.config.toml"
printf 'API key configured - sk-proj***-7890\nAuthentication is checked when you send a request.\n' >"$DR_STUB/codex-login.txt"
printf '\033[0m\n\342\224\214  Credentials \033[90m~/.local/share/opencode/auth.json\n\342\224\202\n\342\227\217  Amazon Bedrock \033[90mapi\n\342\224\202\n\342\224\224  1 credentials\n' >"$DR_STUB/opencode-providers.txt"
out="$(dr profiles --detect)"; rc=$?
check_rc "detect exits 0" 0 "$rc"
check "detect: the normal Claude login" "PROFILE claude-default | claude | normal login (~/.claude.json) | Example Team (team)" "$out"
check "detect: another Claude config folder" "PROFILE claude-enterprise | claude | CLAUDE_CONFIG_DIR=~/.claude-enterprise | Example Ent (enterprise)" "$out"
check_absent "detect: a folder with no .claude.json is no profile" "claude-empty" "$out"
check "detect: emails are masked" "s***@example.com" "$out"
check_absent "detect: never the whole email" "someone@example.com" "$out"
check "detect: the Codex home" "PROFILE codex | codex | CODEX_HOME=~/.codex | API key" "$out"
check_absent "detect: never a token" "abcdef1234567890" "$out"
check "detect: a Codex profile file" "PROFILE codex-bedrock | codex | CODEX_HOME=~/.codex --profile bedrock" "$out"
check "detect: an older Codex profile section" "PROFILE codex-work | codex | CODEX_HOME=~/.codex --profile work" "$out"
check "detect: an OpenCode provider" "PROFILE opencode-amazon-bedrock | opencode | provider Amazon Bedrock" "$out"
out="$(env CLAUDE_CODE_USE_BEDROCK=1 AWS_PROFILE=work AWS_REGION=us-east-1 HOME="$DR_HOME" XDG_CONFIG_HOME="$DR_XDG" DR_STUB="$DR_STUB" PATH="$DR_BIN:$PATH" bash "$PLUGIN/scripts/data-rules.sh" profiles --detect 2>&1)"
check "detect: Claude on Bedrock from the shell's env" "PROFILE claude-bedrock | claude | CLAUDE_CODE_USE_BEDROCK=1 AWS_PROFILE=work AWS_REGION=us-east-1 | provider bedrock" "$out"
rm -f "$DR_STUB/claude-default.json"
check "detect: a Claude login that is not logged in" "PROFILE claude-default | claude | normal login (~/.claude.json) | not logged in" "$(dr profiles --detect)"
mkdir -p "$DR_TMP/onlyjq"; ln -s "$(command -v jq)" "$DR_TMP/onlyjq/jq"; ln -s "$(command -v yq)" "$DR_TMP/onlyjq/yq"
out="$(env -u CLAUDE_CONFIG_DIR -u CODEX_HOME HOME="$DR_HOME" XDG_CONFIG_HOME="$DR_XDG" PATH="$DR_TMP/onlyjq:/usr/bin:/bin" "$BASH" "$PLUGIN/scripts/data-rules.sh" profiles --detect 2>&1)"
check_absent "detect: a client not on PATH is skipped" "PROFILE opencode" "$out"

echo "-- profiles --detect: every name once"
DR_HOME2="$DR_TMP/home2"
mkdir -p "$DR_HOME2/.claude-bedrock" "$DR_HOME2/.claude-Work" "$DR_HOME2/.claude-work" "$DR_HOME2/.claude-default" "$DR_HOME2/.codex"
for d in "" /.claude-bedrock /.claude-Work /.claude-work /.claude-default; do printf '{}\n' >"$DR_HOME2$d/.claude.json"; done
printf 'model = "a"\n' >"$DR_HOME2/.codex/Work.config.toml"
printf 'model = "b"\n' >"$DR_HOME2/.codex/work.config.toml"
printf '\342\227\217  Amazon Bedrock \033[90mapi\n\342\227\217  amazon-bedrock \033[90mapi\n' >"$DR_STUB/opencode-providers.txt"
out="$(env -u CLAUDE_CONFIG_DIR -u CODEX_HOME -u CLAUDE_CODE_USE_VERTEX CLAUDE_CODE_USE_BEDROCK=1 HOME="$DR_HOME2" XDG_CONFIG_HOME="$DR_HOME2/.config" DR_STUB="$DR_STUB" PATH="$DR_BIN:$PATH" bash "$PLUGIN/scripts/data-rules.sh" profiles --detect 2>&1)"
check_eq "detect: no profile name is printed twice" "" "$(grep -o '^PROFILE [^ ]*' <<<"$out" | sort | uniq -d)"
check "detect: a folder with a fixed name gets claude-dir-" "PROFILE claude-dir-bedrock | claude | CLAUDE_CONFIG_DIR=~/.claude-bedrock" "$out"
check "detect: the shell's Bedrock keeps claude-bedrock" "PROFILE claude-bedrock | claude | CLAUDE_CODE_USE_BEDROCK=1" "$out"
check "detect: the folder ~/.claude-default gets claude-dir-default" "PROFILE claude-dir-default | claude | CLAUDE_CONFIG_DIR=~/.claude-default" "$out"
check "detect: two folders with one lower-case name: the second gets -2" "PROFILE claude-work-2 | claude" "$out"
check "detect: two Codex profiles with one lower-case name: the second gets -2" "PROFILE codex-work-2 | codex" "$out"
check "detect: two OpenCode providers with one slug: the second gets -2" "PROFILE opencode-amazon-bedrock-2 | opencode" "$out"

echo "-- usage"
out="$(dr nonsense)"; rc=$?
check_rc "an unknown command: usage, exit 2" 2 "$rc"
out="$(dr check --profile p --tags phi,pci)"; rc=$?
check_rc "an unknown tag in a check: exit 2" 2 "$rc"
out="$(dr check --source ClickUp)"; rc=$?
check_rc "a source name with upper case: usage, exit 2 (not the open answer)" 2 "$rc"
check_absent "a source name with upper case gives no MARK line" "MARK source" "$out"
out="$(dr check --vendor ' datadog')"; rc=$?
check_rc "a vendor name with a space: usage, exit 2" 2 "$rc"
out="$(dr check --profile p --tags ',')"; rc=$?
check_rc "a tag list with no tag: usage, exit 2 (not ALLOWED)" 2 "$rc"
check_absent "a tag list with no tag is not ALLOWED" "ALLOWED" "$out"
out="$(dr check --profile p --tags ' ')"; rc=$?
check_rc "a tag list of a space: usage, exit 2" 2 "$rc"
check_rc "a source instance name still checks" 0 "$(dr check --source jira/acme >/dev/null; echo $?)"
for args in "--source jira//acme" "--source jira/./acme" "--vendor datadog/../x" "--source jira/acme/"; do
    # shellcheck disable=SC2086  # the words of one test case
    out="$(dr check $args)"; rc=$?
    check_rc "check $args: an empty, . or .. part: usage, exit 2" 2 "$rc"
    check_absent "check $args: no MARK line" "MARK" "$out"
done
for args in "--source acme --vendor datadog" "--profile p --tags none --vendor datadog" "--profile p --tags phi --tags none" \
    "--vendor datadog --vendor acme" "--source acme --key k" "--source acme --source b" "--declared sources --key k --key j --read x" \
    "--declared sources --key k --read x --source acme" "--profile p --tags none --read x"; do
    # shellcheck disable=SC2086  # the words of one test case
    out="$(dr check $args)"; rc=$?
    check_rc "check $args: two questions or a repeated flag: usage, exit 2" 2 "$rc"
    check_absent "check $args: no ALLOWED line" "ALLOWED" "$out"
    check_absent "check $args: no MARK line" "MARK" "$out"
done

echo "-- names under a marked name"
cat >"$DR_FILE" <<'YAML'
version: 1
answer: protected
orchestrator: blind
marks:
  sources:
    jira/acme: [phi]
  vendors:
    acmelogs: {tags: [pii]}
YAML
dr_confirm
check "protected: the file is confirmed" "STATE protected" "$(dr status)"
check "protected: a source under a marked source gets its mark" "MARK source jira/acme/team phi" "$(dr check --source jira/acme/team)"
check "protected: a vendor under a marked vendor gets its mark" "MARK vendor acmelogs/eu pii" "$(dr check --vendor acmelogs/eu)"
check "protected: an unmarked source stays none" "MARK source jira/other none" "$(dr check --source jira/other)"
rm -f "$DR_FILE"
check "missing: a vendor under a built-in vendor gets its mark" "MARK vendor datadog/eu phi,pii,baa" "$(dr check --vendor datadog/eu)"
check "missing: a deeper source under a built-in source gets its mark" "MARK source jira/acme/team phi,pii,baa" "$(dr check --source jira/acme/team)"

rm -rf "${DR_TMP:?}"
