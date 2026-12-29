## After a merge

`engine.sh tick` reads the lane's own pull request and settles a verified merge once: the nodes not done are skipped by the merge (a node that never ran, such as a pair lane's browser node, says "never ran: the PR merged first", and one follow-up note names every such node), the open questions are withdrawn, and each unmet criterion becomes a follow-up note with a `DO <lane> follow-up` line. Then the lane moves to DONE once its agents are released: auto-done does it for a MERGED lane that is not paused (the `settings` skill, `auto-done`; a paused one holds until `engine.sh resume`, and one with an open after-merge entry until the entry is met), or ask the user once and on their yes run `dispose.sh --lane L --repo R --yes`. A gone agent gives no feedback: on a `FEEDBACK <lane>` line, collect it first (`dispose.sh` refuses auto-done with `NOT DISPOSED: feedback due`). A lane whose definition ends before the merge (`pr: draft` or `pr: ready`) is DONE with its pull request open; its later merge is settled the same way, once, and the lane stays DONE.

**A DONE lane with its pull request open** waits for nobody. The engine writes one digest line, "ready to merge", and the tick prints `WAIT <lane> PR #N is ready to merge`. No question is asked, and auto-close releases nothing (no worktree, no agent) while the pull request is open.

- The user says merge: `merge.sh run --lane L --words "<the user's words>"` opens the lane again and makes every merge check (`hotfix.md`, "Input merge=off").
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

A close that a check stops: a cause that you can clear is a `DO <lane> decide close` line; clear it, never force it, and the next tick closes the lane. A folder with work that is not saved elsewhere stays, the lane closes without it, and one digest line names the folder. Before it removes the lane's worktree, the close deletes the `reviewr/` folder that the Herdr plugin `persiyanov.reviewr` writes into the lane's own git record (`.git/worktrees/<name>/reviewr/`), and nothing else there; it never runs `git worktree prune`. A dirty checkout stops only the worktree removal: the agents and tabs are released, the worktree stays owned. Do not answer `lane.sh done-extra --met N` for a criterion the merge superseded: that records something false. `lane.sh restore --lane L` (or `restore.sh`) brings a closed lane back, DONE and paused. A pull request of a done lane (`pr: draft`, `pr: ready`) that merges later also closes the lane this way. With close-on-merge off, a merged lane waits for auto-done or the user, as before.

