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
printf '{}' >"$RD_TMP/state.json"
echo "the answer" >"$RD_TMP/report.md"

echo "== reportdone: a report lane =="
rd lane new --repo "$RD_REPO" --lane fl --pattern investigate --idea x >/dev/null
rdn fl investigate --status "done" --result fail --ref "$RD_TMP/report.md"
check_absent "a failed report is not done" "done" "$(rdl fl .state)"
check "the lane waits at the failed node" "node investigate not passed" "$(rd engine why --repo "$RD_REPO" --lane fl)"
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
