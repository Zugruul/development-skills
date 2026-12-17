#!/usr/bin/env bash
# section-reportdone.sh -- sourced by run-tests.sh; do not run standalone.
# The report and posted-review checks of the definition of done need a successful result and their
# evidence: the report file (the report node's --ref), the posted review (each post node's --ref),
# or the user's no at approve (the posts skipped). Failed work stays open, at the failed node.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

RD_TMP="$(mktemp -d)"
RD_REPO="$RD_TMP/repo"
git init -q -b main "$RD_REPO" && git -C "$RD_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
RD_DIR="$RD_REPO/.git/herdr-graph"
rd() { local s="$1"; shift; (cd "$RD_REPO" && env -u HERDR_PANE_ID -u HERDR_TAB_ID -u HERDR_WORKSPACE_ID -u HERDR_GRAPH_IN_TICK PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$RD_TMP" GRAPH_GH=/nonexistent NO_COLOR=1 bash "$PLUGIN/scripts/$s.sh" "$@"); }
rdl() { yq -r "$2" "$RD_DIR/$1.yaml"; }
rdn() { local l="$1" n="$2"; shift 2; rd lane node --repo "$RD_REPO" --lane "$l" --node "$n" "$@" >/dev/null 2>&1; }
# a node write held from its own tick (lane.sh request_tick), so the next engine.sh tick shows the route
rdh() { local l="$1" n="$2"; shift 2; (cd "$RD_REPO" && HERDR_GRAPH_IN_TICK=1 PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$RD_TMP" GRAPH_GH=/nonexistent NO_COLOR=1 bash "$PLUGIN/scripts/lane.sh" node --repo "$RD_REPO" --lane "$l" --node "$n" "$@" >/dev/null 2>&1); }
printf '{}' >"$RD_TMP/state.json"
echo "the answer" >"$RD_TMP/report.md"

echo "== reportdone: a report lane =="
rd lane new --repo "$RD_REPO" --lane fl --pattern investigate --idea x >/dev/null
rdn fl investigate --status "done" --result fail --ref "$RD_TMP/report.md"
check_absent "a failed report is not done" "done" "$(rdl fl .state)"
check "the lane waits at the failed node" "node investigate not passed" "$(rd engine why --repo "$RD_REPO" --lane fl)"
echo "== reportdone: a failed agent node has a route =="
check "an agent's fail is recorded as a failed node" "failed" "$(rdl fl '.nodes.investigate.status')"
rd engine tick --repo "$RD_REPO" --no-gh >/dev/null 2>&1
check "the same tick asks the user (no retry edge)" "failed" "$(rdl fl '[.questions[] | select(.answer == null) | .kind] | join(",")')"
check "the question names the node" "investigate failed" "$(rdl fl '[.questions[] | select(.answer == null) | .text] | join(" | ")')"
check "the lane needs the user" "investigate failed" "$(rdl fl .question)"
rd engine tick --repo "$RD_REPO" --no-gh >/dev/null 2>&1
check "a second tick asks no second time" "1" "$(rdl fl '[.questions[] | select(.kind == "failed")] | length')"
check "the status shows the fail mark" "investigate ✗" "$(rd status --text --repo "$RD_REPO" 2>&1)"
rd lane new --repo "$RD_REPO" --lane sr --pattern solo --idea x --gate true --branch feat/sr >/dev/null
rdn sr impl --status "done" --result pass
echo "the failing test output" >"$RD_TMP/gate.log"
rdh sr tests --status failed --result fail --exit 1 --ref "$RD_TMP/gate.log"
out="$(rd engine tick --repo "$RD_REPO" --no-gh 2>&1)"
check "a failed gate with a retry edge: the engine retries it itself" "DID sr retry impl: gate tests failed (RETRY sr impl 1)" "$out"
check_absent "with no DO line for the orchestrator" "DO sr retry tests" "$out"
check "the implementer reruns" "1" "$(rdl sr '.nodes.impl.retries')"
check "the gate's log is the implementer's follow-up" "$RD_TMP/gate.log" "$(rdl sr '.nodes.impl.retry_from.ref')"
check "and asks nothing" "0" "$(rdl sr '[(.questions // [])[] | select(.kind == "failed")] | length')"
cat >"$RD_TMP/max1.yaml" <<'YAML'
when: "x"
nodes:
  impl: {agent: implementer, access: write, brief: "{idea}"}
  tests: {gate: "{gate}", needs: [impl], retry: {to: impl, max: 1, on: fail}}
done: [draft-pr, {gate: tests}]
YAML
rd lane new --repo "$RD_REPO" --lane sm --pattern-file "$RD_TMP/max1.yaml" --idea x --gate true --branch feat/sm >/dev/null
rdn sm impl --status "done" --result pass
rdh sm tests --status failed --result fail --exit 1
check "the first fail retries (max 1)" "DID sm retry impl" "$(rd engine tick --repo "$RD_REPO" --no-gh 2>&1)"
rdn sm impl --status "done" --result pass
rdh sm tests --status failed --result fail --exit 1
out="$(rd engine tick --repo "$RD_REPO" --no-gh 2>&1)"
check "at the retry limit the engine records the question of the user" "retry-limit tests" "$(rdl sm '(.questions // [])[0] | .kind + " " + .node')"
check_absent "and the engine does not retry" "DID sm retry" "$out"
check "the implementer is not reset" "1" "$(rdl sm '.nodes.impl.retries')"


echo "== reportdone: a retry edge is taken only for the result it names (retry.on) =="
rd lane new --repo "$RD_REPO" --lane ro --pattern pair --idea x --gate true --branch feat/ro >/dev/null
rdn ro impl --status "done" --result pass
rdn ro tests --status "done" --result pass
rdn ro review --status "done" --result fail
check "the review failed" "failed" "$(rdl ro '.nodes.review.status')"
out="$(rd engine tick --repo "$RD_REPO" --no-gh 2>&1)"
check_absent "a fail on an on: changes edge is not routed to the retry" "DO ro retry review" "$out"
check "the user is asked instead" "review failed" "$(rdl ro '[.questions[] | select(.answer == null) | .text] | join(" | ")')"
out="$(rd lane retry --repo "$RD_REPO" --lane ro --node review 2>&1)"; rc=$?
check_rc "lane.sh retry refuses it" 7 "$rc"
check "and names the edge's result" "on: changes" "$out"
rd lane new --repo "$RD_REPO" --lane rc --pattern pair --idea x --gate true --branch feat/rc >/dev/null
rdn rc impl --status "done" --result pass
rdn rc tests --status "done" --result pass
rdn rc review --status "done" --result changes
check "changes on an on: changes edge is routed to the retry" "DO rc retry review" "$(rd engine tick --repo "$RD_REPO" --no-gh 2>&1)"
check "lane.sh retry reruns it" "RETRY rc impl 1" "$(rd lane retry --repo "$RD_REPO" --lane rc --node review 2>&1)"

echo "== reportdone: an existing lane file with an agent node done (fail) is migrated once =="
rd lane new --repo "$RD_REPO" --lane of --pattern investigate --idea x >/dev/null
# the form the engine of PR #651 stored: an agent node done with result fail
yq -i '.nodes.investigate.status = "done" | .nodes.investigate.result = "fail" | .nodes.investigate.ref = "report.md"' "$RD_DIR/of.yaml"
rd engine tick --repo "$RD_REPO" --no-gh >/dev/null 2>&1
check "the tick migrates it to a failed node" "failed" "$(rdl of '.nodes.investigate.status')"
check "and keeps its result" "fail" "$(rdl of '.nodes.investigate.result')"
check "the same tick asks the user (no retry edge)" "investigate failed" "$(rdl of .question)"
check "the status shows the fail mark" "investigate ✗" "$(rd status --text --repo "$RD_REPO" 2>&1 | grep " of ")"
check "lane.sh retry takes it up (no NOT FAILED)" "NO RETRY: node investigate" "$(rd lane retry --repo "$RD_REPO" --lane of --node investigate 2>&1)"

rd lane new --repo "$RD_REPO" --lane nr --pattern investigate --idea x >/dev/null
rdn nr investigate --status "done" --result pass
check_absent "a pass without its report file is not done" "done" "$(rdl nr .state)"
rd lane new --repo "$RD_REPO" --lane ok --pattern investigate --idea x >/dev/null
rdn ok investigate --status "done" --result pass --ref "$RD_TMP/report.md"
check "a pass with its report file is done" "done" "$(rdl ok .state)"

echo "== reportdone: a review lane =="
rvl() { rd lane new --repo "$RD_REPO" --lane "$1" --pattern review --idea x --input pr=https://github.com/o/r/pull/1 >/dev/null; rdn "$1" review --status "done" --result pass --ref "$RD_TMP/report.md"; }
rvl np; rdn np approve --status "done" --result pass; rdn np post --status "done" --result pass
check_absent "a post without the posted review's link is not done" "done" "$(rdl np .state)"
rvl pf; rdn pf approve --status "done" --result pass; rdn pf post --status "done" --result fail --ref https://github.com/o/r/pull/1#pullrequestreview-1
check_absent "a failed post is not done" "done" "$(rdl pf .state)"
rvl pp; rdn pp approve --status "done" --result pass; rdn pp post --status "done" --result pass --ref https://github.com/o/r/pull/1#pullrequestreview-1
check "a post with its link is done" "done" "$(rdl pp .state)"
rvl no; rdn no approve --status "done" --result fail; rdn no post --status skipped
check "the user's no at approve, posts skipped: done" "done" "$(rdl no .state)"
rd lane new --repo "$RD_REPO" --lane rf --pattern review --idea x --input pr=https://github.com/o/r/pull/1 >/dev/null
rdn rf review --status "done" --result fail --ref "$RD_TMP/report.md"; rdn rf approve --status "done" --result fail; rdn rf post --status skipped
check_absent "a failed review is not done, whatever follows" "done" "$(rdl rf .state)"

rm -rf "$RD_TMP"
unset -f rd rdl rdn rvl
