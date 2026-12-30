# running, in sections

The whole of the old `running.md`, cut one file per level-2 section so a task reads only the
section it needs. Nothing was reworded: reading every file below in name order rebuilds the
document, with each pointer naming the section file that holds its text now. Read the row that
matches your task, then open that file.

**Who reads which:** all of it is the orchestrator's. A lane agent reads none of it: its rules are in `roles/`.

| Section | What it opens with, and its sub-headings | File |
| --- | --- | --- |
| Running nodes and events |  | [00-intro.md](00-intro.md) |
| Run what is ready | **Phase goals.** Each piece of work on a node has one goal, which `lane.sh` keeps with its result and evidence (`.goals`; the panel shows the current ... | [01-run-what-is-ready.md](01-run-what-is-ready.md) |
| Change a lane's model | Only on the user's ask ("use sonnet for this lane", "move lane X to haiku", "switch that agent to opus"), also inside a steer. Never by your own ... | [02-change-a-lane-s-model.md](02-change-a-lane-s-model.md) |
| Listen and check | You do not poll. When nothing is left to do, **end your turn**: the plugin wakes you. Lane agents' hooks, Herdr events and gates say "go look", one ... | [03-listen-and-check.md](03-listen-and-check.md) |
| When an event arrives | A message that is only `graph: <lane>/<node> <reason>[, ...]` (`-` for the lane itself, `(reminder N)` after a reason) is from the watcher. It is ... — also: Closing finished tabs | [04-when-an-event-arrives.md](04-when-an-event-arrives.md) |
| Browser check | The `browser` node of `pair`, `preview` and `atomic` (role `browser-validator`) runs only in a lane started with `--input url=<url>`; the router says ... | [05-browser-check.md](05-browser-check.md) |
| Merge on the user's word | **The user says to merge a lane, and nothing about skipping a check** ("yes, merge it"): `merge.sh run --lane L --repo R --words "<the user's ... | [06-merge-on-the-user-s-word.md](06-merge-on-the-user-s-word.md) |
| More scripts |  | [07-more-scripts.md](07-more-scripts.md) |
| Orchestrator start | Detail the orchestrate skill points to. | [08-orchestrator-start.md](08-orchestrator-start.md) |
