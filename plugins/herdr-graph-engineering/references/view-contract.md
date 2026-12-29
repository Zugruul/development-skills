# view-contract, in sections

The whole of the old `view-contract.md`, cut one file per level-2 section so a task reads only the
section it needs. Nothing was reworded: reading every file below in name order rebuilds the
document, with each pointer naming the section file that holds its text now. Read the row that
matches your task, then open that file.

**Who reads which:** the panel and the scripts that write its files — all of it. The orchestrator needs only `07` (a lane's pull requests). A lane agent reads none of it.

| Section | What it opens with, and its sub-headings | File |
| --- | --- | --- |
| The view contract | This file is the contract between the engine and a front end. A front end is a program that shows the lanes: the Ink side panel today, a GUI front ... | [00-intro.md](00-intro.md) |
| Rules | 1. The engine writes the data files. It never calls, waits for or checks a front end. | [01-rules.md](01-rules.md) |
| The files | `<lane dir>` is `<git common dir>/herdr-graph` of a repository (`scripts/panel-sources.sh` lists them). | [02-the-files.md](02-the-files.md) |
| view.json | `view.json` is a JSON array. Each item is a lane entry or a bad-file entry. | [03-view-json.md](03-view-json.md) |
| view-panel.json | `view-panel.json` holds the same lanes as `view.json`, in the same order. | [04-view-panel-json.md](04-view-panel-json.md) |
| view-repos.json | `view-repos.json` is one object: `view_version`, `orchestrators` (the live orchestrators, by name) and `repos` (each repository root with its ... | [05-view-repos-json.md](05-view-repos-json.md) |
| view-standup.json | `view-standup.json` (`$defs/standupSummary`) is the standup summary of every lane: open, CLOSED, and cleared lanes (`closed/cleared/`) changed in the ... | [06-view-standup-json.md](06-view-standup-json.md) |
| The standup archive | Older standups do not grow the views. `lane.sh standup archive --run` (the engine runs it at the first tick of each local day, recorded in ... | [07-the-standup-archive.md](07-the-standup-archive.md) |
| servers.json and servers-state.json | The servers that the user can test: the SERVERS section of the panel. Both files are in `${XDG_STATE_HOME:-~/.local/state}/herdr-graph/`, one pair ... | [08-servers-json-and-servers-state-json.md](08-servers-json-and-servers-state-json.md) |
| terminals.json | The prepared terminals: the TERMINALS section of the panel ([rules](prepared-terminals.md)). One file for the computer, beside `servers.json`. ... | [09-terminals-json.md](09-terminals-json.md) |
| view-epics.json and the epics | An epic is one result that two or more lanes make; an initiative is the reason for several epics ([Epics](../README.md#epics)). Four kinds of data, ... | [10-view-epics-json-and-the-epics.md](10-view-epics-json-and-the-epics.md) |
| view.d and view.seq | A reader that reads at most 1 MiB a file (a Herdr app mod) reads one lane at a time from `view.d/`, and only the lanes that changed. | [11-view-d-and-view-seq.md](11-view-d-and-view-seq.md) |
| Stream files | The data streams of the data pane. [`monitor.md`](monitor.md), "Data streams", is the writer's contract: the push command, the caps, the retention ... | [12-stream-files.md](12-stream-files.md) |
| The panel's types | `panel/src/model/types.ts` is the panel's typed copy of these files. The panel reads each file through `panel/src/source/parse-view.ts`, and some ... | [13-the-panel-s-types.md](13-the-panel-s-types.md) |
| Check a file | `tests/view-schema.jq` checks JSON values against one schema definition, with jq alone: | [14-check-a-file.md](14-check-a-file.md) |
| Change the contract | 1. Add the field to `view.schema.json`, with its type and a description. Add it to `required` only when every entry has it. | [15-change-the-contract.md](15-change-the-contract.md) |
