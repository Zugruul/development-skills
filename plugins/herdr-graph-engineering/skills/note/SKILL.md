---
name: note
description: Notes down an idea of the user's under a name, or adds to a note of that name, and lists the notes - thoughts the user has not turned into a lane yet; the graph panel shows them under NOTES, after CLOSED, collapsed. Use for '/herdr-graph-engineering:note faster ci - cache the bundle', '/note dark theme - try a dim palette', '/herdr-graph-engineering:note', 'note this down', 'list my notes'. Requires jq and yq.
allowed-tools: Bash
---

# Note

**Clients.** If this skill folder is a symlink (an install by the repository's `./install-skills.sh`), take `../../` from the folder it links to (`cd -P <this skill folder> && pwd` prints it). Only Claude Code fills in the argument placeholder: in a client that leaves that placeholder as it is, take the argument from the user's message. OpenCode lists this skill as `note`.

Paths are relative to this `SKILL.md`; the scripts are in `../../scripts/`. The argument is `$ARGUMENTS`.

A note is a thought the user wants to keep and has not turned into a lane: a name, and one or more entries, each with its time. A note is not a lane and starts nothing: no lane, no queued idea, no NEEDS YOU item, no message to an agent.

**Only the user writes notes.** Run this skill only on the user's own words: their `/note` command, or "note this down" in their message. Never add or append a note on your own, for an agent, for the engine or from a lane's report. Never turn a note into a lane unless the user asks for that lane.

## The command

The session is the orchestrator's: `--session <name>` when this chat is an orchestrator with its own session (`session.sh find --pane "$HERDR_PANE_ID"` prints it), else leave it out (the default, `graph`).

| Argument | Run |
| --- | --- |
| `<name>: <text>` (also `<name> - <text>`) | `bash "../../scripts/session.sh" idea add --name "<name>" --text "<text>"` |
| nothing, or `list` | `bash "../../scripts/session.sh" idea list` |
| `show <name>` | `bash "../../scripts/session.sh" idea show --name "<name>"` |

- A new name starts a note (`NOTE ADDED <name>`). A name that exists adds the text to that note as a new entry (`NOTE APPENDED <name> (<entries>)`). Names match exactly: use the name as the user wrote it, or as `idea list` shows it when the user clearly means that note.
- A text with no name: ask for a name in one short line, then add it. Do not make up a name.
- A name is one line of 80 characters or fewer. Text that looks like a token, key or password is refused (`SECRET`): say so, and store nothing.
- Show the script's lines as they are. Add nothing else.

## In the graph panel

The panel shows the notes under **NOTES**, the last group, after CLOSED. Each note is one line, its name and its entry count, collapsed by default; Enter or a second click unfolds it and shows its entries. The selected note shows `[delete]` at its right end. A click on `[delete]` turns it into a red `[confirm deletion?]`; a click on that deletes the note (`session.sh idea del`). Any other key or click cancels the confirm.

Without the panel (a client or terminal where it does not run), the user deletes a note with `bash "../../scripts/session.sh" idea del --name "<name>"`: run it only when the user asks to delete that note.
