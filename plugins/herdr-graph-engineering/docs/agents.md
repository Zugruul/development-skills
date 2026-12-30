# Agents

Purpose: which agent kind runs a node, startup dialogs, adopting an agent, and what the orchestrator may do alone.

Back to the [quick start](../README.md). All reference pages: [index](README.md).

## Agent kinds

A role lists kinds in order of preference (`kind: [claude, codex, opencode]`). The orchestrator never picks a kind silently. Before each agent node:

1. It runs `kind.sh --role R --repo <repo> --lane <lane> --list`. Every pick for the node carries the same `--repo` and `--lane`: they choose the `preferred-agents` scope.
2. It takes the recommended kind of the installed ones, and says it. You can name another. A kind is installed when `herdr agent start --help` supports it and its executable is on PATH. `agy` runs only when you name it, and it must be signed in ([agy](agy.md)).
3. It puts the recommended kind first, with the reason.

Rules for the choice:

- For a reviewing role, the recommended kind is different from the implementer's kind (`--not`). The implementer's kind is still offered, marked same-model. A pick of it runs only when you chose it (`--same-kind-ok`); the engine refuses a chosen or pinned same kind while another kind is allowed (`SAME KIND`).
- You can make a choice **standing** for the session, for example "use opencode for reviews from now on". `kind.sh --remember` records it. Later lanes use it and do not ask, unless that kind is gone.
- An agent can fail to start or to work, for example with an expired provider login or a dialog it cannot pass. Then you get every other installed kind (`--without` the failed one).

### Your own agent commands

You may run a client through a command of your own, for example `claude-enterprise` (another account) or `claude-unsloth` (a local model in Claude Code). Register it on each computer that has it, with the CLI schema it follows (`claude`, `codex` or `opencode`):

```bash
bash scripts/kind.sh register claude-unsloth --schema claude
bash scripts/kind.sh register codex-work --schema codex --command /opt/tools/codex-work
bash scripts/kind.sh commands
bash scripts/kind.sh unregister claude-unsloth
```

In a chat: `/herdr-graph-engineering:kind-register claude-unsloth claude` and `/herdr-graph-engineering:kind-unregister claude-unsloth` (OpenCode: `kind-register`, `kind-unregister`).

Then use the name where a kind goes: `engine.sh start --kind claude-unsloth`, `/herdr-graph-engineering:preferred-agents claude-unsloth only`, a role's `kind:` list. The agent gets the arguments, the brief, the hooks and the resume of its schema's kind. As for every kind, `--kind` counts for one start: for a retry too, name it in `preferred-agents`.

**The command must be an executable on PATH** (or an absolute path). A shell alias or function from `.zshrc` or `.bashrc` is not found. Write a small script instead, for example `~/.local/bin/claude-unsloth`, and make it executable (`chmod +x`):

```bash
#!/usr/bin/env bash
export ANTHROPIC_BASE_URL="http://localhost:8000"
exec claude "$@"
```

Set the environment that your setup needs. `"$@"` passes on the arguments of the engine.

- **A missing command.** The start is refused (`NOT INSTALLED`); the plain client never runs in its place.
- **How it starts.** Herdr starts only its own kinds. So the engine first sets an alias in the new pane (`alias claude=<your command>`), and Herdr then starts `claude` there. This needs bash, zsh or fish. An agent that Herdr itself brings back after a restart of its server runs the plain client: use `reopen.sh` or a new start for it.
- **It runs only when you name it.** The list shows it as `on-request`. In a review it counts as its schema's kind. The agent's name, the lane's `kind` and the panel show the schema's kind; the lane's history and its agent entry name the command.
- **Protected data.** No data-rules profile covers a registered command, so work with a data mark never runs on it. A [profile](../references/data-rules.md) is the other way to use a second account: the same client with another environment.
- **Where it is stored:** `~/.config/herdr-graph/agent-commands.json`, names and commands only. After `unregister`, a setting that still names it gives a `WARNING`, as for a kind that is not installed.
- Extra parameters for a command are not supported yet; they may come later.

### Model, effort and folders

- `model:` in the front matter of a role reaches claude, codex, opencode and agy.
- A lane can set its own model. `--input model=M` sets the model of every agent node of the lane, and `--input model.<node>=M` the model of one node. The node entry wins over the lane entry, and the lane entry wins over the role's `model:`. `lane.sh set --lane L --key model[.<node>] --value M` changes it later, also on a queued lane; `--value ""` clears it. The next start, retry or reopen of the node uses it (`kind.sh --model`: claude `--model`, codex and opencode `-m`, agy `--model`). A running agent the lane owns is switched by the same command: it types `/model` into its pane and reports whether the screen confirms it (Claude Code, Codex, agy; OpenCode has no such command, so its agent keeps its model). Claude Code and agy also save it as your default for new sessions. `lane.sh show` and `status.sh --text` show the override. Example: the repository's roles (`.herdr-graph/roles/`) say `model: sonnet`, and one hard lane runs its implementer on opus:

  ```bash
  lane.sh new --lane core-perf --pattern solo --idea "..." --input model.impl=opus
  ```
- `effort:` (one word, such as `low`) reaches only agy. For another kind `kind.sh` prints a `NOTE`.
- The lane input `add_dirs` (absolute paths with `,` between them) gives the agents of the lane more folders. It reaches claude, codex and agy as `--add-dir`. `kind.sh` prints a `WARNING` for a path with a space, a path that is no folder, and for opencode, which has no such option.

### Preferred agents

`/herdr-graph-engineering:preferred-agents` (the `preferred-agents` setting) limits which kinds run which scenario, for the session, one repository or one lane (the narrowest wins). By default every installed kind may run. Examples:

| Command | Effect |
| --- | --- |
| `/herdr-graph-engineering:preferred-agents claude only` | every role claude |
| `/herdr-graph-engineering:preferred-agents claude except review` | every role claude; a review any other installed kind |
| `/herdr-graph-engineering:preferred-agents claude; review: codex` | every role claude; a review only codex |
| `/herdr-graph-engineering:preferred-agents claude; second-opinion: any other` | every role claude; a second opinion another kind (without it, the second opinion is a fresh agent of any allowed kind, also claude) |
| `/herdr-graph-engineering:preferred-agents status` / `clear` | show it / every installed kind again |

Scenarios are the role groups `impl`, `review`, `plan`, `investigate`, `monitor`, plus `second-opinion`, a role's exact name and `<lane type> lanes`. The full grammar is in the `settings` skill.

- `kind.sh` obeys it for every pick: the list it offers, the recommended kind, `--kind`, the standing kind (`STANDING-UNAVAILABLE` outside it) and `--remember` (`NOT PREFERRED`). The engine passes the lane, so lane and lane-type entries apply; the orchestrator passes `--repo` and `--lane` to every call (list, remember, pick, replacement). It prints `PREFERRED <kinds> (<scope>, <entry>)`.
- A kind in the list that is not installed is ignored with a `WARNING`. When no listed kind is installed, `kind.sh` says `NO KIND` and nothing starts: never a kind outside the list.
- When the list leaves a review only the implementer's kind (for example `claude only`), a fresh agent of that kind runs the review, never the implementer's own agent. `kind.sh` prints `DIVERSITY-OFF` and the engine notes `kind diversity off` in the lane.

Read roles (`investigator`, `reviewer`, `pr-reviewer`, `planner`) run in the normal mode of each kind. The read-only modes of the CLIs stop two things these roles must do:

- write the report or draft to a file outside the checkout;
- run the tests.

The `browser-checker` role is a read role too. It checks a front-end change in a real browser with a throwaway harness:

- the real server template of the page, rendered with fixture data;
- its real client script and libraries;
- only the AJAX or `fetch` layer stubbed;
- served on 127.0.0.1 and driven with Playwright.

The harness stays outside the checkout. A lane gets it as a `browser-check` node after the gate. No shipped pattern has one, because a pattern cannot test which files a change touches. The orchestrator adds the node to the graph of the lane and offers it as `custom` (`references/browser-check.md`). The check adds to an end-to-end test. It is correct only while the stub answers like the real endpoint.

Three lane inputs add a video. All three are off by default:

| Input | Values | What it does |
| --- | --- | --- |
| `record_video` | `on` | Records the Playwright run beside the report. |
| `video_post` | `description`, `comment`, `both` | Adds the video to the pull request of the lane. |
| `video_host` | `branch` (the orphan branch `herdr-graph-media`), `release` (a draft release asset), `local` (no upload) | Says where the video goes. The default is `release`. |

Nothing is posted unless `record_video=on` and `video_post` names a place. No recorder runs after the node ends.

The `fetcher` role is a read role for data requests. A lane whose profile may not read a marked source writes `NEED DATA: <source> | <what> | <why>`. After the user allows it, `fetch.sh` starts a fetcher in the lane's workspace, in its own tab, on a profile that may read the source. It fetches only what the request names and writes only the anonymized inbox file. Then it is disposed of. All the rules: [data requests](../references/data-rules.md).

| Kind | CLI read-only mode | Why it is not used |
|---|---|---|
| claude | `--disallowedTools Edit Write NotebookEdit` | It blocks the Write tool, so the agent can write the report only through the shell. A path-scoped deny (`Edit(./**)`) needs shell quoting that the start path does not guarantee. |
| opencode | `--agent plan` | The plan agent cannot write the draft file or run tests. A pr-reviewer ended with `RESULT: question` and no draft. |
| codex | `--sandbox read-only` | It cannot write the report or the temporary files that tests make. |
| agy | `--mode plan` | It is an instruction to the model, not a lock. agy gets a deny rule on the checkout instead ([read roles in agy](agy.md#read-roles)). |
| any other | none known | |

The guard has two parts:

- the read-only rules of the role, in its brief;
- the check of the orchestrator that the checkout is unchanged. It notes `HEAD` and `git status --porcelain` before the node and compares them after. Any change fails the node.

For a read role, `kind.sh` prints `GUARD brief` to say this. For agy it prints `GUARD agy` when agy itself refuses a write in the checkout. The check of the orchestrator stays.

### Startup dialogs

A new agent often stops before its brief. Examples:

- folder trust;
- imports of instruction files from outside the checkout;
- a login.

The orchestrator relays each dialog exactly, with the lane and the node. It answers only as you say. It offers a **standing answer** for the session, for example "allow external CLAUDE.md imports for lanes in this repository". Then the same dialog in later lanes does not come back to you.

A permission prompt is different, also at the start (opencode asks to read `~/.claude` or `~`). Only you answer it, in the pane of the agent. No standing answer counts for it, and AFK does not answer it. The lane shows under NEEDS YOU with `[focus]`, which goes to that pane.

The engine answers the folder trust dialog itself when you gave a standing answer **for that repository**: one recorded for the repository (`--repo`), or a text that names its folder or its path. An answer for another repository, or a text that names none, does not count, and the engine asks you. The engine reads the screen first. It presses a key only when the screen shows that dialog with the choice to trust selected. For another dialog, or a screen that it cannot read, it presses nothing and asks you.

### An agent that waits for its brief

A node runs only after its agent got the brief. Before that the node is `starting`, and the panel and `engine.sh why` say `waits for its brief`. While the start runs, they also say so, and for how long: `its start runs 2m; waits for its brief`.

A start runs in the background, so other engine commands do not wait for it:

- At most 3 agent starts run at the same time on your computer. For another lane, `engine.sh why` says `3 agent starts run now`. That lane starts when one of them ends. To change the limit, set `HERDR_GRAPH_START_JOBS`.
- A start that runs longer than 300 seconds is stopped, and you get an event. Then it goes on. To change this time, set `HERDR_GRAPH_START_LIMIT`.
- The worktree of a queued lane is made by a job of the same kind. Its limit is 600 seconds (`HERDR_GRAPH_LANE_START_LIMIT`). See [Lane types](lane-types.md).
- When you pause the lane during a start, the agent gets no brief until you resume the lane.
- When you close the lane during a start, the start stops first, and its agent is closed with the lane.

A start can stop halfway, for example when the computer restarts. The next step goes on from the last finished one: it uses the same agent, writes the complete brief and sends it once. You do nothing.

The engine does not send the brief when:

- the input box of the agent holds text: your words stay as they are, and the brief waits until the box is empty;
- an earlier send was not confirmed: the agent may have the brief, so it never gets it a second time by itself;
- the lane is paused, or the node may not run now;
- you reopened or adopted the agent.

When a brief that should go out waits for more than 2 minutes, NEEDS YOU shows `Brief not sent: <lane> <node>` with the reason. The entry goes away when the node runs.

A brief without the lane's own text is never sent. The start is refused before an agent is made, and the message names the missing file.

## Adopting an agent

`adopt.sh --agent A --idea T --access read|write` makes a one-node lane around an agent that you started yourself. It:

- refuses an agent that a lane already records;
- refuses a second writer in a checkout;
- records no tab, so nothing closes it;
- keeps `HEAD` and the status of a read adoption as its baseline;
- sends the agent the result protocol once, when the agent is not blocked.

Cleanup of an adopted lane closes the record only.

Agents are adopted only when you ask. The orchestrator adopts the agents you name. For "all", it shows the list and gets your yes first.

`adopt.sh` is for an agent that still works. For an agent that already finished, the orchestrator checks its evidence, sends it nothing and records it with the `adopt` pattern. That lane has no branch, workspace or tab. It is done at once and closes with your yes (engine.sh close). You cannot adopt an agent in a folder outside git.

## What the orchestrator may do alone

It may start agents and gates, retry within the limit of a pattern, commit, and push the lane branch.

It never opens or edits a pull request. The one exception is an `atomic` lane: its empty commit, its draft pull request and the pushes of its agent, only after your answer to its lane type question. In other lanes, the implementer of the lane pushes its own branch and opens or updates the **draft** pull request, by the conventions of the repository. It never pushes the default branch and never forces a push.

In Claude Code, Codex and OpenCode, the agent uses your own git credentials and `gh` login in its pane. The permission rules of that client apply. The `workspace-write` sandbox of Codex blocks the network until you approve the command or allow it in your configuration. When the push or `gh` fails, the agent says why, and the lane waits on that question ([references/brief-format.md](../references/brief-format.md)).

The orchestrator asks before it:

- marks a pull request ready;
- posts anywhere;
- touches anything outside the lane.

It never merges, unless auto-merge is on for the lane. Then it merges only through `merge.sh`. It never approves, force-pushes or deletes a branch.
