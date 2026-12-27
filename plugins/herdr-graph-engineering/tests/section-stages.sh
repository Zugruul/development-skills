#!/usr/bin/env bash
# section-stages.sh -- sourced by run-tests.sh; do not run standalone.
# One check per transition between PLANNING, WORKING, REVIEWING and LANDABLE, and one per false
# alarm that must not reach NEEDS YOU (src/stage.sh, status.sh).
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

G_TMP="$(mktemp -d)"
G_REPO="$G_TMP/repo"
git init -q -b main "$G_REPO" && git -C "$G_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
G_DIR="$G_REPO/.git/herdr-graph"
sg() { local s="$1"; shift; (cd "$G_REPO" && env -u HERDR_PANE_ID -u HERDR_TAB_ID -u HERDR_WORKSPACE_ID PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$G_TMP" HERDR_ENV=1 NO_COLOR=1 bash "$PLUGIN/scripts/$s.sh" "$@"); }
gsec() { sg status --json --repo "$G_REPO" | jq -r --arg l "$1" '.[] | select(.lane == $l) | .section'; }
gj() { sg status --json --repo "$G_REPO" | jq -r --arg l "$1" ".[] | select(.lane == \$l) | $2"; }
gnew() { sg lane new --repo "$G_REPO" --lane "$1" --pattern "$2" --idea x --gate "${G_GATE:-true}" --input pr=https://github.com/o/r/pull/1 >/dev/null; }
gnode() { local l="$1" n="$2" s="$3"; shift 3; sg lane node --repo "$G_REPO" --lane "$l" --node "$n" --status "$s" "$@" >/dev/null; }
gagent() { # name state [screen]
    jq -cn --arg n "$1" --arg s "$2" --arg scr "${3:-}" '{agents: {($n): {name: $n, pane_id: "w1:\($n)", agent: "claude", agent_status: $s, state_change_seq: 1, screen: $scr}}}' >"$G_TMP/state.json"; }
echo '{}' >"$G_TMP/state.json"

echo "== stages: preview, plan to merge =="
gnew pv preview
check "a plan lane starts in PLANNING" "planning" "$(gsec pv)"
gnode pv plan "done" --result pass
check "the review of its own plan is PLANNING" "planning" "$(gsec pv)"
gnode pv review "done" --result changes
check "changes on the plan: still PLANNING" "planning" "$(gsec pv)"
gnode pv review "done" --result pass
check "the plan's approval waits for the user: the engine asks, NEEDS YOU" "needs" "$(gsec pv)"
gnode pv approve "done" --result pass
check "PLANNING to WORKING: the plan is approved" "working" "$(gsec pv)"

echo "== stages: pair, work, review, merge =="
# a gate with a command to run: a gate of "true" passes at once, so this one is still open
G_GATE="true && true" gnew pa pair
check "another lane starts in WORKING" "working" "$(gsec pa)"
gnode pa impl "done" --result pass
check "its gate before the review is WORKING" "working" "$(gsec pa)"
gnode pa tests "done" --result pass
check "WORKING to REVIEWING: the review round" "reviewing" "$(gsec pa)"
gnode pa review "done" --result changes
check "REVIEWING to WORKING: changes asked, no NEEDS YOU" "working" "$(gsec pa)"
sg lane retry --repo "$G_REPO" --lane pa --node review >/dev/null
check "a retried step is not NEEDS YOU" "working" "$(gsec pa)"
gnode pa impl "done" --result pass
gnode pa tests "done" --result pass
gnode pa review "done" --result pass
gnode pa review-post skipped
check "REVIEWING to LANDABLE: reviews clean" "landable" "$(gsec pa)"
gnew re pair
gnode re impl running
sg lane step --repo "$G_REPO" --lane re --node impl --name rebase --result pass >/dev/null
check "a rebase step is still WORKING" "working" "$(gsec re)"
gnew fa fast
gnode fa impl "done" --result pass
check "a pr node still to record is WORKING" "working" "$(gsec fa)"
gnew rv review
check "a review lane is REVIEWING" "reviewing" "$(gsec rv)"
gnode rv review "done" --result pass
check "and at its approval the engine asks: NEEDS YOU" "needs" "$(gsec rv)"
gnew rv2 review
gnew pl plan
check "the text has the sections" "PLANNING|WORKING|REVIEWING|LANDABLE" "$(sg status --text --repo "$G_REPO" | sed -n 's/^\([A-Z]*\) ([0-9]*)$/\1/p' | awk '{a[$0]=1} END {split("PLANNING WORKING REVIEWING LANDABLE", o, " "); for (i = 1; i <= 4; i++) if (a[o[i]]) printf "%s%s", (i > 1 ? "|" : ""), o[i]}')"

echo "== stages: NEEDS YOU only for the user's decisions =="
gnew q solo
gnode q impl running --agent claude-q
gagent claude-q working
sg lane ask --person access --repo "$G_REPO" --lane q --node impl --kind agent --text "claude-q asks: /tmp/q.md" >/dev/null
check "a recorded question: NEEDS YOU" "needs" "$(gsec q)"
sg lane answer --repo "$G_REPO" --lane q --text yes >/dev/null
check "answered: back to its stage" "working" "$(gsec q)"
gagent claude-q blocked
check "a dialog: NEEDS YOU" "needs" "$(gsec q)"
run="$(yq -r '.nodes.impl.run' "$G_DIR/q.yaml")"
gagent claude-q idle
sg lane node --repo "$G_REPO" --lane q --node impl --status running --output "$G_TMP/out" >/dev/null
printf '{"node":"impl","run":"%s","result":"question","ref":"/tmp/q.md","final":true}' "$run" >"$G_TMP/out.result.json"
touch -t 200001010000 "$G_TMP/out.result.json"
sg drift --repo "$G_REPO" --quiet
check "an answered question is not raised again" "working" "$(gsec q)"
rm "$G_TMP/out.result.json"
gagent claude-q idle 'I stopped.'
sg drift --repo "$G_REPO" --quiet
check "a stopped agent is attention only" "working" "$(gsec q)"
gagent claude-q idle $'⏺ Waiting.\n────────\n❯ \n────────\n  ⏵⏵ auto mode · 1 shell'
sg drift --repo "$G_REPO" --quiet
check "an idle agent with background jobs is not stopped" "0" "$(gj q '.attention | length')"
gagent claude-q idle 'NODE impl RESULT: changes /tmp/review.md'
sg drift --repo "$G_REPO" --quiet
check "a changes verdict is read, not 'stopped'" "impl finished: changes /tmp/review.md" "$(gj q '.attention | join(" ")')"
check "and is no NEEDS YOU" "working" "$(gsec q)"
echo '{}' >"$G_TMP/state.json"
check "a gone agent is no NEEDS YOU" "working" "$(gsec q)"

rm -rf "$G_TMP"
unset -f sg gsec gj gnew gnode gagent
