# Clients and requirements

Purpose: how each client (Claude Code, Codex, OpenCode) runs this plugin, what was tested, and what you must install.

Back to the [quick start](../README.md). All reference pages: [index](README.md).

## Clients

The orchestrator and every lane agent can each be Claude Code, Codex or OpenCode.

| Client | Install |
| --- | --- |
| Claude Code | `claude plugin marketplace add Zugruul/development-skills`, then `claude plugin install herdr-graph-engineering@development-skills` (installs `herdr` too) |
| Codex | `codex plugin marketplace add Zugruul/development-skills`, `codex plugin add herdr@development-skills` and `codex plugin add herdr-graph-engineering@development-skills` (Codex installs no dependency by itself). Then open `/hooks` and trust this plugin's hooks, and again after an update: until then none of them runs |
| OpenCode | a clone, then `./install-skills.sh opencode --global`: the skills, and `opencode/herdr-graph.js` linked into OpenCode's plugin folder. Use `--global`: a lane agent works in a new worktree, which a project install does not reach |

The graph side panel is a Herdr pane, the same for the three clients. It is the Ink panel (`panel/`) and needs Node.js 20 or later; without it the pane shows a clear error that names what is missing. The old bash panel is removed. See `panel/README.md`.

Claude Code and Codex run `hooks/hooks.json`. OpenCode runs no command hooks, so the OpenCode plugin turns its events into the same script calls:

| What | Claude Code | Codex | OpenCode |
| --- | --- | --- | --- |
| A lane agent's result at turn end | `Stop` hook | `Stop` hook | `session.idle` |
| Its question | `AskUserQuestion` hooks | `request_user_input` hooks, where Codex offers that tool; by default it asks in text, which its result line and screen report | `question.*` events |
| Its permission request | `PermissionRequest` hook | `PermissionRequest` hook | `permission.asked` |
| Its client's own error | `StopFailure` hook | **Codex has no such hook**: the lane shows as `stopped` or from its screen, and the orchestrator reads the screen | `session.error` |
| The orchestrator may not leave a question unasked; the AFK reminder | `Stop`, `UserPromptSubmit` hooks | the same hooks | `session.idle`, `chat.message` |
| Waking the orchestrator | the waiter (`asyncRewake`) | **no waiter** (Codex ignores `asyncRewake`): the Herdr plugin's push | the waiter, run by the OpenCode plugin, which sends the message through OpenCode's API |
| The resume block after a compaction | `PreCompact`, `SessionStart` hooks | the same hooks | the compaction events |
| Asking you (TL;DR first: a short question, the detail one step away) | `AskUserQuestion`, the detail in each option's preview | a numbered block that ends the turn, the detail in a details file it names | `question`, the detail in a details file it names |

Without the OpenCode plugin, an OpenCode agent still works: its result file and its screen report (as for any client without hooks), the Herdr plugin wakes an orchestrator when it can read its input box and otherwise notifies you, and `resume.sh` is run by hand. The push types only into an input box it can recognise by its `❯` or `›` prompt; it was not checked against OpenCode's screen, so count on the plugin to wake an OpenCode orchestrator.

**`atomic` lanes** are YAML, bash and skill text, the same for all three clients. The implementer's `git push` runs under each client's own permission mode, which can stop it: the lane then waits on that question. Tested with local repositories, a stub `herdr` and a stub `gh` only: **not run** with a real Claude Code, Codex or OpenCode agent (it needs a test repository on GitHub that its owner approves), and not against GitHub itself, a fork included.

The Herdr panel is a Herdr pane run by the same Node program for all three clients: it reads lane files and never talks to a client. The hermetic tests cover it; no run with a real client was made, because no client takes part.


**The browser check** (`browser-validator`, [Browser check](lane-types.md#browser-check)) uses the browser tool of the client its agent runs in: Claude Code, the Playwright MCP tools, else Claude in Chrome; Codex, a Playwright MCP server in its `config.toml`; OpenCode, a Playwright MCP server in `opencode.json`; any client, a `playwright` command already installed. A client with no browser tool ends the check `blocked`, never `fail`, and the lane goes on; the orchestrator may offer to run it again with another kind. Tested with the hermetic suite only (role text, the node, the result words, the env wait with a stub `gh`): **not run** with a real client driving a real browser.

For Herdr to read an agent's state natively, also run `herdr integration install <kind>` once for each client.

**Tested** (2026-11, isolated config folders, a local mock model, a stub `herdr`): Claude Code 2.1.332: lane claim from `Stop`. Codex 0.165.0: the hooks loaded, lane claim, the unasked-question block. OpenCode 1.19.4: lane, question and permission claims, the unasked-question block, the waiter, the AFK reminder and the resume block. Not run with a real client: Codex's question, permission and compaction hooks (loaded, documented), and OpenCode's `session.error` (tested with a fake client). The plugin targets OpenCode 1.x; the plugin API that OpenCode's newer documentation describes is not tested.

## Requirements

The `herdr` plugin, the `herdr` binary (the agent runs inside a Herdr pane), `bash` 3.2 or later (macOS default; WSL on Windows), `jq`, `yq` ([mikefarah/yq](https://github.com/mikefarah/yq) v4) and `git`; `gh` for pull requests. Node.js 20 or later for the [Herdr panel](panel.md). No Python in the plugin's scripts. (The OpenCode plugin is JavaScript that only calls the bash scripts; its tests need `node`.)
