---
name: kind-unregister
description: Removes an agent command that was registered as an agent kind of this computer for the graph engineering engine (kind-register), such as claude-unsloth or claude-enterprise. The command itself stays installed. Use for '/herdr-graph-engineering:kind-unregister claude-unsloth', 'unregister claude-unsloth', 'remove my claude-enterprise agent kind'. Requires jq.
allowed-tools: Bash
---

# Unregister an agent command

**Clients.** If this skill folder is a symlink (an install by the repository's `./install-skills.sh`), take `../../` from the folder it links to (`cd -P <this skill folder> && pwd` prints it). Only Claude Code fills in the argument placeholder: in a client that leaves that placeholder as it is, take the argument from the user's message. OpenCode lists this skill as `kind-unregister`.

Paths are relative to this `SKILL.md`. The argument is `$ARGUMENTS`: the registered name. Run it only on the user's own words.

1. With a name: `bash "../../scripts/kind.sh" unregister <name>`. With none: show `bash "../../scripts/kind.sh" commands` and ask which one, in one short line.
2. Show the script's lines as they are. `NOT REGISTERED` (exit 6): show the list of `commands`.

Agents that already run go on. A setting that still names it (`preferred-agents`) ignores it with a `WARNING`, as for a kind that is not installed; change the setting only when the user asks. All the rules: `../../docs/agents.md`, "Your own agent commands".
