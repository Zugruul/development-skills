# What it looks like

Purpose: screenshots of the orchestrator chat, the graph panel and the data pane, taken from one real session.

Back to the [quick start](../README.md). All reference pages: [index](README.md).

The screenshots come from a real session on this repository. The panel ran in a terminal of 170 × 62 cells (the data pane: 104 × 76). The picture is the pane text, drawn to PNG. Home paths, user names, session ids and other projects are replaced. The keys are in [`panel/README.md`](../panel/README.md#keys).

## The whole session

![The orchestrator chat, the graph panel and the data pane side by side](images/overall.png)

- Left: the orchestrator chat. You type ideas. It reports what each lane did and what needs you.
- Middle: the graph panel (PREFIX then Alt+G). It shows every lane by group, and the detail of the selected lane.
- Right: the data pane (`D` on a monitor row, or PREFIX then Alt+D). It shows the data streams of the monitor lanes.

## Graph panel

### Lane list and the graph tab

![The lane list with the graph tab of a reviewing lane](images/graph-graph.png)

- The strip on top counts the lanes by state.
- The groups: NEEDS YOU, MONITORING, WORKING, REVIEWING, QUEUED, MERGED, DONE, CLOSED, then NOTES. `[collapse]` and `[expand]` fold every lane of a group.
- Each lane shows its goal (`◎`), its node chain (`✓` passed, `⟳` running, `✗` failed, `↺n` retries), a `now:` line, a `stuck:` line when it loops, its pull request and its last activity.
- NEEDS YOU holds what only you can do. Here: `[send]` types `/reload-plugins` into the orchestrator, with no Enter.
- Enter opens the lane detail. Tab 1 (graph) shows the lane flow map (QUEUED to DEPLOYED, with each node and each landing check), the why line, the node graph and the selected node.

### Time view

![The time view of the graph tab](images/graph-time.png)

`t`, or a click on `map │ time`, shows the time view: the lane states and each node run on one time axis, then the landing checks (PR, CI, reviews, ready, queue, merge).

### Why popup and rounds popup

![The why popup](images/graph-why.png)

`w` shows the why popup: why the lane is where it is, what the merge waits for, and the next step.

![The rounds popup](images/graph-rounds.png)

`l` shows the kept rounds of the station under the cursor. `[open lane history]` opens the lane file.

### Detail tabs

| Tab | Screenshot | What it shows |
| --- | --- | --- |
| 2 report | ![Report tab](images/graph-tab-report.png) | The lane's report files and gate logs, one at a time, as Markdown. `, .` steps between files. |
| 3 act | ![Activity tab](images/graph-tab-activity.png) | The activity of the lane, newest first. |
| 4 info | ![Info tab](images/graph-tab-info.png) | The lane's facts, then "Last review": the verdict and one line per finding. |
| 5 observability, timeline | ![Observability timeline](images/graph-tab-obs-timeline.png) | The time view of this lane. |
| 5 observability, audit | ![Observability audit](images/graph-tab-obs-audit.png) | Every lane line and decision, with who decided and why. `< >` filters. |
| 5 observability, charts | ![Observability charts](images/graph-tab-obs-charts.png) | Run time per node and per round, runs per hour, time in each state. |

The observability tab also has the metrics, events and costs sub-tabs (`← →`).

### Monitor lanes

![The detail of a monitor lane](images/graph-monitor-detail.png)

A monitor lane has one line in MONITORING: its last check, its open findings and the time left. `[stop]` stops it, `x` moves it to closed. `▤ N streams` means that it has data for the data pane.

### Stats popup

![The stats popup](images/graph-stats.png)

`M` shows the numbers of today for every lane: lanes that ended, your answers, the longest-running node, open retries, failed checks and node runs per hour. Each number names its source.

### MERGED, DONE and CLOSED

![The MERGED, DONE and CLOSED groups](images/graph-closed.png)

`G` goes to the end of the list. CLOSED shows the newest lanes and `… N more`. `[remove some]`, `[remove all]` and `[configure]` ask the orchestrator to clean up, after a confirm.

### Key help

![The key help popup](images/graph-keys.png)

`?` shows every key. The footer chips `[? keys] [/ filter] [n next]` are clickable.

## Data pane

![The All tab of the data pane](images/data-all.png)

The `All` tab shows each monitor, its streams and their last update: line charts, tables and logs. Each monitor also has its own tab (Tab, `[ ]`).

![The tab of one monitor](images/data-monitor-tab.png)

One monitor's tab: the host load, the graph panel's memory, the top processes and the monitor's log.

![A zoomed log](images/data-zoom-log.png)

`j k` focuses a stream. Enter (or `[see all]`) zooms it. A zoomed log scrolls with `g G` and the wheel; Esc goes back. `L` sets the lowest level, `/` filters, `w` sets the time window.
