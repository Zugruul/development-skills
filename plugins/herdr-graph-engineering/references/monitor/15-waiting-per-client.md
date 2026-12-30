## Waiting, per client

Never a foreground sleep loop.

| Client | How the agent waits between checks |
| --- | --- |
| Claude Code | the Monitor tool, or a background command (`run_in_background`) that wakes it when it ends |
| Codex | one shell call per check with its own timeout (`sleep 300`), never a loop that holds the turn for hours |
| OpenCode | the same as Codex |
| Antigravity (`agy`) | a command that goes on as a task (`sleep 300`); its end wakes it |

Feeders do not depend on the client: the engine starts them with bash, and `feeder.sh check` is one bash command in Claude Code, Codex and OpenCode alike.

