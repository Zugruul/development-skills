# Done, closing and adopting

<!-- Read by the orchestrator when the orchestrate skill (or a DO line) points here. Paths are relative to this file's skill: the scripts are in ../scripts/ seen from here, written ../../scripts/ as in the skills. -->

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
- `{human: <question>}`: ask the user (a `DO <lane> ask` line). While AFK and auto-merge are on for the lane, decide it at once instead, as the `settings` skill's `afk` section, "Human nodes while AFK and auto-merge are on" says.
- `posted-review`: section "Reviews" below passed for every pull request of the lane.

At lane done, run `close-done.sh --lane L --repo R`: every agent and gate tab of the lane closes (except one still `working` or `blocked`: run it again when that agent settles; and one with a side pane whose program runs: ask the user, then `terminal.sh close --id N --yes`). Notify once: `herdr notification show "<lane> done" --body "<one line>"`.

You may commit and push the lane branch without asking, and the lane's implementer opens its draft pull request without asking. **Ask before** marking a pull request ready, posting to a pull request or issue, or anything outside the lane's checkout. **Never** merge unless auto-merge is on for that lane, and then only with `bash "../../scripts/merge.sh" run --lane L --repo R` (the `settings` skill (`auto-merge`); it also marks the draft ready). **Never** approve, force-push or delete a branch.

**Versions are set at merge time.** Lanes do not bump versions in their branches; say so in a brief when the repository asks for a bump. Right before a merge (yours, or when you tell the user it is ready), run `bash "../../scripts/bump-at-merge.sh" --repo <worktree>` (add `--base origin/<branch>` for a pull request that does not target the default branch), push, wait for CI, then merge; one pull request at a time (the `concurrency` skill). `merge.sh check` refuses a missing or stale version with this command and a push as its `next:` action; `merge.sh run` and `sweep` run it and push themselves.

## After a merge

`engine.sh tick` reads the lane's own pull request and settles a verified merge once: the nodes not done are skipped by the merge (a node that never ran, such as a pair lane's browser node, says "never ran: the PR merged first", and one follow-up note names every such node), the open questions are withdrawn, and each unmet criterion becomes a follow-up note with a `DO <lane> follow-up` line. Then the lane moves to DONE once its agents are released: auto-done does it for a MERGED lane that is not paused (the `settings` skill, `auto-done`; a paused one holds until `engine.sh resume`, and one with an open after-merge entry until the entry is met), or ask the user once and on their yes run `dispose.sh --lane L --repo R --yes`. A gone agent gives no feedback: on a `FEEDBACK <lane>` line, collect it first (`dispose.sh` refuses auto-done with `NOT DISPOSED: feedback due`). A lane whose definition ends before the merge (`pr: draft` or `pr: ready`) is DONE with its pull request open; its later merge is settled the same way, once, and the lane stays DONE.

**A DONE lane with its pull request open** does not look finished. The engine asks one question of the kind `merge`, "Merge it, or keep it open?", and the lane shows under NEEDS YOU until the answer (the tick prints `WAIT <lane> PR #N is open and waits for your merge`). No close question is asked, and auto-close releases nothing (no worktree, no agent) while the pull request is open.

- The user says merge: `lane.sh answer --lane L --id N --text "Merge it"`. A plain "merge it" or yes runs `merge.sh run --words`, which opens the lane again and makes every merge check (`hotfix.md`, "Input merge=off"). `--by afk` is refused.
- Any other answer keeps the lane DONE, and the question is not asked again. To merge it later: `merge.sh run --lane L --words "<the user's words>"`.
- A new run of a node (`engine.sh start`, `lane.sh node --status running`, `lane.sh retry`) opens the lane again too: its state follows its nodes, and it is DONE again when its definition holds.

**A DONE lane opens again for new work**, with no open pull request needed (a monitor lane never does):

- A node runs again, as above: the state follows its nodes.
- A done item is added with `lane.sh done-extra --text T` after the lane became DONE: the lane is WORKING, its reason and next step say `not met: <items>`, and it stays there until each such item is met (`--met N`). An item from before the DONE opens nothing. One added with `--after-merge` opens nothing either: the lane stays DONE and no setting closes it ("Work planned after the merge", below).
- It is DONE again when its definition holds. A lane that the user made done (`engine.sh done`) needs their word again.
- After a merged or closed pull request, this is re-opened work ([rework.md](rework.md)).

**A lane with several pull requests** (its `pr:` and the ones attached with `lane.sh pr --add` or a node's ref) is done only when all of them are finished. While one is still open (a draft counts as open; one closed without a merge does not), a MERGED lane stays MERGED: neither auto-done nor close-on-merge moves it on, and the tick prints `WAIT <lane> merged, but PR #N still open`. When the engine made such a lane DONE before (by close-on-merge or auto-done), the next tick moves it back to the state its nodes give, LANDABLE when every node passed, with the reason `not done: PR #N, #M still open`. A lane the user made done (`engine.sh done --yes`) or restored stays DONE, and so does a lane whose definition ends before the merge.

### Work planned after the merge

A lane with more work after its merge (a second pull request, a check of the released version) says so with `lane.sh done-extra --lane L --text "<what>" --after-merge`. While that entry is not met:

- The lane stays MERGED and keeps its agents. No path finishes it: not close-on-merge, not auto-done (`dispose.sh` without `--yes` prints `NOT DISPOSED: planned after the merge: ...`), not a lifecycle stage. Prune keeps its implementer, also before the merge.
- Each tick prints one line: `WAIT <lane> planned after the merge: <what>; next: do it, then lane.sh done-extra --lane <lane> --met <n>`. No stuck or close question is asked.
- A DONE lane that gets such an entry stays DONE. No setting closes it (auto-close, a lifecycle's last stage, the AFK worktree removal).
- The panel shows the entry under the lane, and the resume block lists it as `extra: [ ] <what> (after the merge)`.

`lane.sh done-extra --lane L --met <n>` ends the hold, and the lane goes on in the next tick. The user's word ends the lane at any time: `engine.sh done --yes --text WHY` (its close then follows the settings), `engine.sh close --yes` on a DONE lane, or `engine.sh close --force --yes`.

The same paths hold a lane while a node of it runs again after the merge (`WAIT <lane> node <node> runs`; [`rework.md`](rework.md)). A follow-up lane (`lane.sh set --key follow_up`) holds close-on-merge only: its work is in the other lane, so auto-done still finishes this one.

### Close on merge

While close-on-merge is on (the `settings` skill, `close-on-merge`; **on by default**), a merged lane with no work planned after the merge closes by itself. The merge the user decided replaces every done criterion that is still unmet. Each tick, for a MERGED lane that is not paused:

1. Work planned after the merge stops close-on-merge, and the tick prints `WAIT <lane> planned after the merge: <what>` (a node: `WAIT <lane> after the merge: <node> first`). Planned work is a graph node marked `after_merge: true` that is not done, a criterion added with `lane.sh done-extra --text T --after-merge`, or a follow-up lane recorded with `lane.sh set --key follow_up --value <lane>` (`--value ""` clears it).
2. With nothing planned, the engine reads the lane's `pr:` from the facts cache (`gh-facts.json`, filled by the timer's fetcher): no gh call of its own. Only `MERGED` goes on, and only when no other pull request of the lane is still open ("A lane with several pull requests", above).
3. Every unmet criterion gets `superseded: {by: "merge of PR #N by <login>", at}` (`lane.sh supersede`). Its text stays. It is never recorded as met.
4. `dispose.sh --close-on-merge` disposes of the lane's own agents, with the same checks as auto-done (busy agent, feedback due, adopted lane).
5. The lane moves to DONE, then the close below runs with the permission `close-on-merge on`.

A close that stops keeps the lane DONE with one question that says why. That first close question stays: while it is open or answered, no tick raises another. A yes whose close stops is noted on the lane with the reason (`the close you said yes to (question N) stopped: ...`) and is not tried again; after the fix, close with `engine.sh close --lane L --yes`. Before it removes the lane's worktree, the close deletes the `reviewr/` folder that the Herdr plugin `persiyanov.reviewr` writes into the lane's own git record (`.git/worktrees/<name>/reviewr/`), and nothing else there; it never runs `git worktree prune`. A dirty checkout stops only the worktree removal: the agents and tabs are released, the worktree stays owned. Do not answer `lane.sh done-extra --met N` for a criterion the merge superseded: that records something false. `lane.sh restore --lane L` (or `restore.sh`) brings a closed lane back, DONE and paused. A pull request of a done lane (`pr: draft`, `pr: ready`) that merges later also closes the lane this way. With close-on-merge off, a merged lane waits for auto-done or the user, as before.

## Close

Only `engine.sh close --lane L --repo R [--yes]` closes a lane, and only a DONE one (an unfinished one: `--abandon` or `--force`, below). While auto-close is on (the `settings` skill, `auto-close`), or close-on-merge holds (above), the tick closes it. While it is off the tick asks one question, "Close lane L?" (never while the lane's pull request is open: "A DONE lane with its pull request open", above). Ask it TL;DR first ("Question dialogs" in running.md): the first line of the recorded question is the question, and the resource list is the detail. Never drop 'all N resources' or 'the branch stays' from the question, and never drop a loss of build output. The question being asked is not a yes. On the user's yes: `lane.sh answer --lane L --id <id> --text "<their answer>"`, then `engine.sh close --lane L --repo R --yes` at once. A `FORWARD` line comes first (Reviews, step 8): no close runs until the findings are forwarded or declined.

A monitor lane (pattern `monitor`) closes from MONITORING too, and never by itself: on the user's yes, `monitor.sh close --monitor M --yes` (the panel's `x`, after its confirm), or `engine.sh close --lane M --yes`, which runs the same steps. When its agent wrote no final report, the script writes one (the check output and a copy of the findings file); the lane moves to DONE in one locked update (`lane.sh stop-close`), then closes. A refused close never stops the monitor: a paused monitor is refused before anything changes (`engine.sh resume` first), and a refusal after that step (an entry that does not release, an open pull request) restarts it, so it watches again. Its agent is disposed of even while it works (it watches), also for `--abandon`. Its open questions are withdrawn; the findings file stays. `restore.sh --lane M` brings it back to MONITORING, not paused (also when it was paused before the close), with a new run of its monitor node. The moves of a monitor lane are in `monitor.md`.

An investigate lane never closes by itself, even with auto-close on: it stays DONE until the user closes it (`engine.sh close --yes`), which also disposes of its agent. The rule follows the done check, not the pattern name: any lane whose only done check is `report` and that has no pull request (investigate, plan, a custom plan-only pattern) is never closed by auto-close.

**Action items.** When an investigate lane is DONE, the engine reads the `## Action items` section of its report (`roles/investigator.md`): one line per item, `- [<who>] <kind> | <title> | <why> | <target lane or ->`, with who `[agent]`, `[agent:fast]` or `[user]` (no marker: `[user]`) and kind `new-lane`, `add-to-lane`, `handoff-doc` or `other`. Once, it skips an item whose title is in a standing answer, a recorded decision, an open need or the idea of an open or closed lane of the repository (`DID <lane> action item skipped`). One task is one lane: it queues ALL agent items as ONE lane `<lane>-work`, never one lane per item. The lane's brief (`<lane dir>/briefs/<lane>-work-items.md`) names the report and lists the items in order; the lane does them all, with one pull request by default, or several in sequence when the work is too big for one. Its pattern is `fast` when an `[agent:fast]` item is among them and a `fast` lane can be queued; else the `[agent:fast]` items stay user items and the others are one `investigate` lane. It is queued `--after user`, or `--after now` with a `start-queued` decision when AFK covers queued ideas and a standing answer approves worktrees (`DID <lane> N action items queued as lane <lane>-work (<pattern>, after <cond>)`). An agent `add-to-lane` item with a target lane is a user item that names the target lane: send it to that lane. **Split suggestion.** A report section `## Split suggestion` of two parts or more (`- <part> | <why>`) is one more session need for the lane: the title `Split suggestion from lane L`, the parts and reasons in its text, and two prompts, `One lane (Recommended): ...` and `Split into N lanes: <parts>`. The engine never makes split lanes, also under AFK. Make split lanes only after the user sends the split option. Under AFK the orchestrator decides it as a tier 2 `choice` with a fresh second opinion (the `settings` skill, `afk`): it does not wait. The user items are ONE session need for the lane, also outside AFK (`session.sh add --list needs --group --lane L --ref <report>`): the title `N action items from lane L`, the report once, one short prompt per item. The panel folds it; unfolded, each line has its own `[send]`. It prints `DID <lane> N action item(s) added to NEEDS YOU as one entry`. The user sends an item or dismisses the entry (`[x]`, or `session.sh del --list needs --id N`). The DONE lane shows `N action items open` until none is left. Ask the close question as usual; a close does not remove the items.

**ui-mode servers.** A lane agent records each local server it starts for ui-mode on the repository's ui-design hub, with its lane and node (`ui-hub.sh serve`, the `ui-options` skill). They stop when they are no longer needed (`src/uiasks.sh`, `ui_hub_release`):
- A node's `report.sh` with a result that is not `question`, and `close-done.sh` when it closes a node's tab: that node's servers stop. The hub stays.
- `engine.sh close` (before its checkout is released), and `close-done.sh` on a DONE lane: the lane's servers stop, by lane and by its worktrees. The hub stops when no card is pending or drafted and no other lane's server is in use.
- A final `Use:` answer on the hub: the servers of that card stop.
To see or stop what is left: `ui-hub.sh servers`, then `ui-hub.sh release --unused --dry-run` and `ui-hub.sh release --unused`. A hub without a noted script (one started before this) is left as it is.

An unfinished lane (any open state, also paused) ends only when the user says so: record their words (`lane.sh answer` or `lane.sh note`), then `engine.sh close --lane L --repo R --abandon --yes --text "<why, in their words>"`. It releases the lane's owned resources like any close, never removes a checkout with changes (it stops and says why), keeps the branch and leaves the pull request as it is. Never move a lane file by hand.

A lane whose definition of done can never be met (a plan-only lane whose pattern wants a draft pull request) moves to DONE only when the user says so: `engine.sh done --lane L --repo R --yes --text "<why, in their words>"`. It records their words on the lane (`user_done`); the close is then the usual one above. A lane gets a new name with `lane.sh rename --lane OLD --to NEW --repo R`: its file, its per-lane folders, its session settings and the other lanes that wait for it by name move with it; its agents, tabs, worktree and branch keep their names.

### Force close

The user may ask to force-close a lane from any state: queued, planning, working, reviewing, landable, merged, done, paused, with open questions or running agents. Only their explicit word does it, never AFK, a setting or your own choice. The `force-close-lane` skill (OpenCode names it `force-close-lane`) asks one confirm question: the lane name, its state and what will be released. Skip the question only when the user already said yes to this force close. Then run `engine.sh close --lane L --repo R --force --yes --text "<their words>"`. It:

1. records the user's words as the close permission ("force-closed on the user's word while STATE: WORDS");
2. disposes of the lane's agents, also working or blocked ones (`dispose.sh --entry N --yes --force`);
3. closes its gate and agent tabs (its owned tab entries);
4. leaves an entry `creating` or `unconfirmed` as it is and transfers it to the user;
5. removes the worktree only when it is clean; a checkout with changes, ignored files that are not build output or unpushed commits stays, its entry is transferred to the user, and the close prints `KEPT <path>: <why>`. Build output is `target/`, `node_modules/`, `build/`, generated test output, the names in `~/.config/herdr-graph/safe-to-lose`, and the paths of the key `build_output` in the repository's `.herdr-graph/settings.yaml` (`build_output: [dist, src/reader/core]`), read from the lane worktree, the primary checkout and the default branch (`origin/HEAD`, else `origin/main`); a path listed in any of them counts. A kept worktree names the `build_output` line that would let the close remove it. A listed path that is absolute, holds `..`, has a symlink on its way or is not ignored by git is refused, and the close stops with `build_output paths refused: <path> (<why>)`;
6. withdraws every open question;
7. moves the lane to CLOSED and prints `CLOSED L (force-closed)`.

It never force-pushes, never deletes a branch and never touches the pull request. A failed agent dispose, tab close or Herdr read stops it: `NOT CLOSED: <reason>`, the lane stays open. `restore.sh` brings a force-closed lane back.

The close releases only what the lane recorded at its creation, each by its exact id, and checks a worktree before it removes it (`herdr worktree remove`, never `--force`); the branch is always kept. On `NOT CLOSED: <reason>` the lane stays DONE: show the user the reason. When the user answers the question "Lane L merged, but its close stopped": close it after the fix with `engine.sh close --lane L --yes`, or keep it with `engine.sh pause --lane L`. When they answer "Old lanes left live resources", per entry: release it (`lane.sh own --entry N --owned-by 'user answer'`, then `engine.sh close` or `dispose.sh --entry N`), keep it as the lane's, or leave it alone (`lane.sh own --entry N --not-ours`). For a kept worktree, the user's "keep it" is `lane.sh own --lane L --entry <n> --transferred <question id>`, then close again. A failed release is retried by the next tick. An `unconfirmed` entry (from an old lane file) whose resource a successful Herdr read shows gone is released before the close; a live one still needs the user's answer.

The graph panel sends "Close lane L (R): the user … confirmed it there" only after the user confirmed in the panel (the card's `[confirm?]`, or the confirm popup of `x` on a DONE lane): run `engine.sh close --lane L --repo R --yes` at once, without a question. "Mark lane L (R) done: … confirmed it there" (the card's `[move to DONE]` on a merged lane) is the same for `dispose.sh --lane L --repo R --yes`. An older panel's "Clean up lane L" still asks first: treat it as the user asking to close it, and confirm before `engine.sh close --yes`. `lane.sh clear --lane L` only moves a closed lane's file to `closed/cleared/` (the panel's `[x]` on a CLOSED lane); the CLOSED header's buttons send the request of the next section. `restore.sh --lane L --repo R` (the panel's `[restore]`) brings a closed lane back: to DONE when it was done (paused, "restored by the user", so auto-close does not undo it; `engine.sh resume --lane L` lets it close), else to the state its facts prove; its worktree from the kept branch, and its agent, resumed from the recorded kind and session id. On `AGENT NOT RESTORED`, tell the user the reason it prints.


## Closed lanes request

The CLOSED section of the graph panel has `[remove all]` (`X`), `[remove some]` (`K`) and `[configure]` (`C`) at its bottom right. The first click shows a red `[confirm?]`; the second click sends one message to one live orchestrator (the one in the panel's own tab, else the owner of the newest CLOSED lane, else the others by name). The message has a fixed size, no repository path and no lane name:

```
Closed lanes request v1
request: remove-all | remove-some | configure
at: <the time of the second click; information only>
snapshot: sha256:<hash> (<n> lanes, <m> repositories: every CLOSED lane of the view)
closed-keep seen: smallest <N|all>, largest <N|all>
commands:
  list:    lane.sh clear-closed --every-repo --list
  all:     lane.sh clear-closed --every-repo --all --expect-snapshot <hash>
  keep:    session.sh setting closed-keep <N|all> [--repo R]
Follow "Closed lanes request" in references/closing.md.
```

Treat it as the user's own request. The scripts are in `../../scripts/`.

**The snapshot.** One line `<root>\t<lane>\t<close_id>` per CLOSED lane of the view, sorted bytewise, then the SHA-256 of the lines (each with its newline), lower-case hex; the empty set has the hash of the empty string. `close_id` is the id of one close (written when the lane closes; the engine gives one to an older closed lane). `lane.sh clear-closed` builds the same hash from the lane files (`src/common.sh` `snapshot_hash`; `tests/fixtures/closed-snapshot` holds lines and their hash). A lane closed after the view, a lane replaced by another of the same name, a lane cleared or restored, or another set of repositories gives another hash: then nothing is cleared.

**Counts.** Every count you show comes from a `--dry-run` of the exact command the option runs: its `REPO <repo> <count>` lines and `TOTAL <count> SNAPSHOT <hash>`. Do no arithmetic of your own. Run the chosen option with `--expect-snapshot <that hash>`, so it removes exactly the lanes you showed. `SNAPSHOT DIFFERS` (it prints the counts now), `NO CLOSE ID <repo> <lane>` and `LOCK BUSY <repo>` exit 6 and clear nothing.

**`remove-all`.** The user confirmed twice in the panel: run the `all` command of the message as it is, with no new question. On exit 6, nothing was cleared: run `lane.sh clear-closed --every-repo --all --dry-run`, show the panel's total and the count per repository now, and ask: "Remove the lanes there are now, or cancel?". A yes runs `--all --expect-snapshot <the new dry run's hash>`. On exit 1, each `NOT CLEARED <repo> <lane>: <reason>` lane stays in CLOSED: tell the user which ones and why; only the `CLEARED` lines were removed.

**`remove-some`.** Run the `list` command, then one dry run per option, then ask one question:

1. "The oldest N of all, so 25 stay": `--every-repo --oldest <total - 25>` (one list over all repositories by close time); show its split per repository.
2. The same with 100 staying, when the total is past 100.
3. "Closed more than 7 days ago": `--every-repo --older-than 7`, with its split.
4. "Only in one repository": ask which, then show that repository's own dry runs (`--repo R`).
5. "Pick by name": the list, oldest first; `--repo R --lanes a,b`, one call per repository.
6. "Cancel".

**`configure`.** The keep limit is per repository. Ask the scope first: "This repository (R)" (recommended) or "My default for every repository with no value of its own" (name those repositories). Then ask "Keep at most how many CLOSED lanes per repository?" with `25`, `50`, `100`, `all (default)` and another number. For each option show the effect from `lane.sh clear-closed --repo R --keep N --dry-run` on each repository the scope covers: removed per repository, the total removed, the total that stays. Leave a repository with its own value out of a user-default question, and name it ("keeps its own 50"). Then run `session.sh setting closed-keep <N|all> [--repo R]`. Each tick then clears the oldest closed lanes past N of each repository (`WARN closed-keep: ...` when it cannot). `all` clears nothing.

Each answer says once: the lane file moves to `closed/cleared/`; `restore.sh` cannot bring it back; a manual move back to `closed/` can. Branches, pull requests, reports and open lanes are never touched.

Ask with your client's question tool: `AskUserQuestion` (Claude Code), `request_user_input` where it is offered, else plain text with lettered options (Codex), `question` (OpenCode). Without a question tool, ask in plain text, end your turn and wait.

## Adopting an agent

Only when the user explicitly asks to take over or watch agents that run outside the graph (such as ones they started themselves). Never adopt an agent on your own, also under AFK, whatever `herdr agent list`, `drift.sh`, `resume.sh` or startup show. Adopt only the agents they name; for "all", show the list and get a yes. This is not the owner change of section 1, which takes over a lane that already exists. Take `name`, `agent_status` and `cwd` from `herdr agent list`; no name: `herdr agent rename <pane id> <name>`. A folder outside git cannot be adopted: say so. A lane name must also differ across repositories (the panel tracks lanes by name): one based on the agent name, cut to 24 characters, works. Adopting replaces sections 2 and 3: no new worktree, tab, agent or role brief.

**Still at work** (working, blocked, or idle with work left): `bash "../../scripts/adopt.sh" --agent <name> --idea "<what it is doing>" --access read|write --lane L`. It refuses an agent a lane already records and a second writer in a checkout, makes a one-node lane (node `work`), records no tab, and sends the agent the result protocol once if it is not blocked (`PROTOCOL NOT SENT`: later, `adopt.sh --protocol --lane L`). Its cleanup closes the record only.

**Already finished** (its whole assignment is done): use the `adopt` pattern, not `adopt.sh`, which sends the protocol to an idle or done agent. Check that no open lane records the agent (`status.sh --text`), check its evidence and send nothing. The repository `R` is the first entry of `git -C <cwd> worktree list --porcelain`. Then run together:

```bash
bash "../../scripts/lane.sh" new --repo R --lane L --pattern adopt --idea "<what it did>" --owner <your name>
bash "../../scripts/lane.sh" set --repo R --lane L --key pr --value <url>   # only its own pull request, checked
bash "../../scripts/lane.sh" node --repo R --lane L --node work --status done --result pass --ref <evidence> --agent <agent name>
bash "../../scripts/engine.sh" close --repo R --lane L --yes   # the user asked to adopt it: that is the yes
```

The engine moves it to DONE once `work` passed with its evidence, and the close takes it to CLOSED at once (an open pull request of its own keeps it open: the close says so). Pass no `--branch`, `--workspace` or `--tab`: the graph did not create these, so it must never close or remove them. The pattern's question is for a lane left open: ask it before closing only when the user wants to look first. This replaces section 5 for such a lane. `lane.sh clear` takes it off CLOSED.
