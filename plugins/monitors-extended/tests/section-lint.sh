#!/usr/bin/env bash
# section-lint.sh -- sourced by run-tests.sh; do not run standalone.
# Static contracts: no Python, portable skill frontmatter, both manifests agree, the dependency on
# herdr-graph-engineering, no path into another plugin, the skill's start flow, and public text
# (no local finding ids, home paths or dates in presets and the README).
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/monitors-extended/tests/run-tests.sh" >&2; exit 2; }
echo "== lint: no python / frontmatter / manifests / public text =="

py="$(find "$PLUGIN" -name '*.py' | sed "s#^$PLUGIN/##")"
check_rc "no Python files in the plugin" 0 "${#py}"

f="$PLUGIN/skills/monitors/SKILL.md"
head="$(sed -n '2,/^---$/p' "$f" 2>/dev/null)"
check "monitors: frontmatter name matches its directory" "name: monitors" "$head"
desc="$(grep '^description: ' <<<"$head")"
check "monitors: has a description" "description: " "$desc"
check_absent "monitors: description has no angle brackets (Codex rejects them)" "<" "$desc"
check_absent "monitors: description has no closing angle brackets" ">" "$desc"
check_rc "one skill" 1 "$(find "$PLUGIN/skills" -name SKILL.md | wc -l | tr -d ' ')"
scripts="$(cd "$PLUGIN/scripts" 2>/dev/null && find . -name '*.sh' | sort | tr '\n' ' ')"
check "only the script the skill needs" "./preset.sh " "$scripts"

v1="$(jq -r .version "$PLUGIN/.claude-plugin/plugin.json" 2>/dev/null)"
v2="$(jq -r .version "$PLUGIN/.codex-plugin/plugin.json" 2>/dev/null)"
check "claude and codex manifests carry the same version" "$v1" "$v2"
# the release job bumps the version at each merge: only its shape is checked
check "the version is MAJOR.MINOR.PATCH" "semver" "$(grep -Eqx '[0-9]+\.[0-9]+\.[0-9]+' <<<"$v1" && echo semver || echo "$v1")"
check "claude manifest names the plugin" "monitors-extended" "$(jq -r .name "$PLUGIN/.claude-plugin/plugin.json" 2>/dev/null)"
check "codex manifest names the plugin" "monitors-extended" "$(jq -r .name "$PLUGIN/.codex-plugin/plugin.json" 2>/dev/null)"
check "codex manifest points at the skills" "./skills/" "$(jq -r .skills "$PLUGIN/.codex-plugin/plugin.json" 2>/dev/null)"
check "claude manifest depends on herdr-graph-engineering" '["herdr-graph-engineering"]' "$(jq -c .dependencies "$PLUGIN/.claude-plugin/plugin.json" 2>/dev/null)"

# one plugin, one job: no path into another plugin's folder
leak="$(grep -rnE 'plugins/herdr-graph-engineering/|\.\./herdr-graph-engineering|\.\./\.\./\.\./herdr' "$PLUGIN" --include='*.md' --include='*.sh' --include='*.yaml' --include='*.json' --exclude-dir=tests || true)"
check_rc "no path into another plugin" 0 "${#leak}"
[[ -n "$leak" ]] && echo "$leak" | head -5 | sed 's/^/     /'

sk="$(cat "$f" 2>/dev/null)"
check "skill: renders through the script" 'bash "../../scripts/preset.sh" render' "$sk"
check "skill: hands off to the orchestrator skill" "herdr-graph-engineering:orchestrate" "$sk"
check "skill: names the orchestrator skill in OpenCode" "OpenCode names a skill without its plugin" "$sk"
check "skill: the lane uses the monitor pattern itself" "pattern monitor" "$sk"
check "skill: checks the lane name against the lane list" "monitor-NAME-2" "$sk"
check "skill: asks once to confirm" "Ask once to confirm" "$sk"
check "skill: the orchestrator asks for each approval" "monitor.sh allow" "$sk"
check "skill: never stores an approval itself" "never stores an approval" "$sk"
check "skill: a request file when the chat is not the orchestrator" "request file" "$sk"
check "skill: warns when the session monitor is on" "session monitor" "$sk"
check "skill: stops with the install command when the orchestrator plugin is missing" "install" "$sk"

rd="$(cat "$PLUGIN/README.md" 2>/dev/null)"
check "README: a Clients section" "## Clients" "$rd"
check "README: add your own preset" "## Add your own preset" "$rd"
check "README: the probe rules" "P5" "$rd"
check "README: Codex installs the dependency by hand" "Codex" "$rd"

# public text: presets and the README hold rules in general words
pub="$(grep -nE '\b[A-Z]?F[0-9]+\b|/home/|/Users/|20[0-9][0-9]-[0-9][0-9]-[0-9][0-9]' "$PLUGIN"/presets/*.yaml "$PLUGIN/README.md" "$PLUGIN/skills/monitors/SKILL.md" 2>/dev/null || true)"
check_rc "public text: no finding id, home path or date" 0 "${#pub}"
[[ -n "$pub" ]] && echo "$pub" | head -5 | sed 's/^/     /'

# the stub ps must be executable in git, or a checkout on a file system with real modes runs the real ps
if git -C "$PLUGIN" rev-parse --git-dir >/dev/null 2>&1; then
    check "stub ps is committed executable (mode 100755)" "100755 " "$(git -C "$PLUGIN" ls-files -s tests/fixtures/stub-ps/ps)"
fi

# bash 3.2 (the macOS /bin/bash) brace-expands a double-quoted "{a, b}" inside a "$( ... )" that is a
# command's argument, also one inside a single-quoted program (a jq regex's {0,63}); not in an
# assignment (x="$( ... )") and not in a nested $( ): the text goes into a variable first
braceinsub() { perl -0777 -ne 'my $t = $_; $t =~ s/^[ \t]*#[^\n]*$//mg; while ($t =~ /"\$\(((?:[^()]|\((?1)\))*)\)"/g) { my $in = $1; my $pre = substr($t, 0, $-[0]); $in =~ s/\$(\((?:[^()]++|(?1))*\))/X/g; next if $pre =~ /(?:^|[\s;(])[A-Za-z_][A-Za-z0-9_]*(?:\[[^]]*\])?\+?=$/ || $pre =~ /\n[ \t]*#[^\n]*$/; while ($in =~ /"((?:[^"\\]|\\.)*)"/g) { if ($1 =~ /(?<!\\)\{[^{}]*,[^{}]*(?<!\\)\}/) { print "$ARGV:", ($pre =~ tr/\n//) + 1, "\n"; last } } }' "$@"; }
# shellcheck disable=SC2016
ME_BR='check x "$(jq '\''test("^[a-z]{0,63}$")'\'' <<<"$s")"'
check_eq "the brace check finds a brace list in a \$( ) command argument" "-:1" "$(braceinsub - <<<"$ME_BR")"
# shellcheck disable=SC2016
ME_BR='x="$(jq '\''test("^[a-z]{0,63}$")'\'' <<<"$s")"'
check_eq "the brace check allows an assignment" "" "$(braceinsub - <<<"$ME_BR")"
found="$(find "$PLUGIN/scripts" "$PLUGIN/tests" -type f -name '*.sh' -not -name section-lint.sh -print0 | while IFS= read -r -d '' f; do braceinsub "$f"; done)"
check_eq "no brace list in a double-quoted string of a \$( ) command argument (bash 3.2)" "" "$found"
