#!/usr/bin/env bash
# shellcheck disable=SC2016  # stub bodies and workflow text hold literal $ on purpose
# section-semver.sh -- sourced by run-tests.sh; do not run standalone.
# The semver workflow's step on main (.github/scripts/semver.sh): it compares the push's base
# (github.event.before) with HEAD, skips a plugin whose version already changed in that range,
# and never bumps a plugin twice. Each test makes its own repository under SV_TMP.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash .github/tests/run-tests.sh" >&2; exit 2; }
echo "== semver: the push range =="
SV_TMP="$(mktemp -d)"
SV_BUMP="$REPO/plugins/herdr-graph-engineering/scripts/bump-at-merge.sh"
SV_SEMVER="$REPO/.github/scripts/semver.sh"
SV_ZERO=0000000000000000000000000000000000000000

# sv_fixture DIR: plugins a and b at 1.0.0 (both manifests, the marketplace, scripts/run.sh) on
# branch main, one commit "init", and a branch "side" with one more commit (a root file only)
sv_fixture() {
    local f="$1" n
    mkdir -p "$f/.claude-plugin"
    git init -q -b main "$f"
    git -C "$f" config user.name test
    git -C "$f" config user.email test@example.com
    git -C "$f" config commit.gpgsign false
    jq -n '{name: "m", plugins: [{name: "a", source: "./plugins/a", version: "1.0.0"}, {name: "b", source: "./plugins/b", version: "1.0.0"}]}' >"$f/.claude-plugin/marketplace.json"
    for n in a b; do
        mkdir -p "$f/plugins/$n/.claude-plugin" "$f/plugins/$n/.codex-plugin" "$f/plugins/$n/scripts"
        jq -n --arg n "$n" '{name: $n, version: "1.0.0"}' >"$f/plugins/$n/.claude-plugin/plugin.json"
        jq -n --arg n "$n" '{name: $n, version: "1.0.0"}' >"$f/plugins/$n/.codex-plugin/plugin.json"
        echo 'echo hi' >"$f/plugins/$n/scripts/run.sh"
    done
    echo '# m' >"$f/README.md"
    git -C "$f" add -A && git -C "$f" commit -q -m init
    git -C "$f" checkout -q -b side && echo side >"$f/side.txt" && git -C "$f" add -A && git -C "$f" commit -q -m "docs: side"
    git -C "$f" checkout -q main
}
# sv_setv DIR PLUGIN VERSION: set one plugin's version everywhere (not committed)
sv_setv() {
    local f p
    for p in "plugins/$2/.claude-plugin/plugin.json" "plugins/$2/.codex-plugin/plugin.json"; do
        jq --arg v "$3" '.version = $v' "$1/$p" >"$SV_TMP/v" && cat "$SV_TMP/v" >"$1/$p"
    done
    f="$1/.claude-plugin/marketplace.json"
    jq --arg n "$2" --arg v "$3" '(.plugins[] | select(.name == $n) | .version) = $v' "$f" >"$SV_TMP/v" && cat "$SV_TMP/v" >"$f"
}
# sv_commit DIR SUBJECT [PATH...]: add a line to each path, commit everything
sv_commit() {
    local f="$1" s="$2" p
    shift 2
    for p in "$@"; do mkdir -p "$f/$(dirname "$p")" && echo "$s" >>"$f/$p"; done
    git -C "$f" add -A && git -C "$f" commit -q -m "$s"
}
# sv_semver DIR [ARGS]: semver.sh with BUMP_SCRIPT for this one command (SV_BUMPER: a stub)
sv_semver() { local f="$1"; shift; BUMP_SCRIPT="${SV_BUMPER:-$SV_BUMP}" bash "$SV_SEMVER" --repo "$f" "$@" 2>&1; }
sv_v() { jq -r .version "$1/plugins/$2/.claude-plugin/plugin.json"; }
sv_head() { git -C "$1" rev-parse HEAD; }
sv_subject() { git -C "$1" log -1 --format=%s; }
# sv_state DIR START: "restored" when HEAD is START, no tracked change, no git operation
sv_state() {
    local f="$1" left="" n
    [ "$(sv_head "$f")" = "$2" ] || left="$left HEAD"
    git -C "$f" diff --cached --quiet || left="$left index"
    git -C "$f" diff --quiet || left="$left worktree"
    for n in MERGE_HEAD CHERRY_PICK_HEAD REVERT_HEAD rebase-merge rebase-apply BISECT_LOG; do
        [ ! -e "$f/.git/$n" ] || left="$left $n"
    done
    printf '%s' "${left:-restored}"
}
# sv_stub NAME BODY: a stub bump script; BODY sees the checkout as $repo and the real script as $real
sv_stub() {
    mkdir -p "$SV_TMP/stubs"
    printf '#!/usr/bin/env bash\nrepo="$2"\nreal=%q\ncount=%q\n%s\n' "$SV_BUMP" "$SV_TMP/stubs/$1.count" "$2" >"$SV_TMP/stubs/$1.sh"
    printf '%s' "$SV_TMP/stubs/$1.sh"
}

test_semver_squash_and_ranges() {
    local f out rc b head
    f="$SV_TMP/t1" && sv_fixture "$f" && b="$(sv_head "$f")"
    sv_setv "$f" a 1.0.1 && sv_commit "$f" "feat(a): run more" plugins/a/scripts/run.sh
    head="$(sv_head "$f")"
    out="$(sv_semver "$f" --base "$b")"; rc=$?
    check_rc "T1 a feat squash that holds its patch bump: succeeds" 0 "$rc"
    check "T1 BUMP UNCHANGED" "BUMP UNCHANGED a 1.0.1" "$out"
    check "T1 no commit, a stays 1.0.1" "$head 1.0.1" "$(sv_head "$f") $(sv_v "$f" a)"

    f="$SV_TMP/t2" && sv_fixture "$f" && b="$(sv_head "$f")"
    sv_commit "$f" "fix(b): b" plugins/b/scripts/run.sh && sv_commit "$f" "feat(a): a" plugins/a/scripts/run.sh
    head="$(sv_head "$f")"
    out="$(sv_semver "$f" --base "$b")"; rc=$?
    check_rc "T2 a multi-commit push: succeeds" 0 "$rc"
    check "T2 one release commit for both plugins" "chore(release): a 1.1.0, b 1.0.1" "$(sv_subject "$f")"
    check "T2 on top of the push" "$head" "$(git -C "$f" rev-parse HEAD^)"
    check "T2 versions" "1.1.0 1.0.1 1.1.0 1.0.1" "$(sv_v "$f" a) $(sv_v "$f" b) $(jq -r '.plugins[].version' "$f/.claude-plugin/marketplace.json" | tr '\n' ' ')"

    f="$SV_TMP/t3" && sv_fixture "$f" && b="$(sv_head "$f")"
    sv_commit "$f" "fix(a): a" plugins/a/scripts/run.sh && sv_commit "$f" "chore(changelog): regenerate" CHANGELOG.md
    sv_semver "$f" --base "$b" >/dev/null
    check "T3 a fix under a changelog commit is bumped" "1.0.1" "$(sv_v "$f" a)"

    f="$SV_TMP/t4" && sv_fixture "$f" && b="$(sv_head "$f")"
    sv_commit "$f" "fix(b): b" plugins/b/scripts/run.sh && sv_setv "$f" a 1.0.1 && sv_commit "$f" "chore(release): a 1.0.1"
    sv_semver "$f" --base "$b" >/dev/null
    check "T4 a fix under a release commit of another plugin is bumped" "1.0.1 1.0.1" "$(sv_v "$f" a) $(sv_v "$f" b)"
    check "T4 the release names b only" "chore(release): b 1.0.1" "$(sv_subject "$f")"

    f="$SV_TMP/t5" && sv_fixture "$f" && b="$(sv_head "$f")"
    sv_setv "$f" a 1.0.1 && sv_commit "$f" "chore(release): a 1.0.1" && sv_commit "$f" "chore(changelog): regenerate" CHANGELOG.md
    head="$(sv_head "$f")"
    out="$(sv_semver "$f" --base "$b")"; rc=$?
    check_rc "T5 only release and changelog commits: succeeds" 0 "$rc"
    check "T5 no release commit" "no release commit" "$out"
    check "T5 HEAD unchanged" "$head" "$(sv_head "$f")"

    local kind path id
    for kind in README tests; do
        id=T6 path=plugins/a/README.md
        [ "$kind" = tests ] && id=T7 path=plugins/a/tests/x.sh
        f="$SV_TMP/$id" && sv_fixture "$f" && b="$(sv_head "$f")"
        sv_setv "$f" a 1.0.1 && sv_commit "$f" "fix(a): a" plugins/a/scripts/run.sh && sv_commit "$f" "feat(a): $kind" "$path"
        head="$(sv_head "$f")"
        out="$(sv_semver "$f" --base "$b")"
        check "$id a bump, then a $kind-only feat: BUMP UNCHANGED" "BUMP UNCHANGED a 1.0.1" "$out"
        check "$id no commit" "$head 1.0.1" "$(sv_head "$f") $(sv_v "$f" a)"
    done

    f="$SV_TMP/t8" && sv_fixture "$f" && b="$(sv_head "$f")"
    sv_commit "$f" "feat(a): docs" plugins/a/README.md && sv_commit "$f" "fix(a): a" plugins/a/scripts/run.sh
    sv_semver "$f" --base "$b" >/dev/null
    check "T8 a README-only feat does not set the step" "1.0.1" "$(sv_v "$f" a)"

    f="$SV_TMP/t9" && sv_fixture "$f" && b="$(sv_head "$f")"
    sv_commit "$f" "fix(a): a" plugins/a/scripts/run.sh && sv_commit "$f" "feat(b)!: b" plugins/b/scripts/run.sh
    sv_semver "$f" --base "$b" >/dev/null
    check "T9 each plugin takes its own step" "1.0.1 2.0.0" "$(sv_v "$f" a) $(sv_v "$f" b)"

    f="$SV_TMP/t10" && sv_fixture "$f" && sv_setv "$f" b 0.4.0 && git -C "$f" commit -q -am "chore: b 0.4.0" && b="$(sv_head "$f")"
    sv_commit "$f" "fix(a): a" plugins/a/scripts/run.sh && sv_commit "$f" "feat(b)!: b" plugins/b/scripts/run.sh
    sv_semver "$f" --base "$b" >/dev/null
    check "T10 a breaking change below 1.0.0 is a minor step" "1.0.1 0.5.0" "$(sv_v "$f" a) $(sv_v "$f" b)"

    f="$SV_TMP/t11" && sv_fixture "$f" && b="$(sv_head "$f")"
    sv_setv "$f" a 1.0.1 && sv_commit "$f" "chore(version): a 1.0.1" && sv_commit "$f" "fix(a): later" plugins/a/scripts/run.sh
    sv_semver "$f" --base "$b" >/dev/null
    check "T11 a change after the bump gets its own step" "1.0.2" "$(sv_v "$f" a)"
}

test_semver_bases() {
    local f out rc b head
    f="$SV_TMP/t12" && sv_fixture "$f" && sv_commit "$f" "fix(a): a" plugins/a/scripts/run.sh && head="$(sv_head "$f")"
    out="$(sv_semver "$f" --base "$SV_ZERO")"; rc=$?
    check_rc "T12 a first push: succeeds" 0 "$rc"
    check "T12 SKIPPED" "SKIPPED: first push" "$out"
    check "T12 no commit" "$head" "$(sv_head "$f")"

    f="$SV_TMP/t13" && sv_fixture "$f"
    sv_commit "$f" "fix(a): gone" plugins/a/scripts/run.sh && b="$(sv_head "$f")"
    git -C "$f" reset -q --hard HEAD^ && sv_commit "$f" "fix(a): new" plugins/a/scripts/run.sh && head="$(sv_head "$f")"
    out="$(sv_semver "$f" --base "$b")"; rc=$?
    check_rc "T13 a force push is refused" 6 "$rc"
    check "T13 and says why" "not an ancestor" "$out"
    check "T13 no commit" "$head" "$(sv_head "$f")"

    f="$SV_TMP/t14" && sv_fixture "$f"
    sv_commit "$f" "fix(a): a" plugins/a/scripts/run.sh && sv_commit "$f" "fix(b): b" plugins/b/scripts/run.sh && head="$(sv_head "$f")"
    out="$(sv_semver "$f" --base 1234567890abcdef1234567890abcdef12345678)"; rc=$?
    check_rc "T14 a base that is not in the clone is refused" 6 "$rc"
    check "T14 and says why" "not in this clone" "$out"
    check "T14 no commit, no version moved" "$head 1.0.0 1.0.0" "$(sv_head "$f") $(sv_v "$f" a) $(sv_v "$f" b)"

    f="$SV_TMP/t15" && sv_fixture "$f" && sv_commit "$f" "fix(a): a" plugins/a/scripts/run.sh
    out="$(sv_semver "$f")"; rc=$?
    check_rc "T15 no --base: succeeds" 0 "$rc"
    check "T15 the head commit is compared with its parent, as before" "chore(release): a 1.0.1" "$(sv_subject "$f")"

    f="$SV_TMP/t16" && sv_fixture "$f" && b="$(sv_head "$f")"
    git -C "$f" checkout -q -b feat && sv_setv "$f" a 1.0.1 && sv_commit "$f" "feat(a): a" plugins/a/scripts/run.sh
    git -C "$f" checkout -q main && git -C "$f" merge -q --no-ff -m "Merge feat" feat && head="$(sv_head "$f")"
    out="$(sv_semver "$f" --base "$b")"
    check "T16 a merge commit that brings its bump: BUMP UNCHANGED" "BUMP UNCHANGED a 1.0.1" "$out"
    check "T16 no commit" "$head" "$(sv_head "$f")"

    f="$SV_TMP/t27" && sv_fixture "$f" && sv_commit "$f" "fix(a): a" plugins/a/scripts/run.sh && head="$(sv_head "$f")"
    git -C "$f" checkout -q --orphan lone && sv_commit "$f" "lone" lone.txt && b="$(sv_head "$f")" && git -C "$f" checkout -q -f main
    out="$(sv_semver "$f" --base "$b")"; rc=$?
    check_rc "T27 an unrelated base is refused" 6 "$rc"
    check "T27 and says why" "unrelated" "$out"
    check "T27 no commit" "$head" "$(sv_head "$f")"

    f="$SV_TMP/t28" && sv_fixture "$f" && sv_commit "$f" "fix(a): a" plugins/a/scripts/run.sh
    git clone -q --depth 1 "file://$f" "$SV_TMP/t28-shallow" 2>/dev/null && head="$(sv_head "$SV_TMP/t28-shallow")"
    out="$(sv_semver "$SV_TMP/t28-shallow")"; rc=$?
    check_rc "T28 a shallow clone is refused" 6 "$rc"
    check "T28 no commit" "$head" "$(sv_head "$SV_TMP/t28-shallow")"

    f="$SV_TMP/t29" && sv_fixture "$f" && head="$(sv_head "$f")"
    sv_semver "$f" --base "" >/dev/null; rc=$?
    check_rc "T29 an empty --base is a usage error" 2 "$rc"
    check "T29 no commit" "$head" "$(sv_head "$f")"
}

test_semver_subjects_do_not_decide() {
    local f b
    f="$SV_TMP/t19" && sv_fixture "$f" && b="$(sv_head "$f")"
    git -C "$f" checkout -q -b fixa && sv_commit "$f" "fix(a): a" plugins/a/scripts/run.sh
    git -C "$f" checkout -q main && git -C "$f" merge -q --no-ff -m "chore(changelog): update" fixa
    sv_semver "$f" --base "$b" >/dev/null
    check "T19 a merge titled chore(changelog) that brings a change of a" "1.0.1" "$(sv_v "$f" a)"

    f="$SV_TMP/t20" && sv_fixture "$f" && b="$(sv_head "$f")"
    sv_commit "$f" "chore(changelog): x" plugins/a/scripts/run.sh
    sv_semver "$f" --base "$b" >/dev/null
    check "T20 a chore(changelog) commit that changes a" "1.0.1" "$(sv_v "$f" a)"

    f="$SV_TMP/t21" && sv_fixture "$f" && b="$(sv_head "$f")"
    sv_commit "$f" "chore(release): b 1.0.1" plugins/a/scripts/run.sh
    sv_semver "$f" --base "$b" >/dev/null
    check "T21 a chore(release) commit that changes a and no version" "1.0.1" "$(sv_v "$f" a)"

    f="$SV_TMP/t22" && sv_fixture "$f" && b="$(sv_head "$f")"
    git -C "$f" merge -q --no-ff --no-commit side >/dev/null 2>&1
    echo 'echo merged' >>"$f/plugins/a/scripts/run.sh" && git -C "$f" add -A && git -C "$f" commit -q -m "feat: merge side"
    sv_semver "$f" --base "$b" >/dev/null
    check "T22 a change made in the merge itself is bumped, the merge's subject sets the step" "1.1.0" "$(sv_v "$f" a)"
}

test_semver_second_parent() {
    # the push base is the second parent of a merge: main moved, the branch merged main in, and
    # main fast-forwards to that merge. A version the base already had is not a new bump.
    local f out rc b head
    f="$SV_TMP/t35" && sv_fixture "$f"
    git -C "$f" checkout -q -b feat
    sv_commit "$f" "feat(a): run more" plugins/a/scripts/more.sh
    git -C "$f" checkout -q main && sv_setv "$f" a 1.0.1 && sv_commit "$f" "fix(a): a" plugins/a/scripts/run.sh && b="$(sv_head "$f")"
    git -C "$f" checkout -q feat && git -C "$f" merge -q --no-edit main && git -C "$f" checkout -q main && git -C "$f" merge -q --ff-only feat
    head="$(sv_head "$f")"
    out="$(sv_semver "$f" --base "$b")"; rc=$?
    check_rc "T35 a push whose base is a merge's second parent: succeeds" 0 "$rc"
    check "T35 the feature gets its minor step on the base's version" "chore(release): a 1.1.0" "$(sv_subject "$f")"
    check "T35 on top of the push" "$head 1.1.0" "$(git -C "$f" rev-parse HEAD^) $(sv_v "$f" a)"

    f="$SV_TMP/t36" && sv_fixture "$f"
    git -C "$f" checkout -q -b feat
    sv_commit "$f" "feat(a): a" plugins/a/scripts/more.sh && sv_commit "$f" "fix(b): b" plugins/b/scripts/more.sh
    git -C "$f" checkout -q main && sv_setv "$f" a 1.0.1 && sv_setv "$f" b 1.1.0
    sv_commit "$f" "feat(b): base b" plugins/a/scripts/run.sh plugins/b/scripts/run.sh && b="$(sv_head "$f")"
    git -C "$f" checkout -q feat && git -C "$f" merge -q --no-edit main && git -C "$f" checkout -q main && git -C "$f" merge -q --ff-only feat
    sv_semver "$f" --base "$b" >/dev/null
    check "T36 every plugin of such a push is bumped once" "chore(release): a 1.1.0, b 1.1.1" "$(sv_subject "$f")"
    check "T36 a feat the base already had does not set the step" "1.1.0 1.1.1" "$(sv_v "$f" a) $(sv_v "$f" b)"

    f="$SV_TMP/t37" && sv_fixture "$f"
    git -C "$f" checkout -q -b feat && sv_setv "$f" a 1.1.0 && sv_commit "$f" "feat(a): a" plugins/a/scripts/more.sh
    git -C "$f" checkout -q main && sv_setv "$f" a 1.0.1 && sv_setv "$f" b 1.0.1
    sv_commit "$f" "fix: base a and b" plugins/a/scripts/run.sh plugins/b/scripts/run.sh && b="$(sv_head "$f")"
    git -C "$f" checkout -q feat && git -C "$f" merge -q --no-edit -X ours main && git -C "$f" checkout -q main && git -C "$f" merge -q --ff-only feat
    head="$(sv_head "$f")"
    out="$(sv_semver "$f" --base "$b")"; rc=$?
    check_rc "T37 such a push that brings its own bump: succeeds" 0 "$rc"
    check "T37 a keeps the branch's bump" "BUMP UNCHANGED a 1.1.0" "$out"
    check_absent "T37 b, changed only in the base, is not bumped" "b 1.0.2" "$out"
    check "T37 no commit" "$head 1.1.0 1.0.1" "$(sv_head "$f") $(sv_v "$f" a) $(sv_v "$f" b)"
    sv_commit "$f" "fix(a): later" plugins/a/scripts/run.sh
    sv_semver "$f" --base "$b" >/dev/null
    check "T38 a change after that bump gets its own step" "chore(release): a 1.1.1" "$(sv_subject "$f")"
}

# sv_bumped DIR: a push base b, then a commit that bumps a to 1.0.1 (fix(a)); prints b. HEAD is
# on main, and the branch "side" (a root file only) does not have the bump.
sv_bumped() {
    local f="$1" b
    sv_fixture "$f"
    b="$(sv_head "$f")"
    sv_setv "$f" a 1.0.1 && sv_commit "$f" "fix(a): a" plugins/a/scripts/run.sh
    printf '%s' "$b"
}
# sv_evil DIR SUBJECT BRANCH...: merge the branches with no commit, change plugin a in the merge
# itself, commit it with SUBJECT
sv_evil() {
    local f="$1" s="$2"
    shift 2
    git -C "$f" merge -q --no-ff --no-commit "$@" >/dev/null 2>&1
    echo "$s" >>"$f/plugins/a/scripts/run.sh"
    git -C "$f" add -A && git -C "$f" commit -q -m "$s"
}
test_semver_merge_changes() {
    # a merge's own change (not what it inherits) after a bump is a new change of the plugin
    local f b out
    f="$SV_TMP/t39" && b="$(sv_bumped "$f")"
    sv_evil "$f" "Merge branch 'side'" side
    out="$(sv_semver "$f" --base "$b")"
    check "T39 a merge's own change after the bump (first parent) gets a step" "chore(release): a 1.0.2" "$(sv_subject "$f")"
    check_absent "T39 not kept as unchanged" "BUMP UNCHANGED" "$out"

    f="$SV_TMP/t40" && b="$(sv_bumped "$f")"
    sv_evil "$f" "feat(a): merge side" side
    sv_semver "$f" --base "$b" >/dev/null
    check "T40 the subject of a merge with its own change sets the step" "chore(release): a 1.1.0" "$(sv_subject "$f")"

    f="$SV_TMP/t41" && b="$(sv_bumped "$f")"
    git -C "$f" checkout -q -b x && sv_evil "$f" "Merge branch 'side' into x" side
    git -C "$f" checkout -q main && sv_commit "$f" "docs: root" notes.txt && git -C "$f" merge -q --no-ff --no-edit x
    sv_semver "$f" --base "$b" >/dev/null
    check "T41 a merge's own change reached through a second parent gets a step" "chore(release): a 1.0.2" "$(sv_subject "$f")"

    f="$SV_TMP/t42" && b="$(sv_bumped "$f")"
    git -C "$f" checkout -q -b side2 "$b" && sv_commit "$f" "docs: side2" side2.txt && git -C "$f" checkout -q main
    sv_evil "$f" "Merge branches 'side' and 'side2'" side side2
    check "T42 the merge is an octopus" "3" "$(git -C "$f" log -1 --format=%P | wc -w | tr -d ' ')"
    sv_semver "$f" --base "$b" >/dev/null
    check "T42 an octopus merge's own change gets a step" "chore(release): a 1.0.2" "$(sv_subject "$f")"

    # criss-cross: p and q merge each other's first commit, then p merges q (two merge bases)
    f="$SV_TMP/t43" && b="$(sv_bumped "$f")"
    git -C "$f" checkout -q -b p && sv_commit "$f" "docs: p1" p.txt
    git -C "$f" checkout -q -b q main && sv_commit "$f" "docs: q1" q.txt
    git -C "$f" checkout -q p && git -C "$f" merge -q --no-edit q
    git -C "$f" checkout -q q && git -C "$f" merge -q --no-edit p~1
    sv_commit "$f" "docs: q2" q.txt
    git -C "$f" checkout -q p && sv_evil "$f" "Merge branch 'q' into p" q
    check "T43 the merge is criss-cross" "2" "$(git -C "$f" merge-base --all HEAD^1 HEAD^2 | wc -l | tr -d ' ')"
    git -C "$f" checkout -q main && git -C "$f" merge -q --ff-only p
    sv_semver "$f" --base "$b" >/dev/null
    check "T43 a criss-cross merge's own change gets a step" "chore(release): a 1.0.2" "$(sv_subject "$f")"

    # clean merges of every shape after the bump bring nothing of their own
    f="$SV_TMP/t44" && b="$(sv_bumped "$f")"
    git -C "$f" checkout -q -b side2 "$b" && sv_commit "$f" "docs: side2" side2.txt
    git -C "$f" checkout -q -b side3 "$b" && sv_commit "$f" "docs: side3" side3.txt
    git -C "$f" checkout -q -b x main && git -C "$f" merge -q --no-ff -m "feat(a): merge side3" side3
    git -C "$f" checkout -q main && git -C "$f" merge -q --no-ff -m "feat(a): merge side" side
    git -C "$f" merge -q --no-ff -m "feat(a): octopus" side2 x
    out="$(sv_semver "$f" --base "$b")"
    check "T44 clean merges after the bump do not bump again" "BUMP UNCHANGED a 1.0.1" "$out"
    check "T44 no commit" "feat(a): octopus 1.0.1" "$(sv_subject "$f") $(sv_v "$f" a)"
}

test_semver_refuses_local_state() {
    local f out rc b head
    f="$SV_TMP/t23" && sv_fixture "$f" && b="$(sv_head "$f")" && sv_commit "$f" "fix(a): a" plugins/a/scripts/run.sh && head="$(sv_head "$f")"
    echo mine >>"$f/plugins/b/scripts/run.sh"
    out="$(sv_semver "$f" --base "$b")"; rc=$?
    check_rc "T23 an unstaged edit is refused" 6 "$rc"
    check "T23 no commit, the edit is kept" "$head mine" "$(sv_head "$f") $(tail -1 "$f/plugins/b/scripts/run.sh")"

    git -C "$f" add -A
    out="$(sv_semver "$f" --base "$b")"; rc=$?
    check_rc "T24 a staged edit is refused" 6 "$rc"
    check "T24 no commit, still staged" "$head plugins/b/scripts/run.sh" "$(sv_head "$f") $(git -C "$f" diff --cached --name-only)"
    git -C "$f" reset -q --hard

    echo new >"$f/mine.txt"
    out="$(sv_semver "$f" --base "$b")"; rc=$?
    check_rc "T25 an untracked file is refused" 6 "$rc"
    check "T25 no commit, the file is kept" "$head new" "$(sv_head "$f") $(cat "$f/mine.txt")"
    rm -f "$f/mine.txt"

    git -C "$f" merge -q -s ours --no-commit side >/dev/null 2>&1
    out="$(sv_semver "$f" --base "$b")"; rc=$?
    check_rc "T26 an active merge with a clean status is refused" 6 "$rc"
    check "T26 the merge is kept" "MERGE_HEAD" "$(sv_state "$f" "$head")"
    git -C "$f" merge --abort

    sv_commit "$f" "fix(a): two" plugins/a/scripts/two.sh && head="$(sv_head "$f")"
    GIT_SEQUENCE_EDITOR="sed -i.bak 1s/^pick/edit/" git -C "$f" rebase -q -i HEAD~1 >/dev/null 2>&1
    head="$(sv_head "$f")"
    out="$(sv_semver "$f" --base "$b")"; rc=$?
    check_rc "T26 a rebase stopped at edit is refused" 6 "$rc"
    check "T26 the rebase is kept" "rebase-merge" "$(sv_state "$f" "$head")"
    git -C "$f" rebase --abort
}

test_semver_rolls_back() {
    local f out rc b start stub
    # T17: the real bump on the first call, a refusal on the second
    f="$SV_TMP/t17" && sv_fixture "$f" && b="$(sv_head "$f")"
    sv_commit "$f" "fix(a): a" plugins/a/scripts/run.sh && sv_commit "$f" "fix(b): b" plugins/b/scripts/run.sh && start="$(sv_head "$f")"
    stub="$(sv_stub t17 'n=$(($(cat "$count" 2>/dev/null || echo 0) + 1)); echo "$n" >"$count"
[ "$n" -lt 2 ] || { echo "BUMP REFUSED: stub" >&2; exit 6; }
exec bash "$real" "$@"')"
    out="$(SV_BUMPER="$stub" sv_semver "$f" --base "$b")"; rc=$?
    check_rc "T17 a refusal on the second plugin fails the run" 6 "$rc"
    check "T17 restored, no partial commit" "restored" "$(sv_state "$f" "$start")"

    local id body
    for id in T30 T31 T32 T33; do
        case "$id" in
            T30) body='echo broken >>"$repo/plugins/a/.claude-plugin/plugin.json"; exit 6' ;;
            T31) body='echo broken >>"$repo/plugins/a/.claude-plugin/plugin.json"; git -C "$repo" add -A; exit 6' ;;
            T32) body='git -C "$repo" merge -q --no-commit --no-ff side >/dev/null 2>&1; exit 6' ;;
            T33) body='echo new >"$repo/plugins/a/new.sh"; echo broken >>"$repo/plugins/a/scripts/run.sh"; exit 6' ;;
        esac
        f="$SV_TMP/$id" && sv_fixture "$f" && b="$(sv_head "$f")"
        sv_commit "$f" "fix(a): a" plugins/a/scripts/run.sh && start="$(sv_head "$f")"
        cp "$f/plugins/a/.claude-plugin/plugin.json" "$SV_TMP/$id.manifest"
        out="$(SV_BUMPER="$(sv_stub "$id" "$body")" sv_semver "$f" --base "$b")"; rc=$?
        check_rc "$id a bump call that fails after a change fails the run" 6 "$rc"
        check "$id restored" "restored" "$(sv_state "$f" "$start")"
        cmp -s "$SV_TMP/$id.manifest" "$f/plugins/a/.claude-plugin/plugin.json"; rc=$?
        check_rc "$id the manifest has its bytes again" 0 "$rc"
    done
    check "T33 the untracked file is kept" "new" "$(cat "$SV_TMP/T33/plugins/a/new.sh" 2>&1)"
    check "T33 and named" "left untracked: plugins/a/new.sh" "$out"

    # T34: both bump calls pass, the release commit itself fails (a commit-msg hook)
    f="$SV_TMP/t34" && sv_fixture "$f" && b="$(sv_head "$f")"
    sv_commit "$f" "fix(a): a" plugins/a/scripts/run.sh && sv_commit "$f" "fix(b): b" plugins/b/scripts/run.sh && start="$(sv_head "$f")"
    mkdir -p "$SV_TMP/t34-hooks" && printf '#!/bin/sh\n! grep -q "^chore(release)" "$1"\n' >"$SV_TMP/t34-hooks/commit-msg" && chmod +x "$SV_TMP/t34-hooks/commit-msg"
    git -C "$f" config core.hooksPath "$SV_TMP/t34-hooks"
    out="$(sv_semver "$f" --base "$b")"; rc=$?
    check "T34 a failed release commit fails the run" "nonzero" "$([ "$rc" -ne 0 ] && echo nonzero || echo zero)"
    check "T34 restored, no release commit" "restored" "$(sv_state "$f" "$start")"
}

test_semver_workflow() {
    local wf="$REPO/.github/workflows/semver.yml"
    check "T18 the workflow passes github.event.before through env" 'BEFORE: ${{ github.event.before }}' "$(cat "$wf")"
    check "T18 and gives it to semver.sh as --base" '--base "$BEFORE"' "$(cat "$wf")"
    check "T18 never inline in run:" "[]" "[$(grep -n 'github.event.before' "$wf" | grep -vE '^[0-9]+:[[:space:]]*#' | grep -v 'BEFORE: \${{ github.event.before }}')]"
}

test_semver_squash_and_ranges
test_semver_bases
test_semver_subjects_do_not_decide
test_semver_second_parent
test_semver_merge_changes
test_semver_refuses_local_state
test_semver_rolls_back
test_semver_workflow
rm -rf "${SV_TMP:?}"
unset -f sv_fixture sv_setv sv_commit sv_semver sv_v sv_head sv_subject sv_state sv_stub sv_bumped sv_evil \
    test_semver_squash_and_ranges test_semver_bases test_semver_subjects_do_not_decide test_semver_second_parent \
    test_semver_merge_changes test_semver_refuses_local_state test_semver_rolls_back test_semver_workflow
unset SV_TMP SV_BUMP SV_SEMVER SV_ZERO
