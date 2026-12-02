# How a lane ends

Purpose: when a lane is DONE, how cleanup asks you, and what it removes and keeps.

Back to the [quick start](../README.md). All reference pages: [index](README.md).

## Cleanup after a lane

**A merged, finished lane stays in DONE**, with its worktree and its agent. Nothing closes it by itself. It moves to CLOSED only on your yes to the cleanup question, which stays on the lane in DONE. An unmet extra done criterion holds the lane open, under WORKING (`cleanup.sh check` prints `HELD`). `lane.sh set --key status --value done` refuses while such a criterion is unmet or a question of yours is open. Before a lane is done, the orchestrator checks each numbered ask of its brief, and it writes pull request titles and bodies from the commits and the diff. A merged pull request on the lane's branch that is not its recorded one is only a lane note (`SIDE-MERGE`).

The sweep runs `cleanup.sh check`, as does the orchestrator before every report. A done lane is ready when its own pull request is merged, its checkout is clean and nothing in it is unpushed; a report lane once nothing is unpushed; a review lane (pattern `review`, a review stack, or branch `look/pr-<n>`) once it posted, you decided not to post, or its findings were forwarded. When the reviewed pull request belongs to another open lane, the orchestrator first asks whether to send it the findings.

- **Asked per lane.** One lane at a time, one short question per topic (TL;DR first: what is released and that the branch stays), the detail in a preview or details file (`cleanup.sh facts`): the pull request, the worktree, the kept branch, ignored files that would be lost, tabs. Remove, not now, keep, or "this entry is wrong".
- **Ignored files count.** Git calls a checkout clean while it holds a `.env`, and `herdr worktree remove` deletes it. Ignored files outside build folders are named in the question.
- **A yes covers what was shown.** If the pull request, head or checkout changed, `run` refuses and the question is asked again. A question that no longer holds is withdrawn.
- **Merged early** (the pull request merged, the lane unfinished) is its own question: keep working, finish, or dismiss. Never "cleanup".
- Nothing is removed until you say yes and it is recorded (`cleanup: confirmed`), except the AFK removal ([AFK](settings.md#afk)). `cleanup.sh run` closes the tabs, removes the worktree with `herdr worktree remove` (never `--force`) and closes the lane. The branch is kept. A dirty or unpushed lane is never removed. A no is remembered (`cleanup.sh reopen` takes it back).
- **A leftover record folder is not a failure.** Another tool (for example a Herdr plugin) may keep files in git's record folder, `<git common dir>/worktrees/<name>/`. A normal `git worktree remove` deletes that folder with those files in it. The removal reports an error only when git cannot delete the folder: a process writes into it during the removal, or a file in it cannot be deleted. Git may already have deleted a part of it. If the checkout is gone and git no longer lists the worktree, cleanup counts it as removed, in any repository and for any folder name. It closes the workspace and the lane, and prints one `LEFTOVER` line: the folder, what it holds and the `rm -r` command to tidy it. Cleanup never runs that command, and never runs `git worktree prune`. A later prune by you, `git gc` or another command may delete that folder with its contents. If the checkout still exists or git still lists it, the removal fails as before.
