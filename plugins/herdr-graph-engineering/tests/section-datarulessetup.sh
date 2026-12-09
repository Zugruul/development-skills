#!/usr/bin/env bash
# section-datarulessetup.sh -- sourced by run-tests.sh; do not run standalone.
# Data rules, phase 2: the setup dialog with the typed line (a terminal only), the weakening rules,
# the --words fallback (stricter changes only, never under AFK), marks and declarations. The dialog
# runs under script(1), so its stdin is a terminal; with no usable script(1) those cases are skipped.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }
echo "== data rules: setup, weakening changes, marks, declarations =="

DS_TMP="$(cd "$(mktemp -d)" && pwd -P)"
DS_HOME="$DS_TMP/home" DS_XDG="$DS_TMP/home/.config" DS_BIN="$DS_TMP/bin" DS_STUB="$DS_TMP/stub"
mkdir -p "$DS_HOME" "$DS_XDG" "$DS_BIN" "$DS_STUB" "$DS_TMP/state"
DS_FILE="$DS_XDG/herdr-graph/data-rules.yaml"

# stub claude, codex and opencode, as in section-datarules.sh
cat >"$DS_BIN/claude" <<'EOF'
#!/usr/bin/env bash
[ "$1 $2" = "auth status" ] || exit 2
n=default; [ -z "${CLAUDE_CONFIG_DIR:-}" ] || n="$(basename "$CLAUDE_CONFIG_DIR")"
f="$DS_STUB/claude-$n.json"
if [ -f "$f" ]; then cat "$f"; else printf '{"loggedIn":false,"authMethod":"none","apiProvider":"firstParty"}\n'; exit 1; fi
EOF
cat >"$DS_BIN/codex" <<'EOF'
#!/usr/bin/env bash
[ "$1 $2" = "login status" ] || exit 2
echo "Logged in using ChatGPT" >&2
EOF
cat >"$DS_BIN/opencode" <<'EOF'
#!/usr/bin/env bash
[ "$1 $2" = "providers list" ] || exit 2
printf '\342\227\217  Amazon Bedrock \033[90mapi\n'
EOF
chmod +x "$DS_BIN/claude" "$DS_BIN/codex" "$DS_BIN/opencode"
mkdir -p "$DS_HOME/.claude-enterprise" "$DS_HOME/.codex"
printf '{}\n' >"$DS_HOME/.claude.json"
printf '{}\n' >"$DS_HOME/.claude-enterprise/.claude.json"
printf '{"loggedIn":true,"authMethod":"claude.ai","apiProvider":"firstParty","orgId":"org-team","orgName":"Team Org","subscriptionType":"team"}\n' >"$DS_STUB/claude-default.json"
printf '{"loggedIn":true,"authMethod":"claude.ai","apiProvider":"firstParty","orgId":"org-ent","orgName":"Ent Org","subscriptionType":"enterprise"}\n' >"$DS_STUB/claude-.claude-enterprise.json"

ds_env() { # the scratch environment of every call
    env -u CLAUDE_CONFIG_DIR -u CODEX_HOME -u CLAUDE_CODE_USE_BEDROCK -u CLAUDE_CODE_USE_VERTEX -u AWS_PROFILE -u AWS_REGION -u HERDR_PANE_ID \
        HOME="$DS_HOME" XDG_CONFIG_HOME="$DS_XDG" XDG_STATE_HOME="$DS_TMP/state" DS_STUB="$DS_STUB" PATH="$DS_BIN:$PATH" "$@"
}
ds() { ds_env bash "$PLUGIN/scripts/data-rules.sh" "$@" </dev/null 2>&1; }
# ds_tty INPUT ARGS: data-rules.sh with stdin a terminal (script(1)) that gets INPUT; DS_TTY=0 when no
# script(1) here can give one
DS_TTY=0
if script -qec true /dev/null >/dev/null 2>&1 </dev/null; then DS_TTY=linux
elif script -q /dev/null true >/dev/null 2>&1 </dev/null; then DS_TTY=bsd; fi
ds_tty() {
    local input="$1" cmd
    shift
    cmd="bash $(printf '%q' "$PLUGIN/scripts/data-rules.sh")"
    for a in "$@"; do cmd="$cmd $(printf '%q' "$a")"; done
    case "$DS_TTY" in
        linux) printf '%b' "$input" | ds_env script -qec "$cmd" /dev/null 2>&1 | tr -d '\r' ;;
        bsd) printf '%b' "$input" | ds_env script -q /dev/null bash -c "$cmd" 2>&1 | tr -d '\r' ;;
    esac
}
ds_state() { ds status --json | jq -r '.state'; }

echo "-- no terminal: setup refuses and saves nothing"
out="$(ds setup)"; rc=$?
check "setup with no terminal is refused" "NOT A TERMINAL" "$out"
check_rc "setup with no terminal exits 6" 6 "$rc"
check_rc "setup with no terminal writes no file" 1 "$([ -e "$DS_FILE" ] && echo 0 || echo 1)"
out="$(ds setup --words none)"; rc=$?
check_rc "setup --words is no way around the terminal (exit 6)" 6 "$rc"
check_rc "setup --words writes no file" 1 "$([ -e "$DS_FILE" ] && echo 0 || echo 1)"

if [ "$DS_TTY" = 0 ]; then
    echo "skip the terminal dialog cases: no script(1) here gives a terminal"
else
    echo "-- the answer no, typed none"
    out="$(ds_tty 'no\nnope\n' setup)"
    check "the dialog asks the question" "Do you handle PHI or PII, or must some tasks use a specific agent because of a BAA?" "$out"
    check "the dialog says the setting is for this computer only" "This setting is for this computer only." "$out"
    check "a wrong word saves nothing" "The text is not the same. Nothing is saved." "$out"
    check_rc "a wrong word writes no file" 1 "$([ -e "$DS_FILE" ] && echo 0 || echo 1)"
    out="$(ds_tty 'no\nnone\n' setup)"
    check "answer no asks for the word none" "To confirm, type: none" "$out"
    check "answer no, typed none: saved" "Saved. Data rules: none." "$out"
    check_eq "the state is none" "none" "$(ds_state)"
    # shellcheck disable=SC2012  # ls -ln shows the mode the same way on Linux and macOS; stat does not
    check "the file is mode 600" "-rw-------" "$(ls -ln "$DS_FILE" | cut -c1-10)"
    # shellcheck disable=SC2012
    check "the folder is mode 700" "drwx------" "$(ls -lnd "$(dirname "$DS_FILE")" | cut -c1-10)"
    check_eq "recorded via terminal" "terminal" "$(yq -r '.confirmed.via' "$DS_FILE")"
    check_eq "the typed word is recorded" "none" "$(yq -r '.confirmed.words' "$DS_FILE")"

    echo "-- the answer yes: profiles, tags, typed line, marks"
    line="I confirm: claude-enterprise and opencode-amazon-bedrock may handle phi, pii and baa data."
    out="$(ds_tty "yes\n2 4\nall\nI confirm: something else.\n" setup)"
    check "the dialog lists the profiles found" "claude-enterprise" "$out"
    check "the dialog offers add" "To add a profile that is not in the list, type: add" "$out"
    check "a wrong typed line saves nothing" "The text is not the same. Nothing is saved." "$out"
    check_eq "a wrong typed line leaves the old rules" "none" "$(yq -r '.answer' "$DS_FILE")"
    out="$(ds_tty "yes\n2 4\nall\n$line\nclickup jira\ndatadog\n" setup)"
    check "the summary names the allowed profiles" "May handle phi, pii and baa data: claude-enterprise, opencode-amazon-bedrock." "$out"
    check "the summary names the others" "May not handle protected data: claude-default, codex, opencode-any." "$out"
    check "the dialog shows the line to type" "$line" "$out"
    check "saved" "Saved." "$out"
    check_eq "the state is protected" "protected" "$(ds_state)"
    check "the allowed profile may handle the tags" "ALLOWED claude-enterprise" "$(ds check --profile claude-enterprise --tags phi,pii,baa)"
    check "a profile not picked may handle nothing" "DENIED claude-default" "$(ds check --profile claude-default --tags baa)"
    # shellcheck disable=SC2088  # the file keeps the ~ as text
    check_eq "the Claude folder profile selects its folder" '~/.claude-enterprise' "$(yq -r '.profiles["claude-enterprise"].env.CLAUDE_CONFIG_DIR' "$DS_FILE")"
    check_eq "the Claude profile verifies its org" "org-ent" "$(yq -r '.profiles["claude-enterprise"].verify.org_id' "$DS_FILE")"
    check_eq "the normal login has no CLAUDE_CONFIG_DIR" "{}" "$(yq -o=json -I0 '.profiles["claude-default"].env' "$DS_FILE")"
    check_eq "the OpenCode profile verifies its provider" "opencode-provider amazon-bedrock" "$(yq -r '.profiles["opencode-amazon-bedrock"].verify | .check + " " + .provider' "$DS_FILE")"
    check "a picked source is marked" "MARK source jira phi,pii,baa" "$(ds check --source jira)"
    check "a picked vendor is marked" "MARK vendor datadog phi,pii,baa" "$(ds check --vendor datadog)"
    check_eq "a built-in vendor gets its match" "datadoghq.com" "$(yq -r '.marks.vendors.datadog.match.hosts[0]' "$DS_FILE")"
    check "a vendor not picked has no mark" "MARK vendor sentry none" "$(ds check --vendor sentry)"
    check_eq "the typed line is recorded" "$line" "$(yq -r '.confirmed.words' "$DS_FILE")"
    out="$(ds_tty "yes\n2 4\nall\n$line\n" setup)"
    check "the input ends at the mark questions: it says the profiles are saved" "No input. The profiles are saved; no source or vendor is marked by this setup. Run data-rules.sh mark to mark them." "$out"
    check_eq "and not that nothing is saved" "" "$(printf '%s\n' "$out" | grep -F 'Nothing is saved')"
    check_eq "the input ends at the mark questions: the state is protected" "protected" "$(ds_state)"

    echo "-- a weakening change in a terminal needs its typed line"
    out="$(ds_tty 'I confirm: wrong.\n' mark --vendor datadog --remove)"
    check "removing a mark is a weakening change" "WEAKENING" "$out"
    check "a wrong line saves nothing" "Nothing is saved." "$out"
    check "the mark stays" "MARK vendor datadog phi,pii,baa" "$(ds check --vendor datadog)"
    out="$(ds_tty 'I confirm: remove the mark of vendor datadog.\n' mark --vendor datadog --remove)"
    check "the typed line removes the mark" "Saved." "$out"
    check "the mark is gone" "MARK vendor datadog none" "$(ds check --vendor datadog)"
    check_eq "the rules stay confirmed" "protected" "$(ds_state)"
    out="$(ds_tty '' mark --vendor sentry --tags pii)"
    check "a new mark in a terminal needs no typed line" "Saved." "$out"
    check_absent "a new mark asks for no typed line" "To confirm, type" "$out"
    check "the new mark is in force" "MARK vendor sentry pii" "$(ds check --vendor sentry)"
    out="$(ds_tty 'I confirm: ingest-notes reads none.\n' declare --source ingest-notes --reads none --cmd 'bash notes.sh')"
    check "a declaration that reads none needs its typed line" "To confirm, type this line exactly:" "$out"
    check "it is saved" "Saved." "$out"
    check "the declaration applies to its command" "DECLARED sources ingest-notes reads none" "$(ds check --declared sources --key ingest-notes --read 'bash notes.sh')"
    check "and not to another command" "UNDECLARED SOURCE ingest-notes" "$(ds check --declared sources --key ingest-notes --read 'bash other.sh')"
fi

echo "-- the fixture: a confirmed file, written as setup writes it"
mkdir -p "$(dirname "$DS_FILE")"
cat >"$DS_FILE" <<'EOF'
version: 1
answer: protected
orchestrator: strict
profiles:
  claude-default: {kind: claude, env: {}, verify: {check: claude-auth, org_id: org-team}, may_handle: []}
  claude-enterprise: {kind: claude, env: {CLAUDE_CONFIG_DIR: "~/.claude-enterprise"}, verify: {check: claude-auth, org_id: org-ent}, may_handle: [phi, pii]}
marks:
  sources: {clickup: [baa]}
  vendors:
    datadog: {tags: [baa], match: {hosts: [datadoghq.com], mcp: [datadog], commands: [datadog-ci]}}
EOF
h="$(yq -o=json '.' "$DS_FILE" | jq -S -c 'del(.confirmed)' | { if command -v sha256sum >/dev/null 2>&1; then sha256sum; else shasum -a 256; fi; } | cut -d' ' -f1)"
H="sha256:$h" yq -i '.confirmed = {"at": "2026-12-08T09:12:44Z", "via": "terminal", "words": "test", "hash": strenv(H)}' "$DS_FILE"
chmod 600 "$DS_FILE"
check_eq "the fixture is protected" "protected" "$(ds_state)"

echo "-- weakening changes: the list"
weak() { ds weakening --new "$1" | head -1; }
cur="$(yq -o=json -I0 '.' "$DS_FILE")"
check_eq "the same content is no weakening change" "" "$(ds weakening --new "$cur")"
check "a change of answer" "answer" "$(weak "$(jq -c '.answer = "none"' <<<"$cur")")"
check "orchestrator strict to blind" "orchestrator strict to blind" "$(weak "$(jq -c '.orchestrator = "blind"' <<<"$cur")")"
check "a new tag for a profile" "profile claude-enterprise may now handle baa" "$(weak "$(jq -c '.profiles["claude-enterprise"].may_handle += ["baa"]' <<<"$cur")")"
check "a new allowed profile" "profile claude-default may now handle phi" "$(weak "$(jq -c '.profiles["claude-default"].may_handle = ["phi"]' <<<"$cur")")"
check "the env of an allowed profile" "profile claude-enterprise: kind, env, args or verify changed" "$(weak "$(jq -c '.profiles["claude-enterprise"].env.CLAUDE_CONFIG_DIR = "~/.claude"' <<<"$cur")")"
check "the verify of an allowed profile" "profile claude-enterprise: kind, env, args or verify changed" "$(weak "$(jq -c '.profiles["claude-enterprise"].verify.org_id = "org-team"' <<<"$cur")")"
check "a mark removed" "source clickup loses baa" "$(weak "$(jq -c 'del(.marks.sources.clickup)' <<<"$cur")")"
check "a tag removed from a vendor" "vendor datadog loses baa" "$(weak "$(jq -c '.marks.vendors.datadog.tags = []' <<<"$cur")")"
check "a match entry removed" "vendor datadog: match.hosts loses datadoghq.com" "$(weak "$(jq -c '.marks.vendors.datadog.match.hosts = []' <<<"$cur")")"
check "a source declared to read none" "declared sources ingest-a reads none" "$(weak "$(jq -c '.declared.sources["ingest-a"] = {reads: "none", cmd_sha256: ("a" * 64)}' <<<"$cur")")"
check "a probe declared to read none" "declared probes mon/p reads none" "$(weak "$(jq -c '.declared.probes["mon/p"] = {reads: "none", cmd_sha256: ("a" * 64)}' <<<"$cur")")"
check "a new release" "declared releases mon/f is new" "$(weak "$(jq -c '.declared.releases["mon/f"] = {vendor: "datadog", labels: ["a"], read_sha256: ("a" * 64)}' <<<"$cur")")"
check_eq "a new mark is stricter" "" "$(ds weakening --new "$(jq -c '.marks.vendors.sentry = {tags: ["pii"]}' <<<"$cur")")"
check_eq "a profile removed from the allowed list is stricter" "" "$(ds weakening --new "$(jq -c '.profiles["claude-enterprise"].may_handle = []' <<<"$cur")")"
check_eq "blind to strict is stricter" "" "$(ds weakening --new "$(jq -c '.orchestrator = "strict"' <<<"$cur" | jq -c '.orchestrator = "strict"')")"
check_eq "a source declared to read a marked system is stricter" "" "$(ds weakening --new "$(jq -c '.declared.sources["ingest-b"] = {reads: "clickup", cmd_sha256: ("b" * 64)}' <<<"$cur")")"
check "a probe declared to read a system with no mark" "declared probes mon/q reads github, which has no mark" "$(weak "$(jq -c '.declared.probes["mon/q"] = {reads: "github", cmd_sha256: ("c" * 64)}' <<<"$cur")")"
check "a source declared to read a system with no mark" "declared sources ingest-c reads github, which has no mark" "$(weak "$(jq -c '.declared.sources["ingest-c"] = {reads: "github", cmd_sha256: ("c" * 64)}' <<<"$cur")")"
cp "$DS_FILE" "$DS_TMP/confirmed.yaml"
yq -i '.marks.sources.github = ["pii"]' "$DS_FILE"
check "from unconfirmed rules every change is weakening" "not confirmed" "$(weak "$cur")"
cp "$DS_TMP/confirmed.yaml" "$DS_FILE"

echo "-- the --words fallback: only stricter changes, never under AFK"
out="$(ds mark --vendor sentry --tags pii)"; rc=$?
check "no terminal and no --words: refused" "NO WORDS" "$out"
check_rc "no terminal and no --words exits 6" 6 "$rc"
out="$(ds mark --vendor sentry --tags pii --words "the user: mark sentry pii")"; rc=$?
check "a stricter change with --words is saved" "Saved." "$out"
check_rc "a stricter change with --words exits 0" 0 "$rc"
check_eq "recorded via chat" "chat" "$(yq -r '.confirmed.via' "$DS_FILE")"
check_eq "the words are recorded" "the user: mark sentry pii" "$(yq -r '.confirmed.words' "$DS_FILE")"
check_eq "the rules stay confirmed" "protected" "$(ds_state)"
check "the mark is in force" "MARK vendor sentry pii" "$(ds check --vendor sentry)"
DS_SUM="$(cksum <"$DS_FILE")"
out="$(ds mark --vendor datadog --remove --words "remove it")"; rc=$?
check "a weakening change through --words is refused" "WEAKENING" "$out"
check "the refusal says a terminal is needed" "terminal" "$out"
check_rc "a weakening change through --words exits 6" 6 "$rc"
out="$(ds declare --source ingest-x --reads none --cmd 'bash x.sh' --words "it reads nothing")"; rc=$?
check "declare reads none through --words is refused" "WEAKENING" "$out"
check_rc "declare reads none through --words exits 6" 6 "$rc"
out="$(ds declare --release mon/f --vendor datadog --labels a,b --read 'datadog-ci slo get x' --words "release it")"; rc=$?
check "a new release through --words is refused" "WEAKENING" "$out"
check_eq "the refused changes leave the file as it was" "$DS_SUM" "$(cksum <"$DS_FILE")"
out="$(ds declare --source ingest-y --reads clickup --cmd 'bash y.sh' --words "the user: y reads clickup")"
check "declare reads a marked system through --words: stricter, saved" "Saved." "$out"
check "that declaration applies" "DECLARED sources ingest-y reads clickup" "$(ds check --declared sources --key ingest-y --read 'bash y.sh')"
DS_SUM="$(cksum <"$DS_FILE")"
out="$(ds declare --probe m/p --reads github --cmd 'pup slo list' --words "the user: p reads github")"; rc=$?
check "declare reads a system with no mark: refused" "NOT MARKED" "$out"
check "the refusal says to use --reads none" "--reads none" "$out"
check_rc "declare reads a system with no mark exits 2" 2 "$rc"
check_eq "the refused declaration leaves the file as it was" "$DS_SUM" "$(cksum <"$DS_FILE")"
mkdir -p "$DS_TMP/state/herdr-graph/sessions"
printf 'afk:\n  state: "on"\n  since: "2026-12-08T00:00:00Z"\n  tiers: [1]\n  lanes: []\n' >"$DS_TMP/state/herdr-graph/sessions/graph.yaml"
DS_SUM="$(cksum <"$DS_FILE")"
out="$(ds mark --vendor acmelogs --tags pii --words "mark acmelogs")"; rc=$?
check "--words under AFK is refused" "AFK" "$out"
check_rc "--words under AFK exits 6" 6 "$rc"
check_eq "under AFK the file is unchanged" "$DS_SUM" "$(cksum <"$DS_FILE")"
rm -f "$DS_TMP/state/herdr-graph/sessions/graph.yaml"

echo "-- a change of rules that are not confirmed"
yq -i '.marks.sources.github = ["pii"]' "$DS_FILE"
out="$(ds mark --vendor acmelogs --tags pii --words "mark it")"; rc=$?
check "mark on unconfirmed rules is refused" "NOT CONFIRMED" "$out"
check_rc "mark on unconfirmed rules exits 3" 3 "$rc"
rm -f "$DS_FILE"
out="$(ds declare --source ingest-z --reads clickup --cmd x --words w)"; rc=$?
check "declare with no rules is refused" "NOT CONFIRMED" "$out"
check_rc "declare with no rules exits 3" 3 "$rc"

echo "-- the chat setup: only the answer none, with the user's words"
rm -f "$DS_FILE"
out="$(ds setup --words "the user: none")"; rc=$?
check "chat setup: --words without --none is refused" "WEAKENING" "$out"
check_rc "chat setup: --words without --none exits 6" 6 "$rc"
check_rc "chat setup: --words without --none writes no file" 1 "$([ -e "$DS_FILE" ] && echo 0 || echo 1)"
out="$(ds setup --none)"; rc=$?
check "chat setup: --none without --words is refused" "NO WORDS" "$out"
check_rc "chat setup: --none without --words exits 6" 6 "$rc"
out="$(ds setup --none --words "w" --profile claude-enterprise)"; rc=$?
check_rc "chat setup: a profile to allow is no option (usage, exit 2)" 2 "$rc"
check_rc "chat setup: the refused calls write no file" 1 "$([ -e "$DS_FILE" ] && echo 0 || echo 1)"
out="$(ds setup --none --words "the user: none")"; rc=$?
check "chat setup none with no file: saved" "Saved. Data rules: none." "$out"
check_rc "chat setup none with no file exits 0" 0 "$rc"
check_eq "chat setup none: the state is none" "none" "$(ds_state)"
check_eq "chat setup none: recorded via chat" "chat" "$(yq -r '.confirmed.via' "$DS_FILE")"
check_eq "chat setup none: the user's words are recorded" "the user: none" "$(yq -r '.confirmed.words' "$DS_FILE")"
check_eq "chat setup none: no profile may handle a tag" "0" "$(yq -o=json '.profiles // {}' "$DS_FILE" | jq '[.[].may_handle[]?] | length')"
# shellcheck disable=SC2012
check "chat setup none: the file is mode 600" "-rw-------" "$(ls -ln "$DS_FILE" | cut -c1-10)"
echo "-- the chat setup over confirmed rules keeps their marks and declarations"
cp "$DS_TMP/confirmed.yaml" "$DS_FILE"
check_eq "the fixture is protected again" "protected" "$(ds_state)"
A64="$(printf '%064d' 0 | tr 0 a)" yq -i '.declared.sources["ingest-y"] = {"reads": "clickup", "cmd_sha256": strenv(A64)}' "$DS_FILE"
h="$(yq -o=json '.' "$DS_FILE" | jq -S -c 'del(.confirmed)' | { if command -v sha256sum >/dev/null 2>&1; then sha256sum; else shasum -a 256; fi; } | cut -d' ' -f1)"
H="sha256:$h" yq -i '.confirmed.hash = strenv(H)' "$DS_FILE"
check_eq "the fixture with a declaration is protected" "protected" "$(ds_state)"
mkdir -p "$DS_TMP/state/herdr-graph/sessions"
printf 'afk:\n  state: "on"\n  since: "2026-12-08T00:00:00Z"\n  tiers: [1]\n  lanes: []\n' >"$DS_TMP/state/herdr-graph/sessions/graph.yaml"
DS_SUM="$(cksum <"$DS_FILE")"
out="$(ds setup --none --words "the user: none")"; rc=$?
check "chat setup under AFK is refused" "AFK" "$out"
check_rc "chat setup under AFK exits 6" 6 "$rc"
check_eq "chat setup under AFK leaves the file" "$DS_SUM" "$(cksum <"$DS_FILE")"
rm -f "$DS_TMP/state/herdr-graph/sessions/graph.yaml"
out="$(ds setup --none --words "the user: none")"; rc=$?
check "chat setup none over protected rules: saved" "Saved. Data rules: none." "$out"
check_eq "chat setup none over protected rules: the state is none" "none" "$(ds_state)"
check "the user's source mark stays" "MARK source clickup baa" "$(ds check --source clickup)"
check "the user's vendor mark stays" "MARK vendor datadog baa" "$(ds check --vendor datadog)"
check_eq "the vendor match stays" "datadoghq.com" "$(yq -r '.marks.vendors.datadog.match.hosts[0]' "$DS_FILE")"
check_eq "the declaration stays" "clickup" "$(yq -r '.declared.sources["ingest-y"].reads' "$DS_FILE")"
check_eq "the allowed profile may handle nothing now" "0" "$(yq -r '.profiles["claude-enterprise"].may_handle | length' "$DS_FILE")"
check_eq "the orchestrator mode stays" "strict" "$(yq -r '.orchestrator' "$DS_FILE")"
rm -f "$DS_FILE"

echo "-- usage"
out="$(ds mark --vendor Datadog --tags pii --words w)"; rc=$?
check_rc "a mark name with upper case: usage, exit 2" 2 "$rc"
out="$(ds mark --vendor a//b --tags pii --words w)"; rc=$?
check_rc "a mark name with an empty part: usage, exit 2" 2 "$rc"
out="$(ds mark --vendor x --tags pci --words w)"; rc=$?
check_rc "an unknown tag: usage, exit 2" 2 "$rc"
out="$(ds declare --source ingest-x --reads none)"; rc=$?
check_rc "declare with no --cmd: usage, exit 2" 2 "$rc"
out="$(ds declare --release m/f --vendor datadog --read x)"; rc=$?
check_rc "a release with no --labels: usage, exit 2" 2 "$rc"
out="$(ds weakening)"; rc=$?
check_rc "weakening with no --new: usage, exit 2" 2 "$rc"

rm -rf "${DS_TMP:?}"
