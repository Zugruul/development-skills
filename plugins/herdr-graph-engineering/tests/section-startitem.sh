#!/usr/bin/env bash
# section-startitem.sh -- sourced by run-tests.sh; do not run standalone.
# Review round 1 of the panel UX PR 1: [start] keeps the identity of its item (session and
# repository) in every read and write; its stale check reads the current lane file read-only
# (lane.sh item), never view.json; one quiet-question rule for the engine and the panel
# (questions[].waits); a live agent ask is its own reason (asks[] in view.json).
# shellcheck disable=SC2016  # backticks and $ in the expected texts are text
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

SI_TMP="$(mktemp -d)"
SI_A="$SI_TMP/a" SI_B="$SI_TMP/b"
for r in "$SI_A" "$SI_B"; do git init -q -b main "$r" && git -C "$r" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init; done
si() { local s="$1"; shift; (cd "$SI_A" && env -u HERDR_PANE_ID -u HERDR_TAB_ID -u HERDR_WORKSPACE_ID -u HERDR_GRAPH_IN_TICK XDG_CONFIG_HOME="$SI_TMP/config" PATH="$FIX/stub-herdr:$PATH" GRAPH_GH=/nonexistent HERDR_STUB_DIR="$SI_TMP" HERDR_ENV=1 HERDR_GRAPH_NO_SIGNAL=1 NO_COLOR=1 bash "$PLUGIN/scripts/$s.sh" "$@"); }
# a write whose tick is held back: view.json stays as the last tick wrote it
si_quiet() { local s="$1"; shift; (cd "$SI_A" && env -u HERDR_PANE_ID XDG_CONFIG_HOME="$SI_TMP/config" PATH="$FIX/stub-herdr:$PATH" GRAPH_GH=/nonexistent HERDR_STUB_DIR="$SI_TMP" HERDR_ENV=1 HERDR_GRAPH_NO_SIGNAL=1 HERDR_GRAPH_IN_TICK=1 NO_COLOR=1 bash "$PLUGIN/scripts/$s.sh" "$@"); }
SI_DA="$SI_A/.git/herdr-graph"
siv() { jq -c --arg l "$2" ".[] | select(.lane == \$l) | $3" "$1/.git/herdr-graph/view.json"; }
printf '{}' >"$SI_TMP/state.json"

echo "== start item: lane.sh item reads the current lane file, read-only =="
si lane new --repo "$SI_A" --lane dn --pattern solo --idea x --gate true --branch feat/dn >/dev/null
yq -i '.state = "done"' "$SI_DA/dn.yaml"
si lane new --repo "$SI_A" --lane it --pattern solo --idea x --gate true --branch feat/it >/dev/null
si lane ask --person access --repo "$SI_A" --lane it --node impl --kind human --title "Port?" --text "Which port?" >/dev/null
si lane ask --person access --repo "$SI_A" --lane it --kind human --title "Env?" --text "Staging or production?" >/dev/null
si engine tick --repo "$SI_A" --lane it --no-gh >/dev/null 2>&1
si_quiet lane answer --repo "$SI_A" --lane it --id 1 --text 8080 >/dev/null
check "view.json is stale: it still lists question 1" "1" "$(siv "$SI_A" it '[.questions[] | select(.id == 1)] | length')"
before="$(cksum <"$SI_DA/it.yaml")" view_before="$(cksum <"$SI_DA/view.json")"
check "lane.sh item: an answered question is stale" "STALE: question 1 of it is answered" "$(si lane item --repo "$SI_A" --lane it --id 1)"
check "an open one is open" "OPEN: question 2 of it" "$(si lane item --repo "$SI_A" --lane it --id 2)"
check "a missing one is stale" "STALE: question 9 of it is gone" "$(si lane item --repo "$SI_A" --lane it --id 9)"
check "lane-needs: an open question is a reason" "OPEN: it waits for the user (question 2)" "$(si lane item --repo "$SI_A" --lane it)"
check "the lane file is not written" "$before" "$(cksum <"$SI_DA/it.yaml")"
check "and no tick ran (view.json unchanged)" "$view_before" "$(cksum <"$SI_DA/view.json")"
si_quiet lane withdraw --repo "$SI_A" --lane it --id 2 --reason "stale: test" >/dev/null
check "lane-needs with no recorded reason and no live ask in view.json is stale" "STALE: it has no open question, no blocked node and no live ask" "$(si lane item --repo "$SI_A" --lane it)"

echo "== start item: a live ask is checked on the lane file and view.json only, with no tick (review round 4) =="
# a tick marker: a tick rewrites view.json and drops the field; the normal orchestrator environment
# (no HERDR_GRAPH_PANEL, no HERDR_GRAPH_IN_TICK) runs these checks
jq '(.[] | select(.lane == "it")) |= (.asks = [{node: "impl", agent: "claude-impl", text: "Which port?", gen: "g1"}] | .tick_marker = "untouched")' \
    "$SI_DA/view.json" >"$SI_TMP/view.json" && mv "$SI_TMP/view.json" "$SI_DA/view.json"
before="$(cksum <"$SI_DA/it.yaml")" view_before="$(cksum <"$SI_DA/view.json")"
check "the same generation still asks" "OPEN: impl (claude-impl) of it asks (ask g1)" "$(si lane item --repo "$SI_A" --lane it --node impl --agent claude-impl --gen g1)"
check "another generation: the agent asks something else now" "STALE: impl (claude-impl) of it asks something else now (ask g1)" "$(si lane item --repo "$SI_A" --lane it --node impl --agent claude-impl --gen g0)"
check "an agent with no ask" "STALE: impl (claude-x) of it asks nothing now" "$(si lane item --repo "$SI_A" --lane it --node impl --agent claude-x --gen g1)"
check "lane-needs: a live ask in view.json is a reason" "OPEN: it waits for the user (live ask: impl (claude-impl))" "$(si lane item --repo "$SI_A" --lane it)"
check "a live ask of a DONE lane is stale (the lane file first)" "STALE: lane dn is DONE" "$(si lane item --repo "$SI_A" --lane dn --node impl --agent claude-impl --gen g1 2>&1)"
check "--node needs --agent" "1" "$(si lane item --repo "$SI_A" --lane it --node impl >/dev/null 2>&1 || echo 1)"
check "no tick ran: the marker stays (view.json unchanged)" "$view_before" "$(cksum <"$SI_DA/view.json")"
check "and the lane file is not written" "$before" "$(cksum <"$SI_DA/it.yaml")"
check "the item check names no drift.sh, status.sh or engine.sh" "none" "$(sed -n '/^item)/,/^list)/p' "$PLUGIN/scripts/lane.sh" | grep -qE '(drift|status|engine)\.sh' || echo none)"
si lane new --repo "$SI_A" --lane bl --pattern solo --idea x --gate true --branch feat/bl >/dev/null
si_quiet lane node --repo "$SI_A" --lane bl --node impl --status blocked >/dev/null
check "lane-needs: a blocked node is a reason" "OPEN: bl waits for the user (blocked: impl)" "$(si lane item --repo "$SI_A" --lane bl)"
check "a lane that is gone is stale" "STALE: lane nope is gone" "$(si lane item --repo "$SI_A" --lane nope)"
check "a DONE lane is stale" "STALE: lane dn is DONE" "$(si lane item --repo "$SI_A" --lane dn --id 1)"

jq '(.[] | select(.lane == "it")) |= (.asks = [] | .manual = true)' "$SI_DA/view.json" >"$SI_TMP/view.json" && mv "$SI_TMP/view.json" "$SI_DA/view.json"
check "lane-needs: an event that nobody handled is a reason" "OPEN: it has an event that nobody handled" "$(si lane item --repo "$SI_A" --lane it)"

echo "== start item: the same lane name in another repository =="
si lane new --repo "$SI_B" --lane it --pattern solo --idea x --gate true --branch feat/it >/dev/null
si lane ask --person access --repo "$SI_B" --lane it --kind human --text "Other repo?" >/dev/null
check "each repository answers for its own lane" "OPEN: question 1 of it" "$(si lane item --repo "$SI_B" --lane it --id 1)"
check "and the first one stays stale" "STALE: question 1 of it is answered" "$(si lane item --repo "$SI_A" --lane it --id 1)"

echo "== start item: the reference carries the identity into every read and write =="
SI_REF="$(cat "$PLUGIN/references/start-item.md")"
check "the stale check uses lane.sh item with --repo" 'lane.sh item --repo <root> --lane <lane>' "$SI_REF"
check "a lane card's hand-over is checked with its repository" 'lane.sh show --repo <root> --lane <lane>' "$SI_REF"
check "an approved merge goes through merge.sh run" 'merge.sh run --repo <root> --lane <lane>' "$SI_REF"
check "a live ask is checked by its node, agent and generation" 'lane.sh item --repo <root> --lane <lane> --node <node> --agent <agent> --gen <gen>' "$SI_REF"
check "no drift.sh in the stale checks (it can run a tick)" "none" "$(sed -n '/^## 1\./,/^## 2\./p' <<<"$SI_REF" | grep -q 'drift\.sh' || echo none)"
check "not the cached view" "" "$(grep -o 'status.sh --cached' <<<"$SI_REF")"
check "session reads name the session" 'session.sh show --session <session> --json' "$SI_REF"
check "session deletes name the session" 'session.sh del --session <session> --list needs --id <id>' "$SI_REF"
check "lane answers name the repository" 'lane.sh answer --repo <root> --lane <lane> --id <id>' "$SI_REF"
check "lane withdraws name the repository" 'lane.sh withdraw --repo <root> --lane <lane> --id <id>' "$SI_REF"
check "no session command without --session" "" "$(grep -oE 'session\.sh (show|del) --(list|json)' <<<"$SI_REF")"
check "no lane command without --repo" "" "$(grep -oE 'lane\.sh (answer|withdraw|item|note|show) --lane' <<<"$SI_REF")"

echo "== start item: one quiet-question rule (questions[].waits) =="
n=0
for k in advice close merged-early cleanup; do
    n=$((n + 1))
    si lane new --repo "$SI_A" --lane "q$n" --pattern solo --idea x --gate true --branch "feat/q$n" >/dev/null
    si_quiet lane ask --person access --repo "$SI_A" --lane "q$n" --kind "$k" --text "A $k question" >/dev/null 2>&1 ||
        yq -i ".questions = [{\"id\": 1, \"kind\": \"$k\", \"text\": \"A $k question\", \"answer\": null}]" "$SI_DA/q$n.yaml"
    si engine tick --repo "$SI_A" --lane "q$n" --no-gh >/dev/null 2>&1
    check "a $k question waits for nobody" "false" "$(siv "$SI_A" "q$n" '.questions[0].waits')"
    check "a lane with only a $k question is not in NEEDS YOU" "1" "$([ "$(siv "$SI_A" "q$n" .section)" != '"needs"' ] && echo 1)"
done
si lane new --repo "$SI_A" --lane legacy --pattern solo --idea x --gate true --branch feat/legacy >/dev/null
yq -i '.questions = [{"id": 1, "text": "Cleanup the worktree?", "answer": null}]' "$SI_DA/legacy.yaml"
si engine tick --repo "$SI_A" --lane legacy --no-gh >/dev/null 2>&1
check "a legacy cleanup question (no kind) waits for nobody" "false" "$(siv "$SI_A" legacy '.questions[0].waits')"
check "and is not NEEDS YOU" "1" "$([ "$(siv "$SI_A" legacy .section)" != '"needs"' ] && echo 1)"
si lane new --repo "$SI_A" --lane mix --pattern solo --idea x --gate true --branch feat/mix >/dev/null
si_quiet lane ask --person access --repo "$SI_A" --lane mix --kind advice --text "Advice" >/dev/null 2>&1 ||
    yq -i '.questions = [{"id": 1, "kind": "advice", "text": "Advice", "answer": null}]' "$SI_DA/mix.yaml"
si lane ask --person access --repo "$SI_A" --lane mix --kind human --text "A real question?" >/dev/null
si engine tick --repo "$SI_A" --lane mix --no-gh >/dev/null 2>&1
check "a note and a real question: the note is withdrawn, the real one waits" "[true]" "$(siv "$SI_A" mix '[.questions[].waits]')"
check "and the lane is in NEEDS YOU" '"needs"' "$(siv "$SI_A" mix .section)"
si lane new --repo "$SI_A" --lane mixb --pattern solo --idea x --gate true --branch feat/mixb >/dev/null
yq -i '.questions = [{"id": 1, "kind": "advice", "text": "Advice", "answer": null}]' "$SI_DA/mixb.yaml"
si_quiet lane node --repo "$SI_A" --lane mixb --node impl --status blocked >/dev/null
si engine tick --repo "$SI_A" --lane mixb --no-gh >/dev/null 2>&1
check "a quiet question and a blocked node: NEEDS YOU for the node" '"needs"' "$(siv "$SI_A" mixb .section)"
