# closing, in sections

The whole of the old `closing.md`, cut one file per level-2 section so a task reads only the
section it needs. Nothing was reworded: reading every file below in name order rebuilds the
document, with each pointer naming the section file that holds its text now. Read the row that
matches your task, then open that file.

**Who reads which:** all of it is the orchestrator's. `04` also arrives inside the panel's own message to it. A lane agent reads none of it.

| Section | What it opens with, and its sub-headings | File |
| --- | --- | --- |
| Done, closing and adopting |  | [00-intro.md](00-intro.md) |
| Done | **Only the engine records done.** `engine.sh tick` moves a lane to DONE when the lane's definition of done holds. That definition is the one rule: ... | [01-done.md](01-done.md) |
| After a merge | `engine.sh tick` reads the lane's own pull request and settles a verified merge once: the nodes not done are skipped by the merge (a node that never ... — also: Work planned after the merge; Close on merge | [02-after-a-merge.md](02-after-a-merge.md) |
| Close | Only `engine.sh close --lane L --repo R [--yes]` closes a lane, and only a DONE one (an unfinished one: `--abandon` or `--force`, below). While ... — also: Force close | [03-close.md](03-close.md) |
| Closed lanes request | The CLOSED section of the graph panel has `[remove all]` (`X`), `[remove some]` (`K`) and `[configure]` (`C`) at its bottom right. The first click ... | [04-closed-lanes-request.md](04-closed-lanes-request.md) |
| Adopting an agent | Only when the user explicitly asks to take over or watch agents that run outside the graph (such as ones they started themselves). Never adopt an ... | [05-adopting-an-agent.md](05-adopting-an-agent.md) |
