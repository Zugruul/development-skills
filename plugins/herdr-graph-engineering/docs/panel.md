# The Herdr panel

Purpose: how to install, open and use the graph panel in Herdr.

Back to the [quick start](../README.md). All reference pages: [index](README.md).

## The Herdr panel

The folder is also a Herdr plugin (`herdr-plugin.toml`): a graph panel next to the orchestrator, installed into Herdr separately:

```bash
herdr plugin install Zugruul/development-skills/plugins/herdr-graph-engineering   # or: herdr plugin link <this folder>
```

Shortcut: PREFIX then Alt+G opens or closes the panel. Herdr plugins cannot declare keys, so the binding goes in your Herdr `config.toml` (`$HERDR_CONFIG_PATH`, else `~/.config/herdr/config.toml`):

```bash
bash scripts/install-keys.sh           # prints the binding and where it goes; changes nothing
bash scripts/install-keys.sh --check   # changes nothing; exit 1 on KEYS MISSING or KEYS UNLABELED
bash scripts/install-keys.sh --write   # appends it, or adds the missing description (backup first), checks it with herdr config check, rolls back if the check fails
herdr server reload-config             # load it without restarting
```

It binds `prefix+alt+g` to the `plugin_action` `herdr-graph-engineering.graph.toggle`, with the `description` `Graph: toggle panel`. Herdr's key help (PREFIX then `?`) lists the shortcut under that text only once the binding is in your config: installing the plugin does not add it. A binding with no `description` shows as `custom command`. The orchestrate skill runs `--check` at its start and offers `--write`, in Claude Code, Codex and OpenCode alike. Running `--write` again changes nothing when the toggle is already bound (to any key) with a description; it refuses when `prefix+alt+g` is taken by something else. Alt chords depend on your terminal (it must send Alt as Meta).

The panel is the Ink panel (`panel/`, TypeScript). It needs Node.js 20 or later on `PATH`; its bundle `panel/dist/panel.mjs` is committed, so an install needs no `npm`. `scripts/panel-ink.sh` starts it. Without Node 20 or without the bundle, the pane shows a clear error that says what is missing and how to fix it, and closes on a key. The old bash panel is removed. Its lists, keys, mouse, detail view and data sources are in [`panel/README.md`](../panel/README.md).

- The orchestrator's own entry: what only you can do for it (a slash command such as `/reload-plugins` or `/compact`, a restart, a decision about the session) is recorded with `session.sh add --list needs --title ... --text ... [--prompt ...]` and shown at the top of NEEDS YOU. Every NEEDS YOU entry has a title line of a few words; an entry written without `--title` shows the first 5 words of its text. Dismissing an entry removes an orchestrator entry (`session.sh del`) or withdraws a lane question (`lane.sh withdraw --id N --reason`), never answered as yes. A prompt line types its prompt into the orchestrator's input box through `notify.sh prompt`, **without Enter**: you press it.
- `/herdr-graph-engineering:display` opens or closes it. Without the Herdr plugin, `display` prints the same picture as text.
- Actions to bind in your Herdr config (`[[keys.command]] type = "plugin_action"`): `herdr-graph-engineering.graph.toggle` (`install-keys.sh` binds it to PREFIX then Alt+G), `.refresh`, `.next-needs-me`.
- Toggle finds the panel by the pane it opened (kept in the plugin state folder, `$HERDR_PLUGIN_STATE_DIR`), as well as by its terminal title, so a panel that is still starting or lost its title is closed rather than doubled; a panel closed by hand is forgotten and the next toggle opens a new one. Toggles run one at a time, so two quick presses never open two panels in a tab. When the panel does not open, Herdr shows a notification.
- Ctrl-click a `.md` report path or a GitHub pull request URL to open it in a popup.
- After a Herdr restart it reopens next to the orchestrator and rewrites the sidebar tokens; a lane whose worktree you remove by hand is closed.
