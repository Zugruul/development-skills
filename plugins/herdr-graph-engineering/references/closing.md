# Done, closing and adopting

<!-- Read by the orchestrator when the orchestrate skill (or a DO line) points here. Paths are relative to this file's skill: the scripts are in ../scripts/ seen from here, written ../../scripts/ as in the skills. -->

## Done

When `ready.sh` prints `ALL NODES DONE`, first check the brief (below), then run the lane's `done` checks from its lane file.

**Check the brief before done.** Do this before you record a lane done, merge its pull request or close it. With auto-merge on, do it before you run `merge.sh sweep` after the lane's last node result.

1. List each numbered ask: the lane's brief, its idea, and each ask added later (lane notes). A brief without numbers: number its asks yourself.
2. For each ask, find the evidence in `git log` and the diff, or in the report file. The agent's checklist and the pull request text are claims, not evidence.
3. An ask with no evidence is missing. Then do one of these:
   - Keep the lane open: `lane.sh done-extra --lane L --text "ask <n>: <what is missing>"`, and send it back to the implementer. Start the text with `ask <n>`: `merge.sh` refuses to merge while such a criterion is unmet.
   - Record the leftovers as a follow-up lane: start it, or queue it (`session.sh add --list queued`). Name it and the missing asks in a `lane.sh note` and to the user, and have the implementer name them in the pull request body. Never drop an ask without telling the user.

A condition the user set for done ("done only after I check it live") goes into `lane.sh done-extra` **when they say it**. Do not start its text with `ask <n>` if it can only be met after the merge. `lane.sh set --key status --value done` refuses (`NOT DONE`) while an extra criterion is unmet or a question of the user's is open. Mark a criterion met only after you checked it. Never mark one met, or answer a question, to get past the refusal.

**You never open or edit a pull request**, except in an `atomic` lane (its pr nodes, running.md). The lane's implementer opens it and writes its title and body, because it has the context (`../../references/brief-format.md`, "The pull request section"). About to run `gh pr create`, or `gh pr edit` for a title or body? Stop: send the lane's implementer a follow-up instead. When its agent is gone or its tab is closed, start a new implementer in the lane (one writer at a time) and brief it with that section. When it ends with `question` because the push or `gh` failed, the lane waits: record the question with its exact reason and put it to the user (section 4). `merge.sh` merges only the lane's recorded pull request.

**Check the title and body.** They are claims. Compare them with `git -C <worktree> log <base>..HEAD` and the diff: they name only what the branch contains, list each missing ask under "Asked but not in this diff", and follow the repository's conventions. Send what is wrong back to the implementer.

The checks:

- `{gate: <node>}`: that node's result is `pass`.
- `draft-pr`: the lane's draft pull request, which its implementer opened. Check it as the **pr node** step says (section 3), and its title and body as below. Record it: `lane.sh set --key pr --value <its url>`. Then `lane.sh set --key status --value done`. No pull request, or a branch head it does not have: send the implementer back. For this and each check below, `NOT DONE` is expected while a condition of the user's is unmet: the lane stays open on `NOT DONE`. If the condition can only be met after the merge, go on to the merge (auto-merge or the user). Check the condition, then mark it met or record the answer. Then run the command again (after a merge, `cleanup.sh check` also records the lane done).
- `report`: show the user the report file's answer in a few lines, with its path. Then `lane.sh set --key status --value done`.
- `{human: <question>}`: ask the user. While AFK and auto-merge are on for the lane, decide it at once instead, as the `settings` skill's `afk` section, "Human nodes while AFK and auto-merge are on" says.
- `posted-review`: section "Reviews" below passed for every pull request of the lane. Then `lane.sh set --key status --value done`.

Then, at lane done, run `close-done.sh --lane L --repo R`: every agent and gate tab of the lane closes (except one still `working` or `blocked`: run it again when that agent settles).

After recording a lane done, also run the check of "After a lane" below.
Notify once: `herdr notification show "<lane> done" --body "<one line>"`.

You may commit and push the lane branch without asking, and the lane's implementer opens its draft pull request without asking. **Ask before** marking a pull request ready, posting to a pull request or issue, or anything outside the lane's checkout. **Never** merge unless auto-merge is on for that lane, and then only with `bash "../../scripts/merge.sh" run --lane L --repo R` (the `settings` skill (`auto-merge`); it also marks the draft ready). **Never** approve, force-push or delete a branch.

**Versions are set at merge time.** Lanes do not bump versions in their branches; say so in a brief when the repository asks for a bump. Right before a merge (yours, or when you tell the user it is ready), run `bash "../../scripts/bump-at-merge.sh" --repo <worktree>` (add `--base origin/<branch>` for a pull request that does not target the default branch), push, wait for CI, then merge; one pull request at a time (the `concurrency` skill). `merge.sh run` and `sweep` refuse a missing or stale version, and their `next:` action is this command and a push.

## After a lane

**A merged, finished lane stays in MERGING** (a review lane in REVIEWING) while its agent lives. Ask the user whether to dispose of the agent; on their yes run `dispose.sh --lane L --repo R --yes`, or auto-done does it (the `settings` skill, `auto-done`). A gone agent gives no feedback: on a `FEEDBACK <lane>` line, collect it before you dispose of the agents. Until then auto-done prints `NOT DISPOSED: feedback due`, and `--yes` prints a `WARNING`. Disposed of, it **stays in DONE**, with its worktree. Nothing closes it by itself: it moves to CLOSED only on the user's yes to the cleanup below, or while auto-close is on (the `settings` skill, `auto-close`). Neither question puts it under NEEDS YOU. Record a node as running with `--agent` right after its agent starts: that records the agent's kind and session id. It is finished when its recorded pull request is merged and every node is `done` or `skipped` (a review lane: when its posts are done or there are none to make). `cleanup.sh check` then records its status `done`. Check the brief (section 5) before that. While an extra done criterion (`lane.sh done-extra`) is unmet, the check prints `HELD <lane> (...)` and the lane stays open, under WORKING: meet it, check it, then `lane.sh done-extra --met <n>`. An open question of the user's also keeps it from done. The cleanup question does not move a lane out of DONE. A merged pull request on the lane's branch that is not its recorded one prints `SIDE-MERGE <lane> (...)`: it is only a lane note, with nothing to ask. If it is the lane's own pull request, record it with `lane.sh set --key pr`.

Never leave noticing a merge to the user. The sweep runs the cleanup check and wakes you; also run `bash "../../scripts/cleanup.sh" check --repo R` before every report (section "Reports") and after recording a lane done. For each lane whose status is `done`, and each review lane that is finished while still open (Reviews, step 8), it prints:

- `CLEANUP <lane> (<why>)`: ready. Its pull request is `MERGED` (the recorded one; with none, its branch's when no other is open and it is newer than the lane), its checkout is clean and has no commit beyond the pull request's head. A review lane (pattern `review`, a review stack, or branch `look/pr-<n>`) is ready once it posted, the user decided not to post, or it was forwarded, with no merge; a report lane once nothing in it is unpushed. An adopted lane only ever has its record closed. The script has recorded a cleanup question and sent a Herdr notification. It never removes anything itself.
- `BLOCKED <lane> (<reason>)`: merged, but the checkout is dirty or has unpushed commits (or no checkout was found). It is never removed; the lane stays in DONE, asked once per kind of reason.
- `MERGED-EARLY <lane> (...)`: its pull request merged while the lane is unfinished. Its own question, never "cleanup": keep working, finish the lane, or dismiss the entry. Keep working: just record the answer. Dismiss: `lane.sh dismiss --lane L --reason pr-merged --ref <PR url> --text "<why>"`, and offer to record the right pull request (`lane.sh set --key pr`).
- `WITHDRAWN <lane> (...)`: its question no longer holds and was removed; nothing to ask.
- `FORWARD <lane> <pr url> <owner repo> <owner lane> <agent|-> <node|->` (from `engine.sh tick`, for a done review lane whose findings were neither forwarded nor declined; no close runs and no close question comes until one is recorded): ask to forward them first (Reviews, step 8).
- `PENDING`, `WAIT` (not merged yet), `DECLINED`: nothing to do.
- `HELD <lane> (<unmet criteria>)`: finished, but an extra done criterion is unmet. It stays open; do what the criterion needs, or ask the user.
- `FEEDBACK <lane> (...)`: the feedback loop is on and you have not written your feedback note for that lane. Collect it before you dispose of the agents and before `cleanup.sh run` (section "Feedback loop"); `run` refuses with `FEEDBACK DUE` until then.
- `LEFTOVER <folder> (holds: ...)`: printed by a removal (`run`, or `check` under auto-close). The worktree is removed, but git could not delete its record folder. Show the user the whole line, with its `rm -r` command, in your next report. Never run that command.
- `WORKSPACE NOT CLOSED <ws>: <error>`: printed by the same removal. Its Herdr workspace is still open, although the removal goes on to close the lane. Tell the user in your next report. A removal under AFK or auto-close names both in its decision record.

**Ask about cleanup one lane at a time.** For one lane, ask separate AskUserQuestion questions, one per topic, each with a `preview` from `bash "../../scripts/cleanup.sh" facts --lane L --repo R` (pull request, worktree, the branch that is kept, ignored files that would be deleted, safe build output, tabs). Then go to the next lane. Never one question for several lanes. Topics, only those that apply: forward the findings (a `FORWARD` line); the ignored files marked `LOST` (copy them somewhere first, or let them go); and remove it, with the options `Remove (recommended when all checks pass)`, `Not now`, `Keep this lane`, `This entry is wrong`.

The question being asked is not a yes. Only on the user's yes: record it, `lane.sh answer --lane L --id <id> --text "<their answer>"` and `lane.sh set --lane L --key cleanup --value confirmed`, then run `bash "../../scripts/cleanup.sh" run --lane L --repo R` **at once** (with the feedback loop on, collect first). It refuses without that recorded yes (`NOT CONFIRMED`), or when the pull request, head or checkout changed since the question (ask again); otherwise it checks again, closes the lane's tabs (`close-done.sh`), removes the worktree with `herdr worktree remove --workspace <id>` (never `--force`) and closes the lane. The branch is kept. If it refuses or fails, show the user its message; never retry with `--force`. A removed worktree takes its ignored files with it.

- **Not now**: leave the question open; do not ask again until its facts change.
- **Keep this lane**: `lane.sh answer ...` and `lane.sh set --lane L --key cleanup --value declined` (`cleanup.sh reopen --lane L` takes it back).
- **This entry is wrong**: `lane.sh dismiss --lane L --reason pr-merged --ref <PR url> --text "<why>"` (only that pull request; `--undo` takes it back). Never dismiss an entry on your own.

For a `BLOCKED` lane, relay the user's decision; the next check asks again only for a new kind of reason or a new head. Under AFK with worktree removal in its scope, the `settings` skill's `afk` section, `cleanup.sh run --afk` applies.

The graph panel's `[x]` on a DONE lane sends you "Clean up lane L": treat it as the user asking for this cleanup: run `cleanup.sh check --lane L --repo R` and still confirm before `cleanup.sh run`. `lane.sh clear --lane L` only moves a closed lane's file to `closed/cleared/` (the panel's `[x]` on a CLOSED lane, `[clear all reviews]` and `[clear all]`). `restore.sh --lane L --repo R` (the panel's `[restore]`) brings a closed lane back to DONE: its record with its last status, its worktree from the kept branch, and its agent, resumed from the recorded kind and session id. The restored lane is kept (`cleanup=declined`; `cleanup.sh reopen` takes that back). On `AGENT NOT RESTORED`, tell the user the reason it prints.

## Adopting an agent

Only when the user explicitly asks to take over or watch agents that run outside the graph (such as ones they started themselves). Never adopt an agent on your own, also under AFK, whatever `herdr agent list`, `drift.sh`, `resume.sh` or startup show. Adopt only the agents they name; for "all", show the list and get a yes. This is not the owner change of section 1, which takes over a lane that already exists. Take `name`, `agent_status` and `cwd` from `herdr agent list`; no name: `herdr agent rename <pane id> <name>`. A folder outside git cannot be adopted: say so. A lane name must also differ across repositories (the panel tracks lanes by name): one based on the agent name, cut to 24 characters, works. Adopting replaces sections 2 and 3: no new worktree, tab, agent or role brief.

**Still at work** (working, blocked, or idle with work left): `bash "../../scripts/adopt.sh" --agent <name> --idea "<what it is doing>" --access read|write --lane L`. It refuses an agent a lane already records and a second writer in a checkout, makes a one-node lane (node `work`), records no tab, and sends the agent the result protocol once if it is not blocked (`PROTOCOL NOT SENT`: later, `adopt.sh --protocol --lane L`). Its cleanup closes the record only.

**Already finished** (its whole assignment is done): use the `adopt` pattern, not `adopt.sh`, which sends the protocol to an idle or done agent. Check that no open lane records the agent (`status.sh --text`), check its evidence and send nothing. The repository `R` is the first entry of `git -C <cwd> worktree list --porcelain`. Then run together:

```bash
bash "../../scripts/lane.sh" new --repo R --lane L --pattern adopt --idea "<what it did>" --owner <your name>
bash "../../scripts/lane.sh" set --repo R --lane L --key pr --value <url>   # only its own pull request, checked
bash "../../scripts/lane.sh" node --repo R --lane L --node work --status done --result pass --ref <evidence> --agent <agent name>
bash "../../scripts/lane.sh" close --repo R --lane L
```

It goes straight to CLOSED. Pass no `--branch`, `--workspace` or `--tab`: the graph did not create these, so it must never close or remove them. The pattern's question is for a lane left open: ask it before closing only when the user wants to look first. This replaces section 5 for such a lane: never `--key status --value done`, even if `resume.sh` suggests it, and never `cleanup.sh`. `lane.sh clear` takes it off CLOSED.
