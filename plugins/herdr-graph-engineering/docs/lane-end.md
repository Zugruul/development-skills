# How a lane ends

Purpose: when a lane is DONE, how cleanup asks you, and what it removes and keeps.

Back to the [quick start](../README.md). All reference pages: [index](README.md).

## Cleanup after a lane

**A merged, finished lane moves to DONE, then to CLOSED.** The engine does these moves (`engine.sh tick`). `engine.sh close` is the only move from DONE to CLOSED. It closes a lane in one of these conditions:

- You said yes to the close question.
- Auto-close is on for the lane.
- Close-on-merge (on by default) applies: the lane's own pull request merged, and no work is planned after the merge. The merge supersedes the unmet done criteria of the lane. They are never met (`references/closing.md`).

Other rules:

- Without one of these conditions, a done lane stays in DONE, with its worktree. The close question stays on the lane.
- An unmet extra done criterion holds the lane open, under WORKING. An open question of yours also holds it. `engine.sh why --lane L` says what a lane waits for.
- `lane.sh set --key status --value done` refuses while such a criterion is unmet. It also refuses while a question of yours is open.
- Before a lane is done, the orchestrator checks each numbered ask of its brief.
- The orchestrator writes pull request titles and bodies from the commits and the diff.
- A merged pull request on the lane's branch that is not the recorded one is only a lane note (`SIDE-MERGE`).

`engine.sh close` reads the lane's own pull request again. It closes the lane only when that pull request is MERGED, closed by you, or when the lane has none.

| Lane | Ready when |
| --- | --- |
| A usual lane | Its own pull request is merged, its checkout is clean and nothing in it is unpushed. |
| A report lane | Nothing is unpushed. |
| A review lane (pattern `review`, a review stack, or branch `look/pr-<n>`) | It posted, or you decided not to post, or the orchestrator forwarded its findings. |

A done review lane gets no close question until its findings are forwarded or declined. The tick prints a `FORWARD` line for it (`review-owner.sh`). When the reviewed pull request belongs to a different open lane, the orchestrator first asks if it must send the findings to that lane.

The rules of the close:

- **Asked for each lane.** The orchestrator asks about one lane at a time. The close question is TL;DR first: what is released, and that the branch stays. The lines after it give the detail: each owned entry (workspace and worktree, tabs, agents), the kept branch, and build output that the close deletes. The answers are: remove, not now, keep, or "this entry is wrong".
- **Ignored files count.** Git calls a checkout clean while it holds a `.env` file. `herdr worktree remove` deletes that file. The question names ignored files outside build folders.
- **A yes covers what was shown.** If the pull request, the head or the checkout changed, the close refuses and the orchestrator asks the question again. The orchestrator withdraws a question that is no longer correct.
- **Merged early** has its own question: the pull request merged, but the lane is not finished. The answers are: keep working, finish, or dismiss. It is never a close question.
- **Nothing is removed without a recorded permission.** The permissions are your yes (`--yes`), auto-close, close-on-merge and the AFK removal ([AFK](settings.md#afk)).
  - `engine.sh close` releases only the entries the lane owns, each by its exact id: agents, tabs, the workspace and the worktree. It removes the worktree with `herdr worktree remove` (never `--force`). Then it closes the lane. `cleanup.sh run --lane L [--repo DIR] [--yes]` is an alias of `engine.sh close` for one release.
  - The branch and the pull request stay.
  - A dirty or unpushed lane is never removed. A failed step keeps the lane DONE and says why.
- **A leftover record folder is not a failure.** See the next section.

### A leftover record folder

Git keeps a record folder for each worktree: `<git common dir>/worktrees/<name>/`. A different tool (for example a Herdr plugin) can keep files in that folder.

- A usual `git worktree remove` deletes that folder, with those files in it.
- The removal reports an error only when git cannot delete the folder. This occurs when a process writes into the folder during the removal, or when git cannot delete a file in it. Git can have deleted a part of the folder already.
- If the checkout is gone and git no longer lists the worktree, cleanup counts the worktree as removed. This applies in each repository and for each folder name.
- Then cleanup closes the workspace and the lane. It prints one `LEFTOVER` line: the folder, its contents and the `rm -r` command that deletes it.
- Cleanup never runs that command. It never runs `git worktree prune`.
- A later prune by you, `git gc` or a different command can delete that folder with its contents.
- If the checkout still exists, or git still lists the worktree, the removal fails as before.

### A damaged worktree record

A close checks the records of the other worktrees before and after its own removal. A record that loses git's own files (`gitdir`, `HEAD`) in that time is said in one `OTHER WORKTREE RECORD DAMAGED` line, on stderr and in the lane's notes. A record whose checkout is gone was removed normally (by a close of another lane at the same time, or by you): it is not reported, also when its folder stays with the files of a different tool. The lane's own record is found by its checkout path. The close deletes and prunes nothing there: the record can belong to a live worktree, and the files left in it belong to a different tool.

- In such a checkout, git says `fatal: gitfile does not point to a valid repository`.
- Never run `git worktree prune` then: it deletes these records, also the record of a live worktree.
- `git worktree repair` alone does not repair the record.

To repair the record of one checkout, with `<repo>` the main checkout, `<name>` the record folder and `<branch>` the checkout's branch:

1. `git -C <repo> worktree repair <checkout>` (it writes `gitdir` again).
2. `printf 'ref: refs/heads/<branch>\n' > <repo>/.git/worktrees/<name>/HEAD`
3. `printf '../..\n' > <repo>/.git/worktrees/<name>/commondir`
4. `git -C <checkout> reset -q` (it makes the index again; the files of the checkout stay as they are).
5. `git -C <checkout> status` shows the branch again.
