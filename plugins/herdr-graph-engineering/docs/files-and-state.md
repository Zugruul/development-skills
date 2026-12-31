# Files and state

Purpose: where lane and session state lives, which repositories the views show, and how the orchestrator survives a compaction.

Back to the [quick start](../README.md). All reference pages: [index](README.md).

## Which repositories are shown

Lane files live inside each repository. Some tools must first find the repositories when they run without `--repo`:

- the panel, `status.sh`, `drift.sh`, `resume.sh`, `review-owner.sh`;
- the worktree-removed hook;
- `engine.sh`.

They share one function, `lane_repos` in `scripts/src/common.sh`. It adds these sources together:

1. The repository that Herdr records for each worktree workspace.
2. The git toplevel of the folder of every Herdr pane. A workspace made with `herdr workspace create` records no repository, for example on a standalone clone. This source finds it while a pane is in it.
3. The registry `${XDG_STATE_HOME:-~/.local/state}/herdr-graph/repos`, one primary checkout per line. `lane.sh new` and `lane.sh restore` write it. It keeps a repository visible after its workspaces close.
4. The current folder.

Rules:

- Each repository shows once, as its primary checkout.
- A path that is gone, or is no longer a repository, is skipped with no error. Its registry line stays, because a drive can be away for a short time. Delete the line to forget the repository.
- A lane made before the registry existed is found only through sources 1, 2 and 4. This stays so until a new or restored lane registers its repository.
- The panel and the orchestrator must see the same `XDG_STATE_HOME`.

Make the checkout of a lane with the `herdr:worktree` skill (`herdr worktree create`). Herdr links that checkout to the repository, and cleanup removes it with `herdr worktree remove`. Use a standalone clone only when you ask for one.

## Herdr calls and the storage epoch

These two rules prepare the plugin for more than one Herdr server. Today they change nothing.

- **One adapter for Herdr.** Every script runs Herdr through `hx` in `scripts/src/herdr.sh`, never as a bare `herdr` call. `hx` sends each call to one server:
  1. `HERDR_GRAPH_SOCKET`, when it is set (no code sets it yet);
  2. else `HERDR_SOCKET_PATH`, the socket of the pane;
  3. else `HERDR_SESSION`, when it is the only selector;
  4. else the default socket.

  It removes the other selectors from the call's environment. It refuses `--session`, `--remote` and `--machine` (exit 2, `HX REFUSED`). `tests/section-hx.sh` fails on a new bare `herdr` call.
- **The storage epoch.** `${XDG_STATE_HOME:-~/.local/state}/herdr-graph/epoch` names the layout of the state folders. No file, or the value `1`, is today's layout. A later release writes another value before it moves the lanes. Then every script of this release that writes or acts stops with `PLUGIN TOO OLD` (exit 9) and changes nothing. A hook exits 0 with no output. The engine loop ends at its next round. Update the plugin and start a new chat.
- **`plugin_version`** in the session file: the version of the plugin copy that wrote the file last. `session.sh` writes it on each write. The orchestrator's client hook writes it when it differs (`session.sh stamp`).

## Herdr's own lists

`herdr-lists.sh` ([Herdr's own lists](herdr-lists.md)) keeps no data of its own. It writes to Herdr: the tokens `task_step` (the step, `orchestrator` or the label of the tab), `graph_rank` (its place in the agents list) and, with the layout `type-cli`, `task_cli` (its program) of each agent, and the order of the agents list. The tokens `epic_head` and `epic_row` of a space are of an older release: it takes them back, or while the old rows are in the configuration, gives each space its name in `epic_row`. When Herdr stops, it forgets the tokens and the order of the agents list, and the plugin writes them again at the start. One empty file for each Herdr server, `${XDG_STATE_HOME:-~/.local/state}/herdr-graph/lists/<server>.view`, says that the plugin must take the order of the agents list and the `graph_rank` tokens back when its text is gone. It is no proof that the order is set: the plugin sets it at each write. `spaces-default.sh` and `agents-sidebar-layout.sh` keep a backup of Herdr's configuration in the folder of their name beside it.

## The cache of lane files as JSON

The scripts read each lane file and session file as JSON (`read_json` in `scripts/src/common.sh`). One tick reads the same file many times, and yq is the costly step. Thus `read_json` keeps the JSON of each file in a cache:

- The cache folder is `HERDR_GRAPH_JSON_CACHE`, else `${TMPDIR:-/tmp}/herdr-graph-json-<uid>`. A missing folder is made with mode 700. The scripts use the folder only when your user owns it, it is no symbolic link and its mode is 700; else every read goes to `yq`. Each entry has mode 600.
- The folder holds a key: a random text in the file `.key`, mode 600, made once. Only your user can read it. Each entry holds the key, and a read uses only an entry that holds the key and that your user owns. Thus an entry that another user writes is never used, also when the folder's mode changes after the check or the folder is removed and made again.
- Each entry holds the text of the file and the JSON that yq made from that text. A read whose text is the same as the entry's text uses the JSON and starts no process.
- For a file of 64 KiB or less, the text decides, never a time stamp. A changed file is read again, also when its size and its time are the same.
- A file larger than 64 KiB (for example a session file with many decisions) is kept by its size, inode, change time and modification time, because bash's string work on its text costs more than yq. An unchanged file is parsed once. Any write changes the change time, so a changed file is read again. The entry is written only when the file did not change while yq read it.
- You can delete the folder at any time. The next reads make it again.

## The epics

The folder `${XDG_STATE_HOME:-~/.local/state}/herdr-graph/epics` holds the epics of every repository. `epic.sh` writes it, under the lock `.lock`. `lane.sh` adds the history line of a lane's epic, and opens a closed epic that gets an open lane.

| File | Holds |
| --- | --- |
| `epics.yaml` | The initiatives and the epics, in your order. No count and no state of the work |
| `epics.json` | The same data, for a reader with no YAML parser |
| `history.jsonl` | One line per change, with every old and new value: `undo` and `restore` read it |
| `epics.yaml.before-restore` | The file that the last `restore` replaced |
| `week.jsonl` | The counts of the week of use (`epic.sh count`, `epic.sh week`) |

- The epic of a lane is `inputs.epic` in its lane file. The counts of one repository are in its `view-epics.json` ([the view contract](../references/view-contract.md#view-epicsjson-and-the-epics)).
- A lost or broken `epics.yaml` stops no lane and no tick. `epic.sh show` gives one warning and shows the epics by their ids. `epic.sh restore --at <time>` builds the file again from the history.
- To remove the epics, delete this folder. The lane field then has no effect.

## The servers

The servers of the panel's SERVERS section are in `${XDG_STATE_HOME:-~/.local/state}/herdr-graph`. `servers.sh` is the only writer.

| File | Holds |
| --- | --- |
| `servers.json` | The servers with their links, their test list and its ticks |
| `servers-state.json` | The last check result of each address |
| `servers-allow` | The hosts that you permit for the check, one on each line |

- The lock folders are `servers/` and `servers-check/`. A check never waits for a tick, and never writes over one.
- To remove every server, delete `servers.json`.

## The prepared terminals

The steps that wait for you ([Prepared terminals](../README.md#prepared-terminals)) are in `terminals.json`, in the same folder. `terminal.sh` is the only writer.

- It holds the texts that you read, the computer, the folder, the command, the state, the exit code and the times. Of a declined step it keeps a hash. It never holds output or typed text.
- `terminal-output/<number>.txt`, only for a step with `--keep-output`: the last 200 lines of its pane, with the secrets that are found masked. It goes when the terminal closes or is staged again.
- A side pane ([Side panes](../README.md#side-panes)) is an entry with `side: true`.
- The lock folder is `terminals/`.
- Close the terminals with `terminal.sh close` before you delete the file. A pane whose entry is gone starts nothing.

## The guided set-ups

Each guided set-up ([guided-setup.md](../references/guided-setup.md)) has the folder `${XDG_STATE_HOME:-~/.local/state}/herdr-graph/setups/<id>/` (mode 700).

| File | Holds | Writer |
| --- | --- | --- |
| `definition.json` | The definition that is open | `setup.sh` |
| `run.json` | The session, the lane, the pane, the state and the round. `how`: the end of a command that the screen did not show yet | `setup.sh` |
| `values.json` | The values that you gave (mode 600), the state of each step, and which command steps ended well. No agent reads it | The screen |
| `result.json` | The state of each step and the sentences, never a value. `run`: the command step that is open | The screen |

To forget the values of a set-up, delete its folder.

## Surviving a compaction

The orchestrator is one long chat. When the client compacts it, the client summarises the conversation and details are lost. Thus nothing that the orchestrator needs may live only in the chat:

- **Lane facts** go in the lane file:
  - `lane.sh note`: a follow-up sent to a node, scope you added, a brief or file path.
  - `lane.sh done-extra`: a done criterion in addition to those of the pattern, such as "merged to main and this window runs the new plugin version". `--met N` marks it. A new one on a DONE lane opens the lane again (WORKING) until it is met; one with `--after-merge` only keeps the lane from closing.
- **Session facts** go in the session file, `${XDG_STATE_HOME:-~/.local/state}/herdr-graph/sessions/<name>.yaml`. Only `session.sh` writes it. It holds:
  - the pane and scratch folder of the orchestrator;
  - your standing answers that have no file of their own, such as the worktree approval;
  - renames, notes and scratch files;
  - `chatrules`: the number of the [chat rules](../references/chat-rules.md) that the chat got, when it got them, and the foreground waits that the hook stopped after that ([Chat rules](engine.md#chat-rules-and-the-wait-hook)).

  Queued lanes are lanes: see [Queued lanes](lane-types.md#queued-lanes). There is one file per orchestrator and per user, because lanes span repositories. `session.sh` refuses text that looks like a token, key or password.
- **`resume.sh`** prints all of it in one block. Near its top it has the chat rules with their proof line. It says how to choose a lane type (route each idea, never copy a type from a summary) and lists the types of the last 10 lanes with their reasons. Then:
  1. Every open lane of every repository with lanes, with its next action. For each lane: nodes, agents live or gone, the RESULT line that a finished agent printed (it runs `drift.sh --quiet` first), the open question, pull requests, done checks, notes.
  2. The queued lanes with their start conditions.
  3. The standing answers.
  4. The standing kind and dialog choices. `kind.sh --remember` and the orchestrator keep them in `<scratch>/graph-kinds` and `<scratch>/graph-dialogs`.
  5. Renames, notes and files.

  The orchestrate skill runs it first after a compaction or in a new session. Then it starts `herdr:listen` again only where the user asked to watch an agent.

`start.sh` is the first command of the orchestrator, so the session file exists from the start. The session file also holds AFK, auto-merge and the recorded decisions. `resume.sh` prints them with the open events.

**Claude Code and Codex** do this through the hooks of the plugin (`hooks/hooks.json`; Codex only after you trust them):

- `PreCompact` writes a new block to `<session folder>/<name>.resume.md`.
- `SessionStart` with the `compact` matcher puts the block back into the chat.

Both do nothing outside the pane of the orchestrator (the session whose `pane` is `$HERDR_PANE_ID`). They never make the chat fail. In a pane whose agent has the name `graph` and no session file, the block still comes back and says why it has no session.

To compact by hand, give the summary a focus:

```text
/compact Keep: that I am the graph orchestrator (herdr-graph-engineering:orchestrate), my session name, and every user decision not yet written with lane.sh or session.sh. Lane and session state is in the files: after compacting, run resume.sh and follow it. Write a start command with <type>, never with a real type.
```

**OpenCode** does this through `opencode/herdr-graph.js`:

- `experimental.session.compacting` writes the snapshot.
- After `session.created` (a new orchestrator chat, not a subagent) and after `session.compacted`, the block goes back into the chat with every setting. It comes as a message that starts no turn.

Where no hook or plugin runs, run `bash <plugin>/scripts/resume.sh` after a compaction or in a new session; starting the orchestrate skill again does the same when its chat holds no block.

### Compacting at 40%

The orchestrator compacts by itself at 40% of its context. It compacts early and often, so the chat stays fast and the files hold the state.

It is opt-in. Only the user's command writes it: `/herdr-graph-engineering:auto-compact on`, or a yes to the startup question. No hook, `start.sh`, `resume.sh`, engine step, lane start or install writes it. A plugin cannot set this. Claude Code reads the setting only from its environment or from the `env` of a settings file, and plugins ship neither. Thus `autocompact.sh` prints how to set it and checks it. It writes only with `--write`.

| Client | Setting | Scope it to the orchestrator |
| --- | --- | --- |
| Claude Code | `CLAUDE_AUTOCOMPACT_PCT_OVERRIDE=40`. The documented meaning: the percentage of the auto-compact window at which auto-compaction starts. It can only lower the threshold. | Start only the orchestrator with it. Or `autocompact.sh --write` puts it in `<folder>/.claude/settings.local.json` of the folder the orchestrator starts in. It makes a backup first. It refuses the home folder, because there the file is the global settings. It refuses a `settings.local.json` the repository commits. When git does not ignore the file, it adds one line to `.git/info/exclude`, never to a `.gitignore`. |
| Codex | `model_auto_compact_token_limit`: a token count, 40% of the model's window (`--window`). | `codex -c model_auto_compact_token_limit=N` for the orchestrator only. |
| OpenCode | `compaction.reserved`: a token count kept free, 60% of the window (`--window`). OpenCode 1.19.4 has no share setting. It uses this value only for a model that declares an input limit. | The `opencode.json` of the folder the orchestrator starts in. |

The orchestrate skill runs `autocompact.sh check` at the start. When the setting is not on, the skill asks once, with "Compact at 40% (Recommended)" first. It records the answer as a standing answer, so there is no question after a compaction.

`/herdr-graph-engineering:auto-compact on [percentage]|off|status` (`autocompact.sh on|off|status --dir <folder>`) sets, removes or shows the setting at any time. Lane agents keep the default.

In Claude Code the `PreCompact` hook has no matcher. Thus it runs on an automatic compaction and on `/compact`. `SessionStart` with `compact` brings the block back in both cases.
