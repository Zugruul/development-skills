# Monitor lanes

A monitor lane watches something and reports to the orchestrator what happened. It changes nothing. Pattern `patterns/monitor.yaml`, role `roles/monitor.md`, facts and writes `scripts/monitor.sh`.

## When to offer it

The user asks to watch, monitor or keep an eye on something: other lanes, a pull request, a deploy, a process. `references/router.md` names it.

## Inputs

| Input | What it holds | Default |
| --- | --- | --- |
| `targets` | lane names, pull request URLs, or `cmd: <read command>` (a deploy or process), separated by `;` or `,` | required |
| `interval` | the wait between checks | `5m` |
| `until` | one condition for every target, or `TARGET=COND` pairs separated by `;`. COND: `merged`, `closed`, `merged-or-closed` (a DONE lane counts), `node NAME passed`, `time ISO-8601`. A `cmd:` target ends only by `time` | `merged-or-closed` |
| `report` | a second path for the report copy | none |

```bash
lane.sh new --lane watch-e2e --pattern monitor --idea "Keep an eye on e2e-tests until it merges" \
    --input targets="e2e-tests, flow-hotfix-2" --input until="flow-hotfix-2=node assert passed"
```

## What each check reports

`monitor.sh check --monitor M --repo R` prints one block per target, within a hard time limit (`--limit`, 60 s; `TIMEOUT` and exit 124 past it). It never takes the tick lock and never runs a tick: it reads the lane file, `view.json`, `gh-facts.json`, `engine.sh why` and Herdr. A block holds: state and reason, the nodes, who works now (agent, gate, or nobody), progress, the last history lines, the panel line and its symptoms, each agent's Herdr status with its last pane lines, and the pull request with its CI checks.

The monitor writes per target: who works now, then `moving`, `waiting on <named thing>`, or `STUCK`, with evidence. An idle agent of a finished node is normal while a gate works.

`monitor.sh sweep --monitor M --repo R` lists every open lane outside the watched set with a panel symptom (stopped without a RESULT line, a gone agent or gate, manual intervention, stuck N rounds or too old): `OUTSIDE <lane> ...`. The monitor runs it at least once per run.

## Findings

The monitor reports symptoms with evidence and the rule, script or role step it suspects. It does not steer and gives no workaround: the orchestrator checks each finding and starts a fix lane.

- `monitor.sh finding raise --monitor M --id F3 --text "..."`: one question of kind `finding` under NEEDS YOU, raised once per id (`lane.sh ask --kind finding --source F3`; a second raise prints `ALREADY`).
- `monitor.sh finding clear --monitor M --id F3 --reason "..."`: the monitor withdraws its own finding when it no longer holds.
- Both append to `<git common dir>/herdr-graph/reports/M-findings.md`. A fix lane can take that file as its brief.

An open finding does not hold the lane out of DONE. When every target met its until and the final report passed, the lane moves to DONE, as after a STOP (below). The finding stays open and shows the lane under NEEDS YOU until the user resolves it. The row count of the panel (`find`) is the number of findings the file raised and did not clear: `monitor.sh findings --monitor M --count`. It reads the file, never the lane's questions. The later lane `monitor-core` sends each finding to the orchestrator first, as an event; only that function changes then.

## Watched set and report on demand

- `monitor.sh targets --monitor M --set "a, b, https://.../pull/7"` replaces the watched set (`lane.sh set --key targets`). The node brief changes with it; the panel shows `watching: <targets>`; the monitor reads the current set each check.
- `monitor.sh until --monitor M --set COND` replaces the until (`lane.sh set --key until`).
- `monitor.sh report-now --monitor M` asks the agent for a report at once.
- On a DONE lane, `targets --set`, `until --set` and `report-now` restart it (below).

## States: MONITORING, DONE, CLOSED

A monitor lane has one open state, `monitoring` (the panel's MONITORING group, right under NEEDS YOU). It moves only between MONITORING, DONE and CLOSED. It is never planning, working, reviewing or landable, and it is never merged: a merged pull request in its facts leaves it in MONITORING. A monitor lane made before this state moves to MONITORING at the next tick.

| Move | Trigger | Command |
| --- | --- | --- |
| queued -> MONITORING | the start condition holds; `lane.sh new` gives a monitor lane `monitoring` at once | the engine |
| MONITORING -> DONE | every target met its until, the final report is recorded; an open user question stays open, under NEEDS YOU | the engine |
| MONITORING -> DONE | the user stops it (STOP), the final report is recorded | `monitor.sh stop --monitor M` (panel: `S`) |
| queued -> DONE, an old lane (planning to merged) -> DONE | the user ends it before its first tick or before it moved to MONITORING; a refused move leaves no `user_done` behind | `engine.sh done --lane M --yes --text WHY`; `session-monitor.sh stop` |
| DONE -> MONITORING | the user restarts it, or sets new targets or a new until, or asks for a report | `monitor.sh restart --monitor M [--targets LIST] [--until COND]`; `targets --set`, `until --set`, `report-now` |
| MONITORING -> CLOSED | the user closes it (CLOSE) | `monitor.sh close --monitor M --yes` (panel: `x`, after a confirm); `engine.sh close --lane M --yes` does the same |
| DONE -> CLOSED | the user closes it (CLOSE) | the same commands |
| CLOSED -> MONITORING | the user restores it | `restore.sh --lane M`: the lane comes back open, not paused (a pause before the close is cleared) |

- **STOP.** `monitor.sh stop` writes `.stop` (only while the lane is MONITORING, checked under the lane lock; `NOT WATCHING` else) and asks the agent for its final report at once. Its pass with the report moves the lane to DONE, also while user questions are open: they stay open, under NEEDS YOU. A stuck question is withdrawn: it belonged to the watch. With no live agent, the script writes the final report itself (the check output and a copy of the findings file) and records the node.
- **Restart.** One update under the lane lock (`lane.sh restart`): the new targets or until, `.stop` and any pause cleared (a pause set while DONE too), the monitor node back to waiting with its old run in `closed_runs`, the close question withdrawn, the state MONITORING. A tick then starts a new run. A result of the old run is refused: `report.sh` says `NOT CURRENT`. When every target still meets its until, `restart` prints `UNTIL MET`: the monitor reports once and is DONE again.
- **CLOSE from MONITORING.** When the agent wrote no final report, the script writes one. `lane.sh stop-close` then records the node pass, sets `.stop` and moves the lane to DONE in one locked update, and `engine.sh close --yes` closes it: its agent is disposed of even while it works (it watches), and its open questions are withdrawn. The findings file stays. Both commands run this one path. `engine.sh close` refuses a paused monitor before anything changes. When it refuses after `stop-close` (an entry that does not release, an open pull request), it restarts the monitor (`lane.sh restart`) and says it watches again. When the user had stopped it before the close, it stays DONE.
- **A request under NEEDS YOU.** A monitor with an open user request shows under NEEDS YOU, in MONITORING and in DONE, and goes back to its group once the request is resolved.

## The engine

- A monitor lane in MONITORING is watching: no stuck timer, no "push your finished commit" ping, no stuck question. Between checks its agent may show `done` in Herdr; the view does not call that "stopped without a RESULT line".
- Each tick runs `monitor.sh until`. When every target met its until, the agent gets one prompt per run for its final report (`monitor.sh report-now --final`, noted "final report asked"). Its pass with the report file is recorded, and the lane moves to DONE.
- It is never closed by itself, even with auto-close on: the user closes it.
- In MONITORING the engine runs only what a monitor needs: records results, asks for the final report, starts its node, prunes, and the monitor stuck rule. Never a ready step, a merge-base line, auto-merge or the generic stuck rule.

## Waiting, per client

Never a foreground sleep loop.

| Client | How the agent waits between checks |
| --- | --- |
| Claude Code | the Monitor tool, or a background command (`run_in_background`) that wakes it when it ends |
| Codex | one shell call per check with its own timeout (`sleep 300`), never a loop that holds the turn for hours |
| OpenCode | the same as Codex |

## Not in this lane

- A per-node last-progress time recorded by the engine.
- A comparison of the rendered side panel with `view.json`.
