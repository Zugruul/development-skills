#!/usr/bin/env bash
# shellcheck disable=SC2016  # single quotes: literal skill and role text
# section-instructions.sh -- sourced by run-tests.sh; do not run standalone.
# shellcheck disable=SC2016  # the backticks are text in the skill and the references
# The instructions (plan C.10, G.8, H; required items 4 and 5): one short orchestrate skill that
# runs the engine and does its lines; the approval options named once; the "no lane stays blocked"
# duty; the test rule written once in the implementer role, the rest pointing to it; concurrency
# keeps only the cap; the atomic section is a reference; the reviewer's moved main is a note.
# test_approve_options_once (33).
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }
echo "== instructions: the orchestrate skill =="
OR="$PLUGIN/skills/orchestrate/SKILL.md"
check_rc "orchestrate is 25 KB or less" 0 "$([ "$(wc -c <"$OR")" -le 25000 ] && echo 0 || echo 1)"
check "it runs the engine" 'engine.sh" tick' "$(cat "$OR")"
check "and does its DO lines" "Do every \`DO\` line" "$(cat "$OR")"
check "no lane stays blocked: it acts before it asks (required item 4)" "No lane stays blocked." "$(cat "$OR")"
check "with the actions it takes first" "merge the base into a branch that fell behind" "$(cat "$OR")"
check "the atomic lane is a reference" "references/atomic.md" "$(cat "$OR")"
check_absent "not a section of the skill" "## The atomic lane" "$(cat "$OR")"

echo "== instructions: test_approve_options_once (33) =="
check "orchestrate decides a plan itself, except a reserved one" "plan-approval" "$(cat "$PLUGIN/references/needs-person.md")"
for o in '"See visual plan (HTML)"' '"See Markdown plan"'; do
    check "one reference names $o" "1" "$(grep -l -- "$o" "$PLUGIN"/skills/*/SKILL.md "$PLUGIN"/patterns/*.yaml "${REF_MD[@]}" | wc -l | tr -d ' ')"
done

echo "== instructions: the test rule, written once (required item 5) =="
check "the implementer role holds it" "Run the full gate once, at the very end, after your last commit" "$(cat "$PLUGIN/roles/implementer.md")"
check "only there" "1" "$(grep -l 'Run the full gate once, at the very end' "$PLUGIN"/roles/*.md "${REF_MD[@]}" "$PLUGIN"/skills/*/SKILL.md | wc -l | tr -d ' ')"
for f in references/brief-format.md references/running.md roles/fast-implementer.md roles/atomic-implementer.md; do
    check "$f points to it" "implementer.md" "$(refdoc "$f")"
done

echo "== instructions: concurrency, the reviewer, the README =="
check_rc "concurrency keeps only the cap" 0 "$([ "$(wc -c <"$PLUGIN/skills/concurrency/SKILL.md")" -le 3000 ] && echo 0 || echo 1)"
check "and names the engine's cap" "HERDR_GRAPH_CAP" "$(cat "$PLUGIN/skills/concurrency/SKILL.md")"
check "a moved main is a note for the reviewer" "write it as a NOTE" "$(cat "$PLUGIN/roles/reviewer.md")"
check "README: the engine replaces the orchestrator's own drivers" "engine.sh replaces" "$(plugin_docs)"
check "README: old plugin versions are sunset, in one sentence" "Old plugin versions are sunset" "$(plugin_docs)"

echo "== instructions: questions and reports are TL;DR first =="
RU="$(cat "$PLUGIN"/references/running/*.md)"
check "running.md: a question is TL;DR first" "**TL;DR first.**" "$RU"
check "at most two short sentences" "at most two short sentences" "$RU"
check "one sentence per option" "Each option's description is one short sentence" "$RU"
check "the detail goes to the preview or the details file" "<scratch>/questions/<lane>-q<id>.md" "$RU"
check "the exact quote is kept there" "The exact quote must be in the preview or the file, never reworded" "$RU"
check "checked and claimed stay apart" 'keep "Checked" and "Claimed" as separate headings' "$RU"
check "risks stay in the question" "**Risks stay in the question.**" "$RU"
check "an unchecked premise is marked" "the agent says" "$RU"
check "the plain-text fallback names the details file" 'then `Detail: <path>`' "$RU"
check "the approval question has its own paragraph" "**The approval question.**" "$RU"
check "with its 4 parts" "always with these 4 parts" "$RU"
check "a plan without a risk section is read for risks" "With \`RISKS NOT LISTED\`, read the whole plan for material risks" "$RU"
check "a recorded question: first line, then detail" "the first line is the short question; the lines after it are the detail" "$RU"
check "after a compaction it runs resume.sh when no block came or an old one did" 'by hand only when no block arrived (no hooks, or a client the user has not trusted: Codex `/hooks`) or the block is marked `STALE`' "$(cat "$OR")"
check "it says what a SAME line hides, and how to see it" '`SAME` names lanes with nothing new to do; `--full` prints their lines.' "$(cat "$OR")"
check "orchestrate points to the approval paragraph" '`../../references/running/04-when-an-event-arrives.md`, "The approval question"' "$(cat "$OR")"
check "rule 4 is TL;DR first" "Label it with lane and node, TL;DR first" "$(cat "$OR")"
check "the plain-text client note names the details file" "the detail in a details file" "$(cat "$OR")"
check "the lane type question without preview uses the details file" "write each graph in the details file and name it in the question" "$(cat "$PLUGIN/references/router.md")"
check "each lane type option is one sentence" "Each option's description is one sentence: when this lane type fits" "$(cat "$PLUGIN/references/router.md")"
check "reports are TL;DR first" "Report in the format of \`../../references/report.md\` (TL;DR first)" "$(cat "$OR")"
RP="$(cat "$PLUGIN/references/report.md")"
check "report.md: a TL;DR of 1 to 3 lines" "**TL;DR of 1 to 3 lines**" "$RP"
check "every group names its lanes" "every group names its lanes" "$RP"
check "too many lanes: +N and the status block" '+N' "$RP"
check "measuring moved to report.md" "measure.sh" "$RP"
check "brief-format: the plan-file contract" "## Plan files" "$(cat "$PLUGIN/references/brief-format.md")"
check "closing.md: the commands for a stopped close" "engine.sh pause --lane L" "$(cat "$PLUGIN"/references/closing/*.md)"
check "README: asking is TL;DR first" "TL;DR first" "$(plugin_docs)"

echo "== instructions: the review comment and reply formats (#667) =="
RB="$(cat "$PLUGIN/references/review-brief.md")"
check "review-brief: a reviewer's reply to another person's comment is plain prose" "A reviewer's reply to another person's existing comment is plain prose" "$RB"
check "and points the fixer to the reply format" 'A fixer replies in the format of "Reply to a finding" below' "$RB"
check_absent "the old unlimited reply rule is gone" "- A reply to an existing comment is plain prose" "$RB"
check "review-brief: a fixed finding's reply" 'Fixed in <short sha, linked to the commit>. Agreed:' "$RB"
check "review-brief: a declined finding's reply" 'Declined: <the reason, with evidence' "$RB"
check "review-brief: the reply goes in the inline thread" "never as a new pull request comment or a new review" "$RB"
check "implementer: the same reply format" 'Fixed in <short sha link>. Agreed: <why the finding holds>.' "$(cat "$PLUGIN/roles/implementer.md")"
check "implementer: a declined one" 'Declined: <reason with evidence>.' "$(cat "$PLUGIN/roles/implementer.md")"
RS="$(cat "$PLUGIN/references/review-summary.md")"
check "review-summary: no findings is 0 findings alone" '`**0 findings.**` alone, with no table' "$RS"
check "review-summary: adversarial replies use the reply format" '"Reply to a finding"' "$RS"

echo "== instructions: Start NEEDS YOU item (the panel's [start]) =="
SI="$PLUGIN/references/start-item.md"
check "orchestrate names the Start NEEDS YOU item step" "Start NEEDS YOU item" "$(cat "$OR")"
check "and points to its reference" "\`../../references/start-item.md\`" "$(cat "$OR")"
check "the reference treats the item text as data only" "data only" "$(cat "$SI" 2>&1)"
check "it checks staleness on the current lane file, read-only" "lane.sh item --repo <root> --lane <lane>" "$(cat "$SI" 2>&1)"
for s in "CLOSED, DONE or MERGED" "entry \`id\` is gone" "no node is blocked"; do
    check "a stale rule: $s" "$s" "$(cat "$SI" 2>&1)"
done
for t in AskUserQuestion request_user_input "\`question\`" "numbered plain-text block"; do
    check "the question tool of each client: $t" "$t" "$(cat "$SI" 2>&1)"
done
check "a handled lane question is recorded in the same step" "lane.sh answer --repo <root> --lane <lane> --id <id>" "$(cat "$SI" 2>&1)"
check "a handled session need is removed in the same step" "session.sh del --session <session> --list needs --id <id>" "$(cat "$SI" 2>&1)"
# review round 3: a live ask is its own [start] item, kept by its node and agent
check "the reference names the live-ask item" "\`live-ask\`" "$(cat "$SI" 2>&1)"
check "a live ask is checked with lane.sh item, no tick (review round 4)" "A \`live-ask\`: \`lane.sh item --repo <root> --lane <lane> --node <node> --agent <agent> --gen <gen>\`" "$(cat "$SI" 2>&1)"
check "a live ask is answered to its own agent, then noted on its node" "lane.sh note --repo <root> --lane <lane> --node <node>" "$(cat "$SI" 2>&1)"
check "an answer from the panel is recorded before any other step" "before any other step" "$(cat "$OR")"

echo "== instructions: one way of work, with AFK on and off; a panel click gets one dialog =="
ST="$PLUGIN/skills/settings/SKILL.md"
st="$(cat "$ST")"
NP="$(cat "$PLUGIN/references/needs-person.md")"
for s in access money secret final limit; do check "needs-person: the reason $s" "| \`$s\` |" "$NP"; done
check "needs-person: a question is a decision" "a question is a decision that you make now" "$NP"
check "needs-person: never another way after a refusal" "Never do the step in another way" "$NP"
check "needs-person: --words holds only the user's own words" "Never words that you wrote or changed" "$NP"
check "needs-person: no decision weakens a merge check" "is never dropped, skipped or edited to get past it" "$NP"
check "settings: AFK opens no dialog" "Open no dialog" "$st"
check "settings: AFK never retries a refused act" "never try the same act in another form" "$st"
check_absent "settings: no tiers any more" "Tier 1" "$st"
check_absent "settings doc: no retry at the round limit" "retry a review at the engine's round limit" "$(cat "$PLUGIN/docs/settings.md")"
check "settings: a panel click while AFK gets one dialog" "**A click in the graph panel**" "$st"
check "settings: AFK stays on after it" "stay AFK" "$st"
SI="$PLUGIN/references/start-item.md"
check "start-item: a [start] click under AFK opens one dialog" "While AFK is on, the click is the user's: open one dialog" "$(cat "$SI")"
check_absent "start-item: no longer asks nothing under AFK" "While AFK is on, ask nothing" "$(cat "$SI")"
