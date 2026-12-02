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

An open finding holds the lane out of DONE until the user resolves it, as any question.

## Watched set and report on demand

- `monitor.sh targets --monitor M --set "a, b, https://.../pull/7"` replaces the watched set (`lane.sh set --key targets`). The node brief changes with it; the panel shows `watching: <targets>`; the monitor reads the current set each check.
- `monitor.sh report-now --monitor M` asks the agent for a report at once.

## The engine

- A monitor lane in planning, working or reviewing is watching: no stuck timer, no "push your finished commit" ping, no stuck question. Between checks its agent may show `done` in Herdr; the view does not call that "stopped without a RESULT line".
- Each tick runs `monitor.sh until`. When every target met its until, the agent gets one prompt per run for its final report (`monitor.sh report-now --final`, noted "final report asked"). Its pass with the report file is recorded, and the lane moves to DONE.
- It is never closed by itself, even with auto-close on: the user closes it.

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
