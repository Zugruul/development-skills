#!/usr/bin/env bash
# shellcheck disable=SC2016  # single quotes: literal SKILL.md text
# section-clients.sh -- sourced by run-tests.sh; do not run standalone.
# Every skill must be followable in Claude Code, Codex and OpenCode.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }
echo "== clients: skills work in Claude Code, Codex and OpenCode =="

for f in "$PLUGIN"/skills/*/SKILL.md; do
    skill="$(basename "$(dirname "$f")")"
    text="$(cat "$f")"
    body="$(awk 'n >= 2 { print } /^---$/ { n++ }' "$f")"
    # install-skills.sh links skill folders: a tool that tidies "../.." as text would miss the plugin
    if grep -qF '../../' <<<"$body"; then
        check "$skill: takes ../../ from the real folder of a linked skill" "If this skill folder is a symlink" "$body"
    fi
    # only Claude Code fills in the placeholder
    if grep -qF '$ARGUMENTS' <<<"$body"; then
        check "$skill: says where the argument is when the placeholder stays" "leaves that placeholder as it is" "$body"
    fi
    if grep -qF 'AskUserQuestion' <<<"$body"; then
        check "$skill: names the other clients' question tools" "request_user_input" "$text"
        check "$skill: says what to do without a question tool" "ithout a question tool" "$text"
    fi
    # OpenCode lists a skill by its bare name
    if grep -qE '`herdr:[a-z-]+`' <<<"$body"; then
        check "$skill: says how OpenCode names another plugin's skill" "OpenCode names a skill without its plugin" "$body"
    fi
done

C_ORCH="$(cat "$PLUGIN/skills/orchestrate/SKILL.md" "$PLUGIN"/references/*.md)"
check_absent "orchestrate: no compaction key that OpenCode 1.19.4 drops" "compaction.buffer" "$C_ORCH"
check "orchestrate: the OpenCode plugin wakes the chat and brings the block back" "opencode/herdr-graph.js" "$C_ORCH"
check_absent "orchestrate: Codex is not said to lack the compaction hooks" "in Claude Code the hooks bring the block back; elsewhere" "$C_ORCH"

# the CLOSED group's request (panel [remove all], [remove some], [configure]): the orchestrator asks
# with each client's own question tool
C_CLOSED="$(awk '/^## Closed lanes request/ { on = 1; print; next } on && /^## / { exit } on' "$PLUGIN/references/closing.md")"
check "closing.md: a Closed lanes request section" "Closed lanes request v1" "$C_CLOSED"
check "closing.md: Claude Code asks with AskUserQuestion" "AskUserQuestion" "$C_CLOSED"
check "closing.md: Codex asks with request_user_input or plain text" "request_user_input" "$C_CLOSED"
check "closing.md: OpenCode asks with question" '`question` (OpenCode)' "$C_CLOSED"
check "orchestrate: points to the Closed lanes request" "Closed lanes request" "$(cat "$PLUGIN/skills/orchestrate/SKILL.md")"
check_absent "closing.md: no buttons of the removed bash panel" "[clear all reviews]" "$(cat "$PLUGIN/references/closing.md")"
check "settings: the table has closed-keep" '| `closed-keep` |' "$(cat "$PLUGIN/skills/settings/SKILL.md")"
