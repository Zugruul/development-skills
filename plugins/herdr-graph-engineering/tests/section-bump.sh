#!/usr/bin/env bash
# shellcheck disable=SC2119,SC2120
# section-bump.sh -- sourced by run-tests.sh; do not run standalone.
# Versions are set once, at merge time: bump-at-merge.sh, and what merge.sh then accepts.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }
echo "== bump at merge =="

B_TMP="$(mktemp -d)"
B_REPO="$B_TMP/repo"
bg() { git -C "$B_REPO" -c user.name=t -c user.email=t@t "$@"; }
bump() { GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t bash "$PLUGIN/scripts/bump-at-merge.sh" --repo "$B_REPO" "$@" 2>&1; }
bversions() {
    (cd "$B_REPO" && jq -r .version plugins/demo/.claude-plugin/plugin.json plugins/demo/.codex-plugin/plugin.json &&
        jq -r '.plugins[].version' .claude-plugin/marketplace.json && sed -n 's/^version = "\(.*\)"/\1/p' plugins/demo/herdr-plugin.toml) | tr '\n' ' '
}
bonly() { ( # shellcheck source=/dev/null
    . "$PLUGIN/scripts/src/owndiff.sh" && pass_holds "$B_REPO" "$1" "$(bg rev-parse HEAD)" main ); }

git init -q -b main "$B_REPO"
mkdir -p "$B_REPO/.claude-plugin" "$B_REPO/plugins/demo/.claude-plugin" "$B_REPO/plugins/demo/.codex-plugin"
printf '{\n  "name": "mkt",\n  "version": "1.0.0",\n  "plugins": [\n    {\n      "name": "demo",\n      "version": "0.3.0",\n      "author": {"name": "x"}\n    },\n    {\n      "name": "other",\n      "version": "2.0.0"\n    }\n  ]\n}\n' >"$B_REPO/.claude-plugin/marketplace.json"
for f in .claude-plugin .codex-plugin; do printf '{\n    "name": "demo",\n    "version": "0.3.0"\n}\n' >"$B_REPO/plugins/demo/$f/plugin.json"; done
printf 'id = "demo"\nversion = "0.3.0"\nmin_herdr_version = "0.9.5"\n' >"$B_REPO/plugins/demo/herdr-plugin.toml"
bg add -A && bg commit -q -m init

bg checkout -q -b feat/a && echo a >"$B_REPO/plugins/demo/a.sh" && bg add -A && bg commit -q -m "fix: a"
gated="$(bg rev-parse HEAD)"
check "a fix takes a patch step" "BUMPED demo 0.3.1" "$(bump)"
check "every manifest moves, other entries stay" "0.3.1 0.3.1 0.3.1 2.0.0 0.3.1 " "$(bversions)"
before="$(bg rev-parse HEAD)"
check "a second run changes nothing" "BUMP UNCHANGED demo 0.3.1" "$(bump)"
check "and commits nothing" "$before" "$(bg rev-parse HEAD)"
bonly "$gated"; check_rc "a version commit after the gate is accepted" 0 $?

# another lane merges first and takes the same number
bg checkout -q main && bg checkout -q -b feat/b && echo b >"$B_REPO/plugins/demo/b.sh" && bg add -A && bg commit -q -m "feat: b"
check "a feat takes a minor step" "BUMPED demo 0.4.0" "$(bump)"
bg checkout -q main && bg merge -q --squash feat/b && bg commit -q -m "feat: b" && bg checkout -q feat/a
check "after main moved, the next number comes from main" "BUMPED demo 0.4.1" "$(bump)"
check "on every manifest" "0.4.1 0.4.1 0.4.1 2.0.0 0.4.1 " "$(bversions)"
check "with main merged in" "b.sh" "$(ls "$B_REPO/plugins/demo")"
bonly "$gated"; check_rc "version commits and a clean merge of main are accepted" 0 $?
# main already moved the version and is merged in before the bump: still one step past main
bg checkout -q -b feat/c main~1 && echo c >"$B_REPO/plugins/demo/c.sh" && bg add -A && bg commit -q -m "fix: c" && bg merge -q --no-edit main
check "a bump after merging a main that moved the version steps past it" "BUMPED demo 0.4.1" "$(bump)"
bg checkout -q feat/a
echo more >>"$B_REPO/plugins/demo/a.sh" && bg commit -q -am "fix: more"
bonly "$gated"; check_rc "any other commit needs the gate again" 1 $?
sed -i.bak 's/"name": "x"/"name": "y"/' "$B_REPO/.claude-plugin/marketplace.json" && rm "$B_REPO/.claude-plugin/marketplace.json.bak"
gated="$(bg rev-parse HEAD)"; bg commit -q -am "chore: sneak"
bonly "$gated"; check_rc "another line in a manifest needs the gate again" 1 $?

# a real conflict leaves the branch as it was
bg checkout -q main && echo theirs >"$B_REPO/plugins/demo/a.sh" && sed -i.bak 's/0\.4\.0/0.5.0/' "$B_REPO"/plugins/demo/.c*-plugin/plugin.json && rm "$B_REPO"/plugins/demo/.c*-plugin/*.bak && bg add -A && bg commit -q -m "feat: c" && bg checkout -q feat/a
before="$(bg rev-parse HEAD)"
out="$(bump)"; rc=$?
check_rc "a conflict with main is refused" 6 "$rc"
check "and says what to do" "does not merge cleanly" "$out"
check "the branch is as it was" "$before $(printf '')" "$(bg rev-parse HEAD) $(bg status --porcelain)"
# a re-bump keeps the step the branch's bump took
bg checkout -q main && sed -i.bak 's/0\.4\.0/0.5.0/' "$B_REPO"/.claude-plugin/marketplace.json "$B_REPO"/plugins/demo/herdr-plugin.toml && rm "$B_REPO"/.claude-plugin/*.bak "$B_REPO"/plugins/demo/*.bak && bg commit -q -am "chore: the other manifests"
bg checkout -q -b feat/k main && echo k >"$B_REPO/plugins/demo/k.sh" && bg add -A && bg commit -q -m "fix: k"
check "a fix bumped as a minor step" "BUMPED demo 0.6.0" "$(bump --level minor)"
bg checkout -q -b feat/l main && echo l >"$B_REPO/plugins/demo/l.sh" && bg add -A && bg commit -q -m "fix: l" && bump >/dev/null
bg checkout -q main && bg merge -q --squash feat/l && bg commit -q -m "fix: l" && bg checkout -q feat/k
check "the re-bump is a minor step again" "BUMPED demo 0.6.0" "$(bump)"
check "an explicit level still wins" "BUMPED demo 0.5.2" "$(bump --level patch)"
bg checkout -q feat/a
echo x >"$B_REPO/dirty"
check "a dirty checkout is refused" "uncommitted changes" "$(bump)"

echo "== passes: base edits near the lane's lines =="
B_REPO="$B_TMP/near"
git init -q -b main "$B_REPO"
bfile() { cat >"$B_REPO/f.txt"; bg add -A && bg commit -q -m "$1"; }
seq 1 40 | bfile init
bg checkout -q -b feat/n && seq 1 40 | sed 's/^10$/lane/' | bfile "fix: lane"
gated="$(bg rev-parse HEAD)"
bg checkout -q main && seq 1 40 | sed 's/^12$/base/' | bfile near
bg checkout -q feat/n && bg merge -q --no-edit main
check "the base's line is merged in" "base" "$(cat "$B_REPO/f.txt")"
bonly "$gated"; check_rc "a clean base merge two lines away keeps the pass" 0 $?
# the same lines without context, at another place: not the same change
bg checkout -q -b feat/mv main && { seq 1 11; echo base; seq 13 20; echo added; seq 21 40; } | bfile "feat: add"
gated="$(bg rev-parse HEAD)"
{ seq 1 11; echo base; seq 13 30; echo added; seq 31 40; } | bfile "fix: move"
bonly "$gated"; check_rc "a commit that moves the lane's lines needs the gate again" 1 $?
# so does a merge of the base that was edited by hand
bg checkout -q main && { seq 1 11; echo base; seq 13 37; echo late; seq 39 40; } | bfile late
bg checkout -q feat/mv && bg reset -q --hard "$gated" && bg merge -q --no-commit main >/dev/null 2>&1
{ seq 1 11; echo base; seq 13 30; echo added; seq 31 37; echo late; seq 39 40; } | bfile "merge main"
bonly "$gated"; check_rc "a merge of the base that moves them needs the gate again" 1 $?

echo "== bump at merge: one plugin (--plugin), active git operations =="
# two plugins, demo and other, at 1.0.0; each case starts a branch from main
B_MULTI="$B_TMP/multi"
bm() { git -C "$B_MULTI" -c user.name=t -c user.email=t@t "$@"; }
bmbump() { GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t bash "$PLUGIN/scripts/bump-at-merge.sh" --repo "$B_MULTI" --base main "$@" 2>&1; }
bmv() { jq -r .version "$B_MULTI/plugins/$1/.claude-plugin/plugin.json"; }
bmcommit() { # subject, path... (each path gets a new line)
    local s="$1" p
    shift
    for p in "$@"; do mkdir -p "$B_MULTI/$(dirname "$p")" && echo "$s" >>"$B_MULTI/$p"; done
    bm add -A && bm commit -q -m "$s"
}
git init -q -b main "$B_MULTI"
mkdir -p "$B_MULTI/.claude-plugin"
printf '{\n  "name": "mkt",\n  "plugins": [\n    {\n      "name": "demo",\n      "version": "1.0.0"\n    },\n    {\n      "name": "other",\n      "version": "1.0.0"\n    }\n  ]\n}\n' >"$B_MULTI/.claude-plugin/marketplace.json"
for p in demo other; do
    for f in .claude-plugin .codex-plugin; do
        mkdir -p "$B_MULTI/plugins/$p/$f"
        printf '{\n    "name": "%s",\n    "version": "1.0.0"\n}\n' "$p" >"$B_MULTI/plugins/$p/$f/plugin.json"
    done
done
bm add -A && bm commit -q -m init

bm checkout -q -b b1 main && bmcommit "fix: both" plugins/demo/x.sh plugins/other/x.sh
out="$(bmbump --plugin demo)"
check "B1 --plugin bumps the named plugin only" "BUMPED demo 1.0.1" "$out"
check_absent "B1 and names no other plugin" "other" "$out"
check "B1 the other plugin keeps its version" "1.0.0" "$(bmv other)"
bm checkout -q -b b2 main && bmcommit "fix: other" plugins/other/x.sh
check "B2 --plugin with no change to it: BUMP NOTHING" "BUMP NOTHING" "$(bmbump --plugin demo)"
bm checkout -q -b b3 main && bmcommit "feat: other" plugins/other/x.sh && bmcommit "fix: demo" plugins/demo/x.sh
check "B3 a feat of another plugin does not raise the step" "BUMPED demo 1.0.1" "$(bmbump --plugin demo)"
bm checkout -q -b b4 main && bmcommit "feat!: other" plugins/other/x.sh && bmcommit "fix: demo" plugins/demo/x.sh
check "B4 a breaking change of another plugin does not raise the step" "BUMPED demo 1.0.1" "$(bmbump --plugin demo)"
bm checkout -q -b b5 main && bmcommit "feat: docs" plugins/demo/README.md plugins/demo/tests/t.sh && bmcommit "fix: demo" plugins/demo/x.sh
check "B5 a feat of README.md and tests/ alone does not raise the step" "BUMPED demo 1.0.1" "$(bmbump --plugin demo)"
bm checkout -q -b b6 main && bmcommit "feat: other" plugins/other/x.sh && bmcommit "fix: demo" plugins/demo/x.sh
check "B6 without --plugin the step stays global" "BUMPED demo 1.1.0, other 1.1.0" "$(bmbump)"
bmbump --plugin demo --plugin other >/dev/null; check_rc "B6 --plugin given twice is a usage error" 2 $?
# B7: an active operation with a clean status: a rebase stopped at edit, a merge with nothing staged
bm checkout -q -b b7 main && bmcommit "fix: one" plugins/demo/x.sh && bmcommit "fix: two" plugins/demo/y.sh
GIT_SEQUENCE_EDITOR="sed -i.bak 1s/^pick/edit/" bm rebase -q -i HEAD~1 >/dev/null 2>&1
before="$(bm rev-parse HEAD)"
for args in "" "--plugin demo"; do
    # shellcheck disable=SC2086
    out="$(bmbump $args)"; rc=$?
    check_rc "B7 a rebase stopped at edit is refused (${args:-no --plugin})" 6 "$rc"
    check "B7 the rebase is still there, HEAD unchanged (${args:-no --plugin})" "yes $before" \
        "$([ -d "$B_MULTI/.git/rebase-merge" ] && echo yes) $(bm rev-parse HEAD)"
done
bm rebase --abort
bm checkout -q -b b7side main && bmcommit "fix: side" plugins/other/z.sh
bm checkout -q b7 && bm merge -q -s ours --no-commit b7side >/dev/null 2>&1
check "B7 the merge leaves a clean status" "[]" "[$(bm status --porcelain)]"
before="$(bm rev-parse HEAD)"
for args in "" "--plugin demo"; do
    # shellcheck disable=SC2086
    out="$(bmbump $args)"; rc=$?
    check_rc "B7 an active merge with a clean status is refused (${args:-no --plugin})" 6 "$rc"
    check "B7 and says why (${args:-no --plugin})" "MERGE_HEAD" "$out"
    check "B7 the merge is still there, HEAD unchanged (${args:-no --plugin})" "yes $before" \
        "$([ -f "$B_MULTI/.git/MERGE_HEAD" ] && echo yes) $(bm rev-parse HEAD)"
done
bm merge --abort
# B8: --exclude REF leaves the commits REF has out of the step (semver.sh: the push base)
bm checkout -q -b b8side main && bmcommit "feat: side" plugins/demo/s.sh
bm checkout -q -b b8 main && bmcommit "fix: demo" plugins/demo/x.sh && bm merge -q --no-edit b8side
check "B8 without --exclude the merged feat sets the step" "BUMPED demo 1.1.0" "$(bmbump --plugin demo)"
bm reset -q --hard HEAD^
check "B8 --exclude leaves the commits of REF out of the step" "BUMPED demo 1.0.1" "$(bmbump --plugin demo --exclude b8side)"
bm reset -q --hard HEAD^
bmbump --plugin demo --exclude b8side --exclude main >/dev/null; check_rc "B8 --exclude can be given more than once" 0 $?
bm reset -q --hard HEAD^
bmbump --plugin demo --exclude >/dev/null; check_rc "B8 --exclude without a value is a usage error" 2 $?
bmbump --plugin demo --exclude nosuchref >/dev/null; check_rc "B8 an --exclude that is no commit is refused" 6 $?
# B9: a merge's own change counts for the step, with or without --plugin; a clean merge does not
bm checkout -q -b b9side main && bmcommit "docs: side" root.txt
bm checkout -q -b b9 main && bmcommit "fix: demo" plugins/demo/x.sh
bm merge -q --no-ff -m "feat: clean merge" b9side
for args in "" "--plugin demo"; do
    # shellcheck disable=SC2086
    check "B9 a clean merge's subject does not set the step (${args:-no --plugin})" "BUMPED demo 1.0.1" "$(bmbump $args)"
    bm reset -q --hard HEAD^
done
bm reset -q --hard HEAD^
bm checkout -q b9side && bmcommit "docs: side 2" root.txt && bm checkout -q b9
bm merge -q --no-ff --no-commit b9side >/dev/null 2>&1
echo own >>"$B_MULTI/plugins/demo/x.sh" && bm add -A && bm commit -q -m "feat: merge with its own change"
for args in "" "--plugin demo"; do
    # shellcheck disable=SC2086
    check "B9 a merge's own change sets the step (${args:-no --plugin})" "BUMPED demo 1.1.0" "$(bmbump $args)"
    bm reset -q --hard HEAD^
done

rm -rf "$B_TMP"
unset -f bfile bm bmbump bmv bmcommit
unset B_MULTI
