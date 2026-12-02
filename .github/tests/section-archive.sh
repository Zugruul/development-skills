#!/usr/bin/env bash
# section-archive.sh -- sourced by run-tests.sh; do not run standalone.
# The archived marketplace is gone, its last version is documented in AGENTS.md, and the
# release workflows (semver.sh, changelog.sh) serve the maintained plugins only.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash .github/tests/run-tests.sh" >&2; exit 2; }
A_TMP="$(mktemp -d)"
A_OLD='archived/'
A_MARKET='development-skills-archived'
A_OLDPLUGIN='spec-workflow'

# section_of FILE HEADING: the lines of one "## " section of a markdown file
section_of() { awk -v h="$2" '/^## / { on = ($0 == h) } on' "$1" 2>/dev/null; }

test_no_archived_left() {
    echo "== test_no_archived_left =="
    check "no tracked file under archived/" "[]" "[$(git -C "$REPO" ls-files archived | head -3)]"
    local links="" mode blob path
    while read -r mode blob _ path; do
        [ "$mode" = 120000 ] || continue
        case "$(git -C "$REPO" cat-file -p "$blob")" in *archived*) links="$links $path" ;; esac
    done <<<"$(git -C "$REPO" ls-files -s)"
    check "no tracked symlink points into archived/" "[]" "[$links]"
    # AGENTS.md may name it only in its "Archived plugins (removed)" entry; tests name it to check
    local hits
    hits="$(git -C "$REPO" grep -n -e "$A_OLD" -e "$A_MARKET" -- ':!CHANGELOG.md' ':!docs' ':!SPEC*.md' ':!AGENTS.md' ':!.github/tests' | head -3)"
    check "nothing outside history names archived/ or its marketplace" "[]" "[$hits]"
    hits="$(awk '/^## / { on = ($0 == "## Archived plugins (removed)") } !on' "$REPO/AGENTS.md" | grep -n -e "$A_OLD" -e "$A_MARKET" | head -3)"
    check "AGENTS.md names archived/ only in its Archived plugins (removed) entry" "[]" "[$hits]"
    check "no tracked file under .neural-network" "[]" "[$(git -C "$REPO" ls-files .neural-network | head -3)]"
    check ".gitignore has no spec-workflow managed block" "[]" "[$(grep -n "$A_OLDPLUGIN managed" "$REPO/.gitignore")]"
    local p rc
    for p in .claude/ui-hub/x .claude/ITERATIVE_UI_OFF .claude/worktrees/x; do
        git -C "$REPO" check-ignore -q "$p"; rc=$?
        check_rc "$p is still ignored" 0 "$rc"
    done
    hits="$(grep -l -e "$A_OLD" -e "$A_OLDPLUGIN" "$REPO"/.github/workflows/*.yml)"
    check "no workflow names archived/ or spec-workflow" "[]" "[$hits]"
    local out
    out="$(bash "$REPO/.github/scripts/check-marketplaces.sh" 2>&1)"; rc=$?
    check_rc "check-marketplaces.sh passes with the root marketplace only" 0 "$rc"
    check "check-marketplaces.sh checks the root" "checked .:" "$out"
    check "check-marketplaces.sh checks nothing else" "[]" "[$(grep '^checked' <<<"$out" | grep -v '^checked \.:')]"
}

# A fixture repository with two maintained plugins, a and b, at 1.0.0, and a frozen history.
a_fixture() {
    local f="$1" n
    rm -rf "$f"
    mkdir -p "$f/.claude-plugin"
    git init -q -b main "$f"
    git -C "$f" config user.name test
    git -C "$f" config user.email test@example.com
    git -C "$f" config commit.gpgsign false
    jq -n '{name: "m", plugins: [{name: "a", source: "./plugins/a", version: "1.0.0"}, {name: "b", source: "./plugins/b", version: "1.0.0"}]}' >"$f/.claude-plugin/marketplace.json"
    for n in a b; do
        mkdir -p "$f/plugins/$n/.claude-plugin" "$f/plugins/$n/.codex-plugin" "$f/plugins/$n/scripts"
        jq -n --arg n "$n" '{name: $n, version: "1.0.0"}' >"$f/plugins/$n/.claude-plugin/plugin.json"
        jq -n --arg n "$n" '{name: $n, version: "1.0.0", skills: "./skills/"}' >"$f/plugins/$n/.codex-plugin/plugin.json"
        echo 'echo hi' >"$f/plugins/$n/scripts/run.sh"
    done
    printf '# Changelog\n\nold header\n\n## Archived history (old versions, frozen 2026-01-01)\n\n## v0.1.0 — 2026-01-01\n\n- old entry\n' >"$f/CHANGELOG.md"
    echo '# m' >"$f/README.md"
    git -C "$f" add -A
    git -C "$f" commit -q -m "feat: start"
}

test_workflows_maintained_only() {
    echo "== test_workflows_maintained_only =="
    local f="$A_TMP/repo" out rc head frozen
    local semver="$REPO/.github/scripts/semver.sh" changelog="$REPO/.github/scripts/changelog.sh"
    export BUMP_SCRIPT="$REPO/plugins/herdr-graph-engineering/scripts/bump-at-merge.sh"
    a_fixture "$f"
    frozen="$(sed -n '/^## Archived history/,$p' "$f/CHANGELOG.md")"

    echo 'echo fixed' >"$f/plugins/a/scripts/run.sh"
    git -C "$f" commit -q -am "fix(a): print fixed"
    out="$(bash "$semver" --repo "$f" 2>&1)"; rc=$?
    check_rc "semver: a fix without its bump: succeeds" 0 "$rc"
    check "semver: a fix without its bump: bumps that plugin" "a 1.0.1" "$out"
    check "semver: the release commit" "chore(release): a 1.0.1" "$(git -C "$f" log -1 --format=%s)"
    check "semver: a is at 1.0.1 in both manifests and the marketplace" "1.0.1 1.0.1 1.0.1" \
        "$(jq -r .version "$f/plugins/a/.claude-plugin/plugin.json") $(jq -r .version "$f/plugins/a/.codex-plugin/plugin.json") $(jq -r '.plugins[0].version' "$f/.claude-plugin/marketplace.json")"
    check "semver: the other plugin keeps its version" "1.0.0" "$(jq -r .version "$f/plugins/b/.claude-plugin/plugin.json")"
    head="$(git -C "$f" rev-parse HEAD)"
    out="$(bash "$semver" --repo "$f" 2>&1)"; rc=$?
    check_rc "semver: on its own release commit: succeeds" 0 "$rc"
    check "semver: on its own release commit: no second bump" "$head" "$(git -C "$f" rev-parse HEAD)"

    echo 'echo b' >"$f/plugins/b/scripts/run.sh"
    for out in plugins/b/.claude-plugin/plugin.json plugins/b/.codex-plugin/plugin.json; do
        jq '.version = "1.0.1"' "$f/$out" >"$A_TMP/v" && cat "$A_TMP/v" >"$f/$out"
    done
    jq '.plugins[1].version = "1.0.1"' "$f/.claude-plugin/marketplace.json" >"$A_TMP/v" && cat "$A_TMP/v" >"$f/.claude-plugin/marketplace.json"
    git -C "$f" commit -q -am "fix(b): print b"
    head="$(git -C "$f" rev-parse HEAD)"
    out="$(bash "$semver" --repo "$f" 2>&1)"; rc=$?
    check_rc "semver: a commit that bumped itself: succeeds" 0 "$rc"
    check "semver: a commit that bumped itself: BUMP UNCHANGED" "BUMP UNCHANGED" "$out"
    check "semver: a commit that bumped itself: no new commit" "$head" "$(git -C "$f" rev-parse HEAD)"

    echo 'more' >>"$f/README.md"
    git -C "$f" commit -q -am "docs: explain the readme"
    head="$(git -C "$f" rev-parse HEAD)"
    out="$(bash "$semver" --repo "$f" 2>&1)"; rc=$?
    check_rc "semver: a docs-only commit: succeeds" 0 "$rc"
    check "semver: a docs-only commit: no bump" "BUMP NOTHING" "$out"
    check "semver: a docs-only commit: no new commit" "$head" "$(git -C "$f" rev-parse HEAD)"

    out="$(bash "$changelog" --repo "$f" 2>&1)"; rc=$?
    check_rc "changelog: succeeds" 0 "$rc"
    local a_part b_part
    a_part="$(section_of "$f/CHANGELOG.md" "## a")"
    b_part="$(section_of "$f/CHANGELOG.md" "## b")"
    check "changelog: a has its new version" "### v1.0.1" "$a_part"
    check "changelog: the fix is under a's new version" "print fixed" "$(awk '/^### v1\.0\.1/ { on = 1; next } /^###? / { on = 0 } on' <<<"$a_part")"
    check "changelog: b lists its own fix" "print b" "$b_part"
    check "changelog: a does not list b's fix" "[]" "[$(grep 'print b' <<<"$a_part")]"
    check "changelog: a docs-only commit has no plugin entry" "[]" "[$(grep 'explain the readme' "$f/CHANGELOG.md")]"
    check "changelog: the frozen history is copied as it is" "$frozen" "$(sed -n '/^## Archived history/,$p' "$f/CHANGELOG.md")"
    cp "$f/CHANGELOG.md" "$A_TMP/first"
    bash "$changelog" --repo "$f" >/dev/null 2>&1
    cmp -s "$A_TMP/first" "$f/CHANGELOG.md"; rc=$?
    check_rc "changelog: a second run gives the same file" 0 "$rc"
    git -C "$f" commit -q -am "chore(changelog): regenerate" >/dev/null
    bash "$changelog" --repo "$f" >/dev/null 2>&1
    cmp -s "$A_TMP/first" "$f/CHANGELOG.md"; rc=$?
    check_rc "changelog: its own commit changes nothing (loop-safe)" 0 "$rc"

    local hits
    hits="$(grep -l -e "$A_OLD" -e "$A_OLDPLUGIN" "$REPO/.github/workflows/semver.yml" "$REPO/.github/workflows/changelog.yml" "$semver" "$changelog" 2>&1)"
    check "neither workflow nor script names archived/ or spec-workflow" "[]" "[$hits]"
    unset BUMP_SCRIPT
}

test_archived_ref_documented() {
    echo "== test_archived_ref_documented =="
    local entry hash removal
    entry="$(section_of "$REPO/AGENTS.md" "## Archived plugins (removed)")"
    check "AGENTS.md has an Archived plugins (removed) entry" "## Archived plugins (removed)" "$entry"
    check "the entry gives the rule" "the parent of the commit that removed archived/" "$entry"
    check "the entry gives the command" "git log -1 --format=%H --diff-filter=D -- archived/README.md" "$entry"
    hash="$(grep -oE '\b[0-9a-f]{40}\b' <<<"$entry" | head -1)"
    if [ -n "$hash" ]; then
        removal="$(git -C "$REPO" log -1 --format=%H --diff-filter=D -- archived/README.md)"
        check "the hash is the parent of the removal commit" "$hash" "$(git -C "$REPO" rev-parse "$removal^" 2>&1)"
        git -C "$REPO" cat-file -e "$hash:archived/README.md" 2>/dev/null
        check_rc "the hash holds archived/README.md" 0 $?
    fi
    # herdr-simple-orchestrate was removed from plugins/ directly: its line names a short hash
    # (the 40-character one above is archived/'s) of a commit that still holds the plugin.
    local line short bt='`'
    line="$(grep -F "${bt}herdr-simple-orchestrate${bt}" <<<"$entry" | head -1)"
    check "the entry names herdr-simple-orchestrate" "herdr-simple-orchestrate" "$line"
    short="$(grep -oE "${bt}[0-9a-f]{12}${bt}" <<<"$line" | tr -d "$bt" | head -1)"
    git -C "$REPO" cat-file -e "$short:plugins/herdr-simple-orchestrate/.claude-plugin/plugin.json" 2>/dev/null
    check_rc "its hash holds plugins/herdr-simple-orchestrate/" 0 $?
    r=NO; [ -d "$REPO/plugins/herdr-simple-orchestrate" ] && r=YES
    check "and the plugin is gone from plugins/" NO "$r"
    check "the entry says how to uninstall it in Codex" "codex plugin remove herdr-simple-orchestrate@development-skills" "$entry"
}

test_no_archived_left
test_workflows_maintained_only
test_archived_ref_documented
rm -rf "$A_TMP"
unset -f section_of a_fixture test_no_archived_left test_workflows_maintained_only test_archived_ref_documented
