# monitor, in sections

The whole of the old `monitor.md`, cut one file per level-2 section so a task reads only the
section it needs. Nothing was reworded: reading every file below in name order rebuilds the
document, with each pointer naming the section file that holds its text now. Read the row that
matches your task, then open that file.

**Who reads which:** the orchestrator — `00` to `02`, `08` to `12`; the monitor lane itself — `03` to `05`, `07`, `16`; the read-only guard — `06`; the panel's data pane and stream files — `14`; the engine — `13`. `15` (waiting) applies to whoever waits.

| Section | What it opens with, and its sub-headings | File |
| --- | --- | --- |
| Monitor lanes | A monitor lane watches anything that can be read and reports to the orchestrator what happened. It only reads, and the read-only guard enforces that ... | [00-intro.md](00-intro.md) |
| When to offer it | The user asks to watch, monitor or keep an eye on something: other lanes, a pull request, a deploy, a process, a URL, a log, a cluster. ... | [01-when-to-offer-it.md](01-when-to-offer-it.md) |
| Its name | A monitor lane is named `monitor-<slug>`, for example `monitor-deploy` (`references/router.md`, "3. Lane name"). `lane.sh new --pattern monitor` ... | [02-its-name.md](02-its-name.md) |
| Inputs | ``` | [03-inputs.md](03-inputs.md) |
| Probes: watch anything | The user describes the target in plain words. The orchestrator writes the probes and shows them to the user once, at lane approval. A probe has three ... | [04-probes-watch-anything.md](04-probes-watch-anything.md) |
| The read kind graph: health | `graph: health` reads the health of the herdr-graph engine for the monitor lane's repository (`--repo`), so a probe needs no file layout (the tick ... | [05-the-read-kind-graph-health.md](05-the-read-kind-graph-health.md) |
| Read only, enforced (the guard) | Every probe runs through `monitor.sh probe`, and every read passes the guard first. `monitor.sh guard --cmd "..."` shows the verdict without running ... | [06-read-only-enforced-the-guard.md](06-read-only-enforced-the-guard.md) |
| What each check reports | `monitor.sh check --monitor M --repo R` prints the orchestrator's unread messages, then one block per target, then the lane's probes, within a hard ... | [07-what-each-check-reports.md](07-what-each-check-reports.md) |
| Findings: events, routes, tell and ack | The monitor never writes to NEEDS YOU. **The orchestrator alone decides whether a finding reaches the user.** | [08-findings-events-routes-tell-and-ack.md](08-findings-events-routes-tell-and-ack.md) |
| The status file | `<git common dir>/herdr-graph/M-status.json` holds, per probe, its last value, state, time and stage; each finding with its round, tier, route, note ... | [09-the-status-file.md](09-the-status-file.md) |
| A failed check | When the agent prints `NODE <node> STEP: <check> fail <report>`, the engine (`src/view.sh`) puts one item in `view.json` `monitor.check_failed`, in ... | [10-a-failed-check.md](10-a-failed-check.md) |
| Watched set and report on demand | - `monitor.sh targets --monitor M --set "a, b, https://.../pull/7"` replaces the watched set (`lane.sh set --key targets`). The node brief changes ... | [11-watched-set-and-report-on-demand.md](11-watched-set-and-report-on-demand.md) |
| States: MONITORING, DONE, CLOSED | A monitor lane has one open state, `monitoring` (the panel's MONITORING group, right under NEEDS YOU). It moves only between MONITORING, DONE and ... | [12-states-monitoring-done-closed.md](12-states-monitoring-done-closed.md) |
| The engine | - A monitor lane in MONITORING is watching: no stuck timer, no "push your finished commit" ping, no stuck question. Between checks its agent may show ... | [13-the-engine.md](13-the-engine.md) |
| Data streams (the data pane) | A monitor may push the numbers, logs and tables it reads to **data streams**. The data pane (a Herdr pane beside the graph panel; `D` on a monitor ... — also: Storage; Push; Feeders: two feed modes; Which streams are fed, and what the agent writes back; Record classes; Schema v1; The pctl record; The operation time log; Caps; Retention; Sanitizing; What the pane shows | [14-data-streams-the-data-pane.md](14-data-streams-the-data-pane.md) |
| Waiting, per client | Never a foreground sleep loop. | [15-waiting-per-client.md](15-waiting-per-client.md) |
| Not in this lane | - A state spec with stages, all-of, any-of and stable-for (`monitor.sh eval`), and presets for common systems: later phases. | [16-not-in-this-lane.md](16-not-in-this-lane.md) |
