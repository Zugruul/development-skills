#!/usr/bin/env bash
# section-definition.sh -- sourced by run-tests.sh; do not run standalone.
# The definition of done (plan F; the reviewed plan's tests G.1-G.8, G.11, G.12): levels lane >
# repo > team > user > pattern, the first found wins whole, a broken level stops lane creation, it
# is fixed at lane start, it adds its own done-review node, and the one evaluator (src/done.sh)
# reads it: landable, complete, the base, the review kind and the custom criteria.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

F_TMP="$(mktemp -d)"
F_REPO="$F_TMP/repo"
git init -q -b main "$F_REPO" && git -C "$F_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
F_DIR="$F_REPO/.git/herdr-graph"
fd() { local s="$1"; shift; (cd "$F_REPO" && { [ "$s" != merge ] || gh_stub_cache "$F_REPO" "$F_TMP"; } && unset HERDR_PANE_ID HERDR_GRAPH_IN_TICK && export XDG_CONFIG_HOME="$F_TMP/config" PATH="$FIX/stub-herdr:$FIX/stub-gh:$PATH" GRAPH_GH="$FIX/stub-gh/gh" HERDR_STUB_DIR="$F_TMP" GH_STUB_DIR="$F_TMP" NO_COLOR=1 && gh_run "$s" "$@"); }
fl() { yq -r "$2" "$F_DIR/$1.yaml"; }
printf '{}' >"$F_TMP/state.json"
fdef() { printf '%s\n' "$2" >"$F_TMP/$1.yaml"; echo "$F_TMP/$1.yaml"; }
fnew() { fd lane new --repo "$F_REPO" --lane "$1" --pattern "${2:-solo}" --idea x --gate true --branch "feat/$1" "${@:3}"; }
MERGED="$(fdef merged '- pr: merged
  base: main')"
DRAFT="$(fdef draft '- pr: draft')"
FULL="$(fdef full '- pr: merged
  base: main
- adversarial-review-clean: {rounds: 3, kind: other}
- custom: {text: "the new version runs", before-merge: true}
- custom: {text: "announce it", before-merge: false}')"

echo "== definition: G.1 no definition anywhere: the lane is as today =="
fnew g1 >/dev/null
check "no definition is stored" "null pattern" "$(fl g1 '(.definition | tostring) + " " + .definition_from')"
check "no node is added" "impl tests" "$(fl g1 '.graph | keys | join(" ")')"

echo "== definition: G.2 precedence lane > repo > team > user > pattern =="
fd "done" set --level user --file "$DRAFT" >/dev/null
fnew u1 >/dev/null
check "user level" "user draft" "$(fl u1 '.definition_from + " " + .definition.pr')"
mkdir -p "$F_REPO/.herdr-graph" && cp "$MERGED" "$F_REPO/.herdr-graph/done.yaml"
fnew t1 >/dev/null
check "team over user" "team merged" "$(fl t1 '.definition_from + " " + .definition.pr')"
fd "done" set --level repo --file "$DRAFT" >/dev/null
fnew r1 >/dev/null
check "repo over team" "repo draft" "$(fl r1 '.definition_from + " " + .definition.pr')"
fnew l1 solo --definition "$MERGED" >/dev/null
check "lane over repo" "lane merged" "$(fl l1 '.definition_from + " " + .definition.pr')"
fnew n1 solo --definition none >/dev/null
check "lane none: the pattern's own done, the levels are not read" "pattern null" "$(fl n1 '.definition_from + " " + (.definition | tostring)')"
fnew inv1 investigate >/dev/null
check "a pattern without draft-pr ignores the definition" "definition not used" "$(fl inv1 '.definition_from')"
check "show names the level in force" "DEFINITION repo" "$(fd "done" show --repo "$F_REPO")"

echo "== definition: G.2a a broken level stops lane creation =="
printf -- '- pr: [broken\n' >"$F_DIR/done.yaml"
out="$(fnew b1 2>&1)"; rc=$?
check_rc "invalid YAML at the repo level: refused" 6 "$rc"
check "it names the level and the path" "PROBLEM repo $F_DIR/done.yaml" "$out"
check "no lane file" "0" "$([ -f "$F_DIR/b1.yaml" ] && echo 1 || echo 0)"
printf -- '- pr: merged\n- pr: draft\n' >"$F_DIR/done.yaml"
check "a level that fails validation: refused too, never a lower level" "two pr entries" "$(fnew b2 2>&1)"
check "lane none with a broken repo file: starts as today" "LANE b3" "$(fnew b3 solo --definition none 2>&1)"
fd "done" clear --level repo >/dev/null

echo "== definition: G.2b a pattern whose done holds more than gates and draft-pr =="
cat >"$F_TMP/ship.yaml" <<'YAML'
when: "x"
nodes:
  impl: {agent: implementer, access: write, brief: "{idea}"}
  ok: {human: "Ship it?", needs: [impl]}
done: [draft-pr, {human: "Ship it?"}]
YAML
out="$(fd lane new --repo "$F_REPO" --lane sh1 --pattern-file "$F_TMP/ship.yaml" --idea x 2>&1)"; rc=$?
check_rc "an incompatible pattern with a definition: refused" 6 "$rc"
check "it names the check" 'has done check {"human":"Ship it?"}' "$out"
check "with lane none it starts as today" "LANE sh2" "$(fd lane new --repo "$F_REPO" --lane sh2 --pattern-file "$F_TMP/ship.yaml" --idea x --definition none 2>&1)"

echo "== definition: G.3 the repo level is the repository itself =="
git -C "$F_REPO" worktree add -q "$F_TMP/wt" -b feat/wt
fd "done" set --level repo --file "$DRAFT" >/dev/null
check "a linked worktree reads the repo level set in the main checkout" "DEFINITION repo" "$(cd "$F_TMP/wt" && XDG_CONFIG_HOME="$F_TMP/config" bash "$PLUGIN/scripts/done.sh" show --repo "$F_TMP/wt" | head -1)"
git init -q --bare "$F_TMP/a.git"; git init -q --bare "$F_TMP/b.git"
(cd "$F_TMP/a.git" && XDG_CONFIG_HOME="$F_TMP/config" bash "$PLUGIN/scripts/done.sh" set --level repo --file "$MERGED" --repo "$F_TMP/a.git" >/dev/null)
check "two bare repositories do not share it" "user" "$(XDG_CONFIG_HOME="$F_TMP/config" bash "$PLUGIN/scripts/done.sh" show --repo "$F_TMP/b.git" | head -1)"
mkdir -p "$F_TMP/plain"
check "a folder that is no repository: PROBLEM" "PROBLEM" "$(XDG_CONFIG_HOME="$F_TMP/config" bash "$PLUGIN/scripts/done.sh" show --repo "$F_TMP/plain" 2>&1)"
check "the repo file is never in git status" "" "$(git -C "$F_REPO" status --porcelain | grep done.yaml)"

echo "== definition: G.4 fixed at lane start =="
fnew fx >/dev/null
fd "done" set --level repo --file "$MERGED" >/dev/null
check "a later change of the level does not change the lane" "draft" "$(fl fx '.definition.pr')"
check_rc "there is no fill --again" 2 "$(fd "done" fill --again >/dev/null 2>&1; echo $?)"

echo "== definition: G.8 the definition adds its own review node =="
fnew rv solo --definition "$FULL" >/dev/null
check "done-review after the last gate" "tests reviewer read pass" "$(fl rv '.graph."done-review" | [(.needs | join(",")), .agent, .access, .when] | join(" ")')"
check "its retry goes to the implementer, max = rounds" "impl 3 changes" "$(fl rv '.graph."done-review".retry | [.to, .max, .on] | map(tostring) | join(" ")')"
check "its kind rule is kept" "other" "$(fl rv '.graph."done-review".kind_rule')"
check "custom criteria are extra done criteria, before-merge flagged" "the new version runs:true announce it:false" "$(fl rv '[.done_extra[] | "\(.text):\(.before_merge)"] | join(" ")')"
fnew pv preview --definition "$FULL" >/dev/null 2>&1
check "preview: its plan review untouched, done-review added" "review impl-review impl-review-post done-review" "$(fl pv '[.graph | keys[] | select(test("review"))] | join(" ")')"
cat >"$F_TMP/has.yaml" <<'YAML'
when: "x"
nodes:
  impl: {agent: implementer, access: write, brief: "{idea}"}
  tests: {gate: "{gate}", needs: [impl]}
  done-review: {agent: reviewer, access: read, needs: [tests]}
done: [draft-pr, {gate: tests}]
YAML
fd lane new --repo "$F_REPO" --lane hv --pattern-file "$F_TMP/has.yaml" --idea x --gate true --definition "$FULL" >/dev/null
check "a graph that has done-review gets done-review-2" "done-review-2" "$(fl hv '.graph | keys | join(" ")')"
check "its own done-review is unchanged" "null" "$(fl hv '.graph."done-review".retry | tostring')"

echo "== definition: G.5 and G.7 the evaluator reads it =="
fgh() { printf '{"https://github.com/o/r/pull/%s": {"number": %s, "url": "https://github.com/o/r/pull/%s", "state": "%s", "isDraft": %s, "isCrossRepository": false, "headRefName": "feat/%s", "headRefOid": "abc", "baseRefName": "%s", "createdAt": "2999-01-01T00:00:00Z"}}' "$2" "$2" "$2" "$3" "$4" "$1" "${5:-main}" >"$F_TMP/gh.json"; }
fd lane set --repo "$F_REPO" --lane rv --key pr --value https://github.com/o/r/pull/41 >/dev/null
for n in impl tests; do fd lane node --repo "$F_REPO" --lane rv --node "$n" --status "done" --result pass >/dev/null 2>&1; done
fgh rv 41 OPEN true
fd engine tick --repo "$F_REPO" >/dev/null 2>&1
check "the review not run: not landable" "node done-review not passed" "$(fd engine why --repo "$F_REPO" --lane rv)"
fd lane node --repo "$F_REPO" --lane rv --node done-review --status running --agent codex-rv-rev --kind codex >/dev/null 2>&1
fd lane node --repo "$F_REPO" --lane rv --node done-review --status "done" --result pass >/dev/null 2>&1
check "a before-merge custom unmet: not landable" "not met: the new version runs" "$(fd engine why --repo "$F_REPO" --lane rv)"
fd lane done-extra --repo "$F_REPO" --lane rv --met 1 >/dev/null
fd engine tick --repo "$F_REPO" >/dev/null 2>&1
check "all met: landable (the after-merge custom does not block)" "landable" "$(fl rv .state)"
fgh rv 41 OPEN true develop
fd engine tick --repo "$F_REPO" >/dev/null 2>&1
fd session automerge on --repo "$F_REPO" --lane rv >/dev/null 2>&1
git -C "$F_REPO" branch feat/rv
: >"$F_TMP/gh.log"
out="$(fd merge run --repo "$F_REPO" --lane rv 2>&1)"
check "G.7 a PR into another base: merge.sh refuses" "goes into develop, not main" "$out"
check_absent "before any merge call" "pr merge" "$(cat "$F_TMP/gh.log")"
fnew dr solo --definition "$DRAFT" >/dev/null
fd lane set --repo "$F_REPO" --lane dr --key pr --value https://github.com/o/r/pull/42 >/dev/null
for n in impl tests; do fd lane node --repo "$F_REPO" --lane dr --node "$n" --status "done" --result pass >/dev/null 2>&1; done
fgh dr 42 OPEN false
fd engine tick --repo "$F_REPO" >/dev/null 2>&1
check "pr: draft, the PR no longer a draft: not done" "working" "$(fl dr .state)"
fgh dr 42 OPEN true
fd engine tick --repo "$F_REPO" >/dev/null 2>&1
check "pr: draft, still a draft: done without a merge" "done" "$(fl dr .state)"
fd session automerge on --repo "$F_REPO" --lane dr >/dev/null 2>&1
check "merge.sh refuses a definition that ends before the merge" "the definition ends before the merge" "$(fd merge check --repo "$F_REPO" --lane dr 2>&1)"
fnew sk solo --definition "$FULL" >/dev/null
fd lane node --repo "$F_REPO" --lane sk --node impl --status running --agent claude-sk-impl --kind claude >/dev/null 2>&1
fd lane node --repo "$F_REPO" --lane sk --node impl --status "done" --result pass >/dev/null 2>&1
fd lane node --repo "$F_REPO" --lane sk --node tests --status "done" --result pass >/dev/null 2>&1
fd lane node --repo "$F_REPO" --lane sk --node done-review --status running --agent claude-sk-rev --kind claude >/dev/null 2>&1
fd lane node --repo "$F_REPO" --lane sk --node done-review --status "done" --result pass >/dev/null 2>&1
check "a review by the implementer's kind does not count for kind: other" "done-review run by the same kind" "$(fd engine why --repo "$F_REPO" --lane sk)"

echo "== definition: G.11 set validates =="
bad() { fdef bad "$1" >/dev/null; fd "done" set --level user --file "$F_TMP/bad.yaml" 2>&1; }
check "no pr entry" "exactly one pr entry" "$(bad '- custom: {text: x}')"
check "base without merged" "base goes only with pr: merged" "$(bad '- pr: draft
  base: main')"
check "rounds outside 1-10" "rounds must be 1 to 10" "$(bad '- pr: merged
- adversarial-review-clean: {rounds: 11, kind: other}')"
check "a bad bot login" "bot login" "$(bad '- pr: merged
- bot-approved: {bot: "a b"}')"
check "a duplicate bot" "duplicate bot" "$(bad '- pr: merged
- bot-approved: {bot: x}
- bot-approved: {bot: x}')"
check "an unknown condition" "unknown condition" "$(bad '- pr: merged
- magic: true')"
check "a secret is refused" "SECRET" "$(bad '- pr: merged
- custom: {text: "token=abc123"}')"
check_rc "team is never written without --confirm" 2 "$(fd "done" set --level team --file "$DRAFT" >/dev/null 2>&1; echo $?)"
check "with --confirm it is" "SET team" "$(fd "done" set --level team --file "$DRAFT" --confirm 2>&1)"

echo "== definition: G.12 the inserted node passes the pattern check =="
check "a lane's graph with done-review is a valid pattern" "OK" "$(yq '{"when": "x", "nodes": .graph, "done": .done}' "$F_DIR/rv.yaml" >"$F_TMP/rvp.yaml"; fd check-pattern "$F_TMP/rvp.yaml" --repo "$F_REPO" 2>&1 | head -1)"

git -C "$F_REPO" worktree remove --force "$F_TMP/wt" 2>/dev/null
rm -rf "$F_TMP"
unset -f fd fl fdef fnew fgh bad
