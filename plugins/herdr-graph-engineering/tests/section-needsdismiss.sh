#!/usr/bin/env bash
# section-needsdismiss.sh -- sourced by run-tests.sh; do not run standalone.
# Every NEEDS YOU entry has a short title and can be dismissed. An orchestrator entry takes
# --title (session.sh add --list needs); a lane question takes --title (lane.sh ask). An entry
# written without one gets a title from the first words of its text. lane.sh withdraw --id N
# --reason R closes one open question of any kind without an answer of the user's: never a yes.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

ND_TMP="$(mktemp -d)"
ND_REPO="$ND_TMP/repo"
git init -q -b main "$ND_REPO" && git -C "$ND_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
ND_DIR="$ND_REPO/.git/herdr-graph"
nd() { local s="$1"; shift; (cd "$ND_REPO" && env -u HERDR_PANE_ID -u HERDR_TAB_ID -u HERDR_WORKSPACE_ID -u HERDR_GRAPH_IN_TICK XDG_CONFIG_HOME="$ND_TMP/config" PATH="$FIX/stub-herdr:$PATH" GRAPH_GH=/nonexistent HERDR_STUB_DIR="$ND_TMP" NO_COLOR=1 bash "$PLUGIN/scripts/$s.sh" "$@"); }
ndl() { yq -r "$2" "$ND_DIR/$1.yaml"; }
ndv() { jq -c --arg l "$1" ".[] | select(.lane == \$l) | $2" "$ND_DIR/view.json"; }
printf '{}' >"$ND_TMP/state.json"

echo "== needs dismiss: an orchestrator entry has a title =="
nd session add --list needs --person access --title "Reload the plugins" --text "PR 671 and 674 merged. Run the reload so the new version runs." >/dev/null
check "the title is stored" "Reload the plugins" "$(nd session show --json | jq -r '.needs[-1].title')"
check "the text stays whole" "PR 671 and 674 merged. Run the reload so the new version runs." "$(nd session show --json | jq -r '.needs[-1].text')"
nd session add --list needs --person access --title $'two\nlines' --text x >/dev/null 2>&1
check_rc "a title with a newline is refused" 2 $?
nd session add --list notes --title x --text y >/dev/null 2>&1
check_rc "--title is only for the needs list" 2 $?
nd session add --list needs --person access --text "no title given here" >/dev/null
check "an entry without --title stores none" "null" "$(nd session show --json | jq -r '.needs[-1].title')"

echo "== needs dismiss: a lane question has a title, and view.json carries it =="
nd lane new --repo "$ND_REPO" --lane q --pattern solo --idea x --gate true --branch feat/q >/dev/null
nd lane ask --person access --repo "$ND_REPO" --lane q --node impl --kind agent --title "Link the config repo?" --text "$(printf 'May I link the config repo, which holds secrets?\nDETAIL')" >/dev/null
check "the title is stored on the question" "Link the config repo?" "$(ndl q '.questions[0].title')"
nd lane ask --person access --repo "$ND_REPO" --lane q --kind human --text "$(printf 'Retry the capture with the same idempotency key or fail the order now\nmore')" >/dev/null
check "a question without --title stores none" "null" "$(ndl q '.questions[1].title')"
nd engine tick --repo "$ND_REPO" --lane q --no-gh >/dev/null 2>&1
check "view.json: the given title" '"Link the config repo?"' "$(ndv q '.questions[0].title')"
check "view.json: the whole text of the question" "DETAIL" "$(ndv q '.questions[0].text')"
check "view.json: a title from the first words of the first line" '"Retry the capture with the…"' "$(ndv q '.questions[1].title')"
check "a short text is its own title" '"Staging or production?"' "$(nd lane ask --person access --repo "$ND_REPO" --lane q --kind human --text 'Staging or production?' >/dev/null; nd engine tick --repo "$ND_REPO" --lane q --no-gh >/dev/null 2>&1; ndv q '.questions[2].title')"

echo "== needs dismiss: withdraw one question by id, with a reason =="
nd lane withdraw --repo "$ND_REPO" --lane q --id 1 >/dev/null 2>&1
check_rc "a withdraw by id needs --reason" 2 $?
nd lane withdraw --repo "$ND_REPO" --lane q --id 9 --reason "dismissed by the user in the panel" >/dev/null 2>&1
check_rc "a question that is not open: no such question" 6 $?
nd lane withdraw --repo "$ND_REPO" --lane q --id 1 --reason "dismissed by the user in the panel" >/dev/null
check "the question is withdrawn" "true" "$(ndl q '.questions[0].withdrawn')"
check "with the reason recorded" "dismissed by the user in the panel" "$(ndl q '.questions[0].withdrawn_reason')"
check "never answered as yes" "(withdrawn)" "$(ndl q '.questions[0].answer')"
check "the other questions stay open" "2" "$(ndl q "[.questions[] | select(.answer == null)] | length")"
check "the node it blocked is no longer blocked" "1" "$([ "$(ndl q '.nodes.impl.status')" != blocked ] && echo 1)"
check "the history says why" "dismissed by the user in the panel" "$(ndl q '.history | join("\n")')"
nd lane withdraw --repo "$ND_REPO" --lane q --id 2 --reason "dismissed by the user in the panel" >/dev/null
nd lane withdraw --repo "$ND_REPO" --lane q --id 3 --reason "dismissed by the user in the panel" >/dev/null
nd engine tick --repo "$ND_REPO" --lane q --no-gh >/dev/null 2>&1
check "with every question withdrawn the lane leaves NEEDS YOU" "1" "$([ "$(ndv q '.section')" != '"needs"' ] && echo 1)"
check "base_section equals the section of a lane not in NEEDS YOU" "$(ndv q '.section')" "$(ndv q '.base_section')"

echo "== needs dismiss: base_section, and lane.sh answer takes the lane out of NEEDS YOU =="
nd lane new --repo "$ND_REPO" --lane ans --pattern solo --idea x --gate true --branch feat/ans >/dev/null
nd lane ask --person access --repo "$ND_REPO" --lane ans --node impl --kind agent --title "Which port?" --text "Which port?" >/dev/null
nd engine tick --repo "$ND_REPO" --lane ans --no-gh >/dev/null 2>&1
check "a lane with an open question is in NEEDS YOU" '"needs"' "$(ndv ans '.section')"
check "its base_section is the section without needs (its state)" "$(ndl ans '.state // "working"' | jq -R .)" "$(ndv ans '.base_section')"
nd lane answer --repo "$ND_REPO" --lane ans --id 1 --text "8080" >/dev/null
check "lane.sh answer: view.json has no open question with that id" "0" "$(ndv ans '[.questions[]? | select(.id == 1)] | length')"
check "and the lane is not in NEEDS YOU" "1" "$([ "$(ndv ans '.section')" != '"needs"' ] && echo 1)"

echo "== needs dismiss: a lane with no question shows no question line (never \"? null\") =="
nd lane new --repo "$ND_REPO" --lane no-q --pattern solo --idea x --gate "npm test" >/dev/null
nd engine tick --repo "$ND_REPO" --lane no-q --no-gh >/dev/null 2>&1
check "view.json: the question of a lane without one is empty, not null" '""' "$(ndv no-q '.question')"
check_absent "status draws no null" "null" "$(nd status --text 2>/dev/null)"

[ -n "$ND_TMP" ] && [ -d "$ND_TMP" ] && rm -rf "$ND_TMP"
unset -f nd ndl ndv ndclick ndrow ndkeys ndmarked
