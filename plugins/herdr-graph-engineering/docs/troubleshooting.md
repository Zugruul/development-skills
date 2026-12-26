# Troubleshooting

Purpose: find a symptom, read its cause, apply the fix.

Back to the [quick start](../README.md). All reference pages: [index](README.md).

Run `bash scripts/drift.sh` first for most problems. It prints each place where lane files, live agents and gates disagree. It also prints the command that fixes each one. It never writes a lane file.

## Install and start

| Symptom | Cause | Fix |
| --- | --- | --- |
| The orchestrator stops with `HERDR UNAVAILABLE`: `this agent is not running inside a Herdr pane`. | The client does not run inside a pane of the Herdr TUI. The Herdr desktop app (`herdr-app`, on herdr-core) is a separate product: the plugin does not run in it yet. | Start the Herdr TUI. Start the client in a Herdr pane. |
| The orchestrator stops with `HERDR UNAVAILABLE: no herdr binary found`. | No herdr binary in `HERDR_BIN`, on `PATH` (`herdr`, `herdr.exe`), in `HERDR_BIN_PATH`, in `~/.local/bin`, or on Windows in `%LOCALAPPDATA%\Programs\Herdr\bin` or the newest `%USERPROFILE%\.herdr\packages\standalone\releases` folder. The message names each place. | Install the Herdr TUI: `curl -fsSL https://herdr.dev/install.sh \| sh` (Linux, macOS, WSL) or `powershell -ExecutionPolicy Bypass -c "irm https://herdr.dev/install.ps1 \| iex"` (Windows). Or set `HERDR_BIN` to the binary. A Windows path works in Git Bash. |
| The orchestrator stops with `MISSING TOOLS`. | `jq`, `yq` or `git` is not on `PATH`. | Install the missing tool. `yq` must be [mikefarah/yq](https://github.com/mikefarah/yq) v4. |
| In Codex, the `herdr:` skills are missing. | Codex does not install a plugin's dependencies. | Run `codex plugin add herdr@development-skills`. |
| In Codex, no hook runs. | Codex runs plugin hooks only after you trust them. | Open `/hooks` and trust this plugin's hooks. Do it again after each update. |
| In OpenCode, a lane agent does not find the skills. | The skills were installed in one project only. A lane works in a new worktree. | Run `./install-skills.sh opencode --global`. |
| Herdr does not show an agent's state. | The Herdr integration for that client is not installed. | Run `herdr integration install <kind>` once for each client. |

## The panel

| Symptom | Cause | Fix |
| --- | --- | --- |
| The panel pane shows an error and closes on a key. | Node.js 20 or later is not on `PATH`, or the bundle `panel/dist/panel.mjs` is missing. | Install Node.js 20 or later. Read the error: it names what is missing. |
| PREFIX then Alt+G does nothing. | The key binding is not in your Herdr `config.toml`. Installing the plugin does not add it. | Run `bash scripts/install-keys.sh --write`, then `herdr server reload-config`. |
| PREFIX then Alt+G still does nothing. | Your terminal does not send Alt as Meta. | Set your terminal to send Alt as Meta. |
| The key help shows `custom command` for the shortcut. | The binding has no `description`. | Run `bash scripts/install-keys.sh --write`. It adds the missing description. |
| `install-keys.sh --write` refuses. | `prefix+alt+g` or `prefix+alt+d` is bound to something else. | Bind `herdr-graph-engineering.graph.toggle` (or `.data-toggle`) to a free key by hand. The other key is still written. |
| PREFIX then Alt+D does nothing. | The data pane binding is not in your Herdr `config.toml`. | Run `bash scripts/install-keys.sh --write`, then `herdr server reload-config`. |
| The panel shows `GitHub facts stale ... (rate limited ...)`. | GitHub returned a rate limit. Every `gh` call of the plugin waits. | Wait. Nothing retries in a loop. To see which limit, read `~/.local/state/herdr-graph/gh/limits.log`. See [What the limit was](github.md#what-the-limit-was). |
| The panel shows `GitHub facts stale ... (network error ...)`. | GitHub could not be reached: no connection, DNS, a timeout or a 5xx answer. It is no limit. | Check the network. The next try comes after 2 minutes at most. |
| A repository's lanes do not show. | The panel and the orchestrator see a different `XDG_STATE_HOME`. | Start both with the same `XDG_STATE_HOME`. See [Files and state](files-and-state.md#which-repositories-are-shown). |

## Herdr's own lists

| Symptom | Cause | Fix |
| --- | --- | --- |
| The spaces list shows no epics. | The text is not in your Herdr configuration. | Run `bash scripts/herdr-lists.sh config` and follow it. See [Epics in Herdr's own lists](herdr-lists.md). |
| The spaces list is empty or shows empty rows. | The text is there, but the Herdr plugin is missing or disabled, so nothing fills the rows. | Enable the plugin, then run `bash scripts/herdr-lists.sh write`. Or remove the text. |
| The epics show, but in a wrong order, with a heading twice. | Neither `perl` nor Node.js is on `PATH`. Herdr takes the order only on its socket. | Install one of them. |
| The tasks of a repository have an icon, but no epic. | The space of the repository itself is closed. Herdr then draws no group. | Open a space in the main checkout of the repository. |
| The names are cut too early or too late after you dragged the edge of the sidebar. | Herdr sends no event for that. | Wait for the next change, or run `bash scripts/herdr-lists.sh write`. |

## Lanes and gates

| Symptom | Cause | Fix |
| --- | --- | --- |
| A gate shows under NEEDS YOU. | Its process is gone, its output stopped for `HERDR_GRAPH_GATE_STALL` minutes (10), or it finished without a record. | Run `bash scripts/drift.sh`. Run the command it prints. |
| A queued lane does not start; the engine prints `DO <lane> start-queued; why: ...`. | `herdr worktree create` failed. The tick does not try again by itself. | Fix the cause in `.queue.error`. Then set a new start condition: `lane.sh set --lane L --key after --value now`. |
| A lane shows under NEEDS YOU with `The start of this lane did not end in 3 min: ...`. | The text names the cause: a worktree that is not ready, an agent that did not start, or the folder trust dialog of its client. | Run the command in the text. `bash scripts/engine.sh start --lane L` stops what hangs and goes on from what is there. |
| A queued lane does not start: `workspace <id> is open on <folder> and is not of this lane`. | Another person or tool opened a workspace on the checkout of the lane's branch. The engine never takes it. | Close that workspace. Then run `bash scripts/engine.sh start --lane L`. |
| NEEDS YOU shows `Brief not sent: <lane> <node>`. | The agent is there, but the engine could not send its brief: its input box holds text, or a send was not confirmed. | Look at the named pane. Send or clear the text in the box: the engine then sends the brief. If a send was not confirmed and the agent does not have the brief, close the pane: a fresh agent starts. |
| A start is refused with `the lane's own text is missing: ...`. | The brief file of the lane is gone or empty. | Write the named file again. Then run `bash scripts/engine.sh start --lane L --node N`. |
| You do not know why a lane waits. | | Run `bash scripts/engine.sh why --lane L`. |
| A command fails with exit 76, `GitHub calls wait: ...`. | The text after `wait:` says why: a limit, a network error, or no free token in the rate budget for `HERDR_GRAPH_GH_WAIT` seconds (20). | Wait and run it again. See [GitHub calls](github.md). |
| `dispose.sh` refuses with `NOT DISPOSED: feedback due`, and the engine prints `DO <lane> feedback due: ...`. | The feedback loop is on and the lane's notes are not collected. | Let the orchestrator collect the notes. See [Feedback loop](feedback-loop.md). |
| Cleanup prints a `LEFTOVER` line. | Another tool kept files in git's record folder of the worktree. | This is not a failure. Run the `rm -r` command in the line if you want to tidy it. |
| No Herdr notification shows. | Herdr's default config has `shown: false`. | Change your Herdr config. `notify.sh list` says when this is the cause. |

## The orchestrator

| Symptom | Cause | Fix |
| --- | --- | --- |
| After a compaction, the orchestrator does not know its lanes. | No hook or plugin brought the resume block back. | Run `bash <plugin>/scripts/resume.sh`, or start the orchestrate skill again. |
| After an update, new skills or hooks do not work. | The chat still has the old plugin loaded. | Restart the orchestrator chat. In Claude Code you can use `/reload-plugins`. In Codex, trust the changed hooks. |
| The orchestrator's command ends with `STOPPED by chat rules`. | The command waits 5 s or more in the foreground, and the chat could not answer you meanwhile. | Nothing: the chat runs it in the background or ends its turn. To turn the hook off: `/herdr-graph-engineering:settings wait-guard off`. |
| After an update, the orchestrator still runs a plain `sleep` in the foreground. | The chat still has hook files from before the chat rules. They miss a command that names no `herdr`. | `/reload-plugins` in Claude Code, a new chat in Codex (trust the hooks again), a new start of OpenCode. |
| An OpenCode orchestrator is not woken. | The push was not checked against OpenCode's screen. | Install the OpenCode plugin (`opencode/herdr-graph.js`) with `install-skills.sh`. |
| A Codex orchestrator is not woken. | Codex has no waiter. Only the Herdr plugin's push wakes it. | Install the Herdr plugin. See [The Herdr panel](panel.md). |
