#!/usr/bin/env bash
# shellcheck disable=SC2016  # single quotes: literal SKILL.md text
# section-clients.sh -- sourced by run-tests.sh; do not run standalone.
# Every skill must be followable in Claude Code, Codex and OpenCode.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/monitors-datadog/tests/run-tests.sh" >&2; exit 2; }
echo "== clients: the skill works in Claude Code, Codex and OpenCode =="

for f in "$PLUGIN"/skills/*/SKILL.md; do
    skill="$(basename "$(dirname "$f")")"
    text="$(cat "$f")"
    body="$(awk 'n >= 2 { print } /^---$/ { n++ }' "$f")"
    if grep -qF '../../' <<<"$body"; then
        check "$skill: takes ../../ from the real folder of a linked skill" "If this skill folder is a symlink" "$body"
    fi
    if grep -qF '$ARGUMENTS' <<<"$body"; then
        check "$skill: says where the argument is when the placeholder stays" "leaves that placeholder as it is" "$body"
    fi
    if grep -qF 'AskUserQuestion' <<<"$body"; then
        check "$skill: names the other clients' question tools" "request_user_input" "$text"
        check "$skill: says what to do without a question tool" "ithout a question tool" "$text"
    fi
    if grep -qE '`herdr:[a-z-]+`' <<<"$body"; then
        check "$skill: says how OpenCode names another plugin's skill" "OpenCode names a skill without its plugin" "$body"
    fi
done
