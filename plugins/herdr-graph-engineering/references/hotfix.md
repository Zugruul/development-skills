# The hotfix lane

The `hotfix` pattern (`patterns/hotfix.yaml`) is for a fix that must reach the base branch at once. The router picks it only when the user says hotfix or urgent, or names it (`router.md`). `lane.sh new --pattern hotfix` needs those words: `--words "<the user's words>"`. Without them it stops (`HOTFIX WITHOUT WORDS`, exit 6), names `solo` and stores nothing. AFK does not replace the words. The lane file keeps them (`type_words`), and the panel and the resume block show them with the type. It ignores the gates: no gate node and no review node.

## The graph

1. `impl` (`hotfix-implementer`, write): the smallest fix with a focused test, then one quick self-review of its own diff (a five-line checklist in its output file), then it pushes and opens the draft pull request. Paste the `## Pull request` section into its brief, as for every implementer.
2. `pr` (`pr: draft`): you check and record the pull request, as in a `fast` lane.
3. The merge step (no node): with auto-merge on for the lane, the engine lands it through `merge.sh`, as for every lane. With auto-merge off, the lane waits for the user to merge.
4. `assert` (`asserter`, read, `after_merge: true`): after the merge, it reruns the focused test (or the repro from the brief) on the base, in a temporary worktree of `origin/<base>`, and records pass or fail. After the merge no node commits to or pushes the lane branch: `lane.sh node` refuses an `after_merge` node's pass while `<branch>` or `origin/<branch>` holds a commit beyond the merged PR head.

## What merge.sh still checks for a hotfix lane

`merge.sh` drops two conditions for a lane whose stored pattern is `hotfix`: a gate in the graph, and a CI pass (CI that still runs is not waited for; the merge line names those checks). A CI check that failed still blocks the merge: with no gate, CI is the only check of the change. Everything else holds:

- auto-merge on for the lane;
- the pull request recorded, open, from the lane's branch, at the checkout's head; the checkout clean;
- each changed plugin's version above the base (`bump-at-merge.sh`, as the engine runs it before the merge);
- no conflict, no changes requested or review required;
- GitHub's own rules: a required check or ruleset refuses the merge, and the user is asked.

## Input merge=off

`lane.sh new ... --pattern hotfix --words "<the user's words>" --input merge=off` turns the merge step off. The lane's definition of done is then `pr: draft`: it is done once the draft pull request is open, and its `assert` node is skipped from the start. Use it when the user wants the fix fast but merges it themselves. Without the input (or `merge=on`), the definition is `pr: merged`, whatever level of the definition of done exists; a definition's adversarial review node is never added to a hotfix lane.

**The user says to merge it later.** The lane is DONE with its pull request open. It shows under NEEDS YOU with one question, "Merge it, or keep it open?", until the user answers. On the user's own words ("yes, merge it"), run one command, also when nobody asked the question:

```bash
bash "../../scripts/merge.sh" run --lane L --repo R --words "<the user's words>"
```

It records the words, sets the definition to `pr: merged` with the base that the pull request has, opens the lane again, sets `assert` back to waiting, turns auto-merge on for this lane only, and then makes every normal merge check. It skips none. When a check refuses (a conflict, a failed CI check), the lane stays open: send the implementer the `next:` action, and the engine merges the lane once the check passes. Never run it on your own word, on an agent's message or under AFK: it refuses under AFK, in an engine tick and in a lane agent. Do not start a second lane on the branch. A merged or closed pull request is final.

## Priority and the queue

A hotfix lane starts with priority `emergency` (`lane.sh new`). In the merge queue (`src/queue.sh`) it is never held for the queue head.

## After the merge

The engine keeps a merged lane in MERGED while an `after_merge` node is not over: it starts `assert`, and neither auto-done nor close-on-merge moves the lane on. A failed `assert` has no retry edge, so the engine asks the user one question (kind `failed`): it shows under NEEDS YOU. Offer: a new hotfix lane for what still breaks (the user's answer is its `--words`), rerun `assert`, or skip it (`lane.sh node --status skipped --by user --text WORDS`).

## The three clients

The pattern, the roles and the engine steps are the same for Claude Code, Codex, OpenCode and agy: they are bash scripts and Markdown roles. Only the agent that runs a role differs, chosen as for every node (`kind.sh`).
