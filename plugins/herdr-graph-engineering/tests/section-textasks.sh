#!/usr/bin/env bash
# section-textasks.sh -- sourced by run-tests.sh; do not run standalone.
# An agent that settles with an ask in plain text (a line `NEED <WHAT>: ...`, `ASK: ...`, or a
# last line that is a question) instead of a question dialog or a RESULT line still needs the
# user: its ask is read from its last turn only (screen) or its final message (Stop hook), and
# its lane shows NEEDS YOU with the asked text, whoever owns the lane. An echoed brief, an old
# turn and a suggestion in the input box are no ask.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

T_TMP="$(mktemp -d)"
T_REPO="$T_TMP/repo"
git init -q -b main "$T_REPO" && git -C "$T_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
ts() { local s="$1"; shift; (cd "$T_TMP" && PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$T_TMP" HERDR_ENV=1 HERDR_GRAPH_NO_SIGNAL=1 NO_COLOR=1 bash "$PLUGIN/scripts/$s.sh" "$@"); }
tparse() { bash -c '. "$1/scripts/src/result.sh"; screen_claim work "$2" | jq -r "[.kind, .result, .ref] | join(\"|\")"' _ "$PLUGIN" "$1"; }
task() { bash -c '. "$1/scripts/src/result.sh"; screen_claim work "$2" | jq -r ".ask // \"\""' _ "$PLUGIN" "$1"; }
tmsg() { bash -c '. "$1/scripts/src/result.sh"; message_claim work "$2" | jq -r "[.kind, .result, .ref] | join(\"|\")"' _ "$PLUGIN" "$1"; }
T_BOX='
✻ Cooked for 3m 2s

────────────────────────
❯
────────────────────────
  ⏵⏵ bypass permissions on (shift+tab to cycle)'

# shellcheck disable=SC2016  # backticks in the screens are text
{
echo "== text asks: the screen's last turn =="
check "a NEED line ends the turn: a question with its text" "question|question|NEED CALL: Call the vendor and confirm the rate." "$(tparse "❯ Make the change.

⏺ I could not confirm the rate in the docs.

  NEED CALL: Call the vendor and confirm the rate.
$T_BOX")"
check "an ASK line counts too" "question|question|ASK: Which region, us-east or eu-west?" "$(tparse "⏺ Two regions are set up.

ASK: Which region, us-east or eu-west?
$T_BOX")"
check "the lines under the marker belong to the ask" "NEED TOKEN: A token with repo scope, so I can push." "$(tparse "⏺ Push was refused.

NEED TOKEN: A token with repo scope,
so I can push.
$T_BOX")"
check "a last line that is a question is an ask" "question|question|Both work. Should I keep the old API or remove it?" "$(tparse "⏺ Both work. Should I keep the old API or remove it?
$T_BOX")"
check "codex: a question at the end of the turn" "question|question|Fixed the build. Should I also bump the lockfile?" "$(tparse '› Fix the build.

• Fixed the build. Should I also bump the lockfile?

› Explain this codebase')"
check "a question in the middle of the turn is no ask" "none||" "$(tparse "⏺ Should I use UTC? The code already does, so I kept it.

All tests pass.
$T_BOX")"
check "an echoed brief with no answer under it is no ask" "none||" "$(tparse "❯ When you need a decision, write NEED DECISION: the ask, and wait.
  Is that clear?
$T_BOX")"
check "an old turn's question, answered, is no ask" "none||" "$(tparse "⏺ Should I use UTC?

❯ Use UTC.

⏺ Done, the clock is UTC now.
$T_BOX")"
check "an old turn's NEED line, answered, is no ask" "none||" "$(tparse "⏺ NEED TOKEN: a token please.

❯ Here it is.

⏺ Pushed.
$T_BOX")"
check "a suggestion in the input box is no ask" "none||" "$(tparse '⏺ Done.
────────────────────────
❯ Should I commit these changes?
────────────────────────')"
check "a quoted marker is no ask" "none||" "$(tparse '⏺ I will end an ask with a `NEED <WHAT>: the ask` line.
'"$T_BOX")"
check "a template marker is no ask" "none||" "$(tparse '⏺ The brief says: NEED <WHAT>: the ask
'"$T_BOX")"
check "tool output ending in a question mark is no ask" "none||" "$(tparse '⏺ Bash(grep -n foo)
  ⎿  what is foo?
'"$T_BOX")"
check "tool output over several lines ending in a question mark is no ask" "none||" "$(tparse '❯ run it

⏺ Bash(grep -rn foo src)
  ⎿  src/a.ts:1: first
     src/b.ts:2: what is foo?
'"$T_BOX")"
check "a marker inside tool output is no ask" "none||" "$(tparse '❯ run it

⏺ Bash(cat notes.txt)
  ⎿  line one
     NEED CALL: Call the vendor.
'"$T_BOX")"
check "codex: tool output is no ask" "none||" "$(tparse '› run it

• Ran cat notes.txt
  └ line one
    Is this right?

› Explain this codebase')"
check "a question before a tool call that ends the turn is no ask" "none||" "$(tparse '❯ run it

⏺ Should I run it? I will.

⏺ Bash(make test)
  ⎿  ok
'"$T_BOX")"
check "a NEED line settled later in the turn is no ask" "none||" "$(tparse '❯ push it

⏺ NEED TOKEN: a token with repo scope.

⏺ Found GH_TOKEN in the env after all. Pushed abc1234.
'"$T_BOX")"
check "a question after a settled NEED line is still an ask" "question|question|Found a token. Should I push now?" "$(tparse '❯ push it

⏺ NEED TOKEN: a token with repo scope.

⏺ Found a token. Should I push now?
'"$T_BOX")"
check "a RESULT line in the last turn wins" "result|pass|abc1234" "$(tparse "⏺ Should I have split it? No matter.

NODE work RESULT: pass abc1234
$T_BOX")"
check "a RESULT question keeps its ref" "result|question|/tmp/q.md" "$(tparse "⏺ NEED DECISION: keep or drop the flag?

NODE work RESULT: question /tmp/q.md
$T_BOX")"
check "and carries the asked text" "NEED DECISION: keep or drop the flag?" "$(task "⏺ NEED DECISION: keep or drop the flag?

NODE work RESULT: question /tmp/q.md
$T_BOX")"
check "an ask in a newer turn beats an old pass" "question|question|Should I also update the docs?" "$(tparse "⏺ NODE work RESULT: pass abc1234

❯ Thanks.

⏺ Should I also update the docs?
$T_BOX")"

echo "== text asks: the Stop hook's final message =="
check "a NEED line in the final message" "question|question|NEED CALL: Call the vendor." "$(tmsg 'I could not confirm the rate.

NEED CALL: Call the vendor.')"
check "a final question" "question|question|Done. Want me to also update the docs?" "$(tmsg 'Done. Want me to also update the docs?')"
check "a RESULT line still wins" "result|pass|abc1234" "$(tmsg 'Done.

NODE work RESULT: pass abc1234')"
check "a NEED line settled later in the message is none" "none||" "$(tmsg 'NEED TOKEN: token please

Actually found one; pushed abc.')"
check "plain text is none" "none||" "$(tmsg 'Done.
Next I will run the linter.')"
}

echo "== text asks: NEEDS YOU with the asked text =="
printf '%s' '{"agents": {"a": {"name": "claude-t", "pane_id": "w1:p2", "agent": "claude", "agent_status": "working"}, "o": {"name": "graph", "pane_id": "w1:p1", "agent": "claude", "agent_status": "idle"}}}' >"$T_TMP/state.json"
ts session set --key pane --value w1:p1 >/dev/null
ts session set --key orchestrator --value graph >/dev/null
ts lane new --repo "$T_REPO" --lane t --pattern investigate --idea x --owner graph >/dev/null
ts lane node --repo "$T_REPO" --lane t --node investigate --status running --agent claude-t >/dev/null
T_DIR="$(git -C "$T_REPO" rev-parse --path-format=absolute --git-common-dir)/herdr-graph"
tstate() { jq -cn --arg s "$1" --arg t "${2:-}" '{agents: {a: {name: "claude-t", pane_id: "w1:p2", agent: "claude", agent_status: $s, state_change_seq: 4, screen: $t}}}' >"$T_TMP/state.json"; }
tjson() { ts status --json --repo "$T_REPO" | jq -r ".[] | select(.lane == \"t\") | $1"; }

# the Stop hook sees the final message
printf '%s' '{"hook_event_name":"Stop","last_assistant_message":"I could not confirm the rate.\n\nNEED CALL: Call the vendor and confirm the rate.","background_tasks":[]}' |
    HERDR_PANE_ID=w1:p2 ts hook stop >/dev/null
check "the stop hook keeps the ask as a question claim" "question NEED CALL: Call the vendor and confirm the rate. stop-hook" \
    "$(jq -r '"\(.kind) \(.ref) \(.source)"' "$T_DIR/claims/t/investigate.json" 2>/dev/null)"
tstate "done"
check "the lane needs the user" "needs" "$(tjson .section)"
check "with the asked text" "investigate (claude-t) asks: NEED CALL: Call the vendor and confirm the rate." "$(tjson .question)"
check "status.sh shows it under NEEDS YOU" "NEEDS YOU (1)" "$(ts status --text --repo "$T_REPO")"
check "drift.sh says to record it" "question: claude-t asks: NEED CALL: Call the vendor" "$(ts drift --repo "$T_REPO")"
printf '%s' '{"hook_event_name":"UserPromptSubmit","prompt":"The rate is 3%."}' | HERDR_PANE_ID=w1:p2 ts hook prompt >/dev/null
tstate working
check "a new turn ends the ask" "working" "$(tjson .section)"

# no hook: the screen is read
rm -f "$T_DIR/claims/t/investigate.json" "$T_DIR/live.json"
tstate idle "⏺ I checked both.

⏺ Both work. Should I keep the old API or remove it?
$T_BOX"
ts drift --repo "$T_REPO" >/dev/null
check "a screen ask that names no reason: the orchestrator answers it" "working" "$(tjson .section)"
check "with the asked text" "asks: Both work. Should I keep the old API or remove it?" "$(tjson .question)"
check "view.json lists the live ask as its own reason (asks[])" "investigate|claude-t" "$(tjson '.asks[0] | "\(.node)|\(.agent)"')"
ts lane ask --person access --repo "$T_REPO" --lane t --kind human --title "Recorded" --text "A recorded question?" >/dev/null
check "a recorded question beside it keeps the live ask in asks[]" "1" "$(tjson '.asks | length')"
check "with its text" "Both work. Should I keep the old API or remove it?" "$(tjson '.asks[0].text')"
# review round 4: a generation per ask (its text, the agent's run and its Herdr state seq), stable across reads
t_gen="$(tjson '.asks[0].gen')"
check "the live ask carries a generation" "1" "$([ -n "$t_gen" ] && [ "$t_gen" != null ] && echo 1)"
ts drift --repo "$T_REPO" >/dev/null
check "a second read keeps the same generation" "$t_gen" "$(tjson '.asks[0].gen')"
# the card's [dismiss]: that ask leaves the view and stays gone; nothing else changes; another gen of the agent shows
ta_dismiss() { ts ui-asks dismiss-live --repo "$(tjson .root)" --lane t --node investigate --agent claude-t --gen "$1"; }
ta_dismiss a0 >/dev/null
check_eq "dismissing another generation hides nothing" "1" "$(tjson '.asks | length')"
check "dismiss-live says so" "DISMISSED t investigate live ask" "$(ta_dismiss "$t_gen")"
check_eq "a dismissed live ask leaves asks[] and attention; the recorded question stays" "0|0|needs|A recorded question?" \
    "$(tjson '"\(.asks | length)|\([.attention[] | select(test("asks:"))] | length)|\(.section)|\(.question)"')"
ts lane withdraw --repo "$T_REPO" --lane t --id 1 --reason "test" >/dev/null
ts drift --repo "$T_REPO" >/dev/null
check_eq "it stays gone after the next reads, and its node still runs" "working||running" "$(tjson '"\(.section)|\(.question)|\(.nodes[0].status)"')"
jq -c '.agents.a.state_change_seq = 5' "$T_TMP/state.json" >"$T_TMP/state.new" && mv "$T_TMP/state.new" "$T_TMP/state.json"
ts drift --repo "$T_REPO" >/dev/null
check_eq "the agent's next ask shows again" "working|1" "$(tjson '"\(.section)|\(.asks | length)"')"

# a lane another orchestrator owns shows it too
yq -i '.owner = "other-orch"' "$T_DIR/t.yaml"
check "another orchestrator's lane shows it too" "WORKING (1)" "$(ts status --text --repo "$T_REPO")"
check "with the asked text" "asks: Both work. Should I keep the old API or remove it?" "$(ts status --text --repo "$T_REPO")"

# a RESULT question line shows the NEED line above it, not only its report path
rm -f "$T_DIR/live.json"
tstate idle "⏺ I checked both.

⏺ NEED DECISION: keep or drop the old flag?

NODE investigate RESULT: question /tmp/q.md
$T_BOX"
check "drift.sh shows the asked text" "claude-t asks: NEED DECISION: keep or drop the old flag?" "$(ts drift --repo "$T_REPO")"
check "and status.sh too" "asks: NEED DECISION: keep or drop the old flag?" "$(ts status --text --repo "$T_REPO")"

# shellcheck disable=SC2016  # backticks in the expected text are text
{
echo "== text asks: the briefs ask for a marker, the orchestrator records relayed asks =="
for r in "$PLUGIN"/roles/*.md; do
    check "role ${r##*/}: asks with a NEED line" 'starts `NEED <WHAT>:`' "$(awk '/^## Ask/{f=1; next} /^## /{f=0} f' "$r")"
done
check "the review brief asks with a NEED line" 'starts `NEED <WHAT>:`' "$(cat "$PLUGIN/references/review-brief.md")"
check "the orchestrator records a relayed ask" 'session.sh add --list needs --person REASON --text "<lane>/<node> (<agent>) asks: <the ask>"' "$(cat "$PLUGIN/skills/orchestrate/SKILL.md")"
}

rm -rf "$T_TMP"
unset -f ts tparse task tmsg tstate tjson
