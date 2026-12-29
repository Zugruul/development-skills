# Re-opened work and linked pull requests

A lane can get new work after its own pull request merged or closed: the user asks for a redesign, a node runs again, or a follow-up brief goes to a finished agent.
This page says how the lane's state and its pull requests follow that work.

## Re-opened work

New work is one of these, after the lane's own PR is MERGED (and the lane settled it) or CLOSED:

- a node runs again (`engine.sh start`, `lane.sh retry`, a step back, `lane.sh node --status running`), also on a MERGED or DONE lane;
- a done item is added to a DONE lane (`lane.sh done-extra`, not `--after-merge`) and is not met, after a merged PR;
- a follow-up round is sent with `brief.sh` to the agent of a finished node, and is not acked yet.

The engine records it once per old PR in `.facts.rework` (`{pr, at, node, via}`), and puts the nodes the merge skipped back to waiting, so the checks and reviews run for the new work. A done item alone (`via: item`) puts no node back; when a node then runs, the mark becomes that node's (`via: node`) and the skipped nodes wait again.

A node the pattern places after the merge (`after_merge: true`, such as the hotfix `assert`) is never new work, and neither is a round sent to its agent.

A mark made by a follow-up round alone (`via: followup`), or by a done item alone (`via: item`), is withdrawn once that round is over, or each such item is met, with nothing new: no node ran or runs since, no new own PR, and the lane's branch holds no commit beyond the merged head. The nodes it put back to waiting are skipped by merge again, and the lane goes on to MERGED, then DONE.

While the old PR is still the lane's own PR (`rework_open`, `src/state.sh`):

- the state is that of the new work: the running node's stage (planning for a plan or re-plan node, working for an implementer, reviewing for a review), else the node of the follow-up round, else working (a node that is only ready shows nothing before the new PR);
- the old merge settles nothing (`settled`, `src/done.sh`): no MERGED, no close-on-merge, no auto-done on it;
- the next step says the lane waits for a new pull request of the re-opened work.

Any open state may move to the state of the new work, MERGED included, and so may DONE (`allowed`, `src/state.sh`).

## The new own PR

`engine.sh own_pr_pick` makes a linked PR the lane's own PR once the fetcher read it: this repository, not a fork, OPEN, its head the lane's branch or the branch the lane's worktree has checked out.
It acts only while the lane has no own PR, or its own PR is MERGED or CLOSED. A new head branch is recorded as the lane's branch.
The old own PRs stay listed as history (`.facts.own_prs`). The state, close-on-merge and auto-close then follow the new PR.

## Linked pull requests

Every PR an agent of the lane names is linked to the lane at once, with no GitHub facts needed. The fetcher fills in the facts later; until then the PR is listed with state UNKNOWN.

- `report.sh`: every PR URL of `--ref`, for any result word (a `pending` one too, which it then refuses), and each `--closed URL`.
- The stop hook: every PR URL on a `RESULT:` line of the agent's final message, any word, also in a follow-up round after the node ended.
- The tool hook (`hook.sh tool`, after a shell call): each PR closed with `gh pr close URL`, or `gh pr close N` of the `-R` repository or of the folder's origin remote.

A linked PR is kept in `.attached_prs` and listed under the lane with its state (CLOSED included). It never makes the lane merged, done or closed by itself.

## Guards

- No path but the user's word finishes a lane with a running node: close-on-merge, auto-done, a lifecycle stage, auto-close (`finish_hold` in `src/done.sh`; `dispose.sh` and `engine.sh close` refuse too). Close-on-merge and auto-done never finish re-opened work.
- A plain merged lane with no new work goes MERGED, then DONE, as before.
