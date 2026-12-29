# Clients and requirements

Purpose: how each client (Claude Code, Codex, OpenCode) runs this plugin, what was tested, and what you must install.

Back to the [quick start](../README.md). All reference pages: [index](README.md).

## Clients

The orchestrator and each lane agent can be Claude Code, Codex or OpenCode.

A lane agent can also be `agy`, the Antigravity CLI of Google. The orchestrator cannot. What works there and what does not: [agy as a lane agent](agy.md).

| Client | Install |
| --- | --- |
| Claude Code | `claude plugin marketplace add Zugruul/development-skills`, then `claude plugin install herdr-graph-engineering@development-skills`. This also installs `herdr` |
| Codex | `codex plugin marketplace add Zugruul/development-skills`, `codex plugin add herdr@development-skills` and `codex plugin add herdr-graph-engineering@development-skills`. Codex installs no dependency by itself. Then open `/hooks` and trust the hooks of this plugin. Do this again after each update: until then, no hook runs |
| OpenCode | A clone, then `./install-skills.sh opencode --global`. This installs the skills and links `opencode/herdr-graph.js` into the plugin folder of OpenCode. Use `--global`: a lane agent works in a new worktree, and a project install does not reach it |

The graph side panel is a Herdr pane. It is the same for the three clients. It is the Ink panel (`panel/`) and needs Node.js 20 or later. Without Node.js 20, the pane shows a clear error that names what is missing. The old bash panel is removed. See `panel/README.md`.

Claude Code and Codex run `hooks/hooks.json`. OpenCode runs no command hooks. The OpenCode plugin turns its events into the same script calls:

| What | Claude Code | Codex | OpenCode |
| --- | --- | --- | --- |
| A lane agent's result at turn end | `Stop` hook | `Stop` hook | `session.idle` |
| Its question | `AskUserQuestion` hooks | `request_user_input` hooks, where Codex offers that tool. By default Codex asks in text; its result line and screen report the question | `question.*` events |
| Its permission request | `PermissionRequest` hook | `PermissionRequest` hook | `permission.asked` |
| An action that the client's own check refused | `PermissionDenied` hook (auto mode). It does not run when a `deny` rule of the settings refuses the action | **Codex has no such hook**. The lane shows as `stopped`, and the engine prompts the agent once | **OpenCode has no such event**. The same as Codex |
| Its client's own error | `StopFailure` hook | **Codex has no such hook**. The lane shows as `stopped` or from its screen, and the orchestrator reads the screen | `session.error` |
| The orchestrator must not leave a question unasked; the AFK reminder | `Stop`, `UserPromptSubmit` hooks | The same hooks | `session.idle`, `chat.message` |
| Waking the orchestrator | The waiter (`asyncRewake`) | **No waiter** (Codex ignores `asyncRewake`). The push of the Herdr plugin wakes it | The waiter, run by the OpenCode plugin. It sends the message through the API of OpenCode |
| The chat rules with the next message of the orchestrator | `UserPromptSubmit` hook | The same hook | `chat.message` |
| A foreground wait of 5 s or more in the orchestrator's chat is stopped | `PreToolUse` hook, exit 2. The way out: `run_in_background: true` | The same hook. Codex gives the hook the command only, so the hook cannot see a background terminal and stops each such wait. The way out: end the turn, or `CMD >FILE 2>&1 &` | `tool.execute.before` throws. The way out: `background: true`, where the shell tool has it, or end the turn |
| A long program whose result alone matters | Its background shell, for each client: [Where a task runs](../references/orchestrator-needs.md#where-a-task-runs) | The same table | The same table |
| A long program that a person watches | `terminal.sh side` opens a pane of Herdr beside the agent of the lane | The same script | The same script |
| A step that only the user can do | `terminal.sh` or `setup.sh` opens a pane of Herdr below the chat ([which one](../references/orchestrator-needs.md#which-screen)). The tool hook (`PreToolUse`) keeps each agent out of that pane, and stops the orchestrator when it makes such a pane by hand | The same script and the same hook | The same script; the plugin runs the same check before each tool call |
| The resume block after a compaction | `PreCompact`, `SessionStart` hooks | The same hooks | The compaction events |
| Asking you (TL;DR first: a short question, the detail one step away) | `AskUserQuestion`, with the detail in the preview of each option | A numbered block that ends the turn, with the detail in a details file that it names | `question`, with the detail in a details file that it names |

An OpenCode agent works also without the OpenCode plugin:

- Its result file and its screen report its state, as for each client without hooks.
- The Herdr plugin wakes an orchestrator when it can read its input box. Otherwise it notifies you.
- You run `resume.sh` by hand.

The push types only into an input box that it can recognise by its `❯` or `›` prompt. Nobody checked the push against the screen of OpenCode. Thus, use the OpenCode plugin to wake an OpenCode orchestrator.

**`atomic` lanes** are YAML, bash and skill text. They are the same for all three clients. The implementer's `git push` runs under the permission mode of each client, and that mode can stop it. The lane then waits on that question. Tests used only local repositories, a stub `herdr` and a stub `gh`. It was **not run** with a real Claude Code, Codex or OpenCode agent: that needs a test repository on GitHub that its owner approves. It was not run against GitHub itself, a fork included.

The Herdr panel is a Herdr pane. The same Node program runs it for all three clients. It reads lane files and never talks to a client. The hermetic tests cover it. No run with a real client was made, because no client takes part.

**The guided set-up** ([guided-setup.md](../references/guided-setup.md)) is a Herdr pane with a Node program. It is the same for the three clients. Each client opens it with `setup.sh`, and its end wakes the orchestrator as each other event does. The guard that keeps agents out of the pane is in the `PreToolUse` hook of Claude Code and Codex, and in `tool.execute.before` of OpenCode. In Codex it runs only after you trust the hooks. Hermetic tests cover the screen in a pseudo terminal and the guard with the call of each client. It was **not run** with a real client: the set-up needs a person and a live Herdr.

**The browser check** (`browser-validator`, [Browser check](lane-types.md#browser-check)) uses the browser tool of the client that its agent runs in:

| Client | Browser tool |
| --- | --- |
| Claude Code | The Playwright MCP tools, else Claude in Chrome |
| Codex | A Playwright MCP server in its `config.toml` |
| OpenCode | A Playwright MCP server in `opencode.json` |
| Any client | A `playwright` command that is already installed |

A client with no browser tool ends the check `blocked`, never `fail`, and the lane goes on. The orchestrator may offer to run the check again with another kind. Tests used only the hermetic suite: the role text, the node, the result words, and the env wait with a stub `gh`. It was **not run** with a real client that drives a real browser.

For Herdr to read the state of an agent natively, also run `herdr integration install <kind>` one time for each client.

**Tested** (2026-11, isolated config folders, a local mock model, a stub `herdr`):

| Client | Version | What was tested |
| --- | --- | --- |
| Claude Code | 2.1.332 | Lane claim from `Stop` |
| Codex | 0.165.0 | The hooks loaded, lane claim, the unasked-question block |
| OpenCode | 1.19.4 | Lane, question and permission claims, the unasked-question block, the waiter, the AFK reminder and the resume block |
| agy | 1.5.32 | With the real model, in a temporary repository: the trust dialog, a read role and a write role, a reopen by conversation id, the screen, the tokens. No lane ran end to end |

Not run with a real client:

- The question, permission and compaction hooks of Codex. They loaded and are documented.
- The `session.error` event of OpenCode. A fake client tested it.

The plugin targets OpenCode 1.x. The plugin API that the newer documentation of OpenCode describes is not tested.

## Requirements

- The `herdr` plugin.
- The `herdr` binary. The agent runs inside a Herdr pane.
- `bash` 3.2 or later (the macOS default; WSL on Windows).
- `jq`, `yq` ([mikefarah/yq](https://github.com/mikefarah/yq) v4) and `git`.
- `gh` for pull requests.
- Node.js 20 or later for the [Herdr panel](panel.md) and for the screen of a guided set-up. Without it, the orchestrator gives the steps in the chat.

The scripts of the plugin use no Python. The OpenCode plugin is JavaScript that only calls the bash scripts; its tests need `node`.
