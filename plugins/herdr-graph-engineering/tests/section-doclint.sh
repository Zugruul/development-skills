#!/usr/bin/env bash
# shellcheck disable=SC2016  # single quotes: Markdown with backticks
# section-doclint.sh -- sourced by run-tests.sh; do not run standalone.
# tests/eval/doclint.sh: every pointer of this plugin opens, and a skill names a reference file by a path
# that opens from the skill's own folder.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

DL_TMP="$(mktemp -d)"
# dl_plugin DIR BODY: a plugin of one skill and three reference files; the skill's text is BODY
dl_plugin() {
    mkdir -p "$1/skills/a" "$1/references/running"
    printf '# Router\n\nSee `references/running.md` and `running/03-listen.md`.\n' >"$1/references/router.md"
    printf '# Running\n' >"$1/references/running.md"
    printf '# Listen\n' >"$1/references/running/03-listen.md"
    printf -- '---\nname: a\ndescription: One skill.\n---\n\n# A\n\nSee `../../references/router.md`.\n%s\n' "$2" >"$1/skills/a/SKILL.md"
}
dl_plugin "$DL_TMP/good" 'Write notes.md. See `../../references/running/03-listen.md` and [running.md](../../references/running.md#running).'
dl_plugin "$DL_TMP/bad" 'Read `router.md` first.
Then (running/03-listen.md).
Then `references/running.md`.
Then `03-listen.md`.
Then `../references/router.md`.
Write notes.md.
[router.md](../../references/router.md), then router.md.'
# this plugin takes the longest: it runs beside the two small ones
bash "$PLUGIN/tests/eval/doclint.sh" "$PLUGIN" >"$DL_TMP/plugin.out" 2>&1 &
dl_pid=$!
good="$(bash "$PLUGIN/tests/eval/doclint.sh" "$DL_TMP/good" 2>&1)"; good_rc=$?
bad="$(bash "$PLUGIN/tests/eval/doclint.sh" "$DL_TMP/bad" 2>&1)"; bad_rc=$?
wait "$dl_pid"; plugin_rc=$?

echo "== doclint: a skill names a reference by a path that opens from its own folder =="
check_rc "a skill with full paths passes" 0 "$good_rc"
check "and says so" "DOCLINT ok" "$good"
check_rc "a skill with a path that does not open fails" 1 "$bad_rc"
check "a bare name" "SKILL-PATH skills/a/SKILL.md:9 names router.md," "$bad"
check "a section file by its folder" "SKILL-PATH skills/a/SKILL.md:10 names running/03-listen.md," "$bad"
check "a path from the plugin's root" "SKILL-PATH skills/a/SKILL.md:11 names references/running.md," "$bad"
check "a section file by its name alone" "SKILL-PATH skills/a/SKILL.md:12 names 03-listen.md," "$bad"
check "a path one folder short" "SKILL-PATH skills/a/SKILL.md:13 names ../references/router.md," "$bad"
check "a bare name beside a link with that name as its label" "SKILL-PATH skills/a/SKILL.md:15 names router.md," "$bad"
check_absent "a file that is no reference is left alone" "names notes.md" "$bad"
check_absent "and so is a reference file that names another one" "SKILL-PATH references/" "$bad"

echo "== doclint: this plugin =="
check_rc "every pointer, reference and description of this plugin passes" 0 "$plugin_rc"
grep '^FAIL ' "$DL_TMP/plugin.out" | sed 's/^FAIL /     /'
rm -rf "${DL_TMP:?}"
