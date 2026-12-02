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
si lane new --repo "$SI_A" --lane it --pattern solo --idea x --gate true --branch feat/it >/dev/null
si lane ask --repo "$SI_A" --lane it --node impl --kind human --title "Port?" --text "Which port?" >/dev/null
si lane ask --repo "$SI_A" --lane it --kind human --title "Env?" --text "Staging or production?" >/dev/null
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
check "lane-needs with no recorded reason says where to look for a live ask" "NO RECORDED REASON: it has no open question and no blocked node; drift.sh --repo $SI_A shows a live ask" "$(si lane item --repo "$SI_A" --lane it)"
si lane new --repo "$SI_A" --lane bl --pattern solo --idea x --gate true --branch feat/bl >/dev/null
si_quiet lane node --repo "$SI_A" --lane bl --node impl --status blocked >/dev/null
check "lane-needs: a blocked node is a reason" "OPEN: it waits for the user (blocked: impl)" "$(si lane item --repo "$SI_A" --lane bl)"
check "a lane that is gone is stale" "STALE: lane nope is gone" "$(si lane item --repo "$SI_A" --lane nope)"
si lane new --repo "$SI_A" --lane dn --pattern solo --idea x --gate true --branch feat/dn >/dev/null
yq -i '.state = "done"' "$SI_DA/dn.yaml"
check "a DONE lane is stale" "STALE: lane dn is DONE" "$(si lane item --repo "$SI_A" --lane dn --id 1)"

echo "== start item: the same lane name in another repository =="
si lane new --repo "$SI_B" --lane it --pattern solo --idea x --gate true --branch feat/it >/dev/null
si lane ask --repo "$SI_B" --lane it --kind human --text "Other repo?" >/dev/null
check "each repository answers for its own lane" "OPEN: question 1 of it" "$(si lane item --repo "$SI_B" --lane it --id 1)"
check "and the first one stays stale" "STALE: question 1 of it is answered" "$(si lane item --repo "$SI_A" --lane it --id 1)"

echo "== start item: the reference carries the identity into every read and write =="
SI_REF="$(cat "$PLUGIN/references/start-item.md")"
check "the stale check uses lane.sh item with --repo" 'lane.sh item --repo <root> --lane <lane>' "$SI_REF"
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
    si_quiet lane ask --repo "$SI_A" --lane "q$n" --kind "$k" --text "A $k question" >/dev/null 2>&1 ||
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
si_quiet lane ask --repo "$SI_A" --lane mix --kind advice --text "Advice" >/dev/null 2>&1 ||
    yq -i '.questions = [{"id": 1, "kind": "advice", "text": "Advice", "answer": null}]' "$SI_DA/mix.yaml"
si lane ask --repo "$SI_A" --lane mix --kind human --text "A real question?" >/dev/null
si engine tick --repo "$SI_A" --lane mix --no-gh >/dev/null 2>&1
check "a quiet and a real question: only the real one waits" "[false,true]" "$(siv "$SI_A" mix '[.questions[].waits]')"
check "and the lane is in NEEDS YOU" '"needs"' "$(siv "$SI_A" mix .section)"
si lane new --repo "$SI_A" --lane mixb --pattern solo --idea x --gate true --branch feat/mixb >/dev/null
yq -i '.questions = [{"id": 1, "kind": "advice", "text": "Advice", "answer": null}]' "$SI_DA/mixb.yaml"
si_quiet lane node --repo "$SI_A" --lane mixb --node impl --status blocked >/dev/null
si engine tick --repo "$SI_A" --lane mixb --no-gh >/dev/null 2>&1
check "a quiet question and a blocked node: NEEDS YOU for the node" '"needs"' "$(siv "$SI_A" mixb .section)"
