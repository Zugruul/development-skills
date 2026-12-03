---
name: auto-compact
description: Turns auto-compaction of the graph engineering orchestrator's chat on or off, or shows it - on compacts the chat by itself at a share of its context, 40% recommended, so it stays fast and the state files carry the work; only the orchestrator, lane agents keep the default. Use for '/herdr-graph-engineering:auto-compact on', '/herdr-graph-engineering:auto-compact on 40', '/herdr-graph-engineering:auto-compact off', '/herdr-graph-engineering:auto-compact status', 'compact at 40%'. Requires jq.
allowed-tools: Bash, AskUserQuestion
---

# Auto-compact

**Clients.** If this skill folder is a symlink (an install by the repository's `./install-skills.sh`), take `../../` from the folder it links to (`cd -P <this skill folder> && pwd` prints it). Only Claude Code fills in the argument placeholder: in a client that leaves that placeholder as it is, take the argument from the user's message. Where this skill says AskUserQuestion, use your client's question tool: AskUserQuestion in Claude Code, `question` in OpenCode, `request_user_input` in Codex when it is offered. Without a question tool (Codex by default), ask in plain text with lettered options, end your turn and wait.

Paths are relative to this `SKILL.md`; the scripts are in `../../scripts/`. The argument is `$ARGUMENTS`: `on` with an optional percentage (1 to 100), `off`, or `status`.

The orchestrator's chat compacts by itself at a share of its context: early and often, so it stays fast, and the state files, not the chat, carry the work. **40% is the recommendation for the orchestrator.** Only the orchestrator: lane agents keep the default (they start in their own worktrees). The setting lives in **the folder the orchestrator starts in** (its local settings), never the global settings of the user. A plugin cannot set it by itself: the client reads it from its environment or a settings file.

**Opt-in.** Nothing turns it on but the user's own command (this skill's `on`, or a yes to the orchestrator's one startup question): never from AFK, a timeout or a standing answer, never from a hook, `start.sh`, `resume.sh`, the engine, a lane start or an install. `status` and the orchestrator's `check` only read.

## The command

| Argument | Run |
| --- | --- |
| `on` with no percentage | ask first (below), then `bash "../../scripts/autocompact.sh" on <N> --dir <folder>` |
| `on <N>` | `bash "../../scripts/autocompact.sh" on <N> --dir <folder>` |
| `off` | `bash "../../scripts/autocompact.sh" off --dir <folder>` |
| `status` or nothing | `bash "../../scripts/autocompact.sh" status --dir <folder>` |

`<folder>` is the folder the orchestrator's chat started in (its working folder at the start, not a lane's worktree). The script refuses the home folder, because its `.claude` holds the global settings. It also refuses a folder where lane agents start, and a `settings.local.json` the repository has committed (a change would reach everyone who clones it).

**`on` without a percentage**: ask once with AskUserQuestion, "Compact this chat at what share of its context?", with **Compact at 40% (Recommended)** first ("Compacts early and often; the state files carry the work."), then "Compact at 60%" and "Keep the default". No answer is the default: write nothing. The orchestrate skill asks the same question at its start.

## What each one does

- `on` (Claude Code): sets `env.CLAUDE_AUTOCOMPACT_PCT_OVERRIDE` in `<folder>/.claude/settings.local.json`, after a backup beside it (`settings.local.json.bak.<time>`), and keeps every other setting. When git does not ignore the file there, it adds one line for it to the repository's own `.git/info/exclude` (local to that clone, never committed); it never changes a `.gitignore`. It applies from the orchestrator's next start in that folder: say so, and do not restart the chat yourself. To use it at once instead, the user starts the orchestrator again with `CLAUDE_AUTOCOMPACT_PCT_OVERRIDE=40 claude`.
- `off`: removes that variable from the same file, after a backup. With no file or no variable it changes nothing (`ALREADY OFF`).
- `status`: one `AUTOCOMPACT ON|OFF|UNKNOWN` line for the running chat, and one `LOCAL SETTINGS` line for the file. It changes nothing.

Show the script's lines as they are.

## Codex and OpenCode

The script writes only Claude Code's file. For the other two, run `bash "../../scripts/autocompact.sh" print --pct <N>` and show the user what it prints for their client; edit nothing yourself.

- **Codex** takes a token count, not a share: `model_auto_compact_token_limit` (`codex -c model_auto_compact_token_limit=<N% of the window>`; `--window` gives the model's window). Its trusted hooks bring the resume block back after a compaction.
- **OpenCode** takes the tokens kept free: `compaction.reserved` in the `opencode.json` of the folder the orchestrator starts in (`{ "compaction": { "auto": true, "reserved": <100-N% of the window> } }`). It works only for a model that declares an input limit. The plugin `opencode/herdr-graph.js` brings the resume block back.
- `status` says `AUTOCOMPACT UNKNOWN` outside Claude Code: say that it cannot tell there.

After any compaction, automatic or by hand, the orchestrate skill's "After a compaction" applies.
