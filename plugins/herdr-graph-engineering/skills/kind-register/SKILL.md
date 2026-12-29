---
name: kind-register
description: Registers an agent command of the user's own as an agent kind of this computer for the graph engineering engine - a wrapper such as claude-unsloth (a local model) or claude-enterprise (another account) that follows the CLI schema of claude, codex or opencode - and lists the registered ones. Use for '/herdr-graph-engineering:kind-register claude-unsloth claude', '/herdr-graph-engineering:kind-register codex-work codex /opt/tools/codex-work', '/herdr-graph-engineering:kind-register', 'register claude-unsloth as an agent', 'list my agent commands'. Requires jq.
allowed-tools: Bash
---

# Register an agent command

**Clients.** If this skill folder is a symlink (an install by the repository's `./install-skills.sh`), take `../../` from the folder it links to (`cd -P <this skill folder> && pwd` prints it). Only Claude Code fills in the argument placeholder: in a client that leaves that placeholder as it is, take the argument from the user's message. OpenCode lists this skill as `kind-register`.

Paths are relative to this `SKILL.md`. The argument is `$ARGUMENTS`: `<name> [schema] [command]`. Run it only on the user's own words.

| Argument | Run |
| --- | --- |
| `<name> <schema>` | `bash "../../scripts/kind.sh" register <name> --schema <schema>` |
| `<name> <schema> <command>` | the same with `--command <command>` (an executable name or an absolute path, no arguments) |
| nothing, or `list` | `bash "../../scripts/kind.sh" commands` |

**The command must be an executable on PATH** (or an absolute path). A shell alias or function from `.zshrc` or `.bashrc` is not found. When the user has one, show the small script that works instead, for example `~/.local/bin/claude-unsloth`, made executable with `chmod +x`:

```bash
#!/usr/bin/env bash
export ANTHROPIC_BASE_URL="http://localhost:8000"
exec claude "$@"
```

The environment is the user's own: ask for it, and never write a key or token into the script.

- The schema is `claude`, `codex` or `opencode`: the client whose arguments the command takes. When the user gives none and the name starts with one of them (`claude-unsloth`), take that one and say so. Otherwise ask in one short line.
- Show the script's lines as they are. `NOT REGISTERED` says what to change. `NOTE NOT INSTALLED` means that the command is no executable on this computer yet (see above).
- After it is registered, say how to use it: `engine.sh start --lane L --node N --kind <name>` for one start, or `/herdr-graph-engineering:preferred-agents <name> only`. It runs only when the user names it. Set neither yourself.
- Extra parameters are not supported yet. All the rules: `../../docs/agents.md`, "Your own agent commands". To remove one: the `kind-unregister` skill.
