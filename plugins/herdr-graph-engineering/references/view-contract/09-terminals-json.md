## terminals.json

The prepared terminals: the TERMINALS section of the panel ([rules](prepared-terminals.md)). One file for the computer, beside `servers.json`. `scripts/terminal.sh` is the only writer. A missing file means no terminal. Schema: `terminalsFile`.

A front end calls `terminal.sh show`, `restage` or `close` with `--id N --panel`, and nothing else. Exit code 6 is a refusal with its reason. **It never types into the pane of a terminal**: only the user starts the step, there.

The rules of what a front end shows:

- **Where it shows.** A terminal has a NEEDS YOU item as long as it waits or its pane is open: the entry of the session list with the same number in its field `terminal`. Its title says the state. A `waiting` one shows only there. The same with AFK on. Each other state shows under TERMINALS too.
- **The removal of the item** (`session.sh del`) closes the terminal and its pane when the program ended. While it runs or waits there for the user, exit code 6 is a refusal with its reason, and the item stays.
- **The NEEDS YOU item** has no `[start]`. Its `[focus]` is `terminal.sh show`. `OPENED <pane>`: the pane opened below the chat and has the focus. `FOCUS <pane>`: it is open already, and the front end moves the focus there. The item is not sent to an orchestrator, also not with "address all". It is never held back by a working lane.
- **Close**: a `running` one needs a confirmation of the user, then `--yes`. The script refuses a close without `--yes` when the command started after the screen was drawn.
- **Restage** is only for `failed` and `lost`, never for `declined`.
- **The final state stays** until the entry is closed. An entry can have an empty `pane`: AFK is on, or another one is open first (`queued`).
- **A step of a guided set-up** (`setup` is not empty) is shown and run in the pane of that set-up. It has no NEEDS YOU item and no event. No front end lists it, and `show`, `restage` and `close` refuse it.
- **A side pane** (`side` is true) is a long program beside the agent of its lane. It starts by itself, so it has no NEEDS YOU item, no event and no **restage**. It shows under TERMINALS in each state, with the same **close**. It leaves the list when its pane closes. When its program is a server, that server is an entry of `servers.json` too, and ends with the program.
- **A node that waits for one** has its number in the field `terminal` of the view. Its agent did not stop.
- With no terminal, the section is hidden.

The Ink panel has all of this. The GUI front end does not exist yet: it adds the same section when it is made.

