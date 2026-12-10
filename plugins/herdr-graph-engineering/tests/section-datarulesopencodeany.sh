#!/usr/bin/env bash
# section-datarulesopencodeany.sh -- sourced by run-tests.sh; do not run standalone.
# Data rules: an OpenCode profile whose provider gets its credentials from the environment or an SDK
# (no stored login in `opencode providers list`), and verify.provider any, chosen only in the setup
# dialog: profiles --detect, pick, verify --self and the typed line of the setup.
# shellcheck disable=SC2016  # single quotes: literal text
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }
echo "== data rules: opencode providers from the environment, provider any =="

OA_TMP="$(cd "$(mktemp -d)" && pwd -P)"
OA_HOME="$OA_TMP/home" OA_XDG="$OA_TMP/home/.config" OA_BIN="$OA_TMP/bin" OA_STUB="$OA_TMP/stub"
mkdir -p "$OA_HOME" "$OA_XDG" "$OA_BIN" "$OA_STUB" "$OA_TMP/state"
OA_FILE="$OA_XDG/herdr-graph/data-rules.yaml"

# stub opencode: `providers list` prints $OA_STUB/providers.txt, `models` prints $OA_STUB/models.txt
cat >"$OA_BIN/opencode" <<'EOF'
#!/usr/bin/env bash
case "$1 ${2:-}" in
    "providers list") cat "$OA_STUB/providers.txt" ;;
    "models ") cat "$OA_STUB/models.txt" ;;
    *) exit 2 ;;
esac
EOF
# stub aws: `sts get-caller-identity` prints an account id and exits with $OA_STUB/aws-rc
cat >"$OA_BIN/aws" <<'EOF'
#!/usr/bin/env bash
[ "$1 $2" = "sts get-caller-identity" ] || exit 2
printf '{"UserId":"AIDAEXAMPLE","Account":"000011112222","Arn":"arn:aws:sts::000011112222:assumed-role/x"}\n'
exit "$(cat "$OA_STUB/aws-rc")"
EOF
# claude and codex find nothing here
printf '#!/usr/bin/env bash\nexit 1\n' >"$OA_BIN/claude"
printf '#!/usr/bin/env bash\nexit 1\n' >"$OA_BIN/codex"
chmod +x "$OA_BIN/opencode" "$OA_BIN/aws" "$OA_BIN/claude" "$OA_BIN/codex"
# the real answer with no stored login: 0 credentials
printf '\033[0m\n\342\224\214  Credentials \033[90m~/.local/share/opencode/auth.json\n\342\224\202\n\342\224\224  0 credentials\n' >"$OA_STUB/providers.txt"
printf 'opencode/free-model\namazon-bedrock/model-x\namazon-bedrock/model-y\n' >"$OA_STUB/models.txt"
printf '0\n' >"$OA_STUB/aws-rc"

oa_env() { # the scratch environment: no account selector of the host leaks in
    env -u CLAUDE_CONFIG_DIR -u CODEX_HOME -u CLAUDE_CODE_USE_BEDROCK -u CLAUDE_CODE_USE_VERTEX -u AWS_PROFILE -u AWS_REGION \
        -u ANTHROPIC_API_KEY -u HERDR_GRAPH_PROFILE -u HERDR_GRAPH_VERIFY_FILE -u OPENCODE_CONFIG -u HERDR_PANE_ID \
        HOME="$OA_HOME" XDG_CONFIG_HOME="$OA_XDG" XDG_STATE_HOME="$OA_TMP/state" OA_STUB="$OA_STUB" PATH="$OA_BIN:$PATH" "$@"
}
oar() { oa_env bash "$PLUGIN/scripts/data-rules.sh" "$@" </dev/null 2>&1; }
oa_confirm() { # confirmed.hash for the file as it stands
    local h
    h="$(yq -o=json '.' "$OA_FILE" | jq -S -c 'del(.confirmed)' | { if command -v sha256sum >/dev/null 2>&1; then sha256sum; else shasum -a 256; fi; } | cut -d' ' -f1)"
    H="sha256:$h" yq -i '.confirmed = {"at": "2026-12-08T09:12:44Z", "via": "terminal", "words": "test", "hash": strenv(H)}' "$OA_FILE"
    chmod 600 "$OA_FILE"
}
oa_rules() {
    mkdir -p "$OA_XDG/herdr-graph"
    cat >"$OA_FILE" <<'EOF'
version: 1
answer: protected
orchestrator: blind
profiles:
  opencode-amazon-bedrock:
    kind: opencode
    env: {AWS_PROFILE: "work"}
    args: ["-m", "amazon-bedrock/model-x"]
    verify: {check: opencode-provider, provider: amazon-bedrock}
    may_handle: [phi]
  opencode-any:
    kind: opencode
    env: {AWS_PROFILE: "work"}
    verify: {check: opencode-provider, provider: any}
    may_handle: [pii]
  opencode-noprov:
    kind: opencode
    env: {}
    verify: {check: opencode-provider}
    may_handle: [baa]
EOF
    oa_confirm
}

echo "-- profiles --detect: a provider with credentials from the environment, and any"
out="$(oa_env AWS_PROFILE=work bash "$PLUGIN/scripts/data-rules.sh" profiles --detect 2>&1)"
check "detect: a provider of opencode models with no stored login" "PROFILE opencode-amazon-bedrock | opencode | provider amazon-bedrock, AWS_PROFILE=work | credentials from the environment" "$out"
check "detect: any provider is offered" "PROFILE opencode-any | opencode | any provider, AWS_PROFILE=work | any provider opencode can use" "$out"
check_absent "detect: opencode's own free models are no provider" "opencode-opencode" "$out"
check_absent "detect: no 'no provider' line when a provider is found" "no provider" "$out"
printf 'opencode/free-model\n' >"$OA_STUB/models.txt"
out="$(oar profiles --detect)"
check "detect: nothing found still says no provider" "PROFILE opencode | opencode | no provider | not logged in" "$out"
printf 'opencode/free-model\namazon-bedrock/model-x\namazon-bedrock/model-y\n' >"$OA_STUB/models.txt"

echo "-- pick: provider any, and the rules that stay"
oa_rules
out="$(oar pick --kind opencode --tags pii)"; rc=$?
check_rc "pick: a profile with provider any may start" 0 "$rc"
check "pick: it names the profile" "PROFILE opencode-any" "$out"
yq -i '.profiles.opencode-any.args = ["-m", "google-vertex/model-z"]' "$OA_FILE"; oa_confirm
out="$(oar pick --kind opencode --tags pii)"; rc=$?
check_rc "pick: provider any takes a model of any provider" 0 "$rc"
check "pick: with its model" "ARG google-vertex/model-z" "$out"
yq -i '.profiles.opencode-amazon-bedrock.args = ["-m", "openai/gpt"]' "$OA_FILE"; oa_confirm
out="$(oar pick --kind opencode --tags phi)"; rc=$?
check_rc "pick: a model of another provider than the named one: no profile" 6 "$rc"
check "pick: it names the mismatch" "not amazon-bedrock" "$out"
out="$(oar pick --kind opencode --tags baa)"; rc=$?
check_rc "pick: a profile with no provider stays refused" 6 "$rc"
check "pick: it says why" "names no provider" "$out"
oa_rules
yq -i '.profiles.opencode-any.verify.check = "opencode-anything"' "$OA_FILE"; oa_confirm
check_rc "pick: an unknown check stays refused" 6 "$(oar pick --kind opencode --tags pii >/dev/null; echo $?)"
oa_rules
yq -i 'del(.profiles.opencode-any.verify)' "$OA_FILE"; oa_confirm
check_rc "pick: a profile with no verify check stays refused" 6 "$(oar pick --kind opencode --tags pii >/dev/null; echo $?)"

echo "-- verify --self: credentials from the environment"
oa_rules
VF="$OA_TMP/verify/agent.json"
ov() { # PROFILE ENV-ASSIGNMENTS...: the agent's own check; prints result|reason
    local p="$1"
    shift
    rm -f "$VF"
    oa_env HERDR_GRAPH_PROFILE="$p" HERDR_GRAPH_VERIFY_FILE="$VF" "$@" bash "$PLUGIN/scripts/data-rules.sh" verify --self </dev/null >/dev/null 2>&1
    printf '%s|%s\n' "$(jq -r '.result // ""' "$VF" 2>/dev/null)" "$(jq -r '.reason // ""' "$VF" 2>/dev/null)"
}
out="$(ov opencode-amazon-bedrock AWS_PROFILE=work)"
check "bedrock with 0 credentials, models listed, the AWS chain works: VERIFIED" "VERIFIED|provider amazon-bedrock, credentials from the AWS credential chain" "$out"
check_absent "the verify file never holds the account id" "000011112222" "$(cat "$VF")"
printf '255\n' >"$OA_STUB/aws-rc"
check "bedrock: the AWS chain fails (session expired): MISMATCH" "MISMATCH|provider amazon-bedrock: the AWS credential chain gives no working credentials" "$(ov opencode-amazon-bedrock AWS_PROFILE=work)"
printf '0\n' >"$OA_STUB/aws-rc"
check "bedrock: another AWS_PROFILE: MISMATCH" "MISMATCH|env AWS_PROFILE" "$(ov opencode-amazon-bedrock AWS_PROFILE=play)"
printf 'opencode/free-model\ngoogle-vertex/model-z\n' >"$OA_STUB/models.txt"
check "a named provider opencode cannot use: MISMATCH" "MISMATCH|provider amazon-bedrock is not logged in in opencode" "$(ov opencode-amazon-bedrock AWS_PROFILE=work)"
check "any: a provider with credentials from the environment: VERIFIED" "VERIFIED|any provider: provider google-vertex has credentials from the environment" "$(ov opencode-any AWS_PROFILE=work)"
printf 'opencode/free-model\n' >"$OA_STUB/models.txt"
check "any: only opencode's free models: MISMATCH" "MISMATCH|opencode has no provider it can use" "$(ov opencode-any AWS_PROFILE=work)"
printf '\342\224\214  Credentials\n\342\227\217  Anthropic \033[90moauth\033[0m\n' >"$OA_STUB/providers.txt"
check "any: a stored login: VERIFIED" "VERIFIED|any provider: provider anthropic is logged in" "$(ov opencode-any AWS_PROFILE=work)"
yq -i '.profiles.opencode-any.args = ["-m", "amazon-bedrock/model-x"]' "$OA_FILE"; oa_confirm
check "any with a model: the model's provider is checked" "MISMATCH|provider amazon-bedrock is not logged in in opencode" "$(ov opencode-any AWS_PROFILE=work)"
printf 'opencode/free-model\namazon-bedrock/model-x\n' >"$OA_STUB/models.txt"
check "any with a model of a provider from the environment: VERIFIED" "VERIFIED|provider amazon-bedrock, credentials from the AWS credential chain" "$(ov opencode-any AWS_PROFILE=work)"
printf '\033[0m\n\342\224\214  Credentials \033[90m~/.local/share/opencode/auth.json\n\342\224\202\n\342\224\224  0 credentials\n' >"$OA_STUB/providers.txt"
printf 'opencode/free-model\namazon-bedrock/model-x\namazon-bedrock/model-y\n' >"$OA_STUB/models.txt"

echo "-- verify --self: the check's own opencode calls start no nested self check"
# opencode loads its plugin, which runs the self check when both variables are set: this stub does
# the same (bounded), and counts each nested start
mv "$OA_BIN/opencode" "$OA_BIN/opencode.plain"
cat >"$OA_BIN/opencode" <<'EOF'
#!/usr/bin/env bash
if [ -n "${HERDR_GRAPH_PROFILE:-}" ] && [ -n "${HERDR_GRAPH_VERIFY_FILE:-}" ]; then
    echo nested >>"$OA_STUB/nested"
    [ "$(wc -l <"$OA_STUB/nested")" -gt 4 ] || bash "$OA_PLUGIN/scripts/data-rules.sh" verify --self </dev/null >/dev/null 2>&1
fi
exec "$0.plain" "$@"
EOF
chmod +x "$OA_BIN/opencode"
rm -f "$OA_STUB/nested"
out="$(ov opencode-any AWS_PROFILE=work OA_PLUGIN="$PLUGIN")"
check "no nested self check: the result stands" "VERIFIED|provider amazon-bedrock" "$out"
check_eq "no nested self check: opencode ran without the self check variables" "0" "$(cat "$OA_STUB/nested" 2>/dev/null | wc -l | tr -d ' ')"
mv -f "$OA_BIN/opencode.plain" "$OA_BIN/opencode"

echo "-- setup: provider any is the user's choice in the terminal, named in the typed line"
rm -f "$OA_FILE"
OA_TTY=0
if script -qec true /dev/null >/dev/null 2>&1 </dev/null; then OA_TTY=linux
elif script -q /dev/null true >/dev/null 2>&1 </dev/null; then OA_TTY=bsd; fi
oa_tty() {
    local input="$1" cmd a
    shift
    cmd="bash $(printf '%q' "$PLUGIN/scripts/data-rules.sh")"
    for a in "$@"; do cmd="$cmd $(printf '%q' "$a")"; done
    case "$OA_TTY" in
        linux) printf '%b' "$input" | oa_env AWS_PROFILE=work script -qec "$cmd" /dev/null 2>&1 | tr -d '\r' ;;
        bsd) printf '%b' "$input" | oa_env AWS_PROFILE=work script -q /dev/null bash -c "$cmd" 2>&1 | tr -d '\r' ;;
    esac
}
if [ "$OA_TTY" = 0 ]; then
    echo "skip the terminal dialog cases: no script(1) here gives a terminal"
else
    line="I confirm: opencode-any may handle phi data, opencode-any on any provider."
    out="$(oa_tty "yes\n2\nphi\nI confirm: opencode-any may handle phi data.\n" setup)"
    check "the summary says the profile runs on any provider" "opencode-any may run on any provider opencode can use." "$out"
    check "the line to type names any provider" "$line" "$out"
    check "the line without any provider saves nothing" "The text is not the same. Nothing is saved." "$out"
    check_rc "and writes no file" 1 "$([ -e "$OA_FILE" ] && echo 0 || echo 1)"
    out="$(oa_tty "yes\n2\nphi\n$line\nnone\nnone\n" setup)"
    check "the typed line saves it" "Saved." "$out"
    check_eq "the profile verifies any provider" "opencode-provider any" "$(yq -r '.profiles["opencode-any"].verify | .check + " " + .provider' "$OA_FILE")"
    check_eq "the profile keeps the AWS_PROFILE of the shell" "work" "$(yq -r '.profiles["opencode-any"].env.AWS_PROFILE' "$OA_FILE")"
    check "pick starts it" "PROFILE opencode-any" "$(oar pick --kind opencode --tags phi)"
    out="$(oa_tty "yes\nadd\nmy-oc\nopencode\nnone\nany\n3\nphi\nI confirm: my-oc may handle phi data, my-oc on any provider.\nnone\nnone\n" setup)"
    check "add: an opencode profile asks for a provider or any" "or any for any provider opencode can use" "$out"
    check_eq "add: the added profile verifies any provider" "any" "$(yq -r '.profiles["my-oc"].verify.provider' "$OA_FILE")"
fi
out="$(oar setup --words "opencode-any on any provider")"; rc=$?
check_rc "setup --words is no way to choose any provider (exit 6)" 6 "$rc"

rm -rf "$OA_TMP"
