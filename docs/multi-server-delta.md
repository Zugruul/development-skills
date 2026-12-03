# Multi-server plan: delta to the code, and the P0 facts

The multi-server plan (revision 3, approved 2026-12-03) adds Herdr scopes to `herdr-graph-engineering`, so that the plugin can work with two Herdr servers: two Herdr TUI servers, or the Herdr TUI and the Herdr app (herdr-core, CLI `hc`). The plan itself is not in this repository. This file records two things:

1. Which places of the plan's "every place that assumes one Herdr" list are still true, moved, gone or new, checked against `main` at 0.81.1 (commit `a91c3391`).
2. The facts of phase P0 (the public herdr-core and herdr-app sources, and a scratch Herdr TUI test).

Paths are relative to `plugins/herdr-graph-engineering/`. Line numbers are those of `main` at `a91c3391`.

## 1. The one-Herdr assumptions (plan section 1.3)

| # | Assumption | Status | Where now |
| --- | --- | --- | --- |
| 1 | One loop per user | still true, moved | `scripts/engine.sh:1597` `loop()`, pid file `:1599`, `LOOP RUNNING` `:1608`, `loop_pid_live` `:1561` |
| 2 | Plain `herdr` with no pinned socket | **changed by this PR** | `hx` in `scripts/src/herdr.sh`; 95 call lines in 26 scripts now use it, and the panel's 4 calls run `scripts/hx.sh` (section 3) |
| 3 | An agent missing from `herdr agent list` is gone (`owned_gone`) | still true, moved | `scripts/engine.sh:682` (was `:652`) |
| 4 | Ticks sweep every repository | still true, moved | `scripts/engine.sh:233` `repo_list`, `scripts/src/common.sh:429` `lane_repos` |
| 5 | Pane ids are unique | still true | `scripts/src/panes.sh:4-5`, `scripts/signal.sh:18-23`, `scripts/hook.sh:29` |
| 6 | Session found by pane | still true, moved | `scripts/src/afk.sh:7-13`, `scripts/session.sh:381` |
| 7 | Orchestrator name `graph` | still true | `scripts/start.sh:32-37`; lane owner read at `scripts/src/events.sh:211`, `:288`, `:705` |
| 8 | Agent names unique (push by name) | still true, moved | `scripts/src/events.sh:682` (was `:651`) |
| 9 | One tick lock per lane folder | still true | `scripts/src/ticklock.sh:26`; direct writers of tick files `scripts/engine.sh:713`, `:746`, `:1433`, `:1448` |
| 10 | One `view.json` per lane folder | still true, moved | `scripts/engine.sh:1342`; `panel/src/source/file-source.ts` |
| 11 | Panel reads all sessions | still true | `panel/src/main.tsx:55`, `panel/src/source/live-source.ts:6-7` |
| 12 | Panel discovery uses `herdr` | still true | `scripts/panel-sources.sh:21` (through `lane_repos`) |
| 13 | Events log per user | still true, moved | `scripts/src/common.sh:337-340` |
| 14 | Plugin platforms | still true | `herdr-plugin.toml:10` |
| 15 | Hermetic stub, one server | still true | `tests/fixtures/stub-herdr/herdr`; `tests/_e2e.sh` |

New places since the plan (they assume one Herdr too):

| Place | What assumes one Herdr | Change in a later phase |
| --- | --- | --- |
| `scripts/src/events.sh:426` | the event watcher reads `herdr agent list` of one server | P3: per scope |
| `scripts/src/events.sh:510`, `:527`, `:545` | the typed push reads the screen and types into a pane by id | P3: per scope; the pane id is ambiguous across servers |
| `scripts/src/events.sh:84` | an acked or closed event line has `by` (#758); the line has no `scope` | P3: add `scope` beside `by` |
| `scripts/src/events.sh:153` | `user_notify` shows a notification in one server | P3: through the lane's scope |
| `scripts/await.sh:59-60` | waiter, beat, rescan and scan files per session name, in one session folder | P2: the session folder moves per scope |
| `scripts/src/view.sh:105`, `:125`, `:128` | `view.sh` reads one agent list, `live.json` and `busy.json` | P2: legacy paths in epoch 1; per scope in epoch 2 |
| `scripts/ghfacts.sh:141` | discovery through `lane_repos` | P2: global discovery |

## 2. The plan's edit list (plan section 4.A.3)

| File | Status after this PR |
| --- | --- |
| `scripts/src/herdr.sh` | `hx` is in (one function for all verbs, not one per verb). No identity check and no core backend yet: P2 and P8. |
| every script with `herdr ...` | done: 95 call lines in 26 scripts. A lint (`tests/section-hx.sh`) fails on a new bare call. |
| `panel/` | done: the 4 calls in `panel/src/source/effects.ts` (`agent focus`, 3 × `agent prompt`) run `scripts/hx.sh`, the command form of `hx` with `epoch_guard` first. The lint fails on a bare `herdr` in `panel/src`. |
| `scripts/src/common.sh` | loads `src/herdr.sh` and `src/epoch.sh`. Scope functions: P2. |
| `scripts/scope.sh`, `engine.sh --scope`, `ticklock.sh tick_path`, `lane.sh rescope`, `ghfacts.sh` queue, `herdr-plugin.toml` | not in P1: P2 to P4. |
| skills and references | they tell the agent to run `herdr ...` commands. They are text for an agent, not plugin calls. Each agent runs in its own pane, so its call goes to its own server. No change in P1. |

## 3. Phase P1 in this PR

- **`hx`** (`scripts/src/herdr.sh`): `hx [-u NAME]... [NAME=VALUE]... VERB ARGS...`.
  - The endpoint, in this order: `HERDR_GRAPH_SOCKET` (the pinned endpoint of a scope; no code sets it yet), `HERDR_SOCKET_PATH`, `HERDR_SESSION` alone, the default socket.
  - With a socket, `HERDR_SESSION` is removed. Herdr ignores it beside a socket path, so the call goes where it went before. `HC_SOCKET` and `HC_SESSION` never reach `herdr`.
  - Refused with exit 2 and `HX REFUSED`: `--session` or `--remote` in any argument before a `--`, also a prompt or pane text (herdr 0.9.5 reads them anywhere, so the text would select another server); `--machine` before the verb (later, herdr reads it as text); a selector variable in `-u` or `NAME=VALUE`; a pinned endpoint that is not an absolute path.
- **`epoch_guard`** (`scripts/src/epoch.sh`): every script that writes or acts calls it.
  - No `${XDG_STATE_HOME}/herdr-graph/epoch` file, or the value `1`, is epoch 1: today.
  - Any other value stops the script before it acts: `PLUGIN TOO OLD`, exit 9. A hook exits 0 with no output. The engine loop ends at its next round.
  - The panel checks it at each key, also when it was open before the epoch changed: its Herdr calls run `scripts/hx.sh`, its other actions run scripts that call `epoch_guard`, and its one own write (`panel-ui.json`) checks the epoch file first.
- **`plugin_version`** in the session file: `session.sh` writes it on each write (so `start.sh` writes it), and the orchestrator's client hook writes it when it differs.

## 4. P0 facts

### 4.1 herdr-core (gap G3)

Source: [hc.openrpc.json](https://github.com/herdrdev/herdr-core/blob/81a2cb67c8bd6d3bb6cf777ce5eeab457aee8543/schema/hc.openrpc.json), [commands.md](https://github.com/herdrdev/herdr-core/blob/81a2cb67c8bd6d3bb6cf777ce5eeab457aee8543/docs/commands.md), [security.md](https://github.com/herdrdev/herdr-core/blob/81a2cb67c8bd6d3bb6cf777ce5eeab457aee8543/docs/security.md), read in full.

| Topic | Fact |
| --- | --- |
| Methods (36, protocol generation 1) | `hello`, `server.status`, `server.stop`, `server.restart`, `terminal.run`, `templates.list`, `terminal.list`, `terminal.get`, `terminal.kill`, `terminal.rm`, `terminal.keep`, `terminal.label`, `terminal.read`, `terminal.attach`, `terminal.send`, `terminal.wait`, `terminal.keys`, `terminal.interrupt`, `terminal.put` with `put_begin`, `put_chunk`, `put_finish`, `put_abort`, `machine.exec`, `file.read`, `file.write`, `file.edit`, `doc.get`, `doc.set`, `events.subscribe`, `machine.add`, `machine.list`, `machine.connect`, `machine.rename`, `machine.rm`, `rpc.discover`. |
| Server identity | `CoreInfo {id, name}`: `id` is a "permanent random id, reset only when state is wiped". `hello` and `server.status` give it as `.core.id`. |
| Terminal environment | Only `HC_TERMINAL_ID` is named (as the `caller` value). No list of variables. `terminal.run` takes an `env` object. Gap G2 stays open. |
| Start a terminal | `terminal.run`: `argv` or `line`, `name`, `cwd`, `env`, `labels`, `keep`, `wait`, `timeout`, and more. The CLI `hc run` has `--name`, `--cwd`, `--label`, no `--env`. |
| Events | `events.subscribe`: `created`, `lost`, `restarted`, `keep`, `finished`, `removed`, `status`, `turn`, `title`, `labels`, `size`, `doc`; a heartbeat every 15 s; `missed` and a new snapshot for a slow subscriber. |
| Agent state | No method sets it. The program reports it with OSC 7501 (`state`: idle, working, done, blocked, error; `kind`: permission, question, auth). Terminal fields `status`, `turn`, `records`, `reported`. `terminal.wait` waits on it. Which clients send OSC 7501 is not documented: gap G1 stays open. |
| Agents, worktrees, workspaces, notifications | None. |

### 4.2 herdr-app mods (gap G4)

Source: [defaults/AGENTS.md](https://github.com/herdrdev/herdr-app/blob/a020822f51e4c0d9834df0f1e37bf89bda53d435/defaults/AGENTS.md), [defaults/herdr.d.ts](https://github.com/herdrdev/herdr-app/blob/a020822f51e4c0d9834df0f1e37bf89bda53d435/defaults/herdr.d.ts), [docs/mods.md](https://github.com/herdrdev/herdr-app/blob/a020822f51e4c0d9834df0f1e37bf89bda53d435/docs/mods.md).

| Need | Fact |
| --- | --- |
| Open a terminal with a command | `run("terminal.open", {argv, folder, place, name})`, `run("tab.new", {..., argv})`, `run("space.new", {..., argv})`; a layout block `{terminal: "t7"}`; `hc(args)` runs `hc`. |
| Run a program | `exec(command, args, {cwd, on, timeout})`: the user's environment, output up to 8 MiB, timeout 30 s by default and 10 min at most. Mods are trusted code. |
| Watch files | `watchFolder(path)`: local only; on Linux it skips Git-ignored folders and fails above 4096 folders. |
| Notification | `notify({title, body, level, timeout, icon, action})`; `setBadge`, `playSound`. |
| Panel | `mod.json` `place` (`right`, `left`, `top`, `bottom`, `none`) and `size`. The view is gpui-kit JavaScript: no HTML, no DOM, no Node APIs. |
| Agents in the app | `agents()`: terminals whose program reports OSC 7501 status. |
| Worktrees | A shipped `worktree` mod runs `git worktree add` and `git worktree remove` through `exec`, at `<worktrees.directory>/<repo>/<branch>` (default `~/.herdr/worktrees`). It is a UI mod: a core client cannot call it. |

### 4.3 The facts and the user's decisions

| Decision | Effect of the facts |
| --- | --- |
| Q1 (a): start each client with `hc run`, read its state from the client hooks | Supported for the start (`terminal.run`). For the state, core has its own source (OSC 7501 `status`, `turn`) when the client sends it. Which clients send it is unknown (G1). The hooks stay the source for a client that does not. No change to the decision. |
| Q10 (a): the plugin runs `git worktree add/remove` for core scopes | Supported: core has no worktree feature. The app's `worktree` mod uses `<worktrees.directory>/<repo>/<branch>`; P8 can use the same path rule, so the app and the plugin agree. No change to the decision. |
| Q11 (a) then (c): a terminal with the Ink panel, later a mod that opens it | Supported: a mod cannot run Node, but it can open a terminal (`terminal.open`, a layout block) that runs the panel. `exec` stops after 10 min at most, so the panel runs in a terminal, never through `exec`. No change to the decision. |

### 4.4 Scratch Herdr TUI test (plan section 3.5.2, rule 4)

Run on Herdr 0.9.5, in a scratch server with its own socket, `HOME` and `XDG_*` folders. The user's server was not touched.

| Step | Result |
| --- | --- |
| `herdr workspace report-metadata w1 --source herdr-graph --token ns=<random>` | `herdr workspace get w1` shows `tokens: {"ns": "<random>"}`. |
| Stop the scratch server, start it again on the same folders | The workspace comes back (`w1`, same label). `tokens` is `null`. |
| Search the scratch state folders for the token | Not found: Herdr does not write it to disk. |
| `herdr pane get` | Shows no reported metadata, so pane metadata cannot be read back. |
| Process identity across a live handoff | Not run: the only handoff is `herdr update --handoff`, which downloads and installs a release. |

Result: a workspace token is **not** namespace evidence. It does not survive a restart. Rule 3 of plan section 3.5.2 stays: a TUI process change rebinds a scope only on the user's word.
