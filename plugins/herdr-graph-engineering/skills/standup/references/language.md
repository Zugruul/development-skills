# Standup language

The rules every standup text follows: item names, entries, In progress lines and the summary on top. The engine applies the mechanical ones (`su_plain`, `su_idea_name`, `su_name`, `su_brief` in `scripts/src/standup.sh`); agents and the orchestrator follow all of them when they write a title or an entry.

They come from the most used standup guides and skills: the Scrum Guide (the Daily Scrum inspects progress toward the goal), Slack's standup guide and ClickUp's async standup guide (short, one item a line, link the work, blockers as needs), Geekbot's notes on the three questions (name the task and its state), Anthropic's engineering standup skill (outcome over commit lists, ticket on each item, blocker with who can help), Asana's template ("No blockers" when there are none) and Range check-ins (say what needs attention).

## The rules

1. **A summary on top, always.** 1 to 3 plain sentences: what finished, what is still going, and each blocker, else "No blockers." Readers who stop after one line still know where things stand.
2. **Outcome first.** Name the change by what it does for someone ("Group the standup by repository and project"), not by the work done on it ("worked on standup grouping"). The Daily Scrum is about progress, not effort.
3. **One item, one line.** A short name (about 10 words, at most 100 characters), then one status line. The PR link carries the detail; the line does not explain it.
4. **Plain words, natural technical terms.** Keep the words engineers say: PR, commit, branch, merge, deploy, CI, test, lint, review. Do not translate them into longer phrases. Do not use the tool's own words (lane, node, gate, worktree, agent, orchestrator) in a standup.
5. **Done in the past or as a finished fact; going in the present.** "Merged the export fix", or a name with a check mark; "fixing the second half" on the In progress line.
6. **No internal notes.** No "User 2026-12-09:" prefix, no quoted chat text, no "(user ..., need 397)", "(after F36)", "(G2 now; ...)" or other notes meant for the person who runs the work, no finding or lint ids ("SC2319").
7. **No code tokens unless they are the subject.** No shell syntax (`$?`), no backticks, no paths. When a code thing is the subject, name it in words ("the exit status"); a button label is quoted ("address all").
8. **Blockers as needs.** Say what the work waits for and from whom ("waits for the security review"). A blocker is something outside your control; a local hiccup you can fix is no blocker.
9. **Link, do not retell.** Each item carries its PR link (and ticket id when there is one); history, commit lists and reasoning stay in the PR.
10. **No bookkeeping.** Action-item lists, investigations with no change, and lanes the orchestrator only opened or closed are no changes: they never show as items.

## Examples

| Raw | In the standup |
| --- | --- |
| `User 2026-12-10: 'reopen lane herdr-gui, it works one PR for everything.'` | `Herdr-gui: works one PR for everything` (better: a title in words) |
| `Finish the GUI front end, phase by phase (G2 now; later phases after the user's decisions)` | `Finish the GUI front end, phase by phase` |
| `fix(x): rewrite the tick check without $? after a condition (SC2319)` | `Rewrite the tick check without the exit status after a condition` |
| `[address all] in lower case, left of [collapse] on the NEEDS YOU header` | `"address all" in lower case, left of "collapse" on the NEEDS YOU header` |
| `action items of lane panel-standup-summary` | left out |
