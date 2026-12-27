#!/usr/bin/env bash
# section-olddone.sh -- sourced by run-tests.sh; do not run standalone.
# One way to done: the engine proves it from the definition of done. The old status writer
# (lane.sh set --key status) and its recorded_done transition are gone; an old lane file that
# holds recorded_done or reopen is migrated once and keeps the state its facts prove.
# shellcheck disable=SC2016  # literal backticks
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

OD_TMP="$(mktemp -d)"
OD_REPO="$OD_TMP/repo"
git init -q -b main "$OD_REPO" && git -C "$OD_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
OD_DIR="$OD_REPO/.git/herdr-graph"
od() { local s="$1"; shift; (cd "$OD_REPO" && env -u HERDR_PANE_ID -u HERDR_TAB_ID -u HERDR_WORKSPACE_ID -u HERDR_GRAPH_IN_TICK XDG_CONFIG_HOME="$OD_TMP/config" PATH="$FIX/stub-herdr:$FIX/stub-gh:$PATH" GRAPH_GH="$FIX/stub-gh/gh" HERDR_STUB_DIR="$OD_TMP" GH_STUB_DIR="$OD_TMP" NO_COLOR=1 bash "$PLUGIN/scripts/$s.sh" "$@"); }
odl() { yq -r "$2" "$OD_DIR/$1.yaml"; }
printf '{}' >"$OD_TMP/state.json"

echo "== olddone: the old status writer is gone =="
od lane new --repo "$OD_REPO" --lane so --pattern solo --idea x --gate true --branch feat/so >/dev/null
od lane node --repo "$OD_REPO" --lane so --node impl --status "done" --result pass >/dev/null 2>&1
od lane node --repo "$OD_REPO" --lane so --node tests --status "done" --result pass >/dev/null 2>&1
check "a finished pr: merged lane is landable" "landable" "$(odl so .state)"
out="$(od lane set --repo "$OD_REPO" --lane so --key status --value "done" 2>&1)"; rc=$?
check_rc "lane.sh set --key status done is refused" 2 "$rc"
check "it points to the engine" "engine.sh why" "$out"
od engine tick --repo "$OD_REPO" --no-gh >/dev/null 2>&1
check "the lane stays landable: no bypass of the evaluator" "landable" "$(odl so .state)"
check "nothing is recorded" "null" "$(odl so '.recorded_done')"
out="$(od lane set --repo "$OD_REPO" --lane so --key status --value open 2>&1)"; rc=$?
check_rc "status open is refused too" 2 "$rc"

echo "== olddone: a finished report lane is done by the definition, not by a record =="
od lane new --repo "$OD_REPO" --lane iv --pattern investigate --idea x >/dev/null
od lane node --repo "$OD_REPO" --lane iv --node investigate --status "done" --result pass --ref report.md >/dev/null 2>&1
check "its report check met: done" "done" "$(odl iv .state)"
od lane new --repo "$OD_REPO" --lane iq --pattern investigate --idea x >/dev/null
od lane ask --person access --repo "$OD_REPO" --lane iq --kind human --text "which scope?" >/dev/null
od lane node --repo "$OD_REPO" --lane iq --node investigate --status "done" --result pass --ref report.md >/dev/null 2>&1
check "an open question of the user's holds it" "working" "$(odl iq .state)"

echo "== olddone: old data is migrated once =="
od lane new --repo "$OD_REPO" --lane ol --pattern solo --idea x --gate true --branch feat/ol >/dev/null
yq -i '.recorded_done = "2026-01-01T00:00:00Z" | .disposed = {"by": "user", "at": "2026-01-01T00:00:00Z"}' "$OD_DIR/ol.yaml"
od engine tick --repo "$OD_REPO" --no-gh >/dev/null 2>&1
check "an old recorded_done on an unfinished lane moves nothing" "working" "$(odl ol .state)"
check "it is dropped" "null" "$(odl ol '.recorded_done')"
check "with one history line" "1" "$(odl ol '[.history[] | select(test("recorded done dropped"))] | length')"
od engine tick --repo "$OD_REPO" --no-gh >/dev/null 2>&1
check "a second tick migrates nothing more" "1" "$(odl ol '[.history[] | select(test("recorded done dropped"))] | length')"
check_absent "no reader counts recorded_done any more" "recorded_done" "$(grep -n 'recorded_done' "$PLUGIN"/scripts/*.sh "$PLUGIN"/scripts/src/*.sh | grep -v 'migrat')"

echo "== olddone: the instructions point to the engine and the one rule =="

od_doc="$(cat "$PLUGIN/skills/orchestrate/SKILL.md" "$PLUGIN"/references/*.md "$PLUGIN"/roles/*.md "$PLUGIN"/patterns/*.yaml 2>/dev/null)"
# the whole key only: an ingest board key such as --key statuses is another key
check_absent "no instruction writes the old status" "--key status" "$(grep -oE -- '--key status([^[:alnum:]_-]|$)' <<<"$od_doc")"
check_absent "no instruction runs the old cleanup check" "cleanup.sh check" "$od_doc"
check "closing.md points to engine.sh close" "engine.sh close" "$(cat "$PLUGIN/references/closing.md")"
check "and to the one definition-of-done rule" 'the `done` row of the `settings` skill' "$(cat "$PLUGIN/references/closing.md")"
check_absent "resume.sh suggests no status write" "key status" "$(cat "$PLUGIN/scripts/resume.sh")"

rm -rf "$OD_TMP"
unset -f od odl
