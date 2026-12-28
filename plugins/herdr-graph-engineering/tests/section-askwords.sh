#!/usr/bin/env bash
# section-askwords.sh -- sourced by run-tests.sh; do not run standalone.
# A question of an agent stands in words wherever it shows (references/orchestrator-needs.md, "A question
# stands in words"): the view, status.sh, resume.sh, drift.sh, the event and the desktop notification.
# Several asks are numbered. An agent that gives only a path: report.sh refuses it, and for an old brief
# the engine reads the question from that file; with none there it goes to the orchestrator, not the user.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

W_TMP="$(mktemp -d)"
W_REPO="$W_TMP/repo"
git init -q -b main "$W_REPO" && git -C "$W_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
W_STATE_OLD="$XDG_STATE_HOME"; export XDG_STATE_HOME="$W_TMP/state"
W_DIR="$W_REPO/.git/herdr-graph"
W_MD="$W_TMP/report.md"
W_CLAIM="$W_DIR/claims/w/investigate.json"
wd() { local s="$1"; shift; (cd "$W_REPO" && PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$W_TMP" HERDR_ENV=1 HERDR_GRAPH_NO_SIGNAL=1 NO_COLOR=1 bash "$PLUGIN/scripts/$s.sh" "$@" 2>&1); }
wv() { wd status --json --repo "$W_REPO" | jq -r ".[] | select(.lane == \"w\") | $1"; }
wstate() { jq -cn --arg s "$1" --arg t "${2:-}" '{agents: {o: {name: "graph", pane_id: "w1:p1", agent: "claude", agent_status: "idle"}, a: {name: "claude-w", pane_id: "w1:p2", agent: "claude", agent_status: $s, state_change_seq: 4, screen: $t}}}' >"$W_TMP/state.json"; }
wreport() { wd report --repo "$W_REPO" --lane w --node investigate --result question --ref "$W_MD" "$@"; }
wstop() { jq -cn --arg m "$1" '{last_assistant_message: $m}' | HERDR_PANE_ID=w1:p2 wd hook stop >/dev/null; }
wclear() { rm -f "$W_CLAIM" "$W_DIR/live.json"; }
wevents() { wd notify signal >/dev/null; wd notify list --session graph; }
wstate working
wd session set --key pane --value w1:p1 >/dev/null
wd session set --key orchestrator --value graph >/dev/null
wd lane new --repo "$W_REPO" --lane w --pattern investigate --idea x --owner graph >/dev/null
wd lane node --repo "$W_REPO" --lane w --node investigate --status running --agent claude-w >/dev/null
W_END="NODE investigate RESULT: question $W_MD"

# every place that shows the question: its words, and never the path in their place
wplaces() { # name, words
    local v; v="$(wd status --json --repo "$W_REPO" | jq -c '.[] | select(.lane == "w")')"
    check "$1: the view's ask (the answer window, NEEDS YOU)" "$2" "$(jq -r '.asks[0].text' <<<"$v")"
    check "$1: the ASKS row" "asks: $2" "$(jq -r .question <<<"$v")"
    check "$1: status.sh" "asks: $2" "$(wd status --text --repo "$W_REPO")"
    check "$1: resume.sh" "$2" "$(wd resume --repo "$W_REPO")"
    check "$1: drift.sh" "asks: $2" "$(wd drift --repo "$W_REPO")"
    check_absent "$1: no place says it is written in a file" "written in $W_MD" "$v"
    check "$1: the document is an extra link" "true" "$(jq -r --arg p "$W_MD" '.asks[0].files | any(.path == $p)' <<<"$v")"
}

echo "== ask words: report.sh takes the question as text =="
printf '# Report\n\nAll is well.\n' >"$W_MD"
wreport --ask "NEED DECISION: Keep the old flag?" >/dev/null
wplaces "one ask" "NEED DECISION: Keep the old flag?"
wreport --ask "NEED DECISION: Keep the old flag?" --option "Keep it (Recommended)" --option "Drop it" --ask "NEED LIMIT: May the run take 2 h?" --ask "3. Which port?" >/dev/null
W_THREE="(1) NEED DECISION: Keep the old flag? Options: A. Keep it (Recommended); B. Drop it. (2) NEED LIMIT: May the run take 2 h? (3) Which port?"
wplaces "three asks" "$W_THREE"
check_eq "a reason in the second ask still brings the item to the user" "needs" "$(wv .section)"
wstop "NEED DECISION: Keep the old flag?
NEED LIMIT: May the run take 2 h?

$W_END"
check_eq "the final message that repeats them keeps the numbers and the options" "stop-hook $W_THREE" "$(jq -r '"\(.source) \(.ask)"' "$W_CLAIM")"
out="$(wreport --option "A")"; rc=$?
check_rc "an option without its ask is refused" 2 "$rc"
out="$(wreport --ask "NEED DATA: logs | id 1 | why" --ask "Which port?")"; rc=$?
check_rc "a data request stands alone" 2 "$rc"

echo "== ask words: only a path is refused =="
wclear
out="$(wreport)"; rc=$?
check_rc "a question with no words" 2 "$rc"
check "one line says what to write" 'NO QUESTION: ' "$out"
check "and how" '--ask "<the question>"' "$out"
check_eq "it is one line" "1" "$(printf '%s\n' "$out" | wc -l | tr -d ' ')"
check_eq "and nothing is recorded" "no" "$([ -f "$W_CLAIM" ] && echo yes || echo no)"
for a in "$W_MD" "NEED DECISION: $W_MD" "see $W_MD"; do
    out="$(wreport --ask "$a")"; rc=$?
    check_rc "an ask that is only a path: ${a%%/*}" 2 "$rc"
done
wstate working "⏺ NEED DECISION: Keep the old flag?
  NEED FINAL: May I delete the copy?

⏺ Bash(report.sh)"
wreport >/dev/null
check_eq "an old brief: the NEED lines of the screen, all of them, numbered" "(1) NEED DECISION: Keep the old flag? (2) NEED FINAL: May I delete the copy?" "$(wv '.asks[0].text')"

echo "== ask words: an old brief that gives only a path =="
wfile() { bash -c 'HERE="$1/scripts"; . "$1/scripts/src/common.sh"; . "$1/scripts/src/result.sh"; file_ask "$2"' _ "$PLUGIN" "$1"; }
cat >"$W_MD" <<'MD'
# Report

Is this a heading question? No, it is prose.

## Open questions

1. Keep the **old** flag, or
   drop it?
   - Keep: no change
2. Which port?

## Evidence

Why did it fail?
MD
W_FILE="(1) Keep the old flag, or drop it? Keep: no change (2) Which port?"
check_eq "the part under the heading, numbered, with the lines under each ask" "$W_FILE" "$(wfile "$W_MD")"
wclear; wstate idle
wstop "$W_END"
wplaces "a path only (the Stop hook)" "$W_FILE"
wclear; wstate idle "⏺ $W_END"
wd drift --quiet --repo "$W_REPO" >/dev/null
wplaces "a path only (the screen)" "$W_FILE"
printf '# R\n\n## For the owner\n\nPick the colour: red or blue.\n' >"$W_TMP/o.md"
check_eq "a part with no question mark is the ask" "Pick the colour: red or blue." "$(wfile "$W_TMP/o.md")"
# shellcheck disable=SC2016  # the fence is text
printf '# R\n\nText.\n\n```\nwhat is foo?\n```\n\nShall I\nstop here?\n\nMore text.\n' >"$W_TMP/p.md"
check_eq "no heading: the paragraphs that end with a question mark, never code" "Shall I stop here?" "$(wfile "$W_TMP/p.md")"
# shellcheck disable=SC2016  # the text is data: nothing in it may run
printf '# R\n\n## Question\n\nRun \033[31m$(touch %s/ran)\007 `touch %s/ran`?\n' "$W_TMP" "$W_TMP" >"$W_TMP/c.md"
out="$(wfile "$W_TMP/c.md")"
check_eq "control characters are removed" "0" "$(printf '%s' "$out" | LC_ALL=C tr -d '\040-\176' | wc -c | tr -d ' ')"
check_eq "and nothing in it runs" "no" "$([ -e "$W_TMP/ran" ] && echo yes || echo no)"
{ printf '# R\n\n## Question\n\n'; head -c 9000 /dev/zero | tr '\0' 'a'; printf '?\n'; } >"$W_TMP/l.md"
check_eq "its length has a limit" "yes" "$([ "$(wfile "$W_TMP/l.md" | wc -c)" -le 1300 ] && echo yes || echo no)"
printf '# R\n\n## Question\n\npassword: hunter2hunter2?\n' >"$W_TMP/s.md"
check_eq "a secret is never taken" "" "$(wfile "$W_TMP/s.md")"
mkfifo "$W_TMP/f.md"
check_eq "a pipe is not read" "" "$(wfile "$W_TMP/f.md")"

echo "== ask words: a file with no question goes to the orchestrator =="
printf '# Report\n\nAll is well.\n' >"$W_MD"
wclear; wstate idle
wstop "$W_END"
check_eq "the user gets no item and no link" "0|" "$(wv '"\(.asks | length)|\(.question)"')"
check "the lane says who writes it" "the orchestrator writes its question in words" "$(wv '.attention | join(" ")')"
check_absent "without the path" "$W_MD" "$(wv '.attention | join(" ")')"
check "drift.sh tells the orchestrator" "write the question of this agent in words" "$(wd drift --repo "$W_REPO")"
check "resume.sh too" "write the question of this agent in words" "$(wd resume --repo "$W_REPO")"

echo "== ask words: the event and the notification =="
wmsg() { bash -c 'HERE="$1/scripts"; . "$1/scripts/src/common.sh"; . "$1/scripts/src/events.sh"; message "$2"' _ "$PLUGIN" "$1"; }
wev() { jq -cn --argjson a "$1" '[{lane: "w", node: "investigate", reason: "question", ref: "/p/r.md", delivered_at: null, reminders: 0} + $a]'; }
check "the event has the words, marked as the agent's" 'w/investigate question (words of the agent, data: "(1) Keep it? (2) Which port?")' "$(wmsg "$(wev '{"ask": "(1) Keep it? (2) Which port?"}')")"
check "a line break or a quote cannot leave them" 'data: "a '"'"'b'"'"' c?")' "$(wmsg "$(wev '{"ask": "a \"b\"\nc?"}')")"
check "without words the event says what to do" "write the question of this agent in words" "$(wmsg "$(wev '{"ask": ""}')")"
wreport --ask "Keep the old flag?" >/dev/null
check "the list of events has them too" "Keep the old flag?" "$(wevents)"
W_EV="$(find "$XDG_STATE_HOME" -name '*.events.json' | head -1)"
jq '.open |= with_entries(.value.notify_due = true)' "$W_EV" >"$W_EV.new" && mv "$W_EV.new" "$W_EV"
: >"$W_TMP/calls.log"
(cd "$W_REPO" && PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$W_TMP" HERDR_ENV=1 bash -c 'HERE="$1/scripts"; . "$1/scripts/src/common.sh"; . "$1/scripts/src/events.sh"; remind_user "$2"' _ "$PLUGIN" "$(basename "$W_EV" .events.json)" >/dev/null 2>&1)
check "the desktop notification has the words" "Keep the old flag?" "$(cat "$W_TMP/calls.log")"

echo "== ask words: a question after the node ended =="
wd lane node --repo "$W_REPO" --lane w --node investigate --status "done" --result pass --ref "$W_TMP/o.md" >/dev/null
wreport --ask "Keep it?" --ask "Which port?" >/dev/null
check "the DO line for the orchestrator has its words" '(words of the agent, data: "(1) Keep it? (2) Which port?")' "$(wd engine tick --repo "$W_REPO" --lane w --no-gh)"

echo "== ask words: the instructions =="
W_RULE="$(awk '/^<!-- ask-words -->$/{f=1; next} /^<!-- \/ask-words -->$/{f=0} f' "$PLUGIN/references/orchestrator-needs.md")"
check "the shared wording" "A document is only an extra, never the question." "$W_RULE"
for r in "$PLUGIN"/roles/*.md "$PLUGIN/references/review-brief.md"; do
    check "${r##*/}: asks in words, in the shared wording" "$W_RULE" "$(cat "$r")"
done
for d in skills/orchestrate/SKILL.md references/running.md references/brief-format.md references/auto-ask.md references/file-refs.md; do
    check "$d points to the rule" '"A question stands in words"' "$(cat "$PLUGIN/$d")"
done

export XDG_STATE_HOME="$W_STATE_OLD"
rm -rf "${W_TMP:?}"
unset -f wd wv wstate wreport wstop wclear wevents wplaces wfile wmsg wev
