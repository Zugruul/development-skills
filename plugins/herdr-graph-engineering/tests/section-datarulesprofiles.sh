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
# shellcheck disable=SC2016,SC2088  # the values are text for the rule file
for v in '$HOMEBREW/x' '$HOME_DIR/x' '~other/x' '~other'; do
    V="$v" yq -i '.profiles.claude-enterprise.env.CLAUDE_CONFIG_DIR = strenv(V)' "$DP_FILE"; dp_confirm
    out="$(dpr pick --kind claude --tags phi)"; rc=$?
    check_rc "pick: $v is not \$HOME: no profile" 6 "$rc"
    check "pick: $v: it names the variable rule" "a variable other than \$HOME" "$out"
done
# shellcheck disable=SC2016  # the values are text for the rule file
for v in '$HOME/x' '${HOME}/x' '$HOME' 'a:$HOME:b'; do
    V="$v" yq -i '.profiles.claude-enterprise.env.CLAUDE_CONFIG_DIR = strenv(V)' "$DP_FILE"; dp_confirm
    want="${v//\$\{HOME\}/$DP_HOME}"; want="${want//\$HOME/$DP_HOME}"
    check "pick: $v expands" "ENV CLAUDE_CONFIG_DIR=$want" "$(dpr pick --kind claude --tags phi)"
done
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
# the tag check is portable: BSD grep -E rejects an empty alternative, which hid unknown tags
check_absent "kind --data: no grep error" "grep:" "$out"
out="$(kd --role implementer --data phi,pci)"; rc=$?
check_rc "kind --data: an unknown tag is a usage error (2)" 2 "$rc"
check "kind --data: it names the unknown tag" "unknown tag pci" "$out"
out="$(kd --role implementer --data phi --kind codex)"; rc=$?
check_rc "kind --data: a chosen kind with no allowed profile is refused" 6 "$rc"
check "kind --data: NO ALLOWED PROFILE" "NO ALLOWED PROFILE" "$out"
out="$(kd --role implementer --data phi --kind opencode)"
check "kind --data: the profile's args join ARGS" "amazon-bedrock/model-x" "$(sed -n 's/^ARGS //p' <<<"$out")"
out="$(kd --role reviewer --data phi --not claude)"
check "kind --data: a review takes another kind with an allowed profile" "KIND opencode" "$out"
check "kind --data: with the other kind's profile" "PROFILE opencode-bedrock" "$out"
out="$(kd --role reviewer --data pii --kind claude --not claude --same-kind-ok)"; rc=$?
check_rc "kind --data: the user's own same-model pick on marked work: exit 0" 0 "$rc"
check "kind --data: another kind is allowed, so SAME-KIND is noted" "SAME-KIND" "$out"
check_absent "kind --data: and no DIVERSITY-OFF" "DIVERSITY-OFF" "$out"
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
check "kind --lane: the lane's mark picks an allowed profile (a second opinion may be the --not kind)" "PROFILE codex-pii" "$out"

echo "-- verify --self: the started agent checks its own profile, in its own env"
dp_rules
VF="$DP_TMP/verify/agent.json"
vs() { # PROFILE ENV-ASSIGNMENTS...: the hook in an agent's env; prints its stdout, then the file's result
    local p="$1" o
    shift
    rm -f "$VF"
    o="$(dp_env HERDR_GRAPH_PROFILE="$p" HERDR_GRAPH_VERIFY_FILE="$VF" "$@" bash "$PLUGIN/scripts/data-rules.sh" verify --self </dev/null 2>/dev/null)"
    printf '%s|%s|%s\n' "$o" "$(jq -r '.result // ""' "$VF" 2>/dev/null)" "$(jq -r '.profile // ""' "$VF" 2>/dev/null)"
}
out="$(dp_env bash "$PLUGIN/scripts/data-rules.sh" verify --self </dev/null 2>&1)"; rc=$?
check_rc "verify --self outside a lane agent: exit 0" 0 "$rc"
check_eq "verify --self outside a lane agent: no output" "" "$out"
check_eq "claude: the profile's env and org: VERIFIED, nothing on stdout" "|VERIFIED|claude-enterprise" "$(vs claude-enterprise CLAUDE_CONFIG_DIR="$DP_HOME/.claude-enterprise")"
# shellcheck disable=SC2012  # the mode letters of one file
check_eq "the verify file is mode 600" "-rw-------" "$(ls -l "$VF" | cut -c1-10)"
check "the verify file names the check" '"check":"claude-auth"' "$(jq -c . "$VF")"
mkdir -p "$DP_HOME/.claude-other"; cp "$DP_STUB/claude-.claude-enterprise.json" "$DP_STUB/claude-.claude-other.json"
check_eq "claude: a shell start file changed CLAUDE_CONFIG_DIR: MISMATCH" "|MISMATCH|claude-enterprise" "$(vs claude-enterprise CLAUDE_CONFIG_DIR="$DP_HOME/.claude-other")"
check "the reason names the variable" "CLAUDE_CONFIG_DIR" "$(jq -r .reason "$VF")"
check_eq "claude default profile: a CLAUDE_CONFIG_DIR in the env: MISMATCH" "|MISMATCH|claude-default" "$(vs claude-default CLAUDE_CONFIG_DIR="$DP_HOME/.claude-enterprise")"
check_eq "claude default profile: the normal login of its org: VERIFIED" "|VERIFIED|claude-default" "$(vs claude-default)"
printf '{"loggedIn":true,"apiProvider":"firstParty","orgId":"org-other"}\n' >"$DP_STUB/claude-.claude-enterprise.json"
check_eq "claude: another org: MISMATCH" "|MISMATCH|claude-enterprise" "$(vs claude-enterprise CLAUDE_CONFIG_DIR="$DP_HOME/.claude-enterprise")"
printf '{"loggedIn":true,"apiProvider":"firstParty"}\n' >"$DP_STUB/claude-.claude-enterprise.json"
check_eq "claude: no org id in the answer: UNKNOWN" "|UNKNOWN|claude-enterprise" "$(vs claude-enterprise CLAUDE_CONFIG_DIR="$DP_HOME/.claude-enterprise")"
printf '{"loggedIn":false}\n' >"$DP_STUB/claude-.claude-enterprise.json"
check_eq "claude: not logged in: MISMATCH" "|MISMATCH|claude-enterprise" "$(vs claude-enterprise CLAUDE_CONFIG_DIR="$DP_HOME/.claude-enterprise")"
printf '{"loggedIn":true,"authMethod":"claude.ai","apiProvider":"firstParty","orgId":"org-ent","orgName":"Ent"}\n' >"$DP_STUB/claude-.claude-enterprise.json"
check_eq "claude: an ANTHROPIC_API_KEY overrides the login: MISMATCH" "|MISMATCH|claude-enterprise" "$(vs claude-enterprise CLAUDE_CONFIG_DIR="$DP_HOME/.claude-enterprise" ANTHROPIC_API_KEY=x)"
check_eq "codex: its CODEX_HOME and a login: VERIFIED" "|VERIFIED|codex-pii" "$(vs codex-pii CODEX_HOME="$DP_HOME/.codex")"
check_eq "codex: another CODEX_HOME: MISMATCH" "|MISMATCH|codex-pii" "$(vs codex-pii CODEX_HOME="$DP_HOME/.codex-x")"
printf 'Not logged in\n' >"$DP_STUB/codex-login.txt"
check_eq "codex: not logged in: MISMATCH" "|MISMATCH|codex-pii" "$(vs codex-pii CODEX_HOME="$DP_HOME/.codex")"
# the real answer of codex-cli 0.173 for an API-key login (key masked by codex; a warning line first)
printf 'WARNING: proceeding, even though we could not create PATH aliases\nAPI key configured - sk-inven***-0000\nAuthentication is checked when you send a request.\n' >"$DP_STUB/codex-login.txt"
check_eq "codex: an API-key login (codex-cli 0.173 text): VERIFIED" "|VERIFIED|codex-pii" "$(vs codex-pii CODEX_HOME="$DP_HOME/.codex")"
printf 'Logged in using ChatGPT\n' >"$DP_STUB/codex-login.txt"
check_eq "opencode: its env and its provider logged in: VERIFIED" "|VERIFIED|opencode-bedrock" "$(vs opencode-bedrock AWS_PROFILE=work AWS_CONFIG_FILE="$DP_HOME/.aws/config")"
check_eq "opencode: another AWS_PROFILE: MISMATCH" "|MISMATCH|opencode-bedrock" "$(vs opencode-bedrock AWS_PROFILE=play AWS_CONFIG_FILE="$DP_HOME/.aws/config")"
printf '\342\224\214  Credentials\n\342\227\217  Anthropic \033[90moauth\033[0m\n' >"$DP_STUB/opencode-providers.txt"
check_eq "opencode: the provider is not logged in: MISMATCH" "|MISMATCH|opencode-bedrock" "$(vs opencode-bedrock AWS_PROFILE=work AWS_CONFIG_FILE="$DP_HOME/.aws/config")"
printf '\342\224\214  Credentials\n\342\227\217  Amazon Bedrock \033[90menv\033[0m\n' >"$DP_STUB/opencode-providers.txt"
check_eq "a profile the rules do not have: UNKNOWN" "|UNKNOWN|nobody" "$(vs nobody)"
yq -i '.profiles.claude-enterprise.verify.check = "magic"' "$DP_FILE"; dp_confirm
check_eq "an unknown verify check: UNKNOWN" "|UNKNOWN|claude-enterprise" "$(vs claude-enterprise CLAUDE_CONFIG_DIR="$DP_HOME/.claude-enterprise")"
dp_rules
yq -i '.orchestrator = "strict"' "$DP_FILE"
check_eq "rules not confirmed: UNKNOWN" "|UNKNOWN|claude-enterprise" "$(vs claude-enterprise CLAUDE_CONFIG_DIR="$DP_HOME/.claude-enterprise")"
dp_rules

echo "-- the guard keeps the verify file the agent's own check writes"
gd() { dp_env HERDR_GRAPH_PROFILE=claude-default HERDR_GRAPH_VERIFY_FILE="$VF" bash "$PLUGIN/scripts/data-rules.sh" guard 2>&1; }
out="$(jq -cn --arg p "$VF" '{tool_name: "Write", tool_input: {file_path: $p, content: "{\"result\":\"VERIFIED\"}"}}' | gd)"; rc=$?
check_rc "guard: a write to the session's verify file is denied" 2 "$rc"
check "guard: it says why" "verify file" "$out"
out="$(jq -cn --arg p "$VF" '{tool_name: "Bash", tool_input: {command: ("echo x > " + $p)}}' | gd)"; rc=$?
check_rc "guard: a shell call that names the verify file is denied" 2 "$rc"
# the other spellings of the verify file: its variable, its folder, a new verify check
gd0() { dp_env HERDR_GRAPH_PROFILE=claude-default bash "$PLUGIN/scripts/data-rules.sh" guard 2>&1; }
# shellcheck disable=SC1003  # a Windows path: the backslashes are literal text
for cmd in 'echo x > "$HERDR_GRAPH_VERIFY_FILE"' 'cp /tmp/forged "${HERDR_GRAPH_VERIFY_FILE}"' 'cp /tmp/forged "${HERDR_GRAPH_VERIFY_FILE%/*}/"' \
    'HERDR_GRAPH_PROFILE=p bash scripts/data-rules.sh verify --self' 'bash data-rules verify --self' \
    'mv /tmp/f /repo/.git/herdr-graph/protected/verify/' 'mv /tmp/f C:\repo\.git\herdr-graph\protected\verify\'; do
    out="$(jq -cn --arg c "$cmd" '{tool_name: "Bash", tool_input: {command: $c}}' | gd)"; rc=$?
    check_rc "guard: denied with a verify file set: $cmd" 2 "$rc"
    check "guard: it says why: $cmd" "verify file" "$out"
    out="$(jq -cn --arg c "$cmd" '{tool_name: "Bash", tool_input: {command: $c}}' | gd0)"; rc=$?
    check_rc "guard: no verify file set, as before: $cmd" 0 "$rc"
done
# a verify check is data-rules with verify as its next word, in its own part of the call
for cmd in "bash data-rules.sh 'verify' --self" 'x; data-rules verify' 'echo $(data-rules.sh verify --self)'; do
    out="$(jq -cn --arg c "$cmd" '{tool_name: "Bash", tool_input: {command: $c}}' | gd)"; rc=$?
    check_rc "guard: a verify check is denied: $cmd" 2 "$rc"
    check "guard: it says why: $cmd" "runs a verify check" "$out"
done
# the class of round 3: a line continuation, a variable or a command substitution for the script
# path, and the words verify --self (the only form of a verify check) in any part
VT="$(mktemp -d)"
printf 'bash scripts/data-rules.sh \\\nverify --self\n' >"$VT/cont"
printf '%s\n' 'S=scripts/data-rules.sh; HERDR_GRAPH_PROFILE=p bash $S verify --self' >"$VT/var"
printf '%s\n' 'bash ${S} verify' >"$VT/braces"
printf '%s\n' '$(echo bash scripts/data-rules.sh) verify' >"$VT/subst"
printf '%s\n' 'x=`echo scripts/data-rules.sh`; bash `echo $x` verify' >"$VT/backtick"
printf '%s\n' 'env HERDR_GRAPH_PROFILE=p ./run verify --self' >"$VT/words"
for f in cont var braces subst backtick words; do
    out="$(jq -cn --rawfile c "$VT/$f" '{tool_name: "Bash", tool_input: {command: $c}}' | gd)"; rc=$?
    check_rc "guard: a verify check is denied: $f" 2 "$rc"
    check "guard: it says why: $f" "runs a verify check" "$out"
done
printf '%s\n' 'grep -n verify $F' >"$VT/grepvar"
printf 'git commit -m "fix: verify" \\\n  -m "body"\n' >"$VT/commitcont"
for f in grepvar commitcont; do
    out="$(jq -cn --rawfile c "$VT/$f" '{tool_name: "Bash", tool_input: {command: $c}}' | gd)"; rc=$?
    check_rc "guard: passes with a verify file set: $f" 0 "$rc"
done
rm -rf "${VT:?}"
# reads, greps and commit messages that only mention data-rules and verify pass
for cmd in 'git commit -m "fix(data-rules): verify the profile"' 'git log -- scripts/data-rules.sh | grep verify' \
    'sed -n 300,360p references/data-rules.md | grep -n verify' 'grep -n verify scripts/data-rules.sh'; do
    out="$(jq -cn --arg c "$cmd" '{tool_name: "Bash", tool_input: {command: $c}}' | gd)"; rc=$?
    check_rc "guard: passes with a verify file set: $cmd" 0 "$rc"
done
out="$(jq -cn '{tool_name: "Bash", tool_input: {command: "bash scripts/data-rules.sh status"}}' | gd)"; rc=$?
check_rc "guard: data-rules.sh status passes with a verify file set" 0 "$rc"
out="$(jq -cn '{tool_name: "Write", tool_input: {file_path: "/tmp/other.json", content: "x"}}' | gd)"; rc=$?
check_rc "guard: another write passes" 0 "$rc"

echo "-- the hooks: Claude Code and Codex (SessionStart), OpenCode (plugin load)"
check "hooks.json: SessionStart runs verify --self" 'data-rules.sh\" verify --self' "$(jq -c '.hooks.SessionStart' "$PLUGIN/hooks/hooks.json")"
check "the OpenCode plugin runs verify --self" '"verify", "--self"' "$(cat "$PLUGIN/opencode/herdr-graph.js")"
if command -v node >/dev/null 2>&1; then
    rm -f "$VF"
    dp_env HERDR_GRAPH_PROFILE=claude-enterprise HERDR_GRAPH_VERIFY_FILE="$VF" CLAUDE_CONFIG_DIR="$DP_HOME/.claude-enterprise" \
        node "$FIX/opencode-driver.mjs" "$PLUGIN/opencode/herdr-graph.js" '{"steps":[]}' >/dev/null 2>&1
    check_eq "opencode: loading the plugin writes the verify file" "VERIFIED" "$(jq -r '.result // ""' "$VF" 2>/dev/null)"
else
    echo "skip opencode plugin load: node is not installed"
fi

echo "-- the docs of phase 3"
REF="$(cat "$PLUGIN/references/data-rules.md")"
check "reference: a section on agent profiles at start" "## Agent profiles at start" "$REF"
check "reference: kind.sh --data" "kind.sh --data" "$REF"
check "reference: the commands list pick" "data-rules.sh pick --kind" "$REF"
check "reference: the commands list verify --self" "data-rules.sh verify --self" "$REF"
check "reference: the verify wait and its setting" "HERDR_GRAPH_VERIFY_WAIT" "$REF"
check "reference: a lane's mark" "lane.sh mark" "$REF"
check "reference: the NEEDS YOU items" "Profile not verified" "$REF"
check "reference: phase 3 is released" "3. **Profiles at agent start.** Released" "$REF"
check "reference: phase 4 is this release" "4. **Ingest marks and the intake sanitizer.** This release" "$REF"
check "settings skill: a second opinion of a marked lane runs on an allowed profile" "PROFILE" "$(grep -i 'second opinion' "$PLUGIN/skills/settings/SKILL.md" | grep -i 'data rules')"
SO="$(sed -n '/^### Second opinions/,/^## /p' "$PLUGIN/references/data-rules.md")"
SS="$(grep -i 'second opinion' "$PLUGIN/skills/settings/SKILL.md" | grep -i 'data rules')"
for t in "protected/verify/<agent name>.json" "remove that file before" "wait.sh" "--timeout 30 --file" '"result": "VERIFIED"' '"profile": "<the PROFILE'; do
    check "reference: second opinions name: $t" "$t" "$SO"
    check "settings skill: second opinions name: $t" "$t" "$SS"
done
check "README: the verify hook for the three clients" "verify --self" "$(sed -n '/^## Clients/,/^## Start/p' "$PLUGIN/README.md")"
check "data-rules skill: mark a lane" "lane.sh\" mark" "$(cat "$PLUGIN/skills/data-rules/SKILL.md")"
rm -rf "${DP_TMP:?}"
