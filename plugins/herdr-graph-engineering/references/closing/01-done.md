## Done

**Only the engine records done.** `engine.sh tick` moves a lane to DONE when the lane's definition of done holds. That definition is the one rule: the `done` row of the `settings` skill's table (evaluated by `src/done.sh`). No command records done by hand. `engine.sh why --lane L` says in one line what still holds a lane, and who acts.

**Check the brief before done.** Do this when a lane's last node passed, before the engine can make it landable or done, and before any merge.

1. List each numbered ask: the lane's brief, its idea, and each ask added later (lane notes). A brief without numbers: number its asks yourself.
2. For each ask, find the evidence in `git log` and the diff, or in the report file. The agent's checklist and the pull request text are claims, not evidence.
3. An ask with no evidence is missing. Then do one of these:
   - Keep the lane open: `lane.sh done-extra --lane L --text "ask <n>: <what is missing>"`, and send it back to the implementer. Start the text with `ask <n>`: such an unmet criterion keeps the lane from landable and done, and `merge.sh` refuses to merge.
   - Record the leftovers as a follow-up lane: start it, or queue it (`lane.sh new ... --queued --after merged:<this lane>`). Name it and the missing asks in a `lane.sh note` and to the user, and have the implementer name them in the pull request body. Never drop an ask without telling the user.

A condition the user set for done ("done only after I check it live") goes into `lane.sh done-extra` **when they say it**. Do not start its text with `ask <n>` if it can only be met after the merge: at the merge it becomes a follow-up note, never a block of the merge. Add `--after-merge` to such a condition: then the merged lane stays open until it is met ("Work planned after the merge", below). Mark a criterion met (`lane.sh done-extra --met <n>`) only after you checked it. Never mark one met, or answer a question, to get a lane to done.

**You never open or edit a pull request**, except in an `atomic` lane (its pr nodes, running.md). The lane's implementer opens it and writes its title and body, because it has the context (`../../references/brief-format.md`, "The pull request section"). About to run `gh pr create`, or `gh pr edit` for a title or body? Stop: send the lane's implementer a follow-up instead. When its agent is gone or its tab is closed, start a new implementer in the lane (one writer at a time) and brief it with that section. When it ends with `question` because the push or `gh` failed, the lane waits: record the question with its exact reason and put it to the user (section 4). `merge.sh` merges only the lane's recorded pull request.

**Check the title and body.** They are claims. Compare them with `git -C <worktree> log <base>..HEAD` and the diff: they name only what the branch contains, list each missing ask under "Asked but not in this diff", and follow the repository's conventions. Send what is wrong back to the implementer.

What you do for each check of the pattern's done list; the engine does the rest:

- `{gate: <node>}`: nothing; the engine reads the gate's result.
- `draft-pr`: the lane's draft pull request, which its implementer opened. Check it as the **pr node** step says (section 3), and its title and body as above. Record it: `lane.sh set --key pr --value <its url>`. No pull request, or a branch head it does not have: send the implementer back.
- `report`: show the user the report file's answer in a few lines, with its path. The engine records a finished investigator's or planner's pass itself when its report file exists (`DID <lane> recorded <node> pass <report>`), and the report check moves the lane to DONE.
- `{human: <question>}`: decide it at once (a `DO <lane> decide` line); the user's own check of a thing they reserved is a `limit` (`needs-person.md`).
- `posted-review`: section "Reviews" below passed for every pull request of the lane.

At lane done, run `close-done.sh --lane L --repo R`: every agent and gate tab of the lane closes (except one still `working` or `blocked`: run it again when that agent settles; and one with a side pane whose program runs: ask the user, then `terminal.sh close --id N --yes`). Notify once: `herdr notification show "<lane> done" --body "<one line>"`.

You may commit and push the lane branch without asking, and the lane's implementer opens its draft pull request without asking. **Ask before** marking a pull request ready, posting to a pull request or issue, or anything outside the lane's checkout. **Never** merge unless auto-merge is on for that lane, and then only with `bash "../../scripts/merge.sh" run --lane L --repo R` (the `settings` skill (`auto-merge`); it also marks the draft ready). **Never** approve, force-push or delete a branch.

**Versions are set at merge time.** Lanes do not bump versions in their branches; say so in a brief when the repository asks for a bump. Right before a merge (yours, or when you tell the user it is ready), run `bash "../../scripts/bump-at-merge.sh" --repo <worktree>` (add `--base origin/<branch>` for a pull request that does not target the default branch), push, wait for CI, then merge; one pull request at a time (the `concurrency` skill). `merge.sh check` refuses a missing or stale version with this command and a push as its `next:` action; `merge.sh run` and `sweep` run it and push themselves.

