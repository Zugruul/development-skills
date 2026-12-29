## Change a lane's model

Only on the user's ask ("use sonnet for this lane", "move lane X to haiku", "switch that agent to opus"), also inside a steer. Never by your own choice. The same for Claude Code, Codex, OpenCode and agy agents.

1. The node: the running one (`lane.sh show --lane L`); the whole lane is `--key model`.
2. The id: a family name is enough for Claude Code (`sonnet`, `opus`, `haiku`, `fable`; a full id such as `claude-sonnet-5-6[1m]` when the user names one). Codex, OpenCode and agy take their own ids: `codex debug models`, `opencode models`, `agy models`.
3. `lane.sh set --lane L --key model.<node> --value M`. It stores the model and switches the running agent. A queued lane or a step not started yet: that is all.
4. Read the `MODEL <lane> <node> <M> (...)` line. `not switched` or `not confirmed`: tell the user why (not confirmed: read the pane first). Pass a `NOTE:` line on.
5. New instructions in the same ask: send them in the same turn with `brief.sh send --steer`.

Never stop the agent, start the step again or ask the user to type the command for this.

