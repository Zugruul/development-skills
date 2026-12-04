#!/usr/bin/env bash
# section-settings.sh -- sourced by run-tests.sh; do not run standalone.
# shellcheck disable=SC2016  # literal backticks of the table
# One settings skill (plan G.1, G.2): it holds the table and every settings rule; the toggle skills
# are thin aliases. test_settings_skill_aliases and the table check of test 12.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }
echo "== settings: one skill, thin aliases =="
ST="$PLUGIN/skills/settings/SKILL.md"
check "the settings skill exists" "name: settings" "$(cat "$ST" 2>/dev/null)"
for a in afk auto-merge auto-done auto-close auto-update feedback-loop ignore-ci-gates; do
    f="$PLUGIN/skills/$a/SKILL.md"
    check_rc "$a: an alias of 10 lines or fewer" 0 "$([ "$(wc -l <"$f")" -le 10 ] && echo 0 || echo 1)"
    check "$a: it runs the settings skill" "the \`settings\` skill" "$(cat "$f")"
    check_absent "$a: it holds no rule (no section of its own)" "## " "$(cat "$f")"
done
check "no references/settings.md" "gone" "$([ -e "$PLUGIN/references/settings.md" ] || echo gone)"
for row in afk auto-merge auto-done auto-close auto-update auto-compact feedback ignore-ci ci-local "done" stuck cap; do
    check "the table has a row for $row" "| \`$row\` |" "$(cat "$ST")"
done
# the "repository file: yes" rows equal REPO_SETTING_KEYS (test 12, table check)
yes="$(grep -E '^\| `[a-z_-]+` \|' "$ST" | awk -F'|' '{gsub(/[ `]/, "", $2); gsub(/ /, "", $6); if ($6 == "yes") print $2}' | sort | tr '\n' ' ')"
keys="$(sed -n 's/^REPO_SETTING_KEYS="\(.*\)"$/\1/p' "$PLUGIN/scripts/src/common.sh" | tr ' ' '\n' | sort | tr '\n' ' ')"
check "the repository-file column equals REPO_SETTING_KEYS" "[$keys]" "[$yes]"
check "every setting is set through one command" 'session.sh" setting' "$(cat "$ST")"
