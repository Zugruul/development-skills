---
name: display
description: Shows the graph engineering lanes - which need you, which are working, which are done - with each lane's node chain, retries, open question and file references, read from the lane files and Herdr. Read-only. Use for '/herdr-graph-engineering:display', 'show the graph', 'what needs me', 'how are the lanes doing'. Requires jq, yq and git.
allowed-tools: Bash
---

# Display the lanes

**Clients.** If this skill folder is a symlink (an install by the repository's `./install-skills.sh`), take `../../` from the folder it links to (`cd -P <this skill folder> && pwd` prints it).

Paths are relative to this `SKILL.md`. This skill only reads; it never changes a lane.

## With the Herdr panel (preferred)

If the graph panel plugin is installed in Herdr (`herdr plugin list --json | jq -r '.result.plugins[].plugin_id'` lists `herdr-graph-engineering.graph`, enabled), `/display` **opens or closes** it next to the orchestrator:

```bash
herdr plugin action invoke herdr-graph-engineering.graph.toggle
```

Say in one line that it is open (or closed). The panel is the Ink panel (Node.js 20 or later; without it the pane shows a clear error that names what is missing). It redraws by itself when a lane's `view.json` changes; `r` asks for new GitHub facts. It lists NEEDS YOU, then MONITORING (the monitor lanes, one line each: name, last check, open findings, until), the working, queued and done lanes, and below DONE a CLOSED section with the closed lanes of every repository. Each lane shows its chain, its current phase goal and its pull requests, coloured by state. Keys: arrows or `j` `k` move, `n` goes to the next lane that needs you, Enter opens the lane's detail (graph, goals, activity, info) or acts on the selected row, `a` opens the answer popup (the answer comes to the orchestrator chat), `f` focuses the lane's agent, `o` opens the pull request, `x` dismisses a NEEDS YOU entry or closes or clears a done or closed lane (it asks first; a monitor, also from MONITORING), `S` stops a MONITORING lane (its final report, then DONE), `/` filters, `?` shows every key. A click selects a row; a second click acts. The full list is in the plugin's `panel/README.md`.

Not installed: say once that it can be installed with `herdr plugin install Zugruul/development-skills/plugins/herdr-graph-engineering` (it asks before installing), then show the text below.

## As text

```bash
bash "../../scripts/drift.sh" --quiet            # first: read finished agents' RESULT lines (writes only its cache, never a lane file)
bash "../../scripts/status.sh" --text --fetch    # every repository with lanes: Herdr workspaces and panes, the registry, this one
bash "../../scripts/status.sh" --text --fetch --repo <dir>   # only that repository
```

Print the output **unchanged inside one fenced code block** (` ```text `), then, in prose:

- for each lane under `NEEDS YOU`: the exact question (`?`) or the dialog (`!`: a blocked agent) and what the user can answer. A monitor lane with an open question is listed there too, in MONITORING and in DONE, and goes back to its group once answered;
- for each lane under `MONITORING`, only when the user asks about monitors: its `watching:` line (targets, last check, open findings, until and time left). Stop it with `monitor.sh stop --monitor M`; close it with `monitor.sh close --monitor M --yes` on the user's yes;
- nothing else unless the user asked for more.

To see one lane in full, `bash "../../scripts/lane.sh" show --lane <lane> --repo <dir>` prints its lane file (graph copy, results, retries, history).

## Optional: Herdr's tab bar and sidebar

Offer these once; never edit the user's Herdr config yourself. `/herdr-graph-engineering:settings` shows which of them are on. In `~/.config/herdr/config.toml`, with the absolute path of this plugin's `scripts/status.sh`:

```toml
[[ui.tab_bar_right]]            # always-visible summary: 🔴 1 why-sync-slow  🟡 2  🟢 1
type = "command"
command = "bash <absolute path>/scripts/status.sh --line"
interval_seconds = 5
```

**The sidebar with epics.** Under "spaces" each repository shows its epics and their tasks, under "agents" every agent by priority, the orchestrator first. Run this and show its output as it is:

```bash
bash "../../scripts/herdr-lists.sh" config
```

It prints the text to add, warns when a `rows` setting is there already, and says how to go back. The Herdr plugin of this plugin writes the lists; without the text it writes nothing.

Or each agent's row with its lane, node and step, in place of that agents list (one `[ui.sidebar.agents]` only):

```toml
[ui.sidebar.agents]
rows = [["state_icon", "workspace", "tab"], ["agent", "$node", "$step"]]
```

The tokens of these rows are written by the orchestrator (`status.sh --tokens`) and rewritten by the panel plugin after a Herdr restart.
