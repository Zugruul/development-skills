# Epics in Herdr's own lists

Purpose: how to show repository, epic and task in Herdr's own sidebar, and how to go back.

Back to the [quick start](../README.md). All reference pages: [index](README.md).

You need the Herdr plugin ([The Herdr panel](panel.md)) and Herdr 0.9.5 or later. The names below are examples.

```text
 spaces
 shop !1                          ▾
   ├─ ▾ Quick checkout !1
   │    ●! pay-button
   ├─   ● cart-total
   ├─   ● card-errors
   ├─ ▾ New search
   │    ○ search-index-impl
   └─ ▾ No epic
        ● lint-red
 art                              ▾
   └─ ▾ Summer banners ↔2
        ● banner-snowflakes
 art-3d !1                        ▾
   └─ ▾ Summer banners !1 ↔2
        ●! banner-models-3d
 · notes
───────────────────────────────────
 agents                 by priority
 ○ shop · orchestrator
 ● pay-button · impl
 ● banner-models-3d · impl
 ○ search-index-impl · impl
 ● cart-total · review
 ○ shop · browser-trial
```

| Sign | Meaning |
| --- | --- |
| `!1` after a repository or an epic | One of its tasks in this list needs you |
| `↔2` after an epic | The epic has open tasks in 2 repositories. It shows under each of them |
| `●!` | The task needs you |
| `●` | An agent works |
| `○` | Nobody works now |
| `·` | A space with no agent that is not a task |

- The epics are in your order (`epic E first`). Parked epics come after the open ones. "No epic" is last.
- The order of the tasks in an epic is the order of the spaces. You can drag them.
- Each row of the agents list is the space and the step of the agent, for example `impl`. The row of an orchestrator says `orchestrator`. An agent that is neither, for example one that you opened by hand, shows the label of its tab. A tab with no label of its own (only a number), or with the same label as the space, adds nothing: the row shows only the space.
- The agents list shows every agent, also a quiet one and one that you closed and resumed. A pane with no agent is not in it. The order:
  1. The orchestrator, whatever it does. Several orchestrators are in the order of their session names.
  2. The agents that need you: those of a task with `!` in the spaces list (only when you use that list too), then those that wait for an answer.
  3. The agents of open tasks that stopped, also when you did not look at them yet.
  4. The agents that work.
  5. The quiet agents of no open task, also when you did not look at them yet. Then those whose status Herdr does not know.
- In one group the agents are in the order of their spaces.
- A look at an agent (a click, a key, the focus) never moves its row. Herdr's sign and colour still show which one is new. A row moves only when the agent starts, stops or asks, or when its task or its tab ends.
- A repository with no epics shows its tasks without headings. A space that is not a task shows its own name.

## Turn it on

1. Run `bash scripts/herdr-lists.sh config`. It prints the exact text. It also says when you have a `rows` setting already: TOML takes a table only once.
2. Add the text to your Herdr configuration (`~/.config/herdr/config.toml`). This command does not write that file. Only the skill `agents-sidebar-layout` does, and only the agents rows ([below](#choose-the-rows-of-the-agents-list)).
3. Run `herdr server reload-config`.

To have only one of the two lists, add only its table.

## Choose the rows of the agents list

`/herdr-graph-engineering:agents-sidebar-layout` (OpenCode: `agents-sidebar-layout`) shows each layout with a preview, asks once and writes your choice. With a layout name it applies that one at once; with `status` it names the current one. `bash scripts/agents-sidebar-layout.sh show` prints the same previews.

| Layout | Each agent |
| --- | --- |
| `default` | Herdr's own two lines: the space and the tab, then the agent's name. In Herdr's own order |
| `type` | `shop · orchestrator`, `pay-button · impl`: the rows of the text above |
| `type-cli` | `pay-button · impl · codex`: also the program, by its registered name ([your own agent commands](agents.md#your-own-agent-commands)) |

- It changes only `rows` of `[ui.sidebar.agents]`. Every other byte of the file stays. `default` takes out what it added.
- It asks before it replaces rows that you wrote, or `[ui.sidebar.agents.rows_by_agent]`.
- It keeps a backup in `${XDG_STATE_HOME:-~/.local/state}/herdr-graph/agents-sidebar-layout/`. When Herdr refuses the new file, the old one comes back.
- An agent of no task shows the label of its tab as its type; with no label, the type is left out.
- An orchestrator that you started by hand with your own command shows the base program (`claude`), because Herdr sees only that. It shows the registered name when its Herdr agent name is that name, or starts with it and a `-`.
- A new layout is one line in `scripts/src/layouts.sh`.

## Go back to the plain lists

Remove the text, or put your own rows back. Then run `herdr server reload-config`. The plugin reads the configuration before each write: without its text it writes nothing, and it takes the order of the agents list back at the next change. The spaces stay in their last order, also after a restart of Herdr. You can drag them.

## When the lists change

The plugin writes them when Herdr starts, after a new, renamed or closed space, after a renamed tab, after a pane moved to another tab, after each change of an agent, after a pass of the engine that changed a lane, and after a change of the epics. It writes only the texts that changed, and sets the order of the agents list each time.

- An agent's question shows at once. A need that only the engine finds, for example a failed check, shows after the next pass of the engine.
- Herdr sends no event when you drag the edge of the sidebar. The names get the new width at the next change.
- Keep the space of the repository itself open. Without it Herdr draws no group, so the tasks show without epics.
- The order and the agents list need `perl` or Node.js, because Herdr takes them only on its socket. Without both, the texts still show.
- A list that is longer than the sidebar has a scroll bar. The names are then one column shorter.
- The sidebar is Herdr's, so it is the same for Claude Code, Codex and OpenCode.
