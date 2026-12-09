#!/usr/bin/env bash
# section-datarulesguard6.sh -- sourced by run-tests.sh; do not run standalone.
# Data rules, phase 6: the tool guard, rules 1 and 2. Rule 1: a path under <git common dir>/herdr-graph/
# protected/ (a read, write or search tool's path, or a shell call that names it) is denied unless the
# session's verified profile covers the tags of the lane the path belongs to. Rule 2: herdr pane read
# or listen of a pane that a marked lane owns is denied on the same terms. A path or pane id the guard
# cannot tie to a lane needs the tags of every marked lane (fail closed). Invented data only.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }
echo "== data rules: the tool guard, rules 1 and 2 =="

G6_TMP="$(cd "$(mktemp -d)" && pwd -P)"
G6_CFG="$G6_TMP/config" G6_REPO="$G6_TMP/repo"
G6_FILE="$G6_CFG/herdr-graph/data-rules.yaml"
mkdir -p "$G6_CFG/herdr-graph"
git init -q -b main "$G6_REPO" && git -C "$G6_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
G6_DIR="$G6_REPO/.git/herdr-graph"
mkdir -p "$G6_DIR/protected/questions" "$G6_DIR/protected/verify"
cat >"$G6_FILE" <<'EOF'
version: 1
answer: protected
orchestrator: blind
profiles:
  claude-enterprise:
    kind: claude
    env: {CLAUDE_CONFIG_DIR: "~/.claude-enterprise"}
    verify: {check: claude-auth, org_id: org-ent}
    may_handle: [phi, pii, baa]
  claude-basic:
    kind: claude
    env: {CLAUDE_CONFIG_DIR: "~/.claude-basic"}
    verify: {check: claude-auth, org_id: org-basic}
    may_handle: [pii]
marks:
  vendors:
    datadog:
      tags: [baa]
      match: {hosts: ["datadoghq.com"], mcp: ["datadog"], commands: ["datadog-ci"]}
EOF
h="$(yq -o=json '.' "$G6_FILE" | jq -S -c 'del(.confirmed)' | { if command -v sha256sum >/dev/null 2>&1; then sha256sum; else shasum -a 256; fi; } | cut -d' ' -f1)"
H="sha256:$h" yq -i '.confirmed = {"at": "2026-12-08T09:12:44Z", "via": "terminal", "words": "test", "hash": strenv(H)}' "$G6_FILE"
chmod 600 "$G6_FILE"
# two lanes: secret is marked baa and owns pane w1:p7; plain has no mark and owns pane w1:p8
cat >"$G6_DIR/secret.yaml" <<'EOF'
lane: secret
pattern: pair
state: working
data: {tags: [baa], from: ["test"]}
owned:
  - {n: 1, kind: agent, status: owned, name: impl-secret, pane: "w1:p7"}
EOF
cat >"$G6_DIR/plain.yaml" <<'EOF'
lane: plain
pattern: pair
state: working
owned:
  - {n: 1, kind: agent, status: owned, name: impl-plain, pane: "w1:p8"}
EOF
printf 'invented question\n' >"$G6_DIR/protected/questions/secret-1.md"
printf 'invented question\n' >"$G6_DIR/protected/questions/plain-1.md"
G6_VF="$G6_TMP/verify-enterprise.json" G6_VB="$G6_TMP/verify-basic.json"
printf '{"result": "VERIFIED", "profile": "claude-enterprise"}\n' >"$G6_VF"
printf '{"result": "VERIFIED", "profile": "claude-basic"}\n' >"$G6_VB"

# g6 JSON [env...]: the guard; prints its stderr, then rc=N
g6() {
    local in="$1" out rc
    shift
    out="$(cd "$G6_REPO" && printf '%s' "$in" | env -u HERDR_GRAPH_PROFILE -u HERDR_GRAPH_VERIFY_FILE XDG_CONFIG_HOME="$G6_CFG" HOME="$G6_TMP" "$@" bash "$PLUGIN/scripts/data-rules.sh" guard 2>&1)"; rc=$?
    printf '%s\nrc=%s\n' "$out" "$rc"
}
g6o() { # the same with --client opencode
    local in="$1" out rc
    shift
    out="$(cd "$G6_REPO" && printf '%s' "$in" | env -u HERDR_GRAPH_PROFILE -u HERDR_GRAPH_VERIFY_FILE XDG_CONFIG_HOME="$G6_CFG" HOME="$G6_TMP" "$@" bash "$PLUGIN/scripts/data-rules.sh" guard --client opencode 2>&1)"; rc=$?
    printf '%s\nrc=%s\n' "$out" "$rc"
}
c6() { jq -cn --arg t "$1" --argjson i "$2" --arg cwd "$G6_REPO" '{session_id: "s1", hook_event_name: "PreToolUse", cwd: $cwd, tool_name: $t, tool_input: $i}'; }
read6() { c6 Read "$(jq -cn --arg p "$1" '{file_path: $p}')"; }
bash6() { c6 Bash "$(jq -cn --arg c "$1" '{command: $c}')"; }
ENT=(HERDR_GRAPH_PROFILE=claude-enterprise HERDR_GRAPH_VERIFY_FILE="$G6_VF")
BASIC=(HERDR_GRAPH_PROFILE=claude-basic HERDR_GRAPH_VERIFY_FILE="$G6_VB")
QS="$G6_DIR/protected/questions/secret-1.md" QP="$G6_DIR/protected/questions/plain-1.md"

echo "-- rule 1: the protected folder"
out="$(g6 "$(read6 "$QS")")"
check "rule 1: a read of a marked lane's protected file with no profile is denied" "rc=2" "$out"
check "rule 1: the message names the protected folder and the tags" "protected folder" "$out"
check "rule 1: the message names the tags" "baa" "$out"
check "rule 1: a profile that does not cover the tags is denied" "rc=2" "$(g6 "$(read6 "$QS")" "${BASIC[@]}")"
check "rule 1: a verified profile that covers the tags may read it" "rc=0" "$(g6 "$(read6 "$QS")" "${ENT[@]}")"
check "rule 1: the file of a lane with no mark may be read" "rc=0" "$(g6 "$(read6 "$QP")")"
check "rule 1: a relative path counts too" "rc=2" "$(g6 "$(read6 ".git/herdr-graph/protected/questions/secret-1.md")")"
check "rule 1: a search of the whole folder needs the tags of every marked lane" "rc=2" "$(g6 "$(c6 Grep "$(jq -cn --arg p "$G6_DIR/protected" '{pattern: "x", path: $p}')")")"
check "rule 1: a glob of the folder too" "rc=2" "$(g6 "$(c6 Glob "$(jq -cn --arg p "$G6_DIR/protected/**" '{pattern: $p}')")")"
check "rule 1: a write into it too" "rc=2" "$(g6 "$(c6 Write "$(jq -cn --arg p "$QS" '{file_path: $p, content: "x"}')")")"
check "rule 1: a shell call that names it is denied" "rc=2" "$(g6 "$(bash6 "cat '$QS'")")"
check "rule 1: a shell call with the folder split by quotes too" "rc=2" "$(g6 "$(bash6 "cat .git/herdr-graph/'protected'/questions/*")")"
check "rule 1: a covering profile may run it" "rc=0" "$(g6 "$(bash6 "cat '$QS'")" "${ENT[@]}")"
check "rule 1: OpenCode's read tool" "rc=2" "$(g6o "$(jq -cn --arg p "$QS" '{tool: "read", args: {filePath: $p}}')")"
check "rule 1: a plain file of the lane folder is no protected path" "rc=0" "$(g6 "$(read6 "$G6_DIR/secret.yaml")")"

echo "-- rule 1: a search root above the protected folder, or one that reaches it another way"
grep6() { c6 Grep "$(jq -cn --arg p "$1" '{pattern: "invented", path: $p, output_mode: "content"}')"; }
glob6() { c6 Glob "$(jq -cn --arg p "$1" --arg q "$2" '{path: $p, pattern: $q}')"; }
mkdir -p "$G6_REPO/src" "$G6_TMP/outside"
ln -s "$G6_DIR" "$G6_TMP/outside/lanes"
ln -s "$G6_DIR/protected" "$G6_TMP/outside/prot"
for p in "$G6_DIR" "$G6_REPO/.git" "$G6_REPO" "$G6_DIR/protected/../" "$G6_REPO/src/../.git" "$G6_TMP/outside/lanes" "$G6_TMP/outside/prot" ".git/herdr-graph" ".git"; do
    check "rule 1: a Grep of $p with no profile is denied" "rc=2" "$(g6 "$(grep6 "$p")")"
    check "rule 1: a Grep of $p, a profile that does not cover the tags: denied" "rc=2" "$(g6 "$(grep6 "$p")" "${BASIC[@]}")"
    check "rule 1: a Grep of $p, a covering profile: allowed" "rc=0" "$(g6 "$(grep6 "$p")" "${ENT[@]}")"
done
out="$(g6 "$(grep6 "$G6_DIR")")"
check "rule 1: the message of a search root names the protected folder it holds" "holds the protected folder" "$out"
check "rule 1: and the tags" "baa" "$out"
check "rule 1: a Glob rooted at the lane folder is denied" "rc=2" "$(g6 "$(glob6 "$G6_DIR" "**/*.md")")"
check "rule 1: a Glob rooted at the git folder is denied" "rc=2" "$(g6 "$(glob6 "$G6_REPO/.git" "**/*")")"
check "rule 1: a Glob whose pattern climbs to the lane folder is denied" "rc=2" "$(g6 "$(glob6 "$G6_REPO/src" "../.git/herdr-graph/**")")"
check "rule 1: a Glob with a glob in the folder part is denied" "rc=2" "$(g6 "$(c6 Glob "$(jq -cn --arg p "$G6_REPO/.git/herdr-*/**/*.md" '{pattern: $p}')")")"
check "rule 1: a Glob through the lane folder, covering profile: allowed" "rc=0" "$(g6 "$(glob6 "$G6_DIR" "**/*.md")" "${ENT[@]}")"
check "rule 1: a Grep with no path, from the checkout, is denied (its root holds the git folder)" "rc=2" "$(g6 "$(c6 Grep '{"pattern": "invented"}')")"
check "rule 1: a Grep with no path whose cwd is the lane folder is denied" "rc=2" \
    "$(g6 "$(jq -cn --arg cwd "$G6_DIR" '{session_id: "s1", hook_event_name: "PreToolUse", cwd: $cwd, tool_name: "Grep", tool_input: {pattern: "invented"}}')")"
check "rule 1: an LS of the lane folder is denied" "rc=2" "$(g6 "$(c6 LS "$(jq -cn --arg p "$G6_DIR" '{path: $p}')")")"
check "rule 1: OpenCode's grep of the lane folder is denied" "rc=2" "$(g6o "$(jq -cn --arg p "$G6_DIR" '{tool: "grep", args: {pattern: "x", path: $p}}')")"
check "rule 1: a Grep below the checkout, beside the git folder, is allowed" "rc=0" "$(g6 "$(grep6 "$G6_REPO/src")")"
check "rule 1: a Grep of a folder outside any repository is allowed" "rc=0" "$(g6 "$(grep6 "$G6_TMP/config")")"
check "rule 1: a Read of a file beside the protected folder is allowed" "rc=0" "$(g6 "$(read6 "$G6_DIR/plain.yaml")")"
check "rule 1: a Read through a link to the protected folder is denied" "rc=2" "$(g6 "$(read6 "$G6_TMP/outside/prot/questions/secret-1.md")")"
for cmd in "grep -r invented .git/herdr-graph" "grep -R invented .git" "grep --recursive invented $G6_DIR" "rg invented .git/herdr-graph" "rg invented" \
    "find .git -name '*.md'" "ls -R .git/herdr-graph" "tar cf - .git/herdr-graph" "cp -r .git/herdr-graph $G6_TMP/copy" "rsync -a .git/ $G6_TMP/copy" \
    "grep -r invented $G6_TMP/outside/lanes" "cd src && grep -r invented ../.git" "grep -rn invented \"\$D\""; do
    check "rule 1: the shell call '$cmd' with no profile is denied" "rc=2" "$(g6 "$(bash6 "$cmd")")"
done
check "rule 1: a recursive grep of the lane folder, covering profile: allowed" "rc=0" "$(g6 "$(bash6 "grep -r invented .git/herdr-graph")" "${ENT[@]}")"
check "rule 1: a recursive grep below the checkout is allowed" "rc=0" "$(g6 "$(bash6 "grep -rn invented src")")"
check "rule 1: a plain grep of one file beside the folder is allowed" "rc=0" "$(g6 "$(bash6 "grep invented .git/herdr-graph/plain.yaml")")"
check "rule 1: a find outside any repository is allowed" "rc=0" "$(g6 "$(bash6 "find $G6_TMP/config -name x")")"

echo "-- rule 2: the panes of a marked lane"
out="$(g6 "$(bash6 "herdr pane read w1:p7 --lines 50")")"
check "rule 2: reading a marked lane's pane is denied" "rc=2" "$out"
check "rule 2: the message names the pane" "pane" "$out"
check "rule 2: listen too" "rc=2" "$(g6 "$(bash6 "herdr pane listen w1:p7")")"
check "rule 2: through the plugin's hx wrapper too" "rc=2" "$(g6 "$(bash6 "bash scripts/hx.sh pane read w1:p7")")"
check "rule 2: an unmarked lane's pane may be read" "rc=0" "$(g6 "$(bash6 "herdr pane read w1:p8")")"
# shellcheck disable=SC2016  # the $P is the text of the call
check "rule 2: a pane id from a variable needs every marked lane's tags" "rc=2" "$(g6 "$(bash6 'herdr pane read "$P"')")"
check "rule 2: a covering profile may read it" "rc=0" "$(g6 "$(bash6 "herdr pane read w1:p7")" "${ENT[@]}")"
check "rule 2: other herdr calls pass" "rc=0" "$(g6 "$(bash6 "herdr pane list")")"

echo "-- no marked lane: nothing is protected"
yq -i 'del(.data)' "$G6_DIR/secret.yaml"
check "no mark: the folder may be searched" "rc=0" "$(g6 "$(c6 Grep "$(jq -cn --arg p "$G6_DIR/protected" '{pattern: "x", path: $p}')")")"
# shellcheck disable=SC2016  # the $P is the text of the call
check "no mark: a pane id from a variable passes" "rc=0" "$(g6 "$(bash6 'herdr pane read "$P"')")"

echo "-- the hooks send the read tools to the guard"
m="$(jq -r '.hooks.PreToolUse[] | select(any(.hooks[]; (.command // "") | test("data-rules.sh. guard"))) | .matcher' "$PLUGIN/hooks/hooks.json")"
for t in Read Grep Glob; do check "hooks: the guard matcher holds $t" "|$t|" "|$m|"; done

rm -rf "${G6_TMP:?}"
