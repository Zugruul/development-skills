## What each check reports

`monitor.sh check --monitor M --repo R` prints the orchestrator's unread messages, then one block per target, then the lane's probes, within a hard time limit (`--limit`, 60 s; `TIMEOUT` and exit 124 past it). It never takes the tick lock and never runs a tick: it reads the lane file, `view.json`, `gh-facts.json`, `engine.sh why` and Herdr. A block holds: state and reason, the nodes, who works now (agent, gate, or nobody), progress, the last history lines, the panel line and its symptoms, each agent's Herdr status with its last pane lines, and the pull request with its CI checks.

The monitor writes per target: who works now, then `moving`, `waiting on <named thing>`, or `STUCK`, with evidence. An idle agent of a finished node is normal while a gate works.

`monitor.sh sweep --monitor M --repo R` lists every open lane outside the watched set with a panel symptom (stopped without a RESULT line, a gone agent or gate, manual intervention, stuck N rounds or too old): `OUTSIDE <lane> ...`. The monitor runs it at least once per run.

