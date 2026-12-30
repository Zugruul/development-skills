# development-skills

<p align="center">
  <a href="#install">install</a> · <a href="#plugins">plugins</a> · <a href="plugins/herdr-graph-engineering/docs/screenshots.md">screenshots</a> · <a href="docs/guide.md">full guide</a>
</p>

![The orchestrator chat, the graph panel and the data pane, in one Herdr window](plugins/herdr-graph-engineering/docs/images/overall.png)

**One chat runs all your coding agents.** Each idea becomes a lane. A lane plans, builds, tests, gets a review and opens its pull request. You see every lane in a panel beside the chat, in [Herdr](https://herdr.dev).

- **Many ideas, one chat.** Type an idea. The orchestrator gives it its own worktree, branch and agents, and runs it to its definition of done.
- **It asks only when it needs you.** Questions, merges and cleanups wait under NEEDS YOU. The other lanes go on without you.
- **Gates and reviews built in.** Each lane runs a small graph: implement, test, review, and retry within limits. A second agent can review the work.
- **See why a lane waits.** The graph panel shows each lane's nodes, retries, pull request, checks and history.
- **Monitors with charts.** Monitor lanes watch the engine, the host or your logs, and draw their numbers in the data pane.
- **Claude Code, Codex and OpenCode.** Every plugin works in all three clients.

## Every lane at a glance

![The lane list with the graph tab of a lane in review](plugins/herdr-graph-engineering/docs/images/graph-graph.png)

The lanes, by group: NEEDS YOU, MONITORING, WORKING, REVIEWING, QUEUED, MERGED, DONE and CLOSED. Enter opens a lane: its flow map from QUEUED to DEPLOYED, its node graph, and the selected node with its history.

## Know where the time goes

![The time view of a lane](plugins/herdr-graph-engineering/docs/images/graph-time.png)

Press `t` for the time view: each state and each node run on one time axis, then the landing checks (pull request, CI, reviews, queue, merge).

## Read the review in the panel

![The info tab with the last review and its findings](plugins/herdr-graph-engineering/docs/images/graph-tab-info.png)

The info tab shows the newest review: its verdict and one line per finding. The other tabs show the reports, the activity, an audit of every decision, and charts.

## Watch the host and the engine

![The data pane with line charts, a table and a log](plugins/herdr-graph-engineering/docs/images/data-all.png)

Start a ready-made monitor from [`monitors-extended`](plugins/monitors-extended/README.md): engine health, panel truth, host performance, system metrics, system logs or network loss. Its numbers, tables and logs show in the data pane.

## Decide on UIs before the code

![The decision hub with two UI options and a review tab](docs/ui-mode-example.png)

[`ui-design`](plugins/ui-design/README.md) mocks 2 to 4 UI options and shows them on a local hub. You pick one and mark what you like. The agent gets your choice as a clear decision.

More screens (every tab, every popup and the data pane): [What it looks like](plugins/herdr-graph-engineering/docs/screenshots.md).

## Install

Claude Code:

```bash
claude plugin marketplace add Zugruul/development-skills
claude plugin install herdr-graph-engineering@development-skills   # also installs herdr
```

Codex: run `codex plugin marketplace add Zugruul/development-skills`, then `codex plugin add herdr@development-skills` and `codex plugin add herdr-graph-engineering@development-skills`. Trust the hooks in `/hooks`.

OpenCode: clone this repository, then run `./development-skills/install-skills.sh opencode --global`.

Antigravity (`agy`): point `agy plugin install` at the repository root (from GitHub or a local clone) to install all five plugins at once:

```bash
agy plugin install https://github.com/Zugruul/development-skills
# or from a local clone:
agy plugin install ./development-skills
```

Then open a Herdr pane, start your client and type `/herdr-graph-engineering:orchestrate` (OpenCode: ask for the skill `orchestrate`). The quick start: [herdr-graph-engineering](plugins/herdr-graph-engineering/README.md). Every step per client, updates and uninstall: [the full guide](docs/guide.md).

## Plugins

| Plugin | What it does | Needs |
| --- | --- | --- |
| [`herdr`](plugins/herdr/README.md) | Worktrees, agents, prompts, listening and status in Herdr | `herdr`, `bash`, `jq`, `git` |
| [`herdr-graph-engineering`](plugins/herdr-graph-engineering/README.md) | One orchestrator chat; each idea is a lane that runs a small graph to its definition of done | `herdr` plugin, `jq`, `yq`, `git`; `gh` for pull requests |
| [`monitors-extended`](plugins/monitors-extended/README.md) | Ready-made monitor lanes: engine health, the graph panel against its state, host and process performance, host system metrics, system log errors and critical events, network loss and DNS time | `herdr-graph-engineering` plugin, `jq`, `yq`, `git` |
| [`monitors-datadog`](plugins/monitors-datadog/README.md) | Ready-made Datadog SLO monitor lane: error budget left, state, burn and links, with generic filters and thresholds | `herdr-graph-engineering` plugin, `pup`, `jq`, `yq`, `git` |
| [`ui-design`](plugins/ui-design/README.md) | Mocks UI options and lets the human decide | `bash`, `jq`, `git`, `socat` (else `node` or `python3`) |

Client support per plugin, every skill, troubleshooting and how to work on this repository: [the full guide](docs/guide.md). Rules for agents and contributors: [`AGENTS.md`](AGENTS.md). Changes: [`CHANGELOG.md`](CHANGELOG.md).

## License

[MIT](LICENSE).
