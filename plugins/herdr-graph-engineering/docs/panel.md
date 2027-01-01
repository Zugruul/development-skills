# The Herdr panel

Purpose: how to install, open and use the graph panel in Herdr.

Back to the [quick start](../README.md). All reference pages: [index](README.md).

## The Herdr panel

The plugin folder is also a Herdr plugin (`herdr-plugin.toml`). It gives a graph panel next to the orchestrator. Install it into Herdr separately:

```bash
herdr plugin install Zugruul/development-skills/plugins/herdr-graph-engineering   # or: herdr plugin link <this folder>
```

The shortcuts are PREFIX then Alt+G, which opens or closes the panel, and PREFIX then Alt+D, which opens or closes the data pane. Herdr plugins cannot declare keys. Thus, the binding goes in your Herdr `config.toml` (`$HERDR_CONFIG_PATH`, else `~/.config/herdr/config.toml`):

```bash
bash scripts/install-keys.sh           # prints each missing binding and where it goes; changes nothing
bash scripts/install-keys.sh --check   # changes nothing; one KEYS line per key; exit 1 on any KEYS MISSING or KEYS UNLABELED
bash scripts/install-keys.sh --write   # appends each missing one, or adds the missing description (backup first), checks it with herdr config check, rolls back if the check fails
herdr server reload-config             # load it without restarting
```

About the binding:

- It binds `prefix+alt+g` to the `plugin_action` `herdr-graph-engineering.graph.toggle`, with the `description` `Graph: toggle panel`.
- Herdr's key help (PREFIX then `?`) lists the shortcut under that text only when the binding is in your config. The plugin install does not add it.
- A binding with no `description` shows as `custom command`.
- The orchestrate skill runs `--check` at its start and offers `--write`. This is the same in Claude Code, Codex and OpenCode.
- When the toggle is already bound (to any key) with a description, `--write` changes nothing.
- When something else uses `prefix+alt+g`, `--write` refuses.
- Alt chords depend on your terminal. The terminal must send Alt as Meta.

The panel is the Ink panel (`panel/`, TypeScript). It needs Node.js 20 or later on `PATH`. Its bundle `panel/dist/panel.mjs` is committed, so an install needs no `npm`. `scripts/panel-ink.sh` starts it. Without Node 20 or without the bundle, the pane shows a clear error. The error says what is missing and how to fix it. The pane closes on a key. The old bash panel is removed. Its lists, keys, mouse, detail view and data sources are in [`panel/README.md`](../panel/README.md). The files it reads from the engine (`view.json`, `view-panel.json`, `view-repos.json`, the stream files) and their fields are in [the view contract](../references/view-contract.md).

- The orchestrator's own entry shows at the top of NEEDS YOU. It holds what only you can do for the orchestrator: a slash command such as `/reload-plugins` or `/compact` or a restart. The orchestrator records it with `session.sh add --list needs --person access --title ... --text ... [--prompt ...]`.
- An agent that waits for you in its own pane shows as `waits for your approval` or `waits on its screen`. A refused action shows on its lane, and the engine tells the agent to leave it out. The item has `[focus]`: go to the pane and decide there. `[dismiss]` on its card hides this one item; the agent still waits, and its next prompt or dialog shows again. The panel sends nothing to that agent, and `[N address all]` leaves the item out.
- With AFK on, what only you can do still shows here, with its buttons. It waits: nobody asks you, and no dialog opens. The other lanes go on without you.
- The AFK card shows the number of notes for you in the digest (`AFK ON · 3`), for example a folder that stays.
- Each NEEDS YOU entry has a title line of a few words. An entry written without `--title` shows the first 5 words of its text.
- TERMINALS, before SERVERS, lists the steps that you started below the chat, with their state and exit code ([Prepared terminals](../README.md#prepared-terminals)). A step has a NEEDS YOU item as long as its pane is open, and the item says its state. It has `[focus]`, which opens its pane below the chat, or goes to it, and `[x]`, which is refused while a program runs or waits there. With no terminal, the section is hidden.
- SERVERS, before NOTES, lists the servers that you can test, with their links, state and test list ([Servers](../README.md#servers)). A local server shows its ports, and one press on a port opens it. A port with a protocol (`:4000 udp`) is no web page: it is copied, not opened. With no server, it shows one line that says how to add one. Only `scripts/servers.sh` writes them; the panel runs it for a tick and a removal. The section opens and closes as NEEDS YOU does: Space, Enter, `←` `→` or a click on its header, and `-` on a server. Closed, one line stays: `SERVERS (8) ▸`, with the counts at the right and a down server in red. It starts open, and the panel keeps your choice after a restart. While the detail of a server is open, the section does not close: Esc closes the detail first.
- The details of a lane open on the screen where you are. On the epics and the standup screen, Enter or a second click opens them beside the list, or below it in a narrow pane. Esc closes them.
- The epics screen shows the monitors above the table of the epics, as the control screen does: the same rows, keys and clicks. With no monitor, nothing shows there.
- With no epic and no initiative, the epics screen says what they are and shows `[set up epics]`. Press Enter on it, or click it, and type what you want to reach. The orchestrator proposes initiatives and epics, and asks you once before it makes them.
- The details of a monitor have the tab `data` (key `7`). It shows the graphs of that monitor, as the data pane draws them. `w` changes the time window. A command time stream (kind `pctl`, the `op-times` stream of the plugin-health monitor) shows a table: one row per command kind, its p50, p75, p95, p99 and n, each value with a bar on one shared scale and the 5 s target as a line (`┃`). Over 5 s is red and `!`, from 2.5 s amber and `^`; with n under 20, p95 and p99 are dim and `~`. Under it, a sparkline of p50 (`█`) and p95 (`▒`) of the selected row over the checks, with the 5 s line (`─`). In the data pane `J` and `K` move the row and `h` switches the window (last hour, since the start); this tab shows the first row and the last hour. Picture and record format: [`references/monitor.md`](../references/monitor.md), "The pctl record". The panel reads the data only while the tab shows. A monitor with no data says so in one line.
- The details of a paused lane start, on each tab, with `‖ PAUSED <how long>` and who paused it, when that is known: the orchestrator, you, or the parked epic. Below it are the whole reason (`Reason: not given` when none is stored) and what ends the pause (`Goes on:`).
- While a lane is paused, no view says that it runs. A node that ran shows `paused (was running)`, and `agent works` when its agent still works. A line on the control screen shows `paused: <reason>`, cut to the width; on the epics screen the details of the lane show it.
- The graph tab of the details starts with `PULL REQUESTS`, below the pause when there is one: each open pull request of the lane on its own line, with the words and colours of the lists. A click on a number opens it in the browser. A lane with only merged or closed ones shows them on one grey line, for example `#712 merged`. A lane with no pull request shows nothing there.
- A result beside a node that has not ended is the result of an earlier run. It shows as `last run: fail`.
- A blue button works. A grey button does nothing now, and a press on it says why in the footer. This is the same on every screen.
- An agent that asks something always has `[answer]`, also when its lane is paused.
- The answer box edits text as other programs do: `←` `→`, Ctrl or Alt with `←` `→` for a word, Home, End, Delete, Ctrl+W, Ctrl+U, Ctrl+K, a paste with lines, a click to set the cursor. Ctrl+Backspace deletes a word. When a terminal sends the same code for Ctrl+Backspace and Ctrl+H, the panel takes it as Ctrl+Backspace.
- Esc closes the answer box and keeps your text for that question while the panel runs.
- All the keys of a text box: [`panel/README.md`](../panel/README.md), "Text boxes".
- On the epics screen, a task with pull requests has `▸`. A click on it, Space or `→` shows them, one a line, with their state. A click on a number opens the pull request in the browser.
- The panel opens a link or a file only when `panel-ink.sh` started it in a live pane (or popup) of a running Herdr server. Else nothing opens, and the footer says `not opened: this panel does not run in Herdr`.
- One click or key press opens one link, or the files of one `[open]` button. The same one does not open twice in 2 s, and at most 3 open in 10 s. Above that nothing opens, and the footer says so. The scripts (`open-files.sh`, `plan-view.sh open`, `lane.sh plan`, `step.sh open`, the viewer popup) have the same limit and open only with a running Herdr server.
- To try a panel outside Herdr, use `bash scripts/trial.sh DIR node panel/dist/panel.mjs ...`. Stub openers record each call in `DIR/opened`, and nothing opens on your screen.
- Dismissing an entry removes an orchestrator entry (`session.sh del`) or withdraws a lane question (`lane.sh withdraw --id N --reason`). A dismissed entry never counts as a yes.
- A prompt line types its prompt into the orchestrator's input box through `notify.sh prompt`, **without Enter**. You press Enter.
- `/herdr-graph-engineering:display` opens or closes the panel. Without the Herdr plugin, `display` prints the same picture as text.
- Actions to bind in your Herdr config (`[[keys.command]] type = "plugin_action"`): `herdr-graph-engineering.graph.toggle` (`install-keys.sh` binds it to PREFIX then Alt+G), `.data-toggle` (PREFIX then Alt+D), `.refresh`, `.next-needs-me`, `.next-blocked`, `.next-failed`, `.next-done` (the last three move the cursor of this tab's panel to the next blocked, failed or done lane; see `panel/README.md`).
- Toggle finds the panel by the pane that it opened. It keeps that pane in the plugin state folder, `$HERDR_PLUGIN_STATE_DIR`. It also finds the panel by its terminal title. Thus, toggle closes a panel that is still starting or lost its title, and does not open a second one.
- Toggle forgets a panel that you closed by hand. The next toggle opens a new one.
- Toggles run one at a time. Two quick presses never open two panels in a tab.
- When the panel does not open, Herdr shows a notification.
- Ctrl-click a `.md` report path or a GitHub pull request URL to open it in a popup.
- `V` opens the Look popup: a drawing style per chart kind (line, bars, spark, heatmap, diagrams, motion). Every kind starts at `today`, which draws what the panel always drew; `0` in the popup sets every kind back to `today`. A change saves at once in `panel-ui.json` (key `look`), and the data pane redraws its charts from it. The motion `spinner` is opt-in (`off` by default): while it turns it costs about 2 CPU points and about 40 to 50 MB more memory (RSS) once it levels off. The styles, where each shows and the colour and width rules: [`panel/README.md`](../panel/README.md), "Look: a drawing style per chart kind".
- After a Herdr restart, the panel opens again next to the orchestrator and writes the sidebar tokens again.
- After a Herdr restart, a lane whose worktree you removed by hand is closed.
