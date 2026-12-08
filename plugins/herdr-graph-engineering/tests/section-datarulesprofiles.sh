#!/usr/bin/env bash
# section-datarulesprofiles.sh -- sourced by run-tests.sh; do not run standalone.
# Data rules, phase 3: agent profiles at start. data-rules.sh pick (the profile of a kind that may
# handle the tags, its env with ~ and $HOME expanded), kind.sh --data (only kinds with an allowed
# profile; NO ALLOWED PROFILE; diversity by profile), data-rules.sh verify --self (the started
# agent's own check, in its own env, to its verify file) and its hooks for the three clients.
# shellcheck disable=SC2016  # single quotes: literal text
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }
echo "== data rules: agent profiles at start =="

DP_TMP="$(cd "$(mktemp -d)" && pwd -P)"
DP_HOME="$DP_TMP/home" DP_XDG="$DP_TMP/home/.config" DP_BIN="$DP_TMP/bin" DP_STUB="$DP_TMP/stub"
mkdir -p "$DP_HOME/.claude-enterprise" "$DP_XDG" "$DP_BIN" "$DP_STUB"
DP_FILE="$DP_XDG/herdr-graph/data-rules.yaml"

# stub claude: `claude auth status --json` prints $DP_STUB/claude-<config folder name>.json
cat >"$DP_BIN/claude" <<'EOF'
#!/usr/bin/env bash
[ "$1 $2" = "auth status" ] || exit 0
if [ "${CLAUDE_CODE_USE_BEDROCK:-}" = 1 ]; then printf '{"loggedIn":true,"authMethod":"third_party","apiProvider":"bedrock"}\n'; exit 0; fi
n=default; [ -z "${CLAUDE_CONFIG_DIR:-}" ] || n="$(basename "$CLAUDE_CONFIG_DIR")"
f="$DP_STUB/claude-$n.json"
if [ -f "$f" ]; then cat "$f"; else printf '{"loggedIn":false,"authMethod":"none","apiProvider":"firstParty"}\n'; exit 1; fi
EOF
cat >"$DP_BIN/codex" <<'EOF'
#!/usr/bin/env bash
[ "$1 $2" = "login status" ] || exit 0
cat "$DP_STUB/codex-login.txt" >&2
EOF
cat >"$DP_BIN/opencode" <<'EOF'
#!/usr/bin/env bash
[ "$1 $2" = "providers list" ] || exit 0
cat "$DP_STUB/opencode-providers.txt"
EOF
chmod +x "$DP_BIN/claude" "$DP_BIN/codex" "$DP_BIN/opencode"
printf '{"loggedIn":true,"authMethod":"claude.ai","apiProvider":"firstParty","orgId":"org-team","orgName":"Team"}\n' >"$DP_STUB/claude-default.json"
printf '{"loggedIn":true,"authMethod":"claude.ai","apiProvider":"firstParty","orgId":"org-ent","orgName":"Ent"}\n' >"$DP_STUB/claude-.claude-enterprise.json"
printf 'Logged in using ChatGPT\n' >"$DP_STUB/codex-login.txt"
printf '\342\224\214  Credentials\n\342\227\217  Amazon Bedrock \033[90menv\033[0m\n' >"$DP_STUB/opencode-providers.txt"

dp_env() { # the scratch environment: no account selector of the host leaks in
    env -u CLAUDE_CONFIG_DIR -u CODEX_HOME -u CLAUDE_CODE_USE_BEDROCK -u CLAUDE_CODE_USE_VERTEX -u AWS_PROFILE -u AWS_REGION \
        -u ANTHROPIC_API_KEY -u HERDR_GRAPH_PROFILE -u HERDR_GRAPH_VERIFY_FILE -u OPENCODE_CONFIG \
        HOME="$DP_HOME" XDG_CONFIG_HOME="$DP_XDG" DP_STUB="$DP_STUB" PATH="$DP_BIN:$PATH" "$@"
}
dpr() { dp_env bash "$PLUGIN/scripts/data-rules.sh" "$@" 2>&1; }
dp_confirm() { # confirmed.hash for the file as it stands
    local h
    h="$( yq -o=json '.' "$DP_FILE" | jq -S -c 'del(.confirmed)' | { if command -v sha256sum >/dev/null 2>&1; then sha256sum; else shasum -a 256; fi; } | cut -d' ' -f1)"
    H="sha256:$h" yq -i '.confirmed = {"at": "2026-12-08T09:12:44Z", "via": "terminal", "words": "test", "hash": strenv(H)}' "$DP_FILE"
    chmod 600 "$DP_FILE"
}
dp_rules() { # the protected rules of the plan's example: claude-enterprise and opencode-bedrock may handle every tag
    mkdir -p "$DP_XDG/herdr-graph"
    cat >"$DP_FILE" <<'EOF'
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
  opencode-bedrock:
    kind: opencode
    env: {AWS_PROFILE: "work", AWS_CONFIG_FILE: "$HOME/.aws/config"}
    args: ["-m", "amazon-bedrock/model-x"]
    verify: {check: opencode-provider, provider: amazon-bedrock}
    may_handle: [phi, pii, baa]
  codex-pii:
    kind: codex
    env: {CODEX_HOME: "~/.codex"}
    verify: {check: codex-login}
    may_handle: [pii]
EOF
    dp_confirm
}

echo "-- pick: the profile of a kind for the tags"
dp_rules
out="$(dpr pick --kind claude --tags phi,baa)"; rc=$?
check_rc "pick: an allowed profile exits 0" 0 "$rc"
check "pick: the claude profile that may handle phi and baa" "PROFILE claude-enterprise" "$out"
check "pick: ~ in an env value is expanded" "ENV CLAUDE_CONFIG_DIR=$DP_HOME/.claude-enterprise" "$out"
out="$(dpr pick --kind opencode --tags phi)"
check "pick: \$HOME in an env value is expanded" "ENV AWS_CONFIG_FILE=$DP_HOME/.aws/config" "$out"
check "pick: the profile's args, one line each" "ARG amazon-bedrock/model-x" "$out"
out="$(dpr pick --kind codex --tags phi)"; rc=$?
check_rc "pick: no profile of the kind covers the tags: exit 6" 6 "$rc"
check "pick: it says NO ALLOWED PROFILE" "NO ALLOWED PROFILE codex for phi" "$out"
check "pick: a profile that covers part of the tags is named with what it lacks" "codex-pii may not handle phi" "$out"
out="$(dpr pick --kind claude --tags none)"; rc=$?
check_rc "pick: work with no mark exits 0" 0 "$rc"
check "pick: work with no mark gets the kind's default profile (no env, no args)" "PROFILE claude-default" "$out"
check_absent "pick: the default profile has no ENV line" "ENV " "$out"
out="$(dpr pick --kind codex --tags none)"; rc=$?
check_rc "pick: no default profile of the kind is no error" 0 "$rc"
check "pick: it says so" "NO PROFILE codex" "$out"

echo "-- pick: fail closed"
yq -i '.profiles.claude-enterprise.env.CLAUDE_CONFIG_DIR = "$WORK/.claude"' "$DP_FILE"; dp_confirm
out="$(dpr pick --kind claude --tags phi)"; rc=$?
check_rc "pick: a variable other than HOME in an env value: no profile" 6 "$rc"
check "pick: it names the variable rule" "a variable other than \$HOME" "$out"
dp_rules
yq -i '.profiles.claude-enterprise.env.ANTHROPIC_API_KEY = "x"' "$DP_FILE"; dp_confirm
out="$(dpr pick --kind claude --tags phi)"; rc=$?
check_rc "pick: a key in the env of a profile: no profile" 6 "$rc"
check "pick: keys come only from the environment" "keys come only from the environment" "$out"
dp_rules
yq -i '.profiles.opencode-bedrock.args = ["-m", "openai/gpt"]' "$DP_FILE"; dp_confirm
out="$(dpr pick --kind opencode --tags phi)"; rc=$?
check_rc "pick: an opencode model of another provider: no profile" 6 "$rc"
check "pick: it names the provider" "not amazon-bedrock" "$out"
dp_rules
yq -i '.profiles.claude-enterprise.verify.check = "magic"' "$DP_FILE"; dp_confirm
check_rc "pick: an unknown verify check is never allowed" 6 "$(dpr pick --kind claude --tags phi >/dev/null; echo $?)"
dp_rules
yq -i '.profiles.claude-enterprise.may_handle = ["phi", "pii", "baa", "pci"]' "$DP_FILE"
out="$(dpr pick --kind claude --tags phi)"; rc=$?
check_rc "pick: rules that are not confirmed (here: invalid) allow no profile" 6 "$rc"
check "pick: it names the state" "state missing" "$out"
dp_rules
yq -i '.answer = "none"' "$DP_FILE"; dp_confirm
check "pick: answer none allows no profile" "answer none" "$(dpr pick --kind claude --tags phi)"
dp_rules
yq -i '.orchestrator = "strict"' "$DP_FILE"
check "pick: a hand edit (unconfirmed) allows no profile" "state unconfirmed" "$(dpr pick --kind claude --tags phi)"
dp_rules

echo "-- kind.sh --data"
KD_REPO="$DP_TMP/repo"
git init -q -b main "$KD_REPO" && git -C "$KD_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
kd() { (cd "$KD_REPO" && dp_env HERDR_STUB_DIR="$DP_TMP" HERDR_STUB_KINDS="claude, codex, opencode" HERDR_GRAPH_SESSION=dp-test GRAPH_GH=/nonexistent NO_COLOR=1 \
    bash "$PLUGIN/scripts/kind.sh" "$@" 2>&1); }
out="$(kd --role implementer --data phi)"; rc=$?
check_rc "kind --data: exit 0" 0 "$rc"
check "kind --data: the kind with an allowed profile" "KIND claude" "$out"
check "kind --data: it prints the profile" "PROFILE claude-enterprise" "$out"
check "kind --data: and its env" "ENV CLAUDE_CONFIG_DIR=$DP_HOME/.claude-enterprise" "$out"
out="$(kd --role implementer --data phi --kind codex)"; rc=$?
check_rc "kind --data: a chosen kind with no allowed profile is refused" 6 "$rc"
check "kind --data: NO ALLOWED PROFILE" "NO ALLOWED PROFILE" "$out"
out="$(kd --role implementer --data phi --kind opencode)"
check "kind --data: the profile's args join ARGS" "amazon-bedrock/model-x" "$(sed -n 's/^ARGS //p' <<<"$out")"
out="$(kd --role reviewer --data phi --not claude)"
check "kind --data: a review takes another kind with an allowed profile" "KIND opencode" "$out"
check "kind --data: with the other kind's profile" "PROFILE opencode-bedrock" "$out"
yq -i 'del(.profiles.opencode-bedrock)' "$DP_FILE"; dp_confirm
out="$(kd --role reviewer --data phi --not claude)"; rc=$?
check_rc "kind --data: one allowed profile for impl and review: the review runs" 0 "$rc"
check "kind --data: on the implementer's kind" "KIND claude" "$out"
check "kind --data: DIVERSITY-OFF is noted" "DIVERSITY-OFF" "$out"
check "kind --data: the note names the data rules" "data rules" "$(grep '^DIVERSITY-OFF' <<<"$out")"
check_absent "kind --data: no SAME-KIND refusal" "SAME-KIND" "$out"
yq -i '.answer = "none"' "$DP_FILE"; dp_confirm
out="$(kd --role implementer --data pii)"; rc=$?
check_rc "kind --data: answer none and a mark: NO ALLOWED PROFILE (6)" 6 "$rc"
check "kind --data: it says no allowed profile" "NO ALLOWED PROFILE" "$out"
dp_rules
out="$(kd --role implementer)"
check "kind: work with no mark keeps its kind" "KIND claude" "$out"
check "kind: and gets the default profile" "PROFILE claude-default" "$out"
rm -f "$DP_FILE"
out="$(kd --role implementer)"; rc=$?
check_rc "kind: no rule file: work with no mark runs as before" 0 "$rc"
check_absent "kind: no rule file: no PROFILE line" "PROFILE" "$out"
out="$(kd --role implementer --data phi)"; rc=$?
check_rc "kind --data: no rule file: a mark gets no profile (6)" 6 "$rc"
dp_rules
# a lane's mark (.data.tags) counts with --lane, also with no --data (a second opinion)
mkdir -p "$KD_REPO/.git/herdr-graph"
printf 'lane: kd1\npattern: impl\nstate: working\ndata: {tags: [pii], from: [test]}\ngraph: {}\nnodes: {}\n' >"$KD_REPO/.git/herdr-graph/kd1.yaml"
out="$(kd --role reviewer --scenario second-opinion --repo "$KD_REPO" --lane kd1 --not codex)"
check "kind --lane: the lane's mark picks an allowed profile" "PROFILE claude-enterprise" "$out"
rm -rf "${DP_TMP:?}"
