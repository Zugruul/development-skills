#!/usr/bin/env bash
# section-datarulesopencodeconfig.sh -- sourced by run-tests.sh; do not run standalone.
# Data rules: OpenCode's amazon-bedrock provider with its AWS profile (and region) in opencode's own
# config (provider.amazon-bedrock.options), no AWS_PROFILE in the env: verify --self checks that AWS
# profile, profiles --detect reports it; AWS_PROFILE still wins.
# shellcheck disable=SC2016  # single quotes: literal text
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }
echo "== data rules: opencode amazon-bedrock with the AWS profile in the opencode config =="

OC_TMP="$(cd "$(mktemp -d)" && pwd -P)"
OC_HOME="$OC_TMP/home" OC_XDG="$OC_TMP/home/.config" OC_BIN="$OC_TMP/bin" OC_STUB="$OC_TMP/stub"
OC_PROJ="$OC_TMP/proj"
mkdir -p "$OC_HOME" "$OC_XDG/opencode" "$OC_BIN" "$OC_STUB" "$OC_TMP/state" "$OC_PROJ/.git" "$OC_PROJ/sub"
OC_FILE="$OC_XDG/herdr-graph/data-rules.yaml"

# stub opencode: no stored login, models of amazon-bedrock
cat >"$OC_BIN/opencode" <<'EOF'
#!/usr/bin/env bash
case "$1 ${2:-}" in
    "providers list") printf '\342\224\214  Credentials\n\342\224\224  0 credentials\n' ;;
    "models ") printf 'opencode/free-model\namazon-bedrock/model-x\n' ;;
    *) exit 2 ;;
esac
EOF
# stub aws: logs its args; --profile P works when P is in $OC_STUB/good, the default chain when
# $OC_STUB/chain-ok exists; it always prints an account id
cat >"$OC_BIN/aws" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$OC_STUB/aws-args"
[ "$1 $2" = "sts get-caller-identity" ] || exit 2
printf '{"Account":"000011112222"}\n'
p=""
while [ $# -gt 0 ]; do [ "$1" = --profile ] && p="$2"; shift; done
if [ -n "$p" ]; then grep -qx -- "$p" "$OC_STUB/good" 2>/dev/null && exit 0; exit 255; fi
[ -e "$OC_STUB/chain-ok" ] && exit 0
exit 255
EOF
printf '#!/usr/bin/env bash\nexit 1\n' >"$OC_BIN/claude"
printf '#!/usr/bin/env bash\nexit 1\n' >"$OC_BIN/codex"
chmod +x "$OC_BIN/opencode" "$OC_BIN/aws" "$OC_BIN/claude" "$OC_BIN/codex"
printf 'cfg-prof\nproj-prof\n' >"$OC_STUB/good"

# the global config: JSONC with comments, a trailing comma and a // inside a string
cat >"$OC_XDG/opencode/opencode.jsonc" <<'EOF'
{
  // the provider's own options
  "$schema": "https://opencode.ai/config.json",
  "provider": {
    "amazon-bedrock": {
      /* the AWS profile and region */
      "options": { "profile": "cfg-prof", "region": "us-west-2", },
    },
  },
}
EOF

oc_env() {
    env -u CLAUDE_CONFIG_DIR -u CODEX_HOME -u CLAUDE_CODE_USE_BEDROCK -u CLAUDE_CODE_USE_VERTEX -u AWS_PROFILE -u AWS_REGION \
        -u ANTHROPIC_API_KEY -u HERDR_GRAPH_PROFILE -u HERDR_GRAPH_VERIFY_FILE -u OPENCODE_CONFIG -u HERDR_PANE_ID \
        HOME="$OC_HOME" XDG_CONFIG_HOME="$OC_XDG" XDG_STATE_HOME="$OC_TMP/state" OC_STUB="$OC_STUB" PATH="$OC_BIN:$PATH" "$@"
}
mkdir -p "$OC_XDG/herdr-graph"
cat >"$OC_FILE" <<'EOF'
version: 1
answer: protected
orchestrator: blind
profiles:
  opencode-amazon-bedrock:
    kind: opencode
    env: {}
    verify: {check: opencode-provider, provider: amazon-bedrock}
    may_handle: [phi]
  opencode-any:
    kind: opencode
    env: {}
    verify: {check: opencode-provider, provider: any}
    may_handle: [pii]
  opencode-env:
    kind: opencode
    env: {AWS_PROFILE: "env-prof"}
    verify: {check: opencode-provider, provider: amazon-bedrock}
    may_handle: [baa]
EOF
h="$(yq -o=json '.' "$OC_FILE" | jq -S -c 'del(.confirmed)' | { if command -v sha256sum >/dev/null 2>&1; then sha256sum; else shasum -a 256; fi; } | cut -d' ' -f1)"
H="sha256:$h" yq -i '.confirmed = {"at": "2026-12-08T09:12:44Z", "via": "terminal", "words": "test", "hash": strenv(H)}' "$OC_FILE"
chmod 600 "$OC_FILE"

VF="$OC_TMP/verify/agent.json"
ocv() { # DIR PROFILE ENV-ASSIGNMENTS...: the agent's own check in DIR; prints result|reason
    local d="$1" p="$2"
    shift 2
    rm -f "$VF" "$OC_STUB/aws-args"
    (cd "$d" && oc_env HERDR_GRAPH_PROFILE="$p" HERDR_GRAPH_VERIFY_FILE="$VF" "$@" bash "$PLUGIN/scripts/data-rules.sh" verify --self </dev/null >/dev/null 2>&1)
    printf '%s|%s\n' "$(jq -r '.result // ""' "$VF" 2>/dev/null)" "$(jq -r '.reason // ""' "$VF" 2>/dev/null)"
}

echo "-- verify --self: the AWS profile of the opencode config"
out="$(ocv "$OC_TMP" opencode-any)"
check "any: the profile in the opencode config works: VERIFIED" "VERIFIED|any provider: provider amazon-bedrock, credentials from the AWS profile in the opencode config" "$out"
check "the check runs with that profile and region" "sts get-caller-identity --profile cfg-prof --region us-west-2" "$(cat "$OC_STUB/aws-args")"
check_absent "the verify file never holds the account id" "000011112222" "$(cat "$VF")"
check_absent "the verify file never holds the profile name" "cfg-prof" "$(cat "$VF")"
check "named amazon-bedrock: VERIFIED" "VERIFIED|provider amazon-bedrock, credentials from the AWS profile in the opencode config" "$(ocv "$OC_TMP" opencode-amazon-bedrock)"
printf 'other\n' >"$OC_STUB/good"
check "the profile's session expired: MISMATCH that says to log in again" "MISMATCH|provider amazon-bedrock: the AWS profile in the opencode config gives no working credentials (log in with the AWS CLI again" "$(ocv "$OC_TMP" opencode-amazon-bedrock)"
check "any with no working provider: MISMATCH" "MISMATCH|provider amazon-bedrock: the AWS profile in the opencode config" "$(ocv "$OC_TMP" opencode-any)"
printf 'cfg-prof\nproj-prof\n' >"$OC_STUB/good"

echo "-- AWS_PROFILE in the env wins"
out="$(ocv "$OC_TMP" opencode-env AWS_PROFILE=env-prof)"
check "AWS_PROFILE set, the default chain fails: MISMATCH" "MISMATCH|provider amazon-bedrock: the AWS credential chain gives no working credentials" "$out"
check_absent "AWS_PROFILE set: the config's profile is not used" "--profile" "$(cat "$OC_STUB/aws-args")"
touch "$OC_STUB/chain-ok"
check "AWS_PROFILE set, the chain works: VERIFIED" "VERIFIED|provider amazon-bedrock, credentials from the AWS credential chain" "$(ocv "$OC_TMP" opencode-env AWS_PROFILE=env-prof)"
rm -f "$OC_STUB/chain-ok"

echo "-- the project's config wins over the global one"
printf '{"provider": {"amazon-bedrock": {"options": {"profile": "proj-prof"}}}}\n' >"$OC_PROJ/opencode.json"
check "project config: VERIFIED" "VERIFIED|provider amazon-bedrock, credentials from the AWS profile in the opencode config" "$(ocv "$OC_PROJ/sub" opencode-amazon-bedrock)"
check "project config: its profile, the global region" "--profile proj-prof --region us-west-2" "$(cat "$OC_STUB/aws-args")"

echo "-- no usable profile in the config: the default chain, as before"
printf '{"provider": {"amazon-bedrock": {"options": {"profile": "{env:SOME_VAR}"}}}}\n' >"$OC_PROJ/opencode.json"
mv "$OC_XDG/opencode/opencode.jsonc" "$OC_TMP/global.jsonc"
check "a substituted value is skipped: the chain fails, MISMATCH" "MISMATCH|provider amazon-bedrock: the AWS credential chain gives no working credentials" "$(ocv "$OC_PROJ" opencode-any)"
check_absent "no --profile then" "--profile" "$(cat "$OC_STUB/aws-args")"
rm -f "$OC_PROJ/opencode.json"
check "no config: the chain fails, MISMATCH" "MISMATCH|provider amazon-bedrock: the AWS credential chain gives no working credentials" "$(ocv "$OC_TMP" opencode-amazon-bedrock)"
mv "$OC_TMP/global.jsonc" "$OC_XDG/opencode/opencode.jsonc"

echo "-- profiles --detect"
out="$(cd "$OC_TMP" && oc_env bash "$PLUGIN/scripts/data-rules.sh" profiles --detect 2>&1)"
check "detect: Bedrock with the AWS profile of the opencode config" "PROFILE opencode-amazon-bedrock | opencode | provider amazon-bedrock, AWS profile from the opencode config | credentials from the opencode config" "$out"
check_absent "detect: the profile name is not printed" "cfg-prof" "$out"
out="$(cd "$OC_TMP" && oc_env AWS_PROFILE=env-prof bash "$PLUGIN/scripts/data-rules.sh" profiles --detect 2>&1)"
check "detect: AWS_PROFILE set keeps the env row" "PROFILE opencode-amazon-bedrock | opencode | provider amazon-bedrock, AWS_PROFILE=env-prof | credentials from the environment" "$out"

rm -rf "$OC_TMP"
