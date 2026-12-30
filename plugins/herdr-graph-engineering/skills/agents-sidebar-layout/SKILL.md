---
name: agents-sidebar-layout
description: Sets how the agents list of Herdr's sidebar shows each agent, with a preview - sidebar layout, agent rows, show type or cli. Requires jq and yq.
allowed-tools: Bash, AskUserQuestion
---

# Layout of Herdr's agents list

**Clients.** If this skill folder is a symlink (an install by the repository's `./install-skills.sh`), take `../../` from the folder it links to (`cd -P <this skill folder> && pwd` prints it). Only Claude Code fills in the argument placeholder: in a client that leaves that placeholder as it is, take the argument from the user's message. Question tool: AskUserQuestion in Claude Code, `question` in OpenCode, `request_user_input` in Codex when it is offered. OpenCode lists this skill as `agents-sidebar-layout`.

Paths are relative to this `SKILL.md`. The argument is `$ARGUMENTS`: a layout (`default`, `type`, `type-cli`), `status`, or nothing. This command is the user's word to change the agents rows in Herdr's configuration, and nothing else there. Never edit that file by hand.

| Argument | Do |
| --- | --- |
| a layout | `bash "../../scripts/agents-sidebar-layout.sh" apply <layout>`, no question |
| `status` | `bash "../../scripts/agents-sidebar-layout.sh" status` |
| nothing | `bash "../../scripts/agents-sidebar-layout.sh" show`, then ask |

**Ask** one question, "How should the agents list show each agent?", with one option for each `LAYOUT` that `show` printed, in its order: the name (keep `(current)`), its sentence, and its block as the option's preview. When it printed `CURRENT own rows`, say so in the question. A client without previews: print the blocks first, then ask. Without a question tool: print them, ask in plain text, end your turn and wait. Then `apply` the answer. No answer changes nothing.

Show the output of `apply` as it is, with the preview.

- `OWN ROWS` (exit 6): the user wrote other rows. Show them and ask whether to replace them. Only after a yes: the same command with `--replace`.
- `DOES NOT PARSE`, `NOT CHANGED`, `REFUSED`: the old file is in place. Say why.
