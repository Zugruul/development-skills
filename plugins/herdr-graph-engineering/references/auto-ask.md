# Auto-ask: put each new NEEDS YOU item to the user at once

<!-- Read by the orchestrator when the orchestrate skill points here, or on an ask-user or ask-need event. Paths are written ../../scripts/ as in the skills. -->

The item of a prepared terminal is never such an event: open no dialog for it ([prepared-terminals](prepared-terminals.md)).

`auto-ask` is a session setting, **on by default** (`session.sh setting auto-ask on|off|status`; `HERDR_GRAPH_AUTO_ASK=off` turns the default off). It acts only while AFK is off. With AFK on, the AFK rules decide (the `settings` skill, `afk`): first resolve the item yourself when it is simple and non-destructive (that skill's tier 1 tables), and record it; only what you cannot resolve waits under NEEDS YOU, with a Herdr notification, and no dialog. A click in the graph panel (`[start]` or an answer) is the one exception: the user is there for that item, so it gets one dialog with previews, as below, and AFK stays on. With auto-ask off, nothing here applies: an unasked question only waits under NEEDS YOU, as before.

## The events

While auto-ask acts, the watcher sends one event for each new NEEDS YOU item. The item id is in the event:

| Event item | The item | Record it with |
| --- | --- | --- |
| `<lane>/<node> ask-user #N` | question N of the lane, never put to the user: an agent's question, a human node's question, a failure or stuck question | `lane.sh asked --lane L --id N` before the dialog, `lane.sh answer --lane L --id N --text "<answer>"` after it |
| `<lane>/<node> ask-plan #N` | question N, a plan that waits for the user (`lane.sh plan`), with or without auto-ask: its options are approve, decline, steer and fix (`running.md`, "A plan that waits for the user") | `lane.sh asked --lane L --id N` before the dialog; the answer as `running.md` says |
| `<lane>/- ask-need #N` or `session/- ask-need #N` | need N of the session list: an investigator's action item, a relayed ask, a need of your own | `session.sh del --list needs --id N` once the user answered or dismissed it |

An agent that waits for the user in its own pane (a refused action, an open permission prompt: events `refused` and `blocked`) gets no dialog: only the user acts, in that pane. Tell the user in one short message (`running.md`, "A permission prompt is only the user's").

The event closes when the item leaves NEEDS YOU: the question is asked, or the need is deleted. The stop hook names the same dialog form while a question stays unasked.

## The dialog

Put the items to the user **at once**, in your next turn, after the work that needs no decision (`running.md`, step 4):

1. Read each item: `lane.sh show --lane L --json` (`.questions`), or `session.sh show --json` (`.needs`).
2. Show the files first. For an item with `files`, run `bash "../../scripts/open-files.sh" show --repo <root> --lane L --id N` (a session need: `show --session S --id N`) before the dialog. Name each path it prints in the question text. On `OFFER`, name the paths and make "Open the files" an option; on that answer run it again with `--yes`, then ask. On `NOT OPENED`, say why in the question. Never ask the user to judge a file that was not shown. The format and the lines: `file-refs.md`.
3. Open **one** AskUserQuestion dialog for the items that arrived together: up to 4 questions, one per item. More than 4: a second dialog after the first.
4. Each question: a short question, TL;DR first, labelled with lane and node (or "session"). Give 2-4 options, the recommended one first, marked "(Recommended)". Give each option a preview: what happens when the user picks it.
5. The options: the solutions you see, "It is done" (the user did it already), and "Dismiss" (it no longer matters).
6. Record the answer at once (the table above). A dismissed need: `session.sh del`. A dismissed question: `lane.sh answer` with the text "dismissed".

Without a question tool (Codex by default), ask the same in plain text with lettered options, end your turn and wait.

An item that you already put to the user in an open dialog needs no second dialog: record it, and do not ask again.
