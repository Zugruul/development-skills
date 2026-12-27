# Step nodes

Purpose: the generic node kind `step` (a node with `run:` or `preset:`), its fields and conditions, and how a task lane writes its own graph of steps.

A step is a named node of any pattern. It does one action. The validator is `scripts/src/pattern.sh` (`check-pattern.sh`); `scripts/step.sh` runs the steps.

## Fields

| Field | Value |
|---|---|
| `run` | `agent`, `command`, `wait` or `user`. |
| `needs` | The nodes that come before it, as for every node. In a written graph, a step with no `needs` comes after `approve`, and exactly one step (the root step) has no `needs`. |
| `check` | A condition (see below). It is checked when the step is done. A fail makes the step `failed`, and its `retry` runs. The next nodes start only after the check passes. |
| `retry` | `{to: <node>, max: N}`. A failed step (or a failed check) runs `to` again, up to `max` times. Then the orchestrator decides what comes next. |
| `timeout` | Seconds, a whole number. A command step stops after it, with every process it started (`STEP <node>: timed out after N s`, exit 124; no `timeout` command is needed, so a stock macOS works). A wait step fails after it (default 3600). |

Each run mode has its own fields:

| `run` | Fields | What happens |
|---|---|---|
| `agent` | `brief` (required), `access: read \| write`, `role` (default `step-agent`) | An agent node with that role and brief. `browser-validator` is allowed for a page on a local URL. |
| `command` | `cmd` (required), `shell: bash \| powershell` | The command runs in the step folder (the `target` input, else the lane checkout), in a gate pane. Exit 0 is pass. |
| `wait` | `until` (required, a condition) | The engine checks the condition on each tick. Met: done. Past `timeout`: failed. No agent waits. |
| `user` | `open` and/or `ask` | The engine opens the window, program or URL (`step.sh open`), then puts one NEEDS YOU item to you with `[done]` and `[not done]`. It never types your decision. |

## Conditions

A condition (`until`, `check`) is a map with exactly one of these keys:

| Key | Met when | Extra keys |
|---|---|---|
| `file` | The file exists. | `size_min` (bytes), `sha256` (64 hex characters) |
| `json` | The JSON file has `key` equal to `equals`. | `key`, `equals` (both required) |
| `port` | A TCP port (`N` on 127.0.0.1, or `"host:port"`) accepts a connection. | |
| `process_gone` | No process with that pid or exact name runs. The system keeps a name cut to 15 characters (Linux) or 16 (older macOS; a recent macOS matches up to 32), so a longer name is matched by its full name, its first 32 characters and its first 15 (Linux) or 16 (macOS): another process with the same start counts as running. For an exact match use a pid or a `cmd` condition. | |
| `cmd` | The command exits 0 in the step folder. | `shell: bash \| powershell` |

A condition runs inside the engine tick, so it must be quick. A `cmd` or `port` condition has a time limit of 10 s (`HERDR_GRAPH_COND_TIMEOUT`): past it, it is not met (`NOT MET ... took more than N s`), and a wait step past its own `timeout` fails. Put a long check in a command step.

Check one by hand: `bash scripts/step.sh cond --json '{"file": "model.safetensors", "size_min": 1000000}' --dir FOLDER` prints `MET` or `NOT MET`.

## Snapshot preset

`preset: snapshot-before` and `preset: snapshot-after`, each with `paths: [...]`, are command steps. Before: the size and hash of each file in the paths. After: the files that were added, removed or changed, in `<lane folder>/reports/<lane>-snapshot.md`. Files over 512 MiB are compared by size and time only (`HERDR_GRAPH_SNAPSHOT_HASH_MAX`).

## Rules for every step

- A decision that is the user's own (a licence ACCEPT, an installer prompt, a sign-in) is a `user` step. No step types it, and no command passes an accept flag.
- Downloads go to an empty folder first. Prefer `.safetensors`. Never run a downloaded script.
- No secrets in files.

## The task lane's written graph

The `task` pattern has a fixed start and a fixed end:

1. `survey` (`task-surveyor`, read-only) writes its report and `<report>.graph.yaml`: a map with `nodes:`, the steps only.
2. When the survey passes, the engine checks that file and puts its steps between `approve` and `verify` (`lane.sh graph`). A problem goes back to the survey (`DO <lane> survey-graph: ...`).
3. `approve`: you approve the graph once, as a plan approval, with its view.
4. The engine runs the steps.
5. `verify` (`task-checker`) checks the real outcome. `fail` runs the root step again (the one step with no `needs`, wherever the file lists it), up to 2 times. Its brief names the survey report, each agent step's report, each command step's log and the snapshot report. `report` gets the same, and the verify report.
6. `report` (`task-reporter`) writes what changed, the undo list and what you must still do.

`lane.sh graph` refuses a graph with a node that is no step, more than one root step, a node named survey, approve, verify or report, a browser step on a URL that is not local, or a graph change after a written step started. `bash scripts/step.sh view --file GRAPH.yaml` makes the same checks and prints the chain and a mermaid block.

Example (a model install):

```yaml
nodes:
  stop-server: { run: command, cmd: "./stop.sh", timeout: 60 }
  accept-licence: { run: user, needs: [stop-server], open: "https://example.org/model/licence", ask: "Accept the model licence in the window that opened." }
  download-models: { run: wait, needs: [accept-licence], until: { process_gone: "downloader" }, timeout: 7200, check: { json: config/component-install.json, key: trellis, equals: ready } }
  start-server: { run: command, needs: [download-models], cmd: "./start.sh" }
  test-queue: { run: agent, role: browser-validator, needs: [start-server], brief: "Queue one job at http://127.0.0.1:8188 and confirm it finishes." }
```

The view, status and panel show each step as its name and run mode: `download-models (wait)`.

## A lane for a plain folder

A task often works in a folder with no git. `lane.sh new --repo FOLDER` then uses the plain-folder home, a git repository the engine makes once in `~/.local/state/herdr-graph/home`. The lane file, briefs and reports live in `~/.local/state/herdr-graph/` (reports in `reports/` there). The `target` input defaults to the folder. `lane.sh`, `status.sh`, `engine.sh` and `restore.sh` take the plain folder as `--repo`.
