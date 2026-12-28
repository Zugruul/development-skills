# File references: the files a question is about

<!-- Read by every agent that asks, and by the orchestrator before it puts a question to the user. -->

The question stands in words, and a file is only an extra ([orchestrator-needs](orchestrator-needs.md), "A question stands in words"). A question that asks the user to judge a file names that file. Then the panel shows open buttons beside the question, and the orchestrator opens the file before it asks.

## The format

One reference is `<label> | <absolute path>`, or only `<absolute path>`. The path is a file or a folder that exists. The first ` | ` ends the label. The label is optional: a few words, at most 24 characters; control characters and brackets are removed. An item keeps at most 40 references.

| Where | How |
| --- | --- |
| A question an agent ends its turn with | one line `FILE: <label> \| <absolute path>` per file, beside the `NEED <WHAT>:` line |
| `report.sh`, `lane.sh ask` | `--file '<label> \| <path>'`, once per file |
| `session.sh add --list needs` | `--file '<label> \| <path>'`, once per file |

The stored form is `files: [{"path", "kind": "file"|"folder"|"blocked", "label"?}]` (`view-contract.md`). A path that does not exist is refused by `lane.sh ask` and `session.sh add`. `report.sh` and the `FILE:` lines of an agent keep the reference and the question: `report.sh` prints `NO SUCH FILE: <path>`, and the open button says that the file is not there. A question without references works as before.

The file of an answer option takes the option's own text as its label, or `option A`, `option B`. Use the letters when two options start with the same 24 characters.

A `FILE:` line is no part of the question. Every other line stays in it. On a screen, the lines that a terminal made of one long path go with its `FILE:` line.

## The shared wording of the roles

Every role that can ask holds these lines as they are (`tests/section-filerefs.sh` checks it):

<!-- ask-files -->
When the user must look at a file or a folder to answer, name each one under that line, one per line: `FILE: <label> | <absolute path>` (`FILE: option A | <path>` for the file of an answer option). The user gets a button that opens it. Never ask the user to judge a file that you did not name.
<!-- /ask-files -->

## The buttons

| The references | The buttons |
| --- | --- |
| one file | `[open]` |
| one folder | `[open folder]` |
| 2 to 4 files | `[open <label>]` each (the file name without a label), and `[open folder]` when they share a folder |
| files of the answer options | `[open option A]` or `[open <option>]`, next to the option, for any number of options |
| 5 to 12 files | `[open all]` and `[open folder]` |
| more than 12 files | `[open folder]` |
| files in 2 or 3 folders, when there are more than 4 files | one `[open folder <name>]` each; with more folders, the one that holds them all |

The detail view also lists every path.

## Show them before you ask

`open-files.sh show` reads the references of one NEEDS YOU item, prints one `FILE <label or -> <path>` line each, and then:

| Line | Meaning |
| --- | --- |
| `OPENED <path>` | it is open in front of the user |
| `NOT OPENED <path>: <why>` | it is not; say so in the question |
| `OFFER <n> files: ...` | nothing opened: more than 4, or `auto-open-files` is off. Offer them; on the user's yes run it again with `--yes` |
| `NOT SHOWN: AFK is on` | nothing opens while AFK is on |
| `NO FILES` | the item names none |

`auto-open-files` is **on by default**: it opens files only right before a question about them, at most 4.

## What opens what

| System | Image, PDF, HTML | Text and code | Folder |
| --- | --- | --- | --- |
| Linux | `xdg-open` | `xdg-open` | `xdg-open` |
| macOS | `open` | `open -t` | `open -a Finder`; `open -R` for a folder that may be a package (a dot in its name, or a `Contents` folder) |
| WSL | `explorer.exe` with the `\\wsl.localhost\...` path | `notepad.exe` | `explorer.exe` |
| Windows (Git Bash) | `explorer.exe` with the Windows path | `notepad.exe` | `explorer.exe` |

One call of `open-files.sh` is one action. The same call does not open twice in 2 s, and at most 3 actions open in 10 s. Nothing opens without a running Herdr server, or with a state folder in a temporary folder (a trial). Then each line is `NOT OPENED <path>: <why>`.

`HERDR_GRAPH_EDITOR` names another text editor: one program, no arguments, with a window of its own.

## What never opens

The paths come from agents, so they are data. Each path is one argument of a program, never part of a shell string. These never open, and their folder is offered instead: an executable file, a script, a program, a shortcut (`.desktop`, `.lnk`, `.url`), an installer, an application bundle, another macOS bundle that holds code (`.saver`, `.kext`, `.plugin`), and a file of unknown type. A link is judged by the file it points to. A URL is no file reference.
