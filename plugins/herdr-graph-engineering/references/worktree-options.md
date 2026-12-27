# Worktree options

A lane sometimes needs a checkout it does not have: a checkout of another repository, or a second checkout of its own repository (for example, when its only other checkout is on another lane's branch).

Its agent asks the orchestrator before it makes one (`NEED DECISION:`). The orchestrator decides with this list and records it.

## The options

The options, in this order:

1. **Herdr worktree**: a new Herdr workspace, made with the `herdr:worktree` skill.
2. **Pure Git worktree**: `git worktree add`, with no Herdr workspace.
3. **Same lane, new Git worktree**: the current lane's agent makes a pure Git worktree and does that repository's work itself, as part of the same lane. No new lane and no new agent.
4. **Skip**: no new worktree.

Take option 3 when the work is part of the lane and is small. Take option 1 when it needs its own lane. Take option 4 when the lane can end without it.

The answer states the branch, the base (ref and commit) and the exact path, as for any worktree.

A lane agent asks with a `NEED DECISION:` line and the `question` RESULT, as its role says. It makes no worktree before the answer.

## Same lane, new Git worktree

The lane's agent makes the worktree and owns it for the lane:

1. Check first: `git -C <repo> worktree list`, the path does not exist, and the branch is not checked out anywhere.
2. Record the intent: `bash <scripts>/lane.sh own --repo <lane repo> --lane <lane> --kind worktree --extra --intent --path <path>`. It prints `ENTRY <n>`.
3. Make it: `git -C <repo> fetch origin <base>`, then `git -C <repo> worktree add -b <branch> <path> origin/<base>`.
4. Record the result: `lane.sh own --repo <lane repo> --lane <lane> --kind worktree --entry <n> --path <path>`. When the create failed: `--entry <n> --failed "<its error>"`.
5. Work there by the lane's rules: one writer per checkout, commits by the repository's format, and a push or pull request only as the brief says.

`--extra` needs `--path` and takes no `--workspace`. The entry is never the lane's own checkout: the engine still uses the lane's Herdr worktree for its nodes.

**Reporting it back.** The owned entry in the lane file is the record. The agent also names the path, branch and any pull request of the extra worktree in its report file, under `## Extra worktrees`. The RESULT line stays as the role says.

## Release

`engine.sh close` and auto-close release an extra worktree with the lane, with `git worktree remove`.

It uses the same keep rules as the lane's own checkout. A worktree with uncommitted changes, unpushed commits or ignored files that are not build output stays, and the close stops and names the reason. A force close keeps it and prints `KEPT`.

An extra worktree that is already gone is released as found absent. A stale intent is resolved by its path: owned when git lists that worktree, else failed.
