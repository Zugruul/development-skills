# Reference pages

Purpose: the list of every reference page of `herdr-graph-engineering`.

Back to the [quick start](../README.md).

| Page | Read it when you want to know |
| --- | --- |
| [Clients and requirements](clients.md) | How Claude Code, Codex and OpenCode run the plugin, what was tested, what to install |
| [agy as a lane agent](agy.md) | What works when a lane agent runs on the Antigravity CLI, what does not, and the sign-in |
| [Settings](settings.md) | Every skill and setting; AFK, auto-merge, auto-update |
| [Lanes, patterns and lane types](lane-types.md) | What a lane, pattern, role and lane file are; every shipped pattern; queued, atomic and browser-check lanes |
| [Agents](agents.md) | Agent kinds, startup dialogs, adopting an agent, what the orchestrator may do alone |
| [The engine](engine.md) | How lanes move: phase goals, gates, agent results, waking the orchestrator, the event log |
| [The Rust engine](engine-rust.md) | How to build the Rust binary, switch to it and fall back to bash; the compatibility contract and code style |
| [GitHub calls](github.md) | How the plugin calls GitHub and stays inside its rate limits |
| [The Herdr panel](panel.md) | How to install, open and use the panel |
| [Epics in Herdr's own lists](herdr-lists.md) | How Herdr's spaces list shows repository, epic and task, and its agents list every agent by priority, the orchestrator first |
| [What it looks like](screenshots.md) | Screenshots of the chat, the graph panel (every tab and popup) and the data pane |
| [Files and state](files-and-state.md) | Where state lives, which repositories show, compaction |
| [How a lane ends](lane-end.md) | DONE, cleanup, CLOSED |
| [Feedback loop](feedback-loop.md) | Lessons from lanes as improvement pull requests |
| [Scripts](scripts.md) | Every script and its arguments; tests; measuring |
| [Troubleshooting](troubleshooting.md) | A symptom, its cause and the fix |

The agent-facing rules (briefs, routing, closing, reviews) are in [`references/`](../references/). The panel's keys and lists are in [`panel/README.md`](../panel/README.md).
