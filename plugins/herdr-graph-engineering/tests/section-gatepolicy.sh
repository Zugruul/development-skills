#!/usr/bin/env bash
# section-gatepolicy.sh -- sourced by run-tests.sh; do not run standalone.
# gate-policy (src/gatepolicy.sh): what must pass locally before an agent pushes and reports done,
# and what must hold on GitHub before merge.sh calls a lane landable. Presets and free text; scopes
# lane > lane type > repository > session > default; defaults per lane type; the status table
# (exact layout, 80 columns inside the settings block); the mapping onto ignore-ci and ci-local; and
# the settings surviving a compaction (the PreCompact and SessionStart compact hook path).
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

G_TMP="$(mktemp -d)"
G_REPO="$G_TMP/repo"
export GIT_CONFIG_GLOBAL=/dev/null GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
git init -q -b main "$G_REPO" && git -C "$G_REPO" commit -q --allow-empty -m init
G_ROOT="$(cd "$G_REPO" && pwd -P)"
# gc SCRIPT ARGS...: a plugin script in the repository, stub herdr and gh, no pane
gc() { local s="$1"; shift; (cd "$G_REPO" && { [ "$s" != merge ] || gh_stub_cache "$G_REPO" "$G_TMP"; } && env -u HERDR_PANE_ID -u HERDR_GRAPH_IN_TICK XDG_CONFIG_HOME="$G_TMP/config" PATH="$FIX/stub-herdr:$FIX/stub-gh:$PATH" GRAPH_GH="$FIX/stub-gh/gh" HERDR_STUB_DIR="$G_TMP" GH_STUB_DIR="$G_TMP" NO_COLOR=1 bash "$PLUGIN/scripts/$s.sh" "$@"); }
# gn ARGS...: session.sh outside any repository
gn() { (cd "$G_TMP" && env -u HERDR_PANE_ID XDG_CONFIG_HOME="$G_TMP/config" PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$G_TMP" bash "$PLUGIN/scripts/session.sh" "$@"); }
printf '{}' >"$G_TMP/state.json"
HDR="GATE-POLICY (lane > lane type > repository > session > default)"

echo "== gate-policy: the defaults per lane type, exact layout =="
want="$HDR
  hotfix      local: none + self-review  remote: no CI wait       (default)
  fast        local: focused+shellcheck  remote: CI per ignore-ci (default)
  solo        local: focused+shellcheck  remote: CI per ignore-ci (default)
  pair        local: full + shellcheck   remote: CI + code review (default)
  preview     local: full + shellcheck   remote: CI + code review (default)
  atomic      local: full + shellcheck   remote: CI + code review (default)
  improve     local: full + shellcheck   remote: CI + code review (default)
  investigate local: no gate             remote: no PR            (default)
  plan        local: no gate             remote: no PR            (default)
  review      local: no gate             remote: no PR            (default)
  adopt       local: no gate             remote: no PR            (default)
  task        local: no gate             remote: no PR            (default)"
out="$(gn setting gate-policy status 2>&1)"
check_eq "nothing set: one row per lane type, from the defaults" "$want" "$out"
check_eq "the alias prints the same" "$want" "$(gn gate-policy status 2>&1)"

echo "== gate-policy: presets, free text and every scope =="
check "a preset for the session" "GATE-POLICY fast for this session" "$(gn setting gate-policy fast 2>&1)"
check "a preset for the repository" "GATE-POLICY strict for $G_ROOT" "$(gc session setting gate-policy strict --repo "$G_REPO" 2>&1)"
check "a preset for one lane type" "GATE-POLICY hotfix for lane type pair" "$(gn setting gate-policy hotfix --pattern pair 2>&1)"
check "free text for one lane" "GATE-POLICY custom for lane panel-ux of $G_ROOT" "$(gc session setting gate-policy custom --text "only the panel tests, then CI on GitHub" --repo "$G_REPO" --lane panel-ux 2>&1)"
check "an unknown preset is refused" "hotfix, fast, strict, ci-browser, ci-only, none or custom" "$(gn setting gate-policy speedy 2>&1)"
check_rc "with a usage error" 2 "$(gn setting gate-policy speedy >/dev/null 2>&1; echo $?)"
check "custom needs its text" "custom needs --text" "$(gn setting gate-policy custom 2>&1)"
check "a secret in the text is refused" "SECRET" "$(gn setting gate-policy custom --text "token=abcdefghijklmnop1234" 2>&1)"
check "lane type and lane together are refused" "--pattern or --lane, not both" "$(gc session setting gate-policy fast --pattern pair --repo "$G_REPO" --lane x 2>&1)"

echo "== gate-policy: the status table marks where each value comes from =="
want="$HDR
  hotfix      local: full + shellcheck   remote: CI + code review (repository)
  fast        local: full + shellcheck   remote: CI + code review (repository)
  solo        local: full + shellcheck   remote: CI + code review (repository)
  pair        local: none + self-review  remote: no CI wait       (lane type)
  preview     local: full + shellcheck   remote: CI + code review (repository)
  atomic      local: full + shellcheck   remote: CI + code review (repository)
  improve     local: full + shellcheck   remote: CI + code review (repository)
  investigate local: no gate             remote: no PR            (default)
  plan        local: no gate             remote: no PR            (default)
  review      local: no gate             remote: no PR            (default)
  adopt       local: no gate             remote: no PR            (default)
  task        local: no gate             remote: no PR            (default)
  panel-ux    local: custom, see below   remote: custom           (lane)
  custom (lane panel-ux): only the panel tests, then CI on GitHub"
check_eq "repository over session, lane type over repository, a lane row, its text" "$want" "$(gc session setting gate-policy status --repo "$G_REPO" 2>&1)"
out="$(gn setting gate-policy status 2>&1)"
check "outside the repository the session value shows" "  hotfix      local: focused+shellcheck  remote: CI ignored       (session)" "$out"
check "a lane with no gate keeps its default under a session preset" "  plan        local: no gate             remote: no PR            (default)" "$out"
long="$(printf 'x%.0s' $(seq 1 120))"
gc session setting gate-policy custom --text "$long" --repo "$G_REPO" --lane a-very-long-lane-name >/dev/null
out="$(gc session setting gate-policy status --repo "$G_REPO" 2>&1)"
check "a long lane name is shortened, never wrapped" "  a-very-long local: custom, see below   remote: custom           (lane)" "$out"
check_eq "no row is wider than 78 columns (80 inside the settings block)" "" "$(awk 'length > 78' <<<"$out")"
gc session setting gate-policy clear --repo "$G_REPO" --lane a-very-long-lane-name >/dev/null
mkdir -p "$G_REPO/.herdr-graph"
printf 'gate-policy: ci-only\n' >"$G_REPO/.herdr-graph/settings.yaml"
gc session setting gate-policy clear --repo "$G_REPO" >/dev/null
out="$(gc session setting gate-policy status --repo "$G_REPO" 2>&1)"
check "the committed repository file holds a gate-policy" "  fast        local: none                remote: CI is the gate   (repo file)" "$out"
check_absent "and it is no ignored key" "ignored repository setting gate-policy" "$out"
rm -f "$G_REPO/.herdr-graph/settings.yaml"
gn setting gate-policy clear >/dev/null
check_eq "a plain clear clears every scope" "$(gn gate-policy status | sed -n 2p)" "  hotfix      local: none + self-review  remote: no CI wait       (default)"

echo "== gate-policy: it maps onto ignore-ci =="
LINT='[{"__typename": "CheckRun", "status": "COMPLETED", "conclusion": "FAILURE", "name": "lint", "detailsUrl": "https://github.com/o/r/actions/runs/7/job/43"}]'
gc lane new --repo "$G_REPO" --lane g --pattern solo --idea x --gate true --branch feat/g >/dev/null
git -C "$G_REPO" worktree add -q -b feat/g "$G_TMP/wt-g" main
git -C "$G_TMP/wt-g" commit -q --allow-empty -m "docs: g"
gc lane set --repo "$G_REPO" --lane g --key pr --value https://github.com/o/r/pull/9 >/dev/null
for n in impl tests; do gc lane node --repo "$G_REPO" --lane g --node "$n" --status "done" --result pass >/dev/null 2>&1; done
gc session automerge on --repo "$G_REPO" --lane g >/dev/null
jq -cn --arg h "$(git -C "$G_TMP/wt-g" rev-parse HEAD)" --argjson c "$LINT" \
    '{"https://github.com/o/r/pull/9": {number: 9, url: "https://github.com/o/r/pull/9", state: "OPEN", isDraft: false, isCrossRepository: false, headRefName: "feat/g", headRefOid: $h, baseRefName: "main", reviewDecision: "", mergeable: "MERGEABLE", statusCheckRollup: $c, createdAt: "2999-01-01T00:00:00Z"}}' >"$G_TMP/gh.json"
: >"$G_TMP/gh.log"
check "the default policy changes nothing: a failed check refuses" "CI checks not passed: lint" "$(gc merge check --repo "$G_REPO" --lane g 2>&1)"
gc session setting gate-policy fast --pattern solo >/dev/null
out="$(gc merge check --repo "$G_REPO" --lane g 2>&1)"
check "a policy whose remote ignores CI lets the lane land" "MERGE READY g" "$out"
check "and names it as the reason" "1 failed (lint), ignored: the gate policy does not wait for CI" "$out"
gc session setting ignore-ci off --repo "$G_REPO" --lane g >/dev/null
check "an explicit ignore-ci off wins over the policy" "CI checks not passed: lint" "$(gc merge check --repo "$G_REPO" --lane g 2>&1)"
gc session setting ignore-ci clear --repo "$G_REPO" --lane g >/dev/null
gc session setting gate-policy strict --repo "$G_REPO" --lane g >/dev/null
check "a narrower strict policy waits for CI again" "CI checks not passed: lint" "$(gc merge check --repo "$G_REPO" --lane g 2>&1)"
gc session setting gate-policy clear >/dev/null

echo "== gate-policy: it maps onto ci-local =="
printf 'gate: bash build.sh\n' >"$G_REPO/.herdr-graph/settings.yaml"
check "no policy: the repository's gate is only proposed" "the repository's gate: bash build.sh" "$(gc lane new --repo "$G_REPO" --lane l1 --pattern solo --idea x 2>&1)"
gc session setting gate-policy strict --pattern solo >/dev/null
gc lane new --repo "$G_REPO" --lane l2 --pattern solo --idea x >/dev/null 2>&1
check "a strict policy takes the repository's gate, as ci-local does" "bash build.sh" "$(yq -r .gate "$G_REPO/.git/herdr-graph/l2.yaml" 2>&1)"
gc session setting ci-local off --repo "$G_REPO" >/dev/null
check "an explicit ci-local off wins over the policy" "MISSING GATE" "$(gc lane new --repo "$G_REPO" --lane l3 --pattern solo --idea x 2>&1)"
gc session setting ci-local clear --repo "$G_REPO" >/dev/null
rm -f "$G_REPO/.herdr-graph/settings.yaml"
check "strict with no repository gate still asks, never fails" "MISSING GATE: this pattern runs the approved gate command" "$(gc lane new --repo "$G_REPO" --lane l4 --pattern solo --idea x 2>&1)"
gc session setting gate-policy clear >/dev/null
gd() { gc lane new --repo "$G_REPO" --lane l5 --pattern "$1" --idea x 2>&1; }
check "solo with no gate: the question names the focused default" "the default for solo: the tests of the changed parts plus the lint of the changed files" "$(gd solo)"
check_absent "pair keeps the full suite: no focused default" "the tests of the changed parts" "$(gd pair)"
gc session setting gate-policy strict --repo "$G_REPO" >/dev/null
check_absent "a repository with a policy keeps it: no focused default" "the tests of the changed parts" "$(gd solo)"
gc session setting gate-policy clear >/dev/null

echo "== gate-policy: every setting survives a compaction =="
# r SCRIPT ARGS...: as the orchestrator's pane w1:p1, outside any repository
gr() { local s="$1"; shift; (cd "$G_TMP" && PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$G_TMP" HERDR_ENV=1 HERDR_PANE_ID=w1:p1 \
    XDG_CONFIG_HOME="$G_TMP/config" bash "$PLUGIN/scripts/$s.sh" "$@"); }
gr session set --key pane --value w1:p1 >/dev/null
gr session setting auto-merge on >/dev/null
gr session setting ignore-ci on >/dev/null
gr session setting gate-policy custom --text "focused tests, then CI" --pattern fast >/dev/null
gr session setting gate-policy strict >/dev/null
names="$(gr session setting nothing on 2>&1 | sed -n 's/.*setting \([a-z|-]*\) on|off.*/\1/p' | tr '|' ' ')"
check "the settings command lists its names" "gate-policy" "$names"
expect=""
for n in $names; do
    first="$(gr session setting "$n" status 2>/dev/null | head -1 | awk '{print $1}')"
    [ "$n" != feedback ] || first="$(gr feedback state 2>/dev/null | awk '{print $1}')"
    [ -n "$first" ] && expect="$expect $first"
done
SNAP="$(gr session path | sed 's/\.yaml$/.resume.md/')"
export HERDR_GRAPH_HOOK_WAIT=120 # the fresh block, not the 2 s default
rm -f "$SNAP"
printf '{"hook_event_name":"PreCompact","trigger":"auto"}' | gr resume --hook pre-compact >/dev/null 2>&1
snap="$(cat "$SNAP" 2>/dev/null)"
out="$(printf '{"hook_event_name":"SessionStart","source":"compact"}' | gr resume --hook session-start 2>&1)"
msg="$(jq -r '.systemMessage' <<<"$out" 2>&1)"
ctx="$(jq -r '.hookSpecificOutput.additionalContext' <<<"$out" 2>&1)"
for w in $expect; do
    check "pre-compact: the snapshot keeps $w" "  $w" "$snap"
    check "after the compaction the user sees $w" "  $w" "$msg"
    check "after the compaction the orchestrator gets $w" "  $w" "$ctx"
done
check "the kept values come back, not the defaults" "  AUTOMERGE on (session)" "$msg"
check "ignore-ci keeps its value" "  IGNORE-CI on (session)" "$msg"
check "the gate-policy table comes back in the settings block" "    hotfix      local: full + shellcheck   remote: CI + code review (session)" "$msg"
check "with the lane type's free text" "    fast        local: custom, see below   remote: custom           (lane type)" "$msg"
check "and the text itself" "    custom (lane type fast): focused tests, then CI" "$msg"
check_eq "the GATE-POLICY sub-block stays inside 80 columns" "" "$(awk '/^  GATE-POLICY/ { in_gp = 1; print; next } in_gp && /^  [^ ]/ { in_gp = 0 } in_gp' <<<"$msg" | awk 'length > 80')"
check "and the sub-block is there to measure" "  GATE-POLICY (lane > lane type" "$msg"
check_eq "resume.sh --settings prints the same block" "$msg" "$(gr resume --settings 2>&1)"

echo "== gate-policy: the skill, the settings table and the docs =="
sk="$(cat "$PLUGIN/skills/gate-policy/SKILL.md" 2>/dev/null)"
check "the gate-policy skill exists" "name: gate-policy" "$sk"
check "it runs the one setting command" 'session.sh" setting gate-policy' "$sk"
st="$(cat "$PLUGIN/skills/settings/SKILL.md")"
check "the settings table has a gate-policy row" "| \`gate-policy\` |" "$st"
check "the settings description names it" "gate-policy" "$(sed -n 3p "$PLUGIN/skills/settings/SKILL.md")"
ref="$(cat "$PLUGIN/references/gate-policy.md" 2>/dev/null)"
check "the reference holds the default per lane type" "| \`investigate\`, \`plan\`, \`review\`, \`adopt\`, \`task\` |" "$ref"
check "the reference holds the presets" "| \`ci-only\` |" "$ref"
for f in references/gate-policy.md skills/gate-policy/SKILL.md skills/settings/SKILL.md docs/settings.md README.md; do
    check "$f names the preset ci-browser" "\`ci-browser\`" "$(cat "$PLUGIN/$f")"
done
check "the reference says how it maps onto ignore-ci and ci-local" "ci-local" "$ref"
check "the orchestrate skill points to the reference" "\`../../references/gate-policy.md\`" "$(cat "$PLUGIN/skills/orchestrate/SKILL.md")"
check "the README names the skill" "gate-policy" "$(plugin_docs)"
check "the reference: solo has the focused local gate" "| \`solo\` | focused: the tests of the changed parts + the lint of the changed files |" "$ref"
check "the reference: pair, preview, atomic and improve keep the full suite" "| \`pair\`, \`preview\`, \`atomic\`, \`improve\` | full suite + shellcheck |" "$ref"
check "the reference tells solo from fast" "## \`solo\` or \`fast\`" "$ref"
check "the reference has the one command" "--gate-policy <value> --input model=<model> --queued --after now" "$ref"
check "the router tells solo from fast" "\`solo\` and \`fast\` run the same local tests" "$(cat "$PLUGIN/references/router.md")"
check "the settings table has the default of solo" "solo focused + shellcheck" "$st"
check "the orchestrate skill starts a lane with one command" "--gate-policy <value>" "$(cat "$PLUGIN/skills/orchestrate/SKILL.md")"

echo "== gate-policy: none is an engine setting: gate and review nodes are skipped when they would start (item 21) =="
gc lane new --repo "$G_REPO" --lane nn --pattern pair --idea x --gate "sleep 600" --branch feat/nn --owner graph >/dev/null 2>&1
check "the preset none is taken for a lane" "none" "$(gc session setting gate-policy none --repo "$G_REPO" --lane nn 2>&1)"
check "the status table names it" "nn          local: none" "$(gc session setting gate-policy status --repo "$G_REPO" 2>&1)"
gc lane node --repo "$G_REPO" --lane nn --node impl --status "done" --result pass >/dev/null 2>&1
# --wait: with the loop alive, the write's own tick runs detached and can hold the lock
out="$(gc engine tick --wait --repo "$G_REPO" --lane nn 2>&1)"
gl() { yq -r "$1" "$G_REPO/.git/herdr-graph/nn.yaml"; }
check "the tests gate is skipped with the reason" "skipped setting gate-policy none" "$(gl '.nodes.tests | "\(.status) \(.by) \(.words)"')"
check "the review node is skipped too" "skipped setting gate-policy none" "$(gl '.nodes.review | "\(.status) \(.by) \(.words)"')"
check "its post step has nothing to post: skipped" "skipped" "$(gl '.nodes["review-post"].status')"
check "the history records each skip" "review skipped by setting" "$(gl '.history[]')"
check_absent "no gate runs" "gate tests started" "$out"
check_absent "no reviewer starts" "STARTED nn review" "$out"
check "merge.sh counts those skips as passed" "" "$(gc merge check --repo "$G_REPO" --lane nn 2>&1 | grep 'nodes not passed: .*\(tests\|review\)')"
gc session setting gate-policy clear --repo "$G_REPO" --lane nn >/dev/null 2>&1

for w in "$G_TMP"/wt-*; do git -C "$G_REPO" worktree remove --force "$w" 2>/dev/null; done
stop_loops
rm -rf "${G_TMP:?}"
unset GIT_CONFIG_GLOBAL GIT_AUTHOR_NAME GIT_AUTHOR_EMAIL GIT_COMMITTER_NAME GIT_COMMITTER_EMAIL
unset -f gc gn gr gl
unset HERDR_GRAPH_HOOK_WAIT
