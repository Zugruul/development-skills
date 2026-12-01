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
nd session add --list needs --title "Reload the plugins" --text "PR 671 and 674 merged. Run the reload so the new version runs." >/dev/null
check "the title is stored" "Reload the plugins" "$(nd session show --json | jq -r '.needs[-1].title')"
check "the text stays whole" "PR 671 and 674 merged. Run the reload so the new version runs." "$(nd session show --json | jq -r '.needs[-1].text')"
nd session add --list needs --title $'two\nlines' --text x >/dev/null 2>&1
check_rc "a title with a newline is refused" 2 $?
nd session add --list notes --title x --text y >/dev/null 2>&1
check_rc "--title is only for the needs list" 2 $?
nd session add --list needs --text "no title given here" >/dev/null
check "an entry without --title stores none" "null" "$(nd session show --json | jq -r '.needs[-1].title')"

echo "== needs dismiss: a lane question has a title, and view.json carries it =="
nd lane new --repo "$ND_REPO" --lane q --pattern solo --idea x --gate true --branch feat/q >/dev/null
nd lane ask --repo "$ND_REPO" --lane q --node impl --kind agent --title "Link the config repo?" --text "$(printf 'May I link the config repo, which holds secrets?\nDETAIL')" >/dev/null
check "the title is stored on the question" "Link the config repo?" "$(ndl q '.questions[0].title')"
nd lane ask --repo "$ND_REPO" --lane q --kind human --text "$(printf 'Retry the capture with the same idempotency key or fail the order now\nmore')" >/dev/null
check "a question without --title stores none" "null" "$(ndl q '.questions[1].title')"
nd engine tick --repo "$ND_REPO" --lane q --no-gh >/dev/null 2>&1
check "view.json: the given title" '"Link the config repo?"' "$(ndv q '.questions[0].title')"
check "view.json: the whole text of the question" "DETAIL" "$(ndv q '.questions[0].text')"
check "view.json: a title from the first words of the first line" '"Retry the capture with the…"' "$(ndv q '.questions[1].title')"
check "a short text is its own title" '"Staging or production?"' "$(nd lane ask --repo "$ND_REPO" --lane q --kind human --text 'Staging or production?' >/dev/null; nd engine tick --repo "$ND_REPO" --lane q --no-gh >/dev/null 2>&1; ndv q '.questions[2].title')"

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

echo "== needs dismiss: the bash panel draws a title line with [x] at its right end =="
ndclick() { printf '\033[<0;%s;%sM\033[<0;%s;%sm' "$1" "$2" "$1" "$2"; }
ndrow() { grep -nF -- "$1" <<<"$2" | head -1 | cut -d: -f1; }
nd lane new --repo "$ND_REPO" --lane p --pattern solo --idea x --gate true --branch feat/p >/dev/null
nd lane ask --repo "$ND_REPO" --lane p --node impl --kind agent --title "Pick a port?" --text "$(printf 'Which port does the dev server use, 3000 or 8080?\nDETAIL')" >/dev/null
nd engine tick --repo "$ND_REPO" --lane p --no-gh >/dev/null 2>&1
for w in 60 120; do
    pf="$(nd panel --frame --width "$w")"
    for t in "● Reload the plugins" "? Pick a port?"; do
        line="$(grep -F -- "$t" <<<"$pf" | head -1)"
        check "at $w columns \"$t\" ends with [x]" "[x]" "${line: -3}"
        check "at $w columns the [x] of \"$t\" ends one column short of the right edge" "$((w - 1))" "${#line}"
    done
done
pf="$(nd panel --frame --width 60)"
check "the detail stays below the orchestrator title" "PR 671 and 674 merged." "$(sed -n "$(($(ndrow '● Reload the plugins' "$pf") + 1))p" <<<"$pf")"
check "an old entry without a title: its first words are the title" "● no title given here" "$pf"
check "the lane question's text stays below its title" "Which port does the dev server use" "$pf"
check_absent "the orchestrator entry no longer has [done]" "[done]" "$pf"
check_absent "nor the old name" "● orchestrator" "$pf"
narrow="$(nd panel --frame --width 30)"
line="$(grep -F -- "● Reload" <<<"$narrow" | head -1)"
check "a narrow pane cuts the title, never the [x]" "[x]" "${line: -3}"

echo "== needs dismiss: a click on [x] dismisses the entry at once =="
row="$(ndrow '● Reload the plugins' "$pf")"
out="$(ndclick 57 "$row" | nd panel --frame --width 60 --feed)"
check_absent "no [confirm] step" "[confirm]" "$out"
check_absent "the orchestrator entry is gone from the panel" "Reload the plugins" "$out"
check "and from the session (session.sh del)" "0" "$(nd session show --json | jq '[.needs[] | select(.title == "Reload the plugins")] | length')"
row="$(ndrow '? Pick a port?' "$pf")"
# the rows above it moved: draw again, then click its [x]
pf="$(nd panel --frame --width 60)"
row="$(ndrow '? Pick a port?' "$pf")"
ndclick 58 "$row" | nd panel --frame --width 60 --feed >/dev/null
for _ in $(seq 1 50); do [ "$(ndl p '.questions[0].withdrawn')" = true ] && break; sleep 0.2; done
check "the lane question is withdrawn (lane.sh withdraw)" "true" "$(ndl p '.questions[0].withdrawn')"
check "with the panel's reason" "dismissed by the user in the panel" "$(ndl p '.questions[0].withdrawn_reason')"
check "never answered as yes" "(withdrawn)" "$(ndl p '.questions[0].answer')"
row="$(ndrow '● no title given here' "$(nd panel --frame --width 60)")"
out="$(ndclick 30 "$row" | nd panel --frame --width 60 --feed)"
check "a click on the title text dismisses nothing" "● no title given here" "$out"

echo "== needs dismiss: the bash panel keys move into, through and out of NEEDS YOU =="
# only this block's entry: the ones the blocks above left go
for i in $(nd session show --json | jq -r '.needs[].id'); do nd session del --list needs --id "$i" >/dev/null; done
nd session add --list needs --title "Restart the chat" --text "Restart it so the hooks load." --prompt "/restart" >/dev/null
nd lane new --repo "$ND_REPO" --lane k --pattern solo --idea x --gate true --branch feat/k >/dev/null
nd lane ask --repo "$ND_REPO" --lane k --node impl --kind agent --title "Pick a host?" --text "Which host, a or b?" >/dev/null
nd lane new --repo "$ND_REPO" --lane zz-work --pattern solo --idea x --gate true --branch feat/zz >/dev/null
nd engine tick --repo "$ND_REPO" --no-gh >/dev/null 2>&1
DOWN=$'\033[B' UP=$'\033[A'
ndkeys() { local s="" i; for ((i = 0; i < $2; i++)); do s="$s$1"; done; printf '%s%s' "$s" "${3:-}" | nd panel --frame --width 60 --feed; }
ndmarked() { grep -F -- "$1" <<<"$2" | head -1 | grep -c '^[^ ]'; }
out="$(ndkeys "$DOWN" 1)"
check "with nothing selected, down selects the first NEEDS YOU item" "1" "$(ndmarked '● Restart the chat' "$out")"
out="$(ndkeys "$UP" 1)"
check_absent "with nothing selected, up selects the last item, not a NEEDS YOU one" "›● Restart the chat" "$out"
q=0 wl=0
for n in $(seq 1 14); do
    out="$(ndkeys "$DOWN" "$n")"
    [ "$q" -gt 0 ] || [ "$(ndmarked '? Pick a host?' "$out")" != 1 ] || q="$n"
    [ "$wl" -gt 0 ] || ! grep -qE '^.▾ zz-work +solo ◂' <<<"$out" || wl="$n"
done
check "down walks into the lane question of NEEDS YOU" "1" "$([ "$q" -gt 1 ] && echo 1)"
check "and on, out of NEEDS YOU, into the next section" "1" "$([ "$wl" -gt "$q" ] && echo 1)"
out="$(printf '%s' "$(for ((i = 0; i < wl; i++)); do printf '%s' "$DOWN"; done; for ((i = 0; i < wl + 3; i++)); do printf '%s' "$UP"; done)" | nd panel --frame --width 60 --feed)"
check "up walks back through NEEDS YOU to its first item" "1" "$(ndmarked '● Restart the chat' "$out")"

echo "== needs dismiss: Enter acts on the selected NEEDS YOU item =="
: >"$ND_TMP/calls.log"
ndkeys "$DOWN" "$q" $'\r' >/dev/null
check "Enter on a lane question opens its answer popup" "answer" "$(grep -F 'plugin pane open' "$ND_TMP/calls.log" | grep -o 'answer' | head -1)"
out="$(ndkeys "$DOWN" 1 $'\r')"
check "Enter on an orchestrator title types its first prompt (notify.sh prompt)" "1" "$(grep -qE 'typed|waiting' <<<"$out" && echo 1)"

echo "== needs dismiss: a lane with no question shows no question line (never \"? null\") =="
nd lane new --repo "$ND_REPO" --lane no-q --pattern solo --idea x --gate "npm test" >/dev/null
nd engine tick --repo "$ND_REPO" --lane no-q --no-gh >/dev/null 2>&1
check "view.json: the question of a lane without one is empty, not null" '""' "$(ndv no-q '.question')"
pf="$(nd panel --frame --width 60)"
check_absent "the bash panel draws no null" "null" "$pf"
check "the lane has no [answer]" "1" "$(grep -cE '^ ▾ no-q  solo *$' <<<"$pf")"
check_absent "status draws no null" "null" "$(nd status --text 2>/dev/null)"

[ -n "$ND_TMP" ] && [ -d "$ND_TMP" ] && rm -rf "$ND_TMP"
unset -f nd ndl ndv ndclick ndrow ndkeys ndmarked
