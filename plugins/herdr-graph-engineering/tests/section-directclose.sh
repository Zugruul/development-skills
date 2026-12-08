#!/usr/bin/env bash
# section-directclose.sh -- sourced by run-tests.sh; do not run standalone.
# Only a checked close moves a lane file to closed/: lane.sh close runs only inside engine.sh close
# (its mark HERDR_GRAPH_ENGINE_CLOSE), and there it refuses a lane that is not DONE,
# a paused lane, a lane without the close permission (the user's yes or auto-close), and a lane
# whose own PR is open. The panel's worktree-removed action and the adopt recipe go through
# engine.sh close.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

DC_TMP="$(mktemp -d)"
DC_REPO="$DC_TMP/repo"
git init -q -b main "$DC_REPO" && git -C "$DC_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
DC_DIR="$DC_REPO/.git/herdr-graph"
dc() { local s="$1"; shift; (cd "$DC_REPO" && env -u HERDR_PANE_ID -u HERDR_TAB_ID -u HERDR_WORKSPACE_ID -u HERDR_GRAPH_IN_TICK PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$DC_TMP" GRAPH_GH=/nonexistent NO_COLOR=1 bash "$PLUGIN/scripts/$s.sh" "$@"); }
dcopen() { [ -f "$DC_DIR/$1.yaml" ] && echo open || echo moved; }
printf '{}' >"$DC_TMP/state.json"
echo "the answer" >"$DC_TMP/report.md"
dcdone() { # lane: a finished investigate lane, done by its report
    dc lane new --repo "$DC_REPO" --lane "$1" --pattern investigate --idea x "${@:2}" >/dev/null
    dc lane node --repo "$DC_REPO" --lane "$1" --node investigate --status "done" --result pass --ref "$DC_TMP/report.md" >/dev/null 2>&1
}
dcclose() { # name lane expected-text [args]
    local out rc
    out="$(HERDR_GRAPH_ENGINE_CLOSE=1 dc lane close --repo "$DC_REPO" --lane "$2" "${@:4}" 2>&1)"; rc=$?
    check_rc "$1: refused" 6 "$rc"
    check "$1: says why" "$3" "$out"
    check "$1: the lane file stays open" "open" "$(dcopen "$2")"
}

echo "== directclose: lane.sh close is checked =="
dc lane new --repo "$DC_REPO" --lane wk --pattern solo --idea x --gate true --branch feat/wk >/dev/null
dcclose "a working lane" wk "only a done lane closes"
dcclose "a working lane, also with a permission" wk "only a done lane closes" --permission "the user said yes"
dcdone np
check "the report lane is done" "done" "$(yq -r .state "$DC_DIR/np.yaml")"
dcclose "a done lane without the close permission" np "close permission"
dcdone pz
dc engine pause --repo "$DC_REPO" --lane pz >/dev/null 2>&1
dcclose "a paused lane" pz "paused" --permission "the user said yes"
dcdone op
yq -i '.pr = "https://github.com/o/r/pull/3" | .facts.pr = {"number": 3, "url": "https://github.com/o/r/pull/3", "state": "OPEN"}' "$DC_DIR/op.yaml"
dcclose "a lane whose own PR is open" op "PR #3 is open" --permission "the user said yes"
out="$(HERDR_GRAPH_ENGINE_CLOSE=1 dc lane close --repo "$DC_REPO" --lane np --permission "the user said yes" 2>&1)"; rc=$?
check_rc "a done lane with the user's yes closes" 0 "$rc"
check "its permission is recorded" "the user said yes" "$(yq -r '.close_permission.text' "$DC_DIR/closed/np.yaml")"
dc engine tick --repo "$DC_REPO" --no-gh >/dev/null 2>&1
check "the tick then records it closed" "closed" "$(yq -r .state "$DC_DIR/closed/np.yaml")"

echo "== directclose: a close permission holds for one close only =="
dcdone rs
check "a done lane closes with the user's yes" "CLOSED rs" "$(dc engine close --repo "$DC_REPO" --lane rs --yes 2>&1)"
dc lane restore --repo "$DC_REPO" --lane rs >/dev/null 2>&1
check "a restore takes the close permission back" "none" "$(yq -r '.close_permission // "none"' "$DC_DIR/rs.yaml")"
dc engine resume --repo "$DC_REPO" --lane rs >/dev/null 2>&1
dc engine tick --repo "$DC_REPO" --no-gh >/dev/null 2>&1
check "the restored lane is asked again" "Close lane rs?" "$(yq -r '[.questions[] | select(.kind == "close" and .answer == null) | .text] | join(" | ")' "$DC_DIR/rs.yaml")"
out="$(dc engine close --repo "$DC_REPO" --lane rs 2>&1)"; rc=$?
check_rc "engine.sh close without a new yes is refused" 6 "$rc"
check "it asks for the yes" "ask the user" "$out"
check "the restored lane stays open" "open" "$(dcopen rs)"
dcdone ow
dc lane own --repo "$DC_REPO" --lane ow --kind tab --intent >/dev/null
# as engine.sh close calls it (the engine's mark set)
out="$(HERDR_GRAPH_ENGINE_CLOSE=1 dc lane close --repo "$DC_REPO" --lane ow --permission "the user said yes" 2>&1)"; rc=$?
check_rc "a close refused for an owned entry" 6 "$rc"
check "records no close permission" "none" "$(yq -r '.close_permission // "none"' "$DC_DIR/ow.yaml")"

echo "== directclose: only engine.sh close moves the file =="
dcdone px
out="$(dc lane close --repo "$DC_REPO" --lane px --permission whatever 2>&1)"; rc=$?
check_rc "lane.sh close with any --permission text, outside engine.sh close: refused" 6 "$rc"
check "it names engine.sh close" "engine.sh close" "$out"
check "the done lane stays open" "open" "$(dcopen px)"
check "and records no close permission" "none" "$(yq -r '.close_permission // "none"' "$DC_DIR/px.yaml")"
check "engine.sh close --yes still closes it" "CLOSED px" "$(dc engine close --repo "$DC_REPO" --lane px --yes 2>&1)"

echo "== directclose: the panel and the adopt recipe use engine.sh close =="
dc lane set --repo "$DC_REPO" --lane wk --key workspace --value w9 >/dev/null
printf '{"workspaces":[{"workspace_id":"w1","worktree":{"repo_root":"%s"}}]}' "$DC_REPO" >"$DC_TMP/state.json"
HERDR_PLUGIN_EVENT_JSON='{"workspace_id":"w9"}' dc panel-action worktree-removed >/dev/null 2>&1
check "a removed worktree does not close a working lane" "open" "$(dcopen wk)"
check "the panel action calls engine.sh close" 'engine.sh" close' "$(sed -n '/^worktree-removed)/,/;;/p' "$PLUGIN/scripts/panel-action.sh")"
check_absent "and never lane.sh close" 'lane.sh" close' "$(sed -n '/^worktree-removed)/,/;;/p' "$PLUGIN/scripts/panel-action.sh")"
recipe="$(awk '/^## / {f = ($0 == "## Adopting an agent")} f' "$PLUGIN/references/closing.md")"
check "the adopt recipe closes with engine.sh close" 'engine.sh" close' "$recipe"
check_absent "and never with lane.sh close" 'lane.sh" close' "$recipe"
xprompt="$(grep -n "pressed close on it in the graph panel" "$PLUGIN/panel/src/source/effects.ts")"
# shellcheck disable=SC2016  # the prompt text as effects.ts holds it, its variables not expanded
check "the panel's [x] prompt closes with engine.sh close --yes" 'engine.sh close --lane ${lane} --repo ${root} --yes' "$xprompt"
check_absent "and removes no worktree by hand" "remove its worktree" "$xprompt"
check_absent "no prompt, skill or reference names lane.sh close" "lane.sh close" \
    "$(cat "$PLUGIN/panel/src/source/effects.ts" "$PLUGIN/scripts/panel-action.sh" "$PLUGIN"/skills/*/SKILL.md "$PLUGIN"/references/*.md | sed 's/lane\.sh" close/lane.sh close/g')"
dc lane new --repo "$DC_REPO" --lane ad --pattern adopt --idea "what it did" >/dev/null
dc lane node --repo "$DC_REPO" --lane ad --node work --status "done" --result pass --ref "$DC_TMP/report.md" >/dev/null 2>&1
check "a finished adopt lane is done" "done" "$(yq -r .state "$DC_DIR/ad.yaml")"
check "and engine.sh close --yes closes it" "CLOSED ad" "$(dc engine close --repo "$DC_REPO" --lane ad --yes 2>&1)"

echo "== directclose: an investigate lane never closes by itself =="
dcdone iv
dc session autoclose on --repo "$DC_REPO" --lane iv >/dev/null 2>&1
dc session autoclose on >/dev/null 2>&1
out="$(dc engine tick --repo "$DC_REPO" --no-gh 2>&1)"
check "auto-close on: the investigate lane stays done" "done" "$(yq -r .state "$DC_DIR/iv.yaml")"
check "its file stays open" "open" "$(dcopen iv)"
check "the user is asked to close it" "Close lane iv?" "$(yq -r '[.questions[] | select(.kind == "close" and .answer == null) | .text] | join(" | ")' "$DC_DIR/iv.yaml")"
check "and the user's yes closes it" "CLOSED iv" "$(dc engine close --repo "$DC_REPO" --lane iv --yes 2>&1)"
dc session autoclose off >/dev/null 2>&1
check "the settings skill says so" "An investigate lane never closes by itself" "$(cat "$PLUGIN/skills/settings/SKILL.md")"
check "references/closing.md says so" "An investigate lane never closes by itself" "$(cat "$PLUGIN/references/closing.md")"


echo "== directclose: a plan-only lane from a custom pattern never closes by itself (Item 4) =="
cat >"$DC_TMP/plan-approve.yaml" <<'YAML'
when: "Plan, review the plan, the user approves; no pull request."
inputs: [idea]
nodes:
  plan:
    agent: planner
    access: read
    brief: "Draft a plan for: {idea}"
  approve:
    human: "Approve the plan?"
    needs: [plan]
done:
  - report
YAML
dc lane new --repo "$DC_REPO" --lane pl --pattern-file "$DC_TMP/plan-approve.yaml" --idea x >/dev/null 2>&1
dc lane node --repo "$DC_REPO" --lane pl --node plan --status "done" --result pass --ref "$DC_TMP/report.md" >/dev/null 2>&1
dc lane node --repo "$DC_REPO" --lane pl --node approve --status "done" --result pass >/dev/null 2>&1
dc session autoclose on --repo "$DC_REPO" --lane pl >/dev/null 2>&1
dc session autoclose on >/dev/null 2>&1
dc engine tick --repo "$DC_REPO" --no-gh >/dev/null 2>&1
dc engine tick --repo "$DC_REPO" --no-gh >/dev/null 2>&1
check "a report-only lane with no PR is done" "done" "$(yq -r .state "$DC_DIR/pl.yaml" 2>/dev/null || echo closed)"
check "auto-close on: its file stays open" "open" "$(dcopen pl)"
check "the user is asked to close it" "Close lane pl?" "$(yq -r '[.questions[] | select(.kind == "close" and .answer == null) | .text] | join(" | ")' "$DC_DIR/pl.yaml" 2>/dev/null)"
dc session autoclose off >/dev/null 2>&1

echo "== directclose: a close question answered yes is acted on by the engine (done-close) =="
dcdone qy
dc engine tick --repo "$DC_REPO" --no-gh >/dev/null 2>&1
qid="$(yq -r '[.questions[] | select(.kind == "close" and .answer == null)][0].id' "$DC_DIR/qy.yaml")"
dc lane answer --repo "$DC_REPO" --lane qy --id "$qid" --text "Close, remove the -api copies" >/dev/null 2>&1
dc engine tick --repo "$DC_REPO" --no-gh >/dev/null 2>&1
check "the answered close question closes the lane" "moved" "$(dcopen qy)"
check "the words after the yes are kept for the orchestrator" "the close answer also says: Close, remove the -api copies" "$(yq -r ".notes[].text" "$DC_DIR/closed/qy.yaml")"
check "the permission names the question" "the user said yes (question $qid)" "$(yq -r .close_permission.text "$DC_DIR/closed/qy.yaml")"
dcdone qn
dc engine tick --repo "$DC_REPO" --no-gh >/dev/null 2>&1
qid="$(yq -r '[.questions[] | select(.kind == "close" and .answer == null)][0].id' "$DC_DIR/qn.yaml")"
dc lane answer --repo "$DC_REPO" --lane qn --id "$qid" --text "keep it for now" >/dev/null 2>&1
dc engine tick --repo "$DC_REPO" --no-gh >/dev/null 2>&1
check "an answer that is no yes closes nothing" "open" "$(dcopen qn)"
# a yes whose close stops: the reason is noted, the first question stays, no new question, no retry
dcdone qs
dc lane own --repo "$DC_REPO" --lane qs --kind tab --intent --workspace w1 >/dev/null
dc engine tick --repo "$DC_REPO" --no-gh >/dev/null 2>&1
qid="$(yq -r '[.questions[] | select(.kind == "close" and .answer == null)][0].id' "$DC_DIR/qs.yaml")"
dc lane answer --repo "$DC_REPO" --lane qs --id "$qid" --text "yes" >/dev/null 2>&1
dc engine tick --repo "$DC_REPO" --no-gh >/dev/null 2>&1
dc engine tick --repo "$DC_REPO" --no-gh >/dev/null 2>&1
out="$(dc engine tick --repo "$DC_REPO" --no-gh 2>&1)"
check "the stopped close stays open" "open" "$(dcopen qs)"
check "one close question on the lane, the answered one; none raised again" "1|0" \
    "$(yq -r '[.questions[] | select(.kind == "close")] | "\(length)|\([.[] | select(.answer == null)] | length)"' "$DC_DIR/qs.yaml")"
check "the reason is noted once" "1|the close you said yes to (question $qid) stopped: creation not confirmed: tab" \
    "$(yq -r '[.notes[] | select(.text | test("^the close you said yes to"))] | "\(length)|\(.[0].text)"' "$DC_DIR/qs.yaml")"
check "a later tick waits for the user" "WAIT qs the close you said yes to (question $qid) stopped" "$out"

echo "== directclose: an auto-close that stops asks the user once, with the reason (done-close) =="
dc lane new --repo "$DC_REPO" --lane ac --pattern adopt --idea x >/dev/null 2>&1
dc lane own --repo "$DC_REPO" --lane ac --kind tab --intent --workspace w1 >/dev/null
dc session autoclose on --repo "$DC_REPO" --lane ac >/dev/null 2>&1
dc lane node --repo "$DC_REPO" --lane ac --node work --status "done" --result pass --ref "$DC_TMP/report.md" >/dev/null 2>&1
dc engine tick --repo "$DC_REPO" --no-gh >/dev/null 2>&1
dc engine tick --repo "$DC_REPO" --no-gh >/dev/null 2>&1
check "the lane stays done" "open" "$(dcopen ac)"
check "one close question with the reason" "1|Lane ac is done (auto-close on), but its close stopped: creation not confirmed: tab" \
    "$(yq -r '[.questions[] | select(.kind == "close" and .answer == null)] | "\(length)|\(.[0].text)"' "$DC_DIR/ac.yaml")"
# answered (not yes): the answer stands, no new close question on later ticks (questions #1, #2, #3)
qid="$(yq -r '[.questions[] | select(.kind == "close" and .answer == null)][0].id' "$DC_DIR/ac.yaml")"
dc lane answer --repo "$DC_REPO" --lane ac --id "$qid" --text "keep it for now" >/dev/null 2>&1
dc engine tick --repo "$DC_REPO" --no-gh >/dev/null 2>&1
out="$(dc engine tick --repo "$DC_REPO" --no-gh 2>&1)"
check "an answered close question is not raised again" "1|0" \
    "$(yq -r '[.questions[] | select(.kind == "close")] | "\(length)|\([.[] | select(.answer == null)] | length)"' "$DC_DIR/ac.yaml")"
check "the tick waits for the user" "WAIT ac its close question is answered" "$out"
dc session autoclose off --repo "$DC_REPO" --lane ac >/dev/null 2>&1

rm -rf "$DC_TMP"
unset -f dc dcopen dcdone dcclose
