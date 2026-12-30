#!/usr/bin/env bash
# section-browser.sh -- sourced by run-tests.sh; do not run standalone.
# The opt-in browser check: the pattern keys optional and input, the browser node of pair,
# preview and atomic (skipped by when without a url, never holding the lane), the result words
# blocked and skipped, the never-production guard (browser-forbid, the lane approval's
# confirmation), the wait for the pull request head's environment (await-env.sh, a stub gh),
# the verdict on the panel, and the browser-validator role's rules.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

B_TMP="$(mktemp -d)"
B_REPO="$B_TMP/repo"
git init -q -b main "$B_REPO" && git -C "$B_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
git -C "$B_REPO" branch feat
B_DIR="$B_REPO/.git/herdr-graph"
mkdir -p "$B_TMP/gh"
echo '{}' >"$B_TMP/state.json"
# a stub gh for the environment wait: `api PATH` answers $B_TMP/gh/<PATH, each of / ? & = : as _>.json
cat >"$B_TMP/gh/gh" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$GH_STUB_DIR/gh.log"
[ "${1:-}" = api ] || exit 1
f="$GH_STUB_DIR/$(printf '%s' "$2" | tr '/?&=:' '_____').json"
[ -f "$f" ] || exit 1
cat "$f"
EOF
chmod +x "$B_TMP/gh/gh"
bn() { local s="$1"; shift; (cd "$B_REPO" && env -u HERDR_PANE_ID -u HERDR_TAB_ID -u HERDR_WORKSPACE_ID -u HERDR_GRAPH_IN_TICK PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$B_TMP" GRAPH_GH="$B_TMP/gh/gh" GH_STUB_DIR="$B_TMP/gh" NO_COLOR=1 bash "$PLUGIN/scripts/$s.sh" "$@"); }
bnode() { local l="$1" n="$2" s="$3"; shift 3; bn lane node --repo "$B_REPO" --lane "$l" --node "$n" --status "$s" "$@" >/dev/null 2>&1; }
bget() { yq -r "$2" "$B_DIR/$1.yaml"; }
# impl, tests and review of a pair lane done and passed
bpassed() { bnode "$1" impl "done" --result pass; bnode "$1" tests "done" --result pass; bnode "$1" review "done" --result pass; }
bgh() { printf '%s' "$2" >"$B_TMP/gh/$(printf '%s' "$1" | tr '/?&=:' '_____').json"; }

echo "== browser: the pattern keys optional and input =="
bpat() { printf '%b' "$1" >"$B_TMP/p.yaml"; bn check-pattern "$B_TMP/p.yaml" 2>&1; }
B_OUT="$(bpat 'when: x\ninputs: [idea]\noptional: [url]\nnodes:\n  a: {agent: implementer, brief: "{idea}"}\n  b: {agent: browser-validator, needs: [a], input: url, brief: "{url}"}\n')"
check "optional inputs and a node's input are valid" "PATTERN OK" "$B_OUT"
B_OUT="$(bpat 'when: x\ninputs: [idea]\nnodes:\n  a: {agent: implementer, brief: "{idea}"}\n  b: {agent: browser-validator, needs: [a], input: url}\n')"
check "input must name an input or an optional input" "node b: input url is not in inputs or optional" "$B_OUT"
B_OUT="$(bpat 'when: x\noptional: url\nnodes:\n  a: {agent: implementer, brief: "{idea}"}\n')"
check "optional must be a list" "optional: must be a list of names" "$B_OUT"
B_OUT="$(bpat 'when: x\nnodes:\n  a: {agent: implementer, brief: "{idea} {url}"}\n')"
check "a placeholder still needs a declaration" "placeholders not declared in inputs: url" "$B_OUT"
check "the language names the new keys" "optional" "$(sed -n 1,8p "$PLUGIN/scripts/src/pattern.sh")"
for p in pair preview atomic; do
    pj="$(yq -o=json '.' "$PLUGIN/patterns/$p.yaml")"
    check "$p: valid" "PATTERN OK" "$(bn check-pattern --name "$p" --repo "$B_REPO" 2>&1)"
    check "$p: url, creds, checklist and env are optional" '["url","creds","checklist","env"]' "$(jq -c '.optional' <<<"$pj")"
    check "$p: the browser node runs the validator, read-only, only with a url" "browser-validator|read|url|pass" "$(jq -r '.nodes.browser | [.agent, .access, .input, .when] | join("|")' <<<"$pj")"
    check "$p: a fail goes back to impl, twice at most" '{"to":"impl","on":"fail","max":2}' "$(jq -c '.nodes.browser.retry' <<<"$pj")"
    check "$p: the browser check comes after the gate" "true" "$(jq -r '.nodes as $n | def up($x): ($n[$x].needs // []) as $d | $d + ([$d[] | up(.)] | add // []); [up("browser")[]] | index("tests") != null' <<<"$pj")"
    check "$p: the browser node is not a done check" "false" "$(jq -r '[.done[] | objects | .gate // empty] | index("browser") != null' <<<"$pj")"
done
check "solo has no browser node" "null" "$(yq -r '.nodes.browser' "$PLUGIN/patterns/solo.yaml")"

echo "== browser: lane.sh new, the url and the not-production confirmation =="
bn lane new --repo "$B_REPO" --lane b-none --pattern pair --idea x --gate true >/dev/null 2>&1
check "without a url the lane starts" "working" "$(bget b-none .state)"
check "an unset optional input reads none in a brief" "none" "$(bget b-none .graph.browser.brief)"
check_absent "no {url} placeholder is left" "{url}" "$(bget b-none .graph.browser.brief)"
B_OUT="$(bn lane new --repo "$B_REPO" --lane b-noconf --pattern pair --idea x --gate true --input url=https://staging.example.test 2>&1)"; rc=$?
check_rc "a url without the not-production confirmation is refused" 2 "$rc"
check "it says what to pass" "NOT CONFIRMED" "$B_OUT"
B_OUT="$(bn lane new --repo "$B_REPO" --lane b-ftp --pattern pair --idea x --gate true --input url=ftp://staging.example.test --not-production "staging" 2>&1)"; rc=$?
check_rc "a url that is not http(s) is refused" 2 "$rc"
mkdir -p "$B_REPO/.herdr-graph"
printf 'browser-forbid:\n  - "*.example.com"\n  - app.example.org\n' >"$B_REPO/.herdr-graph/settings.yaml"
B_OUT="$(bn lane new --repo "$B_REPO" --lane b-prod --pattern pair --idea x --gate true --input url=https://www.example.com/login --not-production "it is staging" 2>&1)"; rc=$?
check_rc "a url on the forbid list is refused, also with a confirmation" 6 "$rc"
check "it names the rule" "FORBIDDEN URL" "$B_OUT"
check_absent "browser-forbid is a repository setting (no ignored warning)" "ignored repository setting browser-forbid" "$B_OUT"
B_OUT="$(bn lane new --repo "$B_REPO" --lane b-prod2 --pattern pair --idea x --gate true --input url=https://app.example.org --not-production "staging" 2>&1)"; rc=$?
check_rc "an exact host on the list is refused" 6 "$rc"
bn lane new --repo "$B_REPO" --lane b-url --pattern pair --idea x --gate true --input url=https://staging.example.test/app --not-production "staging, the user said" >/dev/null 2>&1
check "with the confirmation the lane starts" "working" "$(bget b-url .state)"
check "the confirmation is kept" "staging, the user said" "$(bget b-url .not_production)"
check "the url fills the brief" "https://staging.example.test/app" "$(bget b-url .graph.browser.brief)"

echo "== browser: skipped by when without a url, ready with one =="
bnode b-none impl "done" --result pass; bnode b-none tests "done" --result pass
# recorded without the tick lane.sh runs, so ready.sh sees the node before the engine skips it
(cd "$B_REPO" && HERDR_GRAPH_IN_TICK=1 PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$B_TMP" bash "$PLUGIN/scripts/lane.sh" node --repo "$B_REPO" --lane b-none --node review --status "done" --result pass >/dev/null 2>&1)
# a node that can never run is skipped at once (Addition 9): the tick of lane.sh new recorded it
check "without a url the node is skipped from the start" "skipped|when|input url not given" "$(bget b-none '.nodes.browser | [.status, .by, .words] | join("|")')"
bn engine tick --repo "$B_REPO" >/dev/null 2>&1
check "the engine records the skip by when" "skipped|when|input url not given" "$(bget b-none '.nodes.browser | [.status, .by, .words] | join("|")')"
# the state follows on the next tick (the timer ticks each minute)
bn engine tick --repo "$B_REPO" >/dev/null 2>&1
check "the skip never holds the lane" "landable" "$(bget b-none .state)"
bpassed b-url
check "ready.sh: with a url the validator is ready" "READY browser agent browser-validator" "$(bn ready --repo "$B_REPO" --lane b-url 2>&1)"

echo "== browser: the result words blocked and skipped =="
bparse() { bash -c '. "$1/scripts/src/result.sh"; screen_claim browser "$2" | jq -r "[.kind, .result, .ref] | join(\"|\")"' _ "$PLUGIN" "$1"; }
check "a blocked result line" "result|blocked|/r/b.md" "$(bparse 'NODE browser RESULT: blocked /r/b.md')"
check "a skipped result line" "result|skipped|/r/b.md" "$(bparse 'NODE browser RESULT: skipped /r/b.md')"
check "the template is still no result" "none||" "$(bparse 'NODE browser RESULT: <pass|fail|blocked|skipped|question> <ref>')"
printf '{"node": "browser", "run": "r1", "result": "blocked", "ref": "/r/b.md", "final": true}' >"$B_TMP/out.md.result.json"
check "a result file may say blocked" "blocked" "$(bash -c '. "$1/scripts/src/gatefile.sh" 2>/dev/null; . "$1/scripts/src/result.sh"; file_claim browser r1 "$2" | jq -r .result' _ "$PLUGIN" "$B_TMP/out.md")"
check "drift.sh says how to record blocked" "--status skipped --by blocked" "$(cat "$PLUGIN/scripts/drift.sh")"
check "drift.sh says how to record skipped" "--status skipped --by agent" "$(cat "$PLUGIN/scripts/drift.sh")"

echo "== browser: blocked and skipped are recorded as skips; a fail goes back to impl =="
bn lane new --repo "$B_REPO" --lane b-blk --pattern pair --idea x --gate true --input url=https://staging.example.test --not-production "staging" >/dev/null 2>&1
bpassed b-blk
B_OUT="$(bn lane node --repo "$B_REPO" --lane b-blk --node browser --status skipped --by blocked --text "no browser tool in this client" 2>&1)"; rc=$?
check_rc "--by blocked is accepted" 0 "$rc"
check "the reason is kept" "blocked|no browser tool in this client" "$(bget b-blk '.nodes.browser | [.by, .words] | join("|")')"
check "a blocked check never holds the lane" "landable" "$(bget b-blk .state)"
bn lane new --repo "$B_REPO" --lane b-self --pattern pair --idea x --gate true --input url=https://staging.example.test --not-production "staging" >/dev/null 2>&1
bpassed b-self
bnode b-self browser skipped --by agent --text "the change has no user-facing surface"
check "--by agent: the validator skipped itself" "agent|the change has no user-facing surface" "$(bget b-self '.nodes.browser | [.by, .words] | join("|")')"
check "a self-skip never holds the lane" "landable" "$(bget b-self .state)"
B_OUT="$(bn lane node --repo "$B_REPO" --lane b-self --node browser --status skipped --by robot 2>&1)"; rc=$?
check_rc "an unknown --by is refused" 2 "$rc"
bn lane new --repo "$B_REPO" --lane b-fail --pattern pair --idea x --gate true --input url=https://staging.example.test --not-production "staging" >/dev/null 2>&1
bpassed b-fail
bnode b-fail browser failed --result fail --ref "$B_TMP/fail.md"
check "a fail retries impl" "RETRY b-fail impl 1/2" "$(bn lane retry --repo "$B_REPO" --lane b-fail --node browser 2>&1)"

echo "== browser: the verdict and screenshots on the panel =="
mkdir -p "$B_TMP/rep.md.d"
printf 'browser: pass 3 screenshots\n\n# Browser check\n- login: pass [shot](%s)\n' "$B_TMP/rep.md.d/01.png" >"$B_TMP/rep.md"
bn lane new --repo "$B_REPO" --lane b-pan --pattern pair --idea x --gate true --input url=https://staging.example.test --not-production "staging" >/dev/null 2>&1
bpassed b-pan
bnode b-pan browser "done" --result pass --ref "$B_TMP/rep.md"
check "the report's first line is the node's summary" "pass 3 screenshots" "$(bget b-pan .nodes.browser.summary)"
B_JSON="$(bn status --json --repo "$B_REPO" 2>/dev/null)"
check "status --json carries it" "pass 3 screenshots" "$(jq -r '.[] | select(.lane == "b-pan") | .nodes[] | select(.node == "browser") | .summary' <<<"$B_JSON")"
bnode b-pan review "done" --result pass --ref "$B_TMP/other.md"
check "a ref without the summary line sets none" "null" "$(bget b-pan .nodes.review.summary)"

echo "== browser: the wait for the pull request head's environment =="
B_SHA="$(git -C "$B_REPO" rev-parse refs/heads/feat)"
bn lane new --repo "$B_REPO" --lane b-env --pattern pair --idea x --gate true --branch feat --input url=https://staging.example.test --input env=deployment:preview --not-production "a preview env" >/dev/null 2>&1
bpassed b-env
B_OUT="$(bn engine tick --repo "$B_REPO" 2>&1)"
check "the engine waits for the env before it starts the validator" "DO b-env await-env browser" "$B_OUT"
check "the node is not started" "waiting" "$(bget b-env .nodes.browser.status)"
B_OUT="$(bn await-env --repo "$B_REPO" --lane b-env --node browser --timeout 0 2>&1)"; rc=$?
check_rc "no pull request yet: not ready" 4 "$rc"
check "it says so" "ENV FAILED" "$B_OUT"
check "it is recorded as a skip by blocked" "skipped|blocked" "$(bget b-env '.nodes.browser | [.status, .by] | join("|")')"
bn lane new --repo "$B_REPO" --lane b-env2 --pattern pair --idea x --gate true --branch feat --input url=https://staging.example.test --input env=deployment:preview --not-production "a preview env" >/dev/null 2>&1
bpassed b-env2
bn lane set --repo "$B_REPO" --lane b-env2 --key pr --value https://github.com/o/r/pull/7 >/dev/null 2>&1
bgh "repos/o/r/deployments?sha=$B_SHA&environment=preview" '[{"id": 11, "sha": "'"$B_SHA"'"}]'
bgh "repos/o/r/deployments/11/statuses" '[{"state": "in_progress"}]'
B_OUT="$(bn await-env --repo "$B_REPO" --lane b-env2 --node browser --timeout 0 2>&1)"; rc=$?
check_rc "a deployment still in progress times out" 5 "$rc"
check "it says so" "ENV TIMEOUT" "$B_OUT"
check "a timeout is a skip by blocked, never a fail" "skipped|blocked" "$(bget b-env2 '.nodes.browser | [.status, .by] | join("|")')"
check "it asked for the head commit" "sha=$B_SHA" "$(cat "$B_TMP/gh/gh.log")"
bn lane new --repo "$B_REPO" --lane b-env3 --pattern pair --idea x --gate true --branch feat --input url=https://staging.example.test --input env=deployment:preview --not-production "a preview env" >/dev/null 2>&1
bpassed b-env3
bn lane set --repo "$B_REPO" --lane b-env3 --key pr --value https://github.com/o/r/pull/7 >/dev/null 2>&1
bgh "repos/o/r/deployments/11/statuses" '[{"state": "success", "environment_url": "https://pr-7.preview.example.test"}]'
B_OUT="$(bn await-env --repo "$B_REPO" --lane b-env3 --node browser --timeout 0 2>&1)"; rc=$?
check_rc "a successful deployment is ready" 0 "$rc"
check "it gives the environment's url" "ENV READY https://pr-7.preview.example.test" "$B_OUT"
check "the step is recorded with the url" "env|pass|https://pr-7.preview.example.test" "$(bget b-env3 '.nodes.browser.steps[-1] | [.name, .result, .ref] | join("|")')"
check "the engine no longer waits for the env" "" "$(bn engine tick --repo "$B_REPO" 2>&1 | grep 'DO b-env3 await-env')"
bgh "repos/o/r/deployments/11/statuses" '[{"state": "failure"}]'
bn lane new --repo "$B_REPO" --lane b-env4 --pattern pair --idea x --gate true --branch feat --input url=https://staging.example.test --input env=deployment:preview --not-production "a preview env" >/dev/null 2>&1
bpassed b-env4
bn lane set --repo "$B_REPO" --lane b-env4 --key pr --value https://github.com/o/r/pull/7 >/dev/null 2>&1
B_OUT="$(bn await-env --repo "$B_REPO" --lane b-env4 --node browser --timeout 0 2>&1)"; rc=$?
check_rc "a failed deployment" 4 "$rc"
check "it says so" "ENV FAILED" "$B_OUT"
bgh "repos/o/r/deployments/11/statuses" '[{"state": "success", "environment_url": "https://www.example.com"}]'
bn lane new --repo "$B_REPO" --lane b-env5 --pattern pair --idea x --gate true --branch feat --input url=https://staging.example.test --input env=deployment:preview --not-production "a preview env" >/dev/null 2>&1
bpassed b-env5
bn lane set --repo "$B_REPO" --lane b-env5 --key pr --value https://github.com/o/r/pull/7 >/dev/null 2>&1
B_OUT="$(bn await-env --repo "$B_REPO" --lane b-env5 --node browser --timeout 0 2>&1)"; rc=$?
check_rc "an environment url on the forbid list" 6 "$rc"
check "it says so" "ENV FORBIDDEN" "$B_OUT"
bgh "repos/o/r/commits/$B_SHA/check-runs?check_name=deploy-preview" '{"check_runs": [{"status": "completed", "conclusion": "success"}]}'
bn lane new --repo "$B_REPO" --lane b-env6 --pattern pair --idea x --gate true --branch feat --input url=https://pr.staging.example.test --input env=check:deploy-preview --not-production "a preview env" >/dev/null 2>&1
bpassed b-env6
bn lane set --repo "$B_REPO" --lane b-env6 --key pr --value https://github.com/o/r/pull/7 >/dev/null 2>&1
B_OUT="$(bn await-env --repo "$B_REPO" --lane b-env6 --node browser --timeout 0 2>&1)"; rc=$?
check_rc "a passed check run is ready" 0 "$rc"
check "a check gives the lane's url" "ENV READY https://pr.staging.example.test" "$B_OUT"
B_OUT="$(bn await-env --repo "$B_REPO" --lane b-url --node browser --timeout 0 2>&1)"; rc=$?
check_rc "a lane without an env input has nothing to wait for" 2 "$rc"

echo "== browser: the role =="
B_ROLE="$(cat "$PLUGIN/roles/browser-validator.md")"
check "role: read access" "access: read" "$B_ROLE"
check "role: all three kinds" "kind: [claude, codex, opencode]" "$B_ROLE"
check "role: four verdicts" "NODE {node} RESULT: <pass|fail|blocked|skipped|question> {output_path}" "$B_ROLE"
check "role: never production" "Never a production" "$B_ROLE"
check "role: credentials only from the named file" "only from the one file the brief names" "$B_ROLE"
check "role: credentials never echoed" "never print" "$B_ROLE"
check "role: synthetic data" "Synthetic data only" "$B_ROLE"
check "role: SSO and phone calls go to a person" "phone call" "$B_ROLE"
check "role: no browser is blocked, not fail" "no browser tool" "$B_ROLE"
check "role: it may skip itself with a reason" "skipped" "$B_ROLE"
check "role: screenshots and console/network errors" "console" "$B_ROLE"
check "role: a user's checks: no reload, the exact request, nothing else changed" "window marker" "$B_ROLE"
check "role: timed effects are waited out" "timed effects" "$B_ROLE"
check "role: the summary line" "browser: <verdict> <n> screenshots" "$B_ROLE"
check "role: Playwright MCP" "Playwright MCP" "$B_ROLE"
check "role: Claude in Chrome" "Claude in Chrome" "$B_ROLE"
check "role: Codex" "Codex" "$B_ROLE"
check "role: OpenCode" "OpenCode" "$B_ROLE"
check_absent "role: no angle brackets in the description" "<" "$(sed -n 's/^description: //p' "$PLUGIN/roles/browser-validator.md")"

echo "== browser: the router, the lane-type question and the docs =="
check "router: proposed only for user-facing changes or a running env" "browser check" "$(cat "$PLUGIN/references/router.md")"
check "router: never for other patterns" "only \`pair\`, \`preview\` and \`atomic\`" "$(cat "$PLUGIN/references/router.md")"
B_SKILL="$(cat "$PLUGIN/skills/orchestrate/SKILL.md")"
check_absent "running.md: no question about the check at a lane start" "Add a browser check?" "$(cat "$PLUGIN"/references/running/*.md)"
check "running.md: a url with no words of the user is left out" "start the lane without \`url\`" "$(cat "$PLUGIN"/references/running/*.md)"
check "skill: the not-production confirmation" "--not-production" "$B_SKILL"
check "skill: the await-env DO line" "await-env <node>" "$B_SKILL"
B_RUN="$(cat "$PLUGIN"/references/running/*.md)"
check "running: the browser check section" "## Browser check" "$B_RUN"
check "running: blocked can be rerun with another kind" "kind.sh" "$(sed -n '/^## Browser check/,/^## /p' "$PLUGIN"/references/running/*.md)"
check "running: await-env" "await-env.sh" "$B_RUN"
check "README: the browser check" "browser check" "$(plugin_docs)"
check "README: the clients fallback" "no browser tool" "$(sed -n '/^## Clients/,/^## /p' "$PLUGIN/docs/clients.md")"
rm -rf "$B_TMP"
