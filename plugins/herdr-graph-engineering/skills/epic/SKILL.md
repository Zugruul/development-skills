---
name: epic
description: Makes, changes, shows and closes the epics and initiatives of the graph engineering lanes - an epic is one result that two or more lanes make, with a "done when" sentence, an initiative is the reason for several epics - puts a lane in an epic, and takes the last change back. Use for 'epic - faster checkout, done when a checkout takes under 2 seconds', 'initiative - sell more', '/herdr-graph-engineering:epic', 'move lane X to epic E', 'plan the epic E', 'park epic E', 'resume epic E', 'close epic E', 'merge epic A into B', 'epic E first', 'show the epics', 'which tasks belong together', 'undo the epic change'. Requires jq, yq and git.
allowed-tools: Bash, AskUserQuestion
---

# Epic

**Clients.** If this skill folder is a symlink (an install by the repository's `./install-skills.sh`), take `../../` from the folder it links to (`cd -P <this skill folder> && pwd` prints it). Only Claude Code fills in the argument placeholder: in a client that leaves that placeholder as it is, take the argument from the user's message. Where this skill says AskUserQuestion, use your client's question tool: AskUserQuestion in Claude Code, `question` in OpenCode, `request_user_input` in Codex when it is offered. Without a question tool, ask in plain text with lettered options, end your turn and wait. OpenCode lists this skill as `epic`.

Paths are relative to this `SKILL.md`; the scripts are in `../../scripts/`. The argument is `$ARGUMENTS`.

| Level | What it is | Ends when | Parent |
| --- | --- | --- | --- |
| Initiative | The reason for several epics, and their order | the user closes it | none |
| Epic | One result that two or more lanes make | its "done when" sentence is true, with proof, or the user closes it | one initiative, or none |
| Lane | One idea, as today | the engine decides | one epic, or none |

**Words.** For the user a task is a lane: accept both words in the chat and in a command ("move task X to epic E"; `lane.sh` takes `--task` for `--lane`). Files and code say lane. The lane type `task` is something else: `../../references/router.md`, "The word task".

**Never type a state of the work or a count.** The scripts compute them from the lanes. Only these scripts write the files: never edit `epics.yaml` or a lane file by hand.

## Make one

`epic: <name>, done when <sentence>` makes an epic. `initiative: <name>` makes an initiative. Ask nothing.

```bash
bash "../../scripts/epic.sh" make epic --name "<name>" --done "<sentence>" [--initiative "<initiative>"] [--link <id>]
bash "../../scripts/epic.sh" make initiative --name "<name>"
```

- No "done when" in the message: write a draft that a person can check. The answer line shows it, and the user corrects it only when it is wrong.
- Give `--initiative` when one open initiative clearly fits. Else leave it out.
- `--link` is the item in another tool as an id, for example `github:owner/repo#905`. It is never a URL.
- One lane can do it: it is a lane, not an epic. The test is in `../../references/router.md`, "7. Epics".
- Show the `EPIC ...` line as it is. Add nothing else.

## Epics setup request

`Epics setup request v1` is the message of `[set up epics]` in the graph panel: there is no epic yet. The user's words are between `<<<` and `>>>`. With no words, propose from the open lanes alone.

1. Run `bash "../../scripts/epic.sh" show --json`. `none.lanes` holds the open lanes with no epic, of every repository. When an epic or an initiative exists already, say so and propose only what is missing.
2. Propose at most 4 epics, each with a "done when" sentence that a person can check, and an initiative only when it explains several epics. Put each open lane in one epic or under "No epic". The test is in `../../references/router.md`, "An epic or a lane".
3. Show one list and ask **once** (AskUserQuestion): make it, change it, or make nothing. Make nothing before the answer.
4. On yes: `epic.sh make` for each initiative, then for each epic, then set the epic of each lane ("Change one"). Show the `EPIC ...` lines as they are.

## Change one

E is an id or a name.

| The user says | Run |
| --- | --- |
| `move lane X to epic E` | `bash "../../scripts/lane.sh" set --lane X --repo R --key epic --value E` (a closed lane: add `--closed`) |
| `take lane X out of its epic` | the same, with `--value ""` |
| `rename epic E to N` | `bash "../../scripts/epic.sh" rename E --name "N"` |
| `epic E is done when ...`, `put epic E in initiative I` | `bash "../../scripts/epic.sh" set E --done "..."`, or `--initiative I` |
| `merge epic A into B` | `bash "../../scripts/epic.sh" merge A --into B` |
| `epic E first` | `bash "../../scripts/epic.sh" order E --first` |
| `park epic E` or `pause epic E` | `bash "../../scripts/epic.sh" park E`: its queued lanes wait, its running lanes finish |
| `resume epic E`, also for a closed epic | `bash "../../scripts/epic.sh" open E`: a lane that the user paused stays paused |
| `close epic E` | `bash "../../scripts/epic.sh" close E`: with open lanes it does not close and names them |
| `undo` (after an epic change) | `bash "../../scripts/epic.sh" undo`: again for the change before |
| `show the epics`, `show epic E` | `bash "../../scripts/epic.sh" show [E] [--all]` |
| `the epics as they were on Monday` | `bash "../../scripts/epic.sh" restore --at <day>`: say first that it replaces the list; it moves no lane |

- Find out yourself if a lane is closed (`lane.sh list --all`). Do not ask the user.
- Exit 6 is a refusal: nothing changed. Show its line.
- `LOCKED`: another orchestrator writes. Run the command once more, but never `undo`: the last change can now be the one of that orchestrator. Show the line and ask the user.
- `NOT PUT BACK`: an `undo` stopped halfway and the named lane is out of the named epic. Show the line. Move the lane back (the first row of the table) before any other `undo`.
- Show the output of the script as it is.
- "Show the epics in Herdr's list", "epics in the sidebar": run `bash "../../scripts/herdr-lists.sh" config` and show its output as it is. The user adds the text; never edit the Herdr configuration yourself.

Take a change back only when the user asks. Never run `undo` on your own: the last change can be one of another orchestrator.

## Plan the lanes of an epic

`plan the epic E`, or the user names the lanes: show one list of at most 8 lanes and ask once. The rules are in `../../references/router.md`, "7. Epics", "The list of an epic".

## Close with proof

When no lane of an epic is open or queued, its state is `closeable`: look for the proof of its "done when" sentence (`router.md`, "The end of an epic"). With proof: `bash "../../scripts/epic.sh" close E --proof "<what shows it>"`. Without proof it stays open, and the user gets no message.

## The week of use

`bash "../../scripts/epic.sh" week` shows the counts of each day, and the lanes with no epic. What you count, and when: `router.md`, "The week of use".
