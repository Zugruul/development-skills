#!/usr/bin/env bash
# section-lint.sh -- sourced by run-tests.sh; do not run standalone.
# Static contracts: no Python, portable skill frontmatter, both manifests agree, the dependency on
# herdr-graph-engineering, no path into another plugin, the public text has no local path or date,
# and the reads only use pup with its read-only flags.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/monitors-datadog/tests/run-tests.sh" >&2; exit 2; }
echo "== lint: no python / frontmatter / manifests / public text / read-only pup =="

py="$(find "$PLUGIN" -name '*.py' | sed "s#^$PLUGIN/##")"
check_rc "no Python files in the plugin" 0 "${#py}"

f="$PLUGIN/skills/monitors-datadog/SKILL.md"
head="$(sed -n '2,/^---$/p' "$f" 2>/dev/null)"
check "monitors-datadog: frontmatter name matches its directory" "name: monitors-datadog" "$head"
desc="$(grep '^description: ' <<<"$head")"
check "monitors-datadog: has a description" "description: " "$desc"
check_absent "monitors-datadog: description has no angle brackets (Codex rejects them)" "<" "$desc"
check_absent "monitors-datadog: description has no closing angle brackets" ">" "$desc"
check_rc "one skill" 1 "$(find "$PLUGIN/skills" -name SKILL.md | wc -l | tr -d ' ')"
scripts="$(cd "$PLUGIN/scripts" 2>/dev/null && find . -name '*.sh' | sort | tr '\n' ' ')"
check "only the scripts the skill needs" "./preset.sh ./pup-gate.sh " "$scripts"

v1="$(jq -r .version "$PLUGIN/.claude-plugin/plugin.json" 2>/dev/null)"
v2="$(jq -r .version "$PLUGIN/.codex-plugin/plugin.json" 2>/dev/null)"
check "claude and codex manifests carry the same version" "$v1" "$v2"
check "the version is MAJOR.MINOR.PATCH" "semver" "$(grep -Eqx '[0-9]+\.[0-9]+\.[0-9]+' <<<"$v1" && echo semver || echo "$v1")"
check "claude manifest names the plugin" "monitors-datadog" "$(jq -r .name "$PLUGIN/.claude-plugin/plugin.json" 2>/dev/null)"
check "codex manifest names the plugin" "monitors-datadog" "$(jq -r .name "$PLUGIN/.codex-plugin/plugin.json" 2>/dev/null)"
check "codex manifest points at the skills" "./skills/" "$(jq -r .skills "$PLUGIN/.codex-plugin/plugin.json" 2>/dev/null)"
check "claude manifest depends on herdr-graph-engineering" '["herdr-graph-engineering"]' "$(jq -c .dependencies "$PLUGIN/.claude-plugin/plugin.json" 2>/dev/null)"
check "claude manifest author" "Leonardo Marcelino Vieira" "$(jq -r .author.name "$PLUGIN/.claude-plugin/plugin.json" 2>/dev/null)"
check "claude manifest author URL" "https://github.com/Zugruul/development-skills" "$(jq -r .author.url "$PLUGIN/.claude-plugin/plugin.json" 2>/dev/null)"
check "codex manifest author" "Leonardo Marcelino Vieira" "$(jq -r .author.name "$PLUGIN/.codex-plugin/plugin.json" 2>/dev/null)"
check "codex manifest author URL" "https://github.com/Zugruul/development-skills" "$(jq -r .author.url "$PLUGIN/.codex-plugin/plugin.json" 2>/dev/null)"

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
check "skill: stops with the install command when the orchestrator plugin is missing" "install" "$sk"

rd="$(cat "$PLUGIN/README.md" 2>/dev/null)"
check "README: a Clients section" "## Clients" "$rd"
for client in 'Claude Code' Codex OpenCode; do
    check "README: the Clients section names $client" "$client" "$(awk '/^## / { on = ($0 == "## Clients") } on' "$PLUGIN/README.md")"
done
check "README: the preset schema" "## Add your own preset" "$rd"
check "README: the probe rules" "P5" "$rd"
check "README: the read-only pup flags" "--no-agent --read-only" "$rd"
check "README: the preflight" "PUP_MISSING" "$rd"
check "README: the auth check" "auth status" "$rd"
check "README: the runtime helper" "runtime_file" "$rd"
check "README: the preflight finding" "pup-access" "$rd"
check "README: the batched status read" "v1/slo/search" "$rd"
check "README: the privacy projection" "creator" "$rd"
check "README: the approvals" "approvals" "$rd"
check "README: no hooks, so no OpenCode plugin" "no hooks" "$rd"

pub="$(grep -nE '\b[A-Z]?F[0-9]+\b|/home/|/Users/|20[0-9][0-9]-[0-9][0-9]-[0-9][0-9]' "$PLUGIN"/presets/*.yaml "$PLUGIN/README.md" "$PLUGIN/skills/monitors-datadog/SKILL.md" 2>/dev/null || true)"
check_rc "public text: no finding id, home path or date" 0 "${#pub}"
[[ -n "$pub" ]] && echo "$pub" | head -5 | sed 's/^/     /'

reads="$(cat "$PLUGIN"/presets/*.yaml)"
check "preset: the preflight target" "auth '{org}' '{site}'" "$reads"
check "preset: the runtime helper is used" "{runtime}" "$reads"
check "preset: the tag reaches the status read" "'{tag}'" "$reads"
check_absent "preset: no stale per-SLO status call" "slos status" "$reads"
check_absent "preset: no matched-total claim" "more SLOs matched" "$reads"
helper="$(cat "$PLUGIN/scripts/pup-gate.sh")"
check "helper: the read-only pup flags" "pup --no-agent --read-only" "$helper"
check "helper: the auth status check" "auth status" "$helper"
check "helper: the missing marker" "PUP_MISSING" "$helper"
check "helper: the auth required marker" "AUTH_REQUIRED" "$helper"
# shellcheck disable=SC2016  # a literal jq expression
check "helper: the tag filter in the status projection" 'index($tag)' "$helper"
check_absent "helper: no credential environment variable" "DD_API_KEY" "$helper"
check_absent "helper: no app key environment variable" "DD_APP_KEY" "$helper"
check_absent "preset: no direct HTTP client" "curl " "$reads"
check_absent "preset: no shell wrapper" "bash -c" "$reads"
check_absent "preset: no credential environment variable" "DD_API_KEY" "$reads"
check_absent "preset: no app key environment variable" "DD_APP_KEY" "$reads"
check "fixture: the pup stub is executable" "yes" "$([ -x "$PLUGIN/tests/fixtures/pup" ] && echo yes || echo no)"
check "fixtures: synthetic email domain" "example.invalid" "$(cat "$PLUGIN/tests/fixtures/list.json")"
