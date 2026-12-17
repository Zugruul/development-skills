# Graph panel in Ink

The graph side panel (plan: `docs/panel-ink-plan.md` at the repository root). It needs Node 20 or later. It calls no `gh`: GitHub facts come only from the facts cache through `view.json`, and `r` asks the engine loop for new facts (`ghfacts.sh request`, honoured within 5 s; the panel never runs a tick). Actions run the plugin's commands (`src/source/effects.ts`): `f` runs `herdr agent focus`, `o` opens the browser (`GRAPH_BROWSER`, else `open` or `xdg-open`), the answer popup sends `herdr agent prompt` to the orchestrator, naming the question id it answers (`a` on a lane with two open questions asks which one first), Enter on a prompt line runs `notify.sh prompt` (it types the text, you press Enter; a busy orchestrator waits, and the panel retries every 2 s), `x` runs `lane.sh clear` or asks the orchestrator to clean up; on a NEEDS YOU title it dismisses (`session.sh del`, or `lane.sh withdraw`). Each command starts after the key's frame and never blocks a key. Nothing claims success before the command exits 0: while it runs, its target shows `…` (`[x …]`) and a second press says `already running`; exit 0 shows `✓` for 2 s; a failure keeps the item, with the error on its row and in the footer, and the answer popup keeps its draft. The opener counts as started when it exits 0, or still runs after 10 s; a missing opener says `not found; set GRAPH_BROWSER`. `--mock` only reports the commands.

It shows your real lanes (`src/source/live-source.ts`):

| Data | Where from | When it is read |
| --- | --- | --- |
| Lanes | `view.json` of each lane folder; `scripts/panel-sources.sh` finds the folders (`lane_repos`) | the folders at the start and when the repository registry (`$XDG_STATE_HOME/herdr-graph/repos`) changes; each `view.json` when it changes (watch, and a `stat` every second) |
| Orchestrator needs | `needs` of each session file (`$XDG_STATE_HOME/herdr-graph/sessions/*.yaml`), through `yq -o=json` | once per changed session file |
| GitHub stale line | the facts fetcher's `$XDG_STATE_HOME/herdr-graph/gh/status.json`, as `ghfacts.sh stale-line` words it; an alert line in the footer and one NEEDS YOU item (see "Alerts under NEEDS YOU") | when the file changes |
| Dismissed alerts | `panel-ui.json`, key `dismissed_alerts` | when the file changes |
| Standup summary | `view-standup.json` of each lane folder (the engine's `standup_view_write`, `scripts/src/standup.sh` `su_summary`; `references/view-contract.md`) | when it changes, on its own stamp beside `view.json`; a missing file is no error |
| Epics | `epic.sh show --json`, one call for every repository (`src/source/epics-source.ts`); it stops after 10 s | at the start, when `epics.json` or the `view-epics.json` of a lane folder changes, and on `r`; never on a poll that finds no change. After a failed read the last epics stay, with a line that says so |
| Standup archive | `lane.sh standup archive` of each repository; the counts come in `view-standup.json` (`archive`) | only on `A`, or a click on the archive line of the standup screen |
| Durations | a clock that moves "now" every 30 s | no file, no spawn |

The engine also writes `view-panel.json` beside `view.json` (`scripts/src/view.sh` `view_slim`): every lane, a CLOSED lane only as its summary (name, pattern, repository, closed time, pull requests with only their checks that do not pass, a short idea and reason, the run times of each node's newest 10 runs, stats fields and cost totals). The panel reads that file while it is there and at most 30 s older than `view.json`. When `view.json` is newer than that, the panel waits up to 30 s for the new small file, and only then reads all of `view.json`. A CLOSED lane you open (the cursor on it, or unfolded) gets its full record from its own file in `view.d/` when that file agrees with the summary (a tick can leave it old), else from `view.json` (when that is over 8 MiB, one footer line says that the record is too large) once the cursor rests on it for 150 ms, read once and kept while it stays open and its summary (without its GitHub facts times) is the same; the scripts read only `view.json`. Just before `view.json`, the engine writes `view-repos.json`: the live orchestrators and each repository's `closed-keep`, also for a repository with no lane file. The CLOSED section reads its `keep N`, `[configure]` and the request's orchestrator from it (an older engine without the file: from the copies on the lanes).

While nothing changes it starts no process. A missing or bad `view.json` keeps its last good lanes, and an alert line says why. A `view.json` with a newer `view_version` than 1 asks you to update the plugin.

This is the only graph panel: the old bash panel is removed. `scripts/panel-ink.sh` starts it for the Herdr pane. Without Node 20 or without `dist/panel.mjs` the launcher prints a clear error that names what is missing and how to fix it, and exits 1.

`dist/panel.mjs` is committed, so an install needs no `npm`. After a change in `src/`, run `npm run build` and commit the new bundle: `tests/section-panel-ink.sh` checks that the build gives the committed file byte for byte.

## Run

```bash
cd plugins/herdr-graph-engineering/panel
npm ci                         # packages only in this folder, never global
npm start                      # builds dist/panel.mjs, then runs it in this terminal
node dist/panel.mjs            # your real lanes (what the launcher starts)
node dist/panel.mjs --mock     # mocked data (src/model/fixture.ts)
node dist/panel.mjs --live     # mocked data; the mock engine moves a gate every 3 s
node dist/panel.mjs --big 8    # 136 lanes, for speed
node dist/panel.mjs --timings  # the footer shows input to React layout (not terminal output)
node dist/panel.mjs --view-dir DIR [--poll-only] [--poll-ms N]   # only DIR/view.json, no discovery
node dist/panel.mjs --probe    # prints time to first frame, then exits
node dist/panel.mjs --exit-after 5000   # ends after 5 s
```

A lane's head line (open or folded) shows its name, `<pattern> · <repository>` and, when a node of the lane has status failed, `<node> failing` in red: `pair · development-skills · tests failing`. Several failed nodes are listed in chain order (`tests, review failing`); when the line has no room for the list, the first one and `+N` (`tests +1 failing`). A node that is retried and runs again is not failing.

An open lane in the list shows its goal line (`◎ node: goal`; a MERGED lane only the goal of a node that still runs), its node chain, and a `now:` line that names each running node and who works on it: `now: tests (the gate runs; no agent works now)`, `now: impl (claude-impl working)`, `now: review (codex-review idle)`, `(… not live)` or `(no agent recorded)`, so an idle lane agent while the gate runs never reads as stuck.

Make the terminal at least 110 columns wide to see the list and the lane preview side by side; the detail (Enter) opens in the preview's place. In a narrower pane, such as a side panel, the detail opens below the list: the list keeps about a third of the rows (at most 12), so the lanes stay in view. A click on a tab name (graph, goals, activity, info) shows that tab; a click on a list row shows that lane. A click on a lane's caret (`▸` `▾`) folds or unfolds it. Each group header has `[collapse]` and `[expand]` at its right end: a click folds or unfolds every lane of that group. `[expand]` hides when all its lanes are open, `[collapse]` when all are folded; a group with no lane shows neither.

The CLOSED section also has `[remove some]`, `[remove all]` and `[configure]` (keys `K`, `X`, `C`) at its bottom right: right-aligned on the `… N more (Enter shows all)` line, or, when every lane shows (no more line) or the more line has no room, right-aligned on a line of their own as the last line of the section. On that line, while too narrow, one button drops at a time: `[configure]`, `[remove some]`, then `[remove all]`. The header's hint shows `keep N` when a repository in view has a `closed-keep` number. When the pane is too narrow, one header part drops at a time, first to go first: `· keep N`, `x clears one`, then `[collapse]`/`[expand]`; the title never drops, and a key works when its button does not show. The first press shows a red `[confirm?]` in the button's place; the second press sends one fixed-size message (`Closed lanes request v1`, with the snapshot hash of every CLOSED lane in view) with `herdr agent prompt` to one live orchestrator from `view.json` `orchestrators`: the one in the panel's own tab, else the owner of the newest CLOSED lane, else the others by name. Only Herdr's `agent_not_found` (nothing was delivered) moves on to the next one; any other failure sends nothing again. Esc, another key or click, or 5 s with no second press puts the button back; a refresh keeps it armed while the button still acts. The orchestrator then asks how many to remove, or the keep limit, with counts from dry runs (`references/closing.md`, "Closed lanes request"). With 0 CLOSED lanes the header stays, with `keep N`, and `[configure]` is the only button, while a repository keeps a number, also a repository with no lane at all. `[remove all]` and `[remove some]` send nothing while a CLOSED lane in view has no close id (the engine gives one each tick).

The **NOTES** group is the last group, after CLOSED. It shows the user's own notes (the `note` skill, `session.sh idea`): the `ideas` of each session file, read with the session file's needs (`source/live-source.ts` `sessionNotes`). Each note is one line, `▸ name (entries)`, collapsed by default; Enter, a second click or Space unfolds it and shows one line per entry with its time. The selected note shows `[delete]` at its right end; a note that is not selected shows no button. A click on `[delete]` (or `x`) turns it into a red `[confirm deletion?]`; a click on that (or `x` again) runs `session.sh idea del --session S --name N`. Any other key or click cancels the confirm and then acts; Esc only cancels; the mouse moving keeps it. The filter (`/`) matches note names too.
Ctrl+C quits (in Herdr the panel closes with the pane).

Over anything a click acts on, the panel asks the terminal for the `pointer` mouse shape, and for `default` elsewhere (OSC 22, `ESC ] 22 ; <shape> ESC \`). The click's own hit test decides it (`interactiveAt` in `src/state/update.ts`), so the shape and the click targets always agree. It writes only when the shape changes, and gives `default` back on exit. Terminals with OSC 22 (kitty, foot, WezTerm, Ghostty, xterm) change the pointer; others ignore it. Herdr 0.9.5 parses OSC 22 in its pane terminal but holds no code that writes it to the outer terminal, so inside Herdr the pointer most likely stays the same; it changes when Herdr passes it on, or when the panel runs in a terminal directly. `HERDR_GRAPH_PANEL_POINTER=off` sends nothing. Every click target also has a key (below), and the selected row or file shows `›` and a highlight, so nothing depends on the pointer shape or on colour alone.

**Links.** A link is a URL or a file path that a click opens: a link, a URL or a path in the report tab, the node's report path and the paths in its history lines (graph tab), the links of the observability tab, and `[open lane history]` in the rounds popup (`l`). A link in a popup opens on one click, also when the popup is scrolled. The PR number of a PR row (`#696`) is a link too: one click on the number opens the PR, also when the row is not selected. A click on the rest of the row selects it. The panel draws every link with one component (`SegText` in `src/ui/LinesView.tsx`):

- A link is underlined in its colour.
- Under the mouse pointer, the link is also bold and inverse. A long path that wraps over two or more lines is one link: all its lines show this hover style, and each line opens the whole path.
- The footer message line shows `click opens <target>`, with the full target, also when the link is cut.
- A plain click opens the link with the system opener, as Enter does in the report tab. A Ctrl+click (SGR mouse button 16) is not a click for the panel: Herdr opens pane links on Ctrl+click itself, and a click that both took acted twice.
- Each link is also an OSC 8 hyperlink (a URL as it is, an absolute path as a `file://` URL with `#`, `?`, `%` and spaces escaped). A terminal with OSC 8 can open it with its own Ctrl+click. A `~/` path has no OSC 8 link.
- A Herdr pane id in the text (such as `wKH:p2`) gets a `[go to]` button after it. A click focuses the agent in that pane (`herdr agent focus`), else the pane's tab (`herdr tab focus`).

The hover style needs mouse motion reports. The panel asks for them with mode 1003 (any motion) and SGR mode 1006. A terminal or multiplexer that sends no motion reports shows no hover style; the click still opens the link.

The panel draws one row less than the pane. Ink clears the whole screen on every render of a frame as tall as the terminal, which shows as a flash; a shorter frame is redrawn line by line, and a render that changes nothing writes nothing.

Crash log: `$XDG_STATE_HOME/herdr-graph/panel-crash.log` (`~/.local/state` when unset), for a monitor to send.

- The panel and the data pane append each uncaught exception and unhandled rejection: a line `=== <time> <kind> pid <pid> version <copy version> mode <panel|data|mock>`, then `last action: <intent> [lane <name>]` (for example `click lane needs-x-click`), then the full stack. The process still prints the stack and exits 1.
- `scripts/panel-ink.sh` appends a non-zero node exit, with the last 50 lines of stderr. It keeps `exec`, so node keeps the launcher's pid. The panel writes its exit code to `HERDR_GRAPH_PANEL_STATUS` for it. A node killed by a signal writes no code: then the launcher logs `exit unknown` only when there was stderr.
- Past 256 KiB the file moves to `panel-crash.log.1`.

Render log: `HERDR_GRAPH_PANEL_RENDER_LOG=<file> node dist/panel.mjs` appends one line per render to `<file>`:

```text
2026-12-02T17:40:01.123Z cause=snapshot frame=19 rows=20 cleared=no
```

- `cause`: what asked for the render: `snapshot` (new lane or session data), `intent` (a key or a click), `hover` (the mouse moved over the panel), `resize`, or `timer` (no input before it, such as a mark that expires).
- `frame` and `rows`: the frame height the panel gave Ink, and the pane rows. `frame` is always below `rows`.
- `cleared`: `yes` when Ink cleared the whole screen for that render. It stays `no`: the frame is never as tall as the pane.

## Keys

| Key | Action |
| --- | --- |
| ` (backtick), a click on a top tab | top tabs: the control screen, the epics screen (only when there are epics) and the standup screen (see "Top tabs: control and standup" and "The epics screen") |
| Space, ← →, Enter, a click on a heading (standup screen) | fold, unfold a day or a project under it; `←` on a change folds its project |
| - + (standup screen), `[- collapse all]` `[+ expand all]` | collapse every day, expand everything |
| c on a day heading, `[copy]` (standup screen) | copy that day only (`lane.sh standup copy --day`) |
| ↑ ↓ or j k | move |
| PgUp PgDn, g G | page, first, last |
| n | next NEEDS YOU item. While the section is folded, it puts the next waiting item on the next move card and the cursor on the NEEDS YOU header; the footer says `waiting 2 of 3 · <title>`. While it is open, it moves the cursor to the next lane that waits on you (`waiting 1 of 2 · <lane> · needs you`). It wraps; with nothing waiting: `nothing needs you` |
| Shift+← → | step the next move card to the previous, next move, as its `[‹][›]`; it wraps. With the card hidden (`m`): `Shift+← →: the next move card is hidden (m shows it)`. A terminal that sends a plain arrow for Shift+arrow folds as ← → do: use `[‹][›]` there |
| b e d | next **blocked** lane (`b`: PAUSED, or a node of status `blocked` in a lane outside NEEDS YOU), next **failed** lane (`e`: a node of status `failed`, or a failed check of an **open** PR; a merged or closed PR never counts), next **done** lane (`d`: LANDABLE, MERGED, DONE); the cursor lands on the lane's head row (also when the lane is folded), each key wraps, and the footer says which one of how many it is (`failed 1 of 2 · cache-bundle · tests failing`), or `nothing is blocked`, `nothing failed`, `no lane is done`. They move the list cursor; they do not step the card (Shift+← → does) |
| Enter | lane: detail · PR row: open · prompt row: type it · question row: answer · "… more": show all |
| ← → Space | fold, unfold, toggle; on the NEEDS YOU header, the section (Enter and a click on the header open it too) |
| - + | collapse, expand every lane of the selected row's group (as `[collapse]` `[expand]` on its header) |
| X K C | the CLOSED section's `[remove all]`, `[remove some]`, `[configure]`: press twice (the first press arms a red `[confirm?]`) |
| Tab, [ ], 1-6, a click on the name | detail tabs: 1 graph (the goal line on top; a red dot while the lane asks), 2 report (the lane's report files, one at a time, rendered as Markdown), 3 act (the activity), 4 info (the lane's facts, then "Last review": the newest review's node, round, verdict, counts, target, one line per finding and the earlier rounds' verdicts, from the reviewer's summary file), 5 observability (one lane's metrics, timeline, audit, events, charts and costs: see "Observability tab"), 6 standup (the lane's standup timeline: see "Standup tab"); a badge counts the files, the activity lines and the standup entries not shared; when the full bar does not fit, the active tab stays in full and the others shorten (3 letters, then numbers, then bare numbers), with `‹ ›` to step when there is room; every tab stays on screen and clickable |
| , . ‹ › (report tab) | the previous, next report file (`‹ 1/2 ›  node  path` on the tab's first line; it wraps) |
| ← → , . or a click on the name (observability tab) | the previous, next sub-tab in the row under the tab bar: metrics, timeline, audit, events, charts, costs (it wraps) |
| t (observability tab) | the timeline sub-tab |
| < > or a click on a chip (audit sub-tab) | the previous, next audit filter: all, state, nodes, asks, decisions, merges |
| { } (report tab) | jump to the previous, next heading of the file |
| t (report tab) | outline popup of the file's headings: ↑ ↓ choose, Enter jumps (`[Enter jump] [Esc cancel]`) |
| Enter, a click on the path (report tab) | open the whole file with the system opener; ↑ ↓ j k PgUp PgDn g G scroll the file |
| a | answer popup (type, Enter sends; the keys of the text: see "Text boxes"); on each lane whose agent asks something, also a paused or a landable one |
| f | focus the lane agent; with no live agent, the footer says so |
| o | open the pull request |
| O | open the files a NEEDS YOU item is about: one button at once; several in a list (↑↓, Enter or a click opens, Esc closes) |
| r | ask the engine loop for new GitHub facts (`ghfacts.sh request`, within 5 s) |
| s | `[start]` on a NEEDS YOU item (green, left of `[x]`; each open request of a lane has its own: every recorded question and every live ask of an agent, kept by its id, or by its node, agent and generation (a new ask of the same agent is a new request); a NEEDS YOU lane with no open request has it on its head; a live ask has no `[x]` in the list: its card has `[dismiss]`): sends the item to its orchestrator, which checks it is still open and asks you one question (`references/start-item.md`). An orchestrator entry with a prompt (such as `/reload-plugins`) shows `[send]` in its place: it types the prompt into the orchestrator's pane and submits it with one Enter, as Enter on its `▶` line does (only when the input box was seen to clear first; else it is typed and not submitted). When the orchestrator is busy, the prompt waits, and `[waiting]` replaces `[send]` until it is typed or dropped; press it again to cancel. Each outcome says what happened, why, and what to do next. Under AFK nothing waits. On a row of a failed or landable lane: the first button of its card, `[fix]`, `[approve merge]` or `[mark ready]` (see "Next move card") |
| N | `[N address all]` on the NEEDS YOU header, left of `[collapse]` (green; a click or `N`): sends each orchestrator one message with every open NEEDS YOU item it owns, one `Start NEEDS YOU item v1` block per item (the same block `[start]` sends), typed and submitted by `herdr agent prompt`. An orchestrator entry with a prompt stays for you (`[send]`). A failure stops the rest and says which orchestrators already got theirs |
| z | narrow pane: the detail takes the whole pane; z or Esc gives the list back |
| t, a click on `map │ time` | graph tab: the lane flow map or the time view, for every lane, remembered across restarts (from the activity or info tab: the graph tab's time view; in the report tab, t is the outline); see "Lane flow" and "Time view, strip and stats" |
| ↑ ↓ (tall map), ← → (wide map), Enter | graph tab map: move the station cursor (`›`); Enter opens the station: a node's report file, the PR, the first failed check |
| w | graph tab: the why popup (the engine's why line, what the merge waits for, the next step) |
| l | graph tab: the kept rounds of the station under the cursor, each with its time, result and cause, the retries of its loops, and `[open lane history]` (Enter opens the lane file) |
| v | graph tab: the map or the boxes of the lane graph (from the activity or info tab: the graph tab's boxes); report tab: `mermaid` diagrams drawn or as their source; see "Mermaid diagrams" |
| m | the overview strip and the next move card above the list: on (default) or off, both together, in memory only |
| M | the stats popup (every lane, today); M, Esc or Enter closes it. One lane's numbers: tab 5 |
| V | the Look popup: a drawing style per chart kind (line, bars, spark, heatmap, diagrams, motion); see "Look: a drawing style per chart kind". 0 in it = today's look; V or Esc closes it |
| i | `[dismiss]` of the next move card: press twice |
| x | NEEDS YOU title row: dismiss it at once · a note: press twice (the first shows a red `[confirm deletion?]`) to delete it · move a DONE lane to CLOSED, clear a CLOSED lane (asks first; Enter or y confirms) · a monitor lane (MONITORING or DONE, also under NEEDS YOU): moves it to CLOSED (its detail button `[x move to closed]`); asks first, naming the open questions the close withdraws (the findings file stays), then runs `monitor.sh close --yes` itself |
| S | a MONITORING lane: stop → done (`monitor.sh stop`; its detail button reads `[S stop → done]`): its agent writes its final report, then the lane is DONE; open questions stay under NEEDS YOU. A click on the `[stop]` of its row does the same |
| / | filter by name, repository, branch or pattern |
| Esc | back, close a popup, clear the filter |
| ? | key help (the footer chips `[? keys] [/ filter] [n next] [b] [e] [d]` (the last three drop first in a narrow pane) and the popup buttons `[Enter yes] [Esc no]`, `[Enter send] [Esc cancel]` are clickable; a click outside help or the problems list closes it) |
| ! | every problem and the last message, in full |
| in the detail view and popups | ↑↓ j k PgUp PgDn g G and the wheel scroll |
| wheel, click | scroll; click selects, a second click acts; a click on the [x] of a NEEDS YOU title dismisses it, also while a detail is open beside or below the list (a Ctrl+click is Herdr's link click, not a panel click); the detail's last row holds the buttons that apply (`[a answer] [f focus] [o open PR #943] [x move to closed] [z zoom]`), each showing `…` while its command runs, then `✓` or `✗`; each keeps its key and word, as on the next move card, and never shortens to its letter; when they do not all fit, whole buttons drop from the right, the first one last, and their keys still work |

Herdr keys, outside the panel (`scripts/install-keys.sh --write` binds them in Herdr's config):

| Key | Action |
| --- | --- |
| PREFIX then Alt+G | open or close the graph panel (`Graph: toggle panel`) |
| PREFIX then Alt+D | open or close the data pane (`Graph: toggle data pane`) |

Herdr actions with no key bound by default (bind them with `[[keys.command]] type = "plugin_action"`): `herdr-graph-engineering.graph.next-blocked` (`Graph: next blocked lane`), `.next-failed` (`Graph: next failed lane`), `.next-done` (`Graph: next done lane`). Each runs `panel-action.sh next --kind blocked|failed|done`: it writes `${XDG_STATE_HOME:-~/.local/state}/herdr-graph/panel-jump.json` (`{kind, at, tab, id}`, `tab` the Herdr tab the action ran in) and focuses this tab's panel (`herdr plugin pane focus`), opening one first when the tab has none. Each panel reads the file on its one-second poll; only the panel of that tab acts, once per press, as `b`, `e` or `d` does. A jump older than 10 s is ignored: a panel that starts more than 10 s after the press does not jump; a panel that the action opens, or that restarts, within 10 s jumps on its first poll. `.next-needs-me` keeps its own behaviour (it focuses the agent that waits).

A lane whose section or last activity line changed since your last key press shows `•` before its name (kept in memory only).

### Text boxes

The answer box, the filter (`/`) and the filter of the data pane have one editor (`src/model/editor.ts`) and one reader of the keys (`src/input/text-keys.ts`):

| Keys | What they do |
| --- | --- |
| ← → | one character (an emoji or a letter with its accent is one) |
| Ctrl or Alt + ← →, Alt+B, Alt+F | one word |
| Home End, Ctrl+A, Ctrl+E | the start, the end of the line |
| Backspace · Delete, Ctrl+D | the character before · after the cursor |
| Ctrl+Backspace, Alt+Backspace, Ctrl+W | the word before the cursor |
| Ctrl+Delete, Alt+D | the word after the cursor |
| Ctrl+U · Ctrl+K | all before · after the cursor in the line |
| Ctrl+J, Alt+Enter | a new line (answer box) |
| Enter · Esc | send or keep · close |

- Some terminals send the same byte (`08`) for Ctrl+Backspace and for Ctrl+H. The panel reads it as Ctrl+Backspace: it deletes a word.
- A paste goes in at the cursor, with its lines. A paste never sends the answer.
- A long answer wraps to 5 rows at most, then scrolls with the cursor in view. A click sets the cursor.
- Esc closes the answer box and keeps the text. The text is there again when you open the same question, until the panel stops.
- Esc acts after 100 ms: a slow connection can cut an Alt key in two, and its first half is an Esc.
- A key in the answer box draws only the box (the first character also draws the screen once, as `[Enter send]` turns blue). New data waits until no key arrives for 500 ms. `node bench/answer-bench.mjs` measures it.

### Report tab

The report tab lists each node `ref` that is a file path, in node order (a relative path joins the lane's root), and shows one of them: Markdown (`.md`, or a name without an extension) is rendered by the panel's own parser (the syntax rules and the parse into blocks in `src/model/markdown.ts`, the layout of the blocks in `src/model/markdown-cells.ts`), any other file as plain text. Headings, `**bold**`, `*italic*`, `` `code` ``, lists with task boxes, quotes, code fences in a frame (a `mermaid` fence is drawn, see below), tables with box lines (as `header: value` blocks when wider than the pane) and rules are drawn; the `## TL;DR`, `## Decisions` and `## Risks` sections get a coloured bar. A click on a link, a URL or an absolute path opens it with the system opener. A construct the parser does not know shows as plain text.

The file is read by `src/source/bounded-read.ts`: a path that is not a regular file (a FIFO, a socket, a folder) is refused at once, the open never blocks (`O_NONBLOCK`), at most 256 KiB + 1 byte is read (`… cut at 256 KiB of 4.0 GiB` closes a larger file), and the handle is closed on every path; a read that takes over 2 s gives up. Control, direction and zero-width characters are removed from the shown text and a wide character is drawn as `□`; a link, a bare URL or a path keeps its destination as written (Unicode, wide and decomposed names open as they are); nothing in a file is run or fetched. At most 5,000 lines are drawn. While the tab shows a file, each poll of the live source (1 s) stats it once and reads it again only when it changed; nothing else starts. The same reader, with its own limit, reads `view.json` (8 MiB; a larger file, a FIFO or a folder is a file problem and the last good lanes stay), the GitHub `status.json` (64 KiB) and the session files (1 MiB; over it the file keeps its last needs and an alert names it; `yq` gets the text on standard input, never a path). The opener (Enter, a click on a path, `o`) refuses a path that is not a regular file before it starts: a `file://` URL is checked as its local path (another host, or a URL that does not parse, is refused), and `~/` is the home folder.

An item you address in the panel (an answer sent, an `[x]` or a `[dismiss]` that exited 0) leaves NEEDS YOU at once, before the engine records it. Its lane moves to the section it has without needs (`base_section` in `view.json`) and its head shows `answer sent 12s ago` until the engine agrees. An item still open after 10 minutes comes back with an amber line. `[start]` does not address an item: it starts the work. Kept in memory only.

### Mermaid diagrams

A `mermaid` fence in a report is drawn in the pane by the panel's own renderer (the parse and the layers in `src/model/mermaid.ts`, the drawing in `src/model/mermaid-cells.ts`): no process, no package, no network. `v` in the report tab shows each fence's source instead, and `v` again draws them.

- **Flowcharts** (`flowchart` or `graph`, directions `TD` `TB` `LR` `BT` `RL`): nodes `id`, `id[t]`, `id(t)`, `id{t}`, `id((t))`, `id([t])`; links `-->`, `---`, `-.->`, `==>`, with `|label|` or `-- label -->`, and their ends in every style (`<-->`, `--x`, `--o`, `x--x`, `o--o`); chains `a --> b --> c`; `a & b --> c`; `subgraph … end` as a titled frame. Comments (`%%`), `classDef`, `class` and `style` lines are skipped. Boxes are drawn with `┌─┐│└┘` (rounded, diamond and stadium corners by shape), links with `─│┼` and the heads `▶ ▼ ◀ ▲`, a cross end `✕`, a circle end `○`, dotted links `┄ ┆`, thick links `━ ┃`; a label sits on its link, else right or left of it, never over another link's line (top down: labels that would touch take another row). The same link twice is drawn once. Layers come from the longest path; a link back into a cycle is a dim `↺ to X (label)` line in its source's box (`↺ ┄✕ X` for another style or end), never a line; a long note wraps over more lines and is never cut.
- **Fit**: an `LR` (`RL`) diagram wider than the pane is drawn `TD` (`BT`); one still too wide is a list, one line a node (`a → b (label), c; ┄▶ d`: `→` a plain link, else its line and ends), under `(too wide for 44 columns: shown as a list)`. A drawing that would give one link's label, style or end to another is a list too, and says why: `parallel links` (two different links on one pair), `labels on links that join`, `links that join end differently`, `links that fork start differently`, `labels do not fit`, `a link label over 20 columns` (a label is never cut, so two labels with one prefix never read the same). A frame that would hold another box or a passing link is left out, and a `subgraph Title: a, b` line names its members.
- **Limits**: at most 30 nodes and 8 KiB a fence (as the removed `src/graphview.sh`); a larger fence, another diagram type (`gantt`, `classDiagram`, `stateDiagram` …) or a line the parser cannot read shows as framed source, and the frame names the reason (`mermaid gantt (source)`, `mermaid (32 nodes, over 30: source)`, `mermaid (could not read line 3: source)`). A `sequenceDiagram` shows as lines: `A → B: message`, notes and blocks dim. A drawing is kept by text and width, so a report renders once, not on each key.

The graph tab draws the lane's own graph with the same renderer under the map (or the time view), after a blank line: `nodes[].needs` as links, each box with the node's status mark and colour (`↺n` for retries). Under the boxes, after another blank line, "Node: <name>" shows the selected node: status, result (`last run: fail` while the node has not ended: a node that starts again keeps the result of its earlier run), retries, agent, times, needs, retry links in and out, its ref (a URL or its report file opens on a click) and its last history lines. A click on a box, or `<` and `>`, selects a node; by default the running node, else the last one started. A pick in the wide preview opens the detail, so the box scrolls to its last line. Under the facts, `files` lists the node's files as a key row (`[P plan md] [H plan html] [R report] [J result] [U summary] [F findings] [T posting] [L gate log]`, only those that exist) and one short path each, relative to the repository so it can be copied: the newest report `reports/<lane>-<node>-<stamp>.md` (with "newest of N rounds"), its `.result.json`, `.summary.md`, `.summary.json` (findings) and `.posting.md`, the newest gate log `gates/<lane>/<node>.<run>.log`, and for a plan node the plan of the approval question and its HTML (else the report's `-preview.html`). The key or a click opens the file with the system opener. `source/node-files.ts` lists them, again only when a folder changes. A pane too narrow for the boxes shows the node list instead and says so in one dim line. `v` does nothing in the graph tab.

## Lane flow

**The pull requests of the lane** are the first lines of the graph tab, under the pause of a paused lane and above the goal, the questions and the map (`prLines` in `src/model/detail-lines.ts`): the heading `PULL REQUESTS`, then one line for each open one, in the order of the lane. They are drawn by the function of the epics screen (`lanePrs`, `prLine`), so the words, the signs, the colours, the repository name and the cut at the width are the same. The number is a link for the mouse; `↑ ↓` and `← →` stay with the map, and `o` opens the first pull request of the lane. A pull request whose state could not be read stays in the list. With only merged and closed ones, one grey line names them (`#712 merged`); with none, nothing shows.

The graph tab opens on the lane flow map (`src/model/flow.ts`): the lane's whole state machine, from its first node to MERGED and DONE, with a dim slot for a later "deployed" step. It shows where the lane is (`▶ now`), which path it took (the rounds of each node, the retries of each loop) and where it heads (`▷ next`, from the engine's `next_step`). A LANDABLE lane adds one line under `▷ next`, `waiting: <step>: <reason>`: why it has not merged yet, from the same `next_step` (else the merge check reason, `waiting_merge`), cut to the pane width. The list shows the same line under the lane. The panel reads only `view.json`: no process, no `gh` call, no lane file.

- **Stations**: each graph node in `needs` order (a topological order; ties in graph order), then the post-PR steps PR, CI, reviews, ready, queue, bump, merge, done and deployed (`flow.post`). A running node or post-PR step is inverted (amber), the next station is blue with `▸ next`. A closed lane shows `✗ closed` where it stopped; a paused lane marks each node that ran with `‖` and `paused (was running)`, with no spinner, its heading says `PAUSED (was WORKING)`, and its next step is `after the pause` (`src/model/pause.ts`, the one place of these words); a queued lane shows its start condition as next; a merged lane heads to DONE while the engine releases its agents.
- **Wide map** (map layout `auto`: a detail at least 100 columns wide, every station at 8 columns or more, `z` in a narrow pane; map layout `wide`: always): one horizontal track under a ruler of lane states (QUEUED, PLANNING, WORKING ⇄ REVIEWING, LANDABLE, MERGED, DONE, a dim DEPLOYED). The path taken is a heavy green `━`, the way ahead a thin dim `─`, the deployed slot `┄`. Parallel nodes split the track with `┳` and join it with `┛`; more than 3 branches are a list. Review loops arc above the track (amber), gate loops below it (red); labels sit on two staggered rows; NOW, NEXT and WHY close it.
- **Tall map** (map layout `auto`: any narrower pane; map layout `tall`: always): the lane name, state, PR and the `map │ time` switch; `▶ now` and `▷ next`; the lane states as headings with their time; one row a station with the result of each kept round on the right, oldest first (`✓` pass, amber `✗` changes, red `✗` fail; at most 8, `+n` first when the history has more). Loops are brackets in a 3-column gutter: `┌▶` on the target row, `└n` on the source row. A running gate shows its counts and up to 5 failing names. Then the CI checks of the head commit, the why line and a legend. A short pane drops the why line, then the CI line, folds the legend to `? legend`, then folds each finished lane state to one line; `▶ now` and `▷ next` never drop.
- **Counts**: a loop's `n` (or `×n`) is the number of retries the engine recorded on that edge (`nodes[].loops[].taken`, from the lines a successful `lane.sh retry` writes), never the number of `changes` or `fail` results. A retry asked for but not run yet draws the bracket dashed (`┆`, `retry pending`); a retry stopped by the edge's `max` says `limit n reached · waits for you`. Neither adds to the count. An edge never taken is dim with `0`.
- **Unknown is a state**: a time the source does not keep says `? no time recorded`; failed GitHub facts say `? PR facts unknown: <error>` on every post-PR station; stale facts add `as of hh:mm`; a bounded list says what it omits (`+n` rounds, `◂ n earlier states`, `≥ n reviewers`, `from the last 30 of 41 reviews`, `checks 30 of 120`, `head commit only`, `≥ 0/60 open` when only 50 of 60 review threads were read). The CI station follows the head commit's rollup state (`flow.post.ci_state`, over every check); without one, a check list that no total proves whole (cut, or with no total) and with no failure or pending check in it says `CI state unknown`, never a pass. A review list the facts cache does not hold says `? reviews not read`; a list with no total shows `≥ n reviewers`. The next station is the engine's `next_step`: `kind: node` names a graph node (a node may be named `pr`), `kind: post` a step after the pull request; a next node that runs or failed keeps its mark; an older `view.json` draws the graph nodes only and says `n/a: engine too old`, never `0`.
- **Map layout**: the last line of the map view, below the node details, is `map layout: auto  tall  wide`. The current choice shows in brackets and inverted. Click a choice to set it. It has no key.
  - `auto` (the default): the panel picks the wide or the tall map by the detail's width, as above.
  - `tall`: the tall map at every width.
  - `wide`: the wide map at every width. In a detail narrower than the wide map, the panel cuts each line at the width and does not wrap it. The `map │ time` switch stays at the right edge.
  - Only the map view changes. The time view, the other tabs and the boxes under the map stay the same.
- **Remembered view**: `t` (or a click on `map │ time`) switches map and time for every lane. The choice is kept in `${XDG_STATE_HOME:-~/.local/state}/herdr-graph/panel-ui.json` (`{"graph_view": "map", "map_layout": "auto"}`), written only on `t`, a click on a map layout choice a top tab switch (key `screen`), a fold on the standup screen (key `standup_collapsed`) or on the epics screen (key `epics_folds`), a fold of the NEEDS YOU section (key `needs_open`) or a change in the Look popup (key `look`), atomically (a temporary file, then a rename); a write keeps the other keys. The panel never writes it on a poll. A missing or broken file means `map` and `auto`; an unknown map layout means `auto`. A failed write says so in the footer and the choice stays in memory. `--mock` writes nothing.

## Next move card

The control screen shows one move under the overview strip, behind an accent bar `▌` (layout B of the decision hub, `docs/ui-options/next-move-card.html`; the NEEDS YOU layout: `docs/ui-options/card-needs-layout.html`): line 1 `NEEDS YOU` (a tier 1 move) or `NEXT`, the lane (or `● <title>` for an orchestrator need), the kind and the age, with the counter (`2 of 7`) and `[‹][›]` at the right; then the Reason, on one line or more; then the buttons; with two or more NEEDS YOU items, a line `also: <next item> · <age>` and `then N more` at the right; then a thin dashed rule. It stays in place while the list scrolls.

- **Colours**: the bar and the word take the colour of the move's section: a NEEDS YOU or failed move red, with the Reason amber for NEEDS YOU; a landable or done move green; a merged move purple. The buttons have the one button style of the panel.
- **One button style, on every screen** (`model/button-state.ts`): blue works; filled green is `[start]`, `[send]`, `[fix]`, `[approve merge]` and `[mark ready]`; filled red is an armed `[confirm?]`; green and red text with `✓` or `✗` is the result of the last press. Grey does nothing now, and a press says why in the footer: `[focus]` with no live agent, `[answer]`, `[start]` or `[move to DONE]` with no orchestrator, `[move to CLOSED]` while the lane still finishes, a button whose command still runs, `[‹][›]` with one item, `[Enter send]` with no text, `[N address all]` with no item for an orchestrator, and the footer's `[n next] [b] [e] [d]` when no lane is of that kind. The views and the keys read the same function, so a grey button never works and a bright one always does something.
- **The Reason** (`model/reason.ts`): the line under the head starts with `Reason: ` on every kind of card. It says in at most 3 short sentences what happened, what the item waits for and who must act. The engine's own lines become plain words: no path, agent name, commit id or engine word. With several causes it gives the most important one; the detail view keeps the full text. A question keeps its own words (a path in it shows as its file name). When no cause is recorded, the Reason says so.
- **The Reason's link**: when the item names a file or a folder that exists (a report, the plan of an approval, the `--ref` of a question), the Reason ends with `open report`, `open plan`, `open file` or `open folder`. It is an OSC 8 `file://` link for the terminal's own link click; on WSL it has the Windows form of the path (`wslpath -w`), so a Windows terminal opens it. Only a document, a picture or a folder without a dot in its name has the terminal link. A plain click goes through `scripts/open-files.sh`, as the `[open]` buttons do: one opener, with the same safety rules. When a drawn `[open]` button opens the same file, the Reason has no link; when that button has no room, the link is there. The files are checked once per snapshot (`source/reason-links.ts`); a missing one has no link, and a URL or a network path is never one.
- **NEEDS YOU folds under the card.** The section starts folded: its header holds one line, `NEEDS YOU (3) ▸ on the card above · n next`, with `[N address all]` at the right, and the card holds its items. Space, Enter, → or a click on the header opens it (`▾`); Space, ← or a click folds it. The fold is kept in `panel-ui.json` (`needs_open`). On the folded header, `a`, `s` and `x` act on the card's item, as its buttons do.

- **The moves** (`model/next-move.ts`) come from the snapshot, never from the drawn rows, so a folded lane or a folded group loses nothing. In order: tier 1, each orchestrator need, then each open request of each NEEDS YOU lane (a NEEDS YOU lane with no open request is one move with `[start]`), then each open request of a lane in another section (paused, landable; not CLOSED), then the panel alerts; when there are epics, the NEEDS YOU lanes go in the order of the epics (see "The epics screen"); tier 2, a failed lane (the `e` rule); tier 3, a landable lane; tier 4, a merged or done lane. Under a filter (`/`) only matching lanes count and the orchestrator needs are left out, as in the list.
- **The current move**: the cursor on a NEEDS YOU title row gives that request; on any row of a NEEDS YOU lane, its first request; on any row of a lane that is a tier 2-4 move, that move; else the move the card was last stepped to (`[‹][›]`, Shift+← →, `n`, `[show]`) while it is still a move; else the first move.
- **Only what you can act on has a card** (`model/lane-next.ts`). A lane where the engine, CI, an agent or the orchestrator acts next has no card and no place in the counter: ignored failed checks, a fix that an agent works on, a merge that the engine does next. It stays in the list with its state. A problem (a failed step, failed checks, a conflict, an event nobody handled) becomes a card once no agent works and the last sign of work is older than the stuck limit (`view.json` `stuck_after`, 2 hours by default). The last sign of work is the newest of the lane's state, its runs, its history and the end of a failed check. A merge that waits for your approval, and a question, have their card at once.
- **The buttons act on the card's move**, never on the cursor row: a plan approval shows its options (bold), `[open HTML]` (when the plan is a listed report file), `[answer]`, `[start]`, `[dismiss]`; another recorded question `[answer]` `[start]` `[focus]` `[dismiss]`; a live ask `[answer]` `[focus]` `[start]` `[dismiss]`; a ui-design decision `[open]` `[dismiss]`; an orchestrator need `[send]` (with a prompt) or `[start]`, then `[dismiss]`; a panel alert only `[dismiss]`; a NEEDS YOU lane with no open request `[start]` `[focus]` `[show]` `[dismiss]`; a failed lane `[fix]`, `[focus]`, its PR buttons (an open PR with a failed check), `[show]`, `[dismiss]`; a landable lane `[fix]`, `[approve merge]` or `[mark ready]`, its PR buttons, `[show]`, `[dismiss]`; a merged lane `[move to DONE]`, its PR buttons, `[show]`, `[dismiss]`; a done lane `[x move to CLOSED]`, its PR buttons, `[show]`, `[dismiss]`. A lane that the engine finishes itself (`view.json` `finish.by` is `engine`: close-on-merge, auto-done, auto-close or its after-merge work) is not a move: the card shows only what waits on you. The PR buttons: one PR gives `[open PR #943]`; more PRs give `[open PR #943] [#944] [#945]`, one button per PR, each opening its own PR. The first is the PR the `o` key opens (the first open PR, else the first PR). Past 3 PRs, `[+N more]` opens the lane view. Each `#943` has the colour of its PR's state (open, approved, changes requested, merged, closed; a draft has the button colour); the brackets and `open PR` keep the button colour. On a narrow card, after `[show]` drops, the PR buttons after the first go into `[+N more]` from the right. A button shows its key letter (`[a answer]`) only while that key, pressed on the cursor row, does the same act on the card's move. Each button shows `…` while its command runs, then `✓` or `✗`. A move that is gone says `that item is gone` and sends nothing.
- **`[fix]`, `[approve merge]`, `[mark ready]`** (key `s` on a row of the lane; `model/lane-next.ts`): the first button of a failed or landable lane whose problem someone must resolve. It gives the problem to the lane's orchestrator with the code of `[start]`: what it is about, the failed steps and checks, the links and the head commit (`references/start-item.md`, "A lane card's hand-over").
  - `[fix]`: a failed step, failed checks, no pull request, old or missing GitHub facts, a conflict, requested changes, a missing review, or a refusal of the merge check.
  - `[approve merge]`: only your approval is missing (auto-merge is off). `[mark ready]`: a draft that waits for you. Both need two presses (`[confirm?]`). The panel never merges: the orchestrator runs `merge.sh run`, which makes every check.
  - After the message is sent, the button shows `[waiting]`, the Reason says that the orchestrator has it, and a second press sends nothing. The `[start]` of a NEEDS YOU lane with no question does the same. It acts again when the problem changes, when 30 minutes pass, or after a restart of the panel.
  - While ignore-ci is on (`ci_ignored`), failed checks make no card.
- **`[‹]` `[›]`** (and Shift+← →) step from the current move to the previous or next one, wrapping: the cursor goes to the move's row (the title row of a request, `O<session>:<id>` of an orchestrator need, the head row of a lane). A folded NEEDS YOU lane unfolds first, so its title row is drawn. While the NEEDS YOU section is folded, a NEEDS YOU move's row is not drawn: the cursor goes to the NEEDS YOU header. `[show]` does the same and opens the details of the lane on the graph tab, on the screen where you are.
- **`[move to DONE]` and `[x move to CLOSED]`** need two clicks, as `[dismiss]` does: the first shows a red `[confirm?]`; the second asks the orchestrator that owns the lane to mark it done (`dispose.sh --yes`) or to close it (`engine.sh close --yes`). The prompt says that you confirmed it in the panel, so the orchestrator goes ahead and does not ask again; AFK stays on. With no orchestrator: `no orchestrator owns <lane>; mark it done in its chat`.
- **`[dismiss]`** (key `i`, on the card's item wherever the cursor is) needs two presses: the first shows a red `[confirm?]`; the second dismisses (`session.sh del`, `lane.sh withdraw`, `ui-asks.sh dismiss`, or for a panel alert `panel-ui.json`). On a live ask it hides that one ask (its lane, node, agent and generation; `ui-asks.sh dismiss-live`), also after a restart of the panel: nothing is sent to the agent, the question is not answered and the node does not change. The next ask of the same agent shows again. On the card of a lane with no question (failed, landable, merged, done, stuck, blocked) it hides the card and its place in the counter while the card is about the same thing (`ui-asks.sh dismiss-card`), also after a restart: the failed step and its run, or the pull request, its head and its failed checks. Time that passes is no change. The lane stays in its section, and the engine, the merge and the orchestrator go on as before. Esc, another key or click, or 5 s disarm it.
- **Heights**: 22 rows or more, the full card (3 rows and the Reason, one more with the `also:` line). The Reason wraps to the card's width, to at most 2 lines at 22 rows and one more for each 6 rows, up to 6; a longer one is cut with `…`, never its link, a button, the counter or the `also:` line; 10 to 21 rows, one line (`▶ needs you:` or `▶ next:`, the lane, the Reason cut, one button and `[›]`; for a question, a live ask or a plan approval the button is `[answer]`, whose popup shows every option, and `[dismiss]` only for a panel alert, its one button); under 10 rows, none. Nothing waiting: one line, `✓ nothing needs you · N lanes go on: <names>` (or `· nothing runs`; under a filter `✓ nothing needs you in filter "<text>"`).
- **Narrow**: a button drops whole and is never shortened. Option buttons never drop; buttons without a key letter (`[dismiss]` too, but never an armed `[confirm?]`) drop first, then the PR buttons after the first go into `[+N more]`, then the buttons that are not bold, from the right, then the bold one: the button that resolves the card, and an armed `[confirm?]`, stay longest. The `[open]`, `[open files]` or `[open folder]` button of a question's files stands right after the bold button or the options (after `[open HTML]`), so it stays longest: `[answer] [open] [start] [focus] [dismiss]` loses `[dismiss]`, `[focus]`, `[start]`, `[open]`, then `[answer]`. An armed `[confirm?]` stays; when the options leave no room for it, it moves to the first place.
- `m` hides and shows the strip and the card together. The epics screen has both; the standup screen has no card.

The GUI front end (`gui/mods/`) does not exist yet: the next move card, the keys `b` `e` `d` and the jump file are CLI-only until it is added.

## Time view, strip and stats

Every number comes from `view.json`, where the engine counted it over the whole lane file (`scripts/src/view.sh`), never from a bounded list. The panel reads no `events.jsonl`, starts no process and calls no `gh`. Each number names its source and its coverage: the lanes in view (a lane removed by `lane.sh clear` leaves the view, and its numbers go with it). An older `view.json` without a field shows `n/a: engine too old`, never `0`; with some lanes on an older engine a line says `(3 of 5 lanes)`.

- **Time view** (`t` in the graph tab; panel-ux PR 6 adds the lane flow rows): a band of lane states from `flow.states` (the last 20 spans; `◂ n earlier states` when cut, and the axis starts at the oldest kept span), then one row a node, then one row a post-PR step, each mark only at a recorded time: a CI check with a start and an end is a bar, a step with one time (PR opened, a review, ready or a decision the engine saw) is a point `●`, a step with no recorded time says `? no time recorded`, a current state with no history (queue place, bump level) is text with `now`. A check that has not started says `○ queued · no start time`; the PR row says `checks: head commit only`. A pane under 70 columns merges the checks into one CI row. The steps ahead show as `▸ next: …`. The node rows: its runs as bars on one axis from the lane's first run to now (`│` while the lane is open), coloured by result, with the duration of the last run, `↺` retries and the gate counts. A node keeps its last 10 runs (`nodes[].runs`); `+n earlier runs` counts the rest (`runs_total`). A run with no end record (a later run replaced it, or it was reset) is one grey `?` at its start and says `end unknown`: only a run that still runs reaches now, and a finished lane's span ends at its last known time. A run is one start: a second `running` record of a node that already runs (the gate start) is the same run; a start after the node's own question was settled is a new run when the answer returned the stopped node to waiting (a `<node> waiting` line); a question alone proves no stop (its agent may have stayed live), so a live answer, and an older history without that line, keep one run. A waiting node shows `·`; a queued lane shows its start condition. An amber `⏱` marks a running node over twice the median of 3 or more earlier runs of the same node name in the lanes shown (`median of the last 10 runs` when a node kept only those).
- **Overview strip** (`m`): the count of each open section and the age of the oldest open question that waits for you (`*`: never put to you, its age from when it was recorded). A pane under 10 rows has no strip.
- **Stats** (`M`): the lanes that entered DONE, MERGED or CLOSED today (`entered_today`, from the history), your answers, AFK answers and withdrawn questions of today and the median wait for your answer (`answer_stats`; an answer recorded before `lane.sh answer --by` counts as no author; the median is `n/a` under 3 values and `n/a (incomplete)` when a lane sent 500 of more waits), the longest-running node, open retries, failed checks (the facts cache; a check run that completed with any conclusion but success, neutral or skipped, as `ci.sh` judges it; pending checks are counted apart) and the node runs started each hour of the last 12 (`runs_hourly`; `▒` for an hour a lane's older view does not cover). "Today" and the hours are the engine's local boundaries (`stats_window`); a view from an earlier hour says `as of hh:mm`.

## Look: a drawing style per chart kind

`V` on the control screen opens the **Look** popup. Every kind starts at `today`, so a panel with no saved look draws exactly what it drew before.

| Kind | Styles (the first is the default) | Where it shows |
| --- | --- | --- |
| line | `today` · `axes` (ticks at 1, 2, 2.5 or 5 × 10ⁿ, labels only on tick rows, the unit on top, an end label such as `p95 72` for the legend, `┴` ticks and `now` on the time axis) · `area` (two pixels a cell with `▀ ▄`: the first series over a filled area) · `area+axes` | the data pane |
| bars | `today` · `eighths` (steps of one eighth of a cell, `▏▎▍▌▋▊▉`) · `eighths+pie` (also `○◔◑◕●` before each gauge, always with its number, and `◑ 4/8` nodes done of all on the lane row) | the costs bars (observability tab), the lane rows; the data pane's bar and gauge cards |
| spark | `today` · `marks` (`↓min ↑max`; with `thresholds`, `≥n` for the smallest `gte` in its tone, and each cell in the tone of the highest `gte` it reaches) | the observability tab and the stats popup (`M`, only `↓min ↑max`, only when the line still fits); the data pane's spark cards |
| heatmap | `today` · `ramp` (9 steps to the first colour, 2 keys a line with `▀`, labelled `k1/k2`; an odd last key on its own line) | the data pane |
| diagrams | `today` · `boxes` (the wide flow map's stations as boxes: done `╭╮`, now `┏┓`, ahead `┌╌┐`, each with a mark `✓ ▶ ·`, `─▶` between them, a recorded retry as `╰─ retry ×1 ◀──╯`; Mermaid plain boxes rounded) | the graph tab's wide map and the report tab's Mermaid |
| motion | `off` · `spinner` (a braille cell `⠋⠙⠹…` on the running node and its lane row; opt-in, measured cost below) | the selected lane only, 2 frames a second, while it runs on the screen |

- **Keys in the popup**: `↑↓` (`j k`) move between kinds; `←→` (`h l`, `Enter`, `Space`) step the style; `0` sets every kind to `today`; `Esc` or `V` closes. A click on a row's `‹` or `›` steps that row. Each row shows a short sample of its style.
- **Saved at once**: each change writes `panel-ui.json`, key `look` (`{"line": "area+axes", "bars": "eighths+pie", "spark": "marks", "heatmap": "today", "diagrams": "boxes", "motion": "spinner"}`), atomically; there is no apply step. A missing kind, an unknown style or a broken file is `today` for that kind. Every other write of the file keeps the key.
- **What redraws**: the control screen redraws at once what it draws (the flow map, Mermaid, the spinner, the lane-row pie, the costs bars, the observability and stats sparks). The line and heatmap charts draw only in the data pane: it reads `look` at start and again when its folder watch (or its 1 s poll) sees `panel-ui.json` change. In the popup, the row's sample is the only preview of line and heatmap.
- **Colour depth**: `area` and `ramp` mix colours and need 256 colours or more; with fewer, they draw `today` and the popup row says `needs 256 colours`. `NO_COLOR` turns colour off; the glyph styles still apply, and a spark row with a breach ends in `!`.
- **Widths**: under 40 columns, `axes` and `marks` draw `today`. `marks` drops `≥n`, then `↓↑`, before a row keeps fewer than 8 spark cells. `◑ 4/8` and the spinner drop whole from a lane row that would not fit them. A boxed flow row wider than the detail keeps today's wide map; the tall map keeps its marks.
- **Precedence**: today's look (`model/chart-style.ts` `DEFAULT_STYLE`), then the picked styles (`lookStyle`), then the stream's own `meta.style`: an explicit key of the stream wins (a `"line": "braille"` stream stays braille).
- **Motion budget**: `node bench/pty-bench.mjs --motion [--seconds N]` runs the `--mock` panel with `motion` `off`, then `spinner`, on a running lane, and prints frames a second, CPU, RSS and key latency against the budget (at most 4 frames a second, +3 CPU points, +10 MB, key median +5 ms). At 4 frames a second on every running lane the spinner cost 6.9 CPU points and 52 MB, so the plan's fallbacks apply: 2 frames a second, on the selected lane only.
- **Motion cost (measured, opt-in)**: `spinner` is an opt-in style; `motion` stays `off` by default, as every other kind stays `today`. On an 80 × 50 pane with a running lane selected, `spinner` adds 1.6 to 1.9 points of one CPU core and no key delay, and the panel's memory (RSS) grows by about 20 to 26 MB in 20 s and levels off about 40 to 50 MB above `off` (60 s: +41 MB; 120 s: +52 MB; about 140 to 150 MB in all). That is over the plan's 10 MB budget; the user chose to keep the style as opt-in. It is not a leak: each Ink frame draws the whole screen, and V8 grows its heap for that garbage. With nothing running on the screen, `spinner` draws no frame and costs nothing.
- **CLI only**: the styles are terminal glyph styles. The GUI front end draws native charts from the same data; it ignores the `look` key and the `look` popup kind.

## Observability tab

Tab 5 (key `5`) holds one lane's metrics, history, charts and costs. Its sub-tabs sit in a row under the tab bar; `← →`, `, .` or a click step them. Each number names its source and how much of it is counted; a field an older engine does not send says `n/a: engine too old`.

- **metrics**: node run times (last, median of 3 or more, max, from `nodes[].runs`, `10 of 14 runs` when the node kept fewer than it ran), retries (`nodes[].retries` and each retry edge's `loops`), what waits for you now (the open questions), today's answers by you, by AFK and with no author, withdrawn ones and the median wait (`answer_stats`), gate times (the gate heartbeat and the gate node's runs), review rounds (the review nodes' `runs_total` and the newest review summary), the time in each lane state (`flow.states`) and the decisions made without you (decide.sh records).
- **timeline**: the graph tab's time view (`t` there shows the same; both stay).
- **audit**: the lane history (`audit`: the last 200 history lines of the lane file; `history` gives the total) and the lane's decide.sh records (`decisions`, the last 50 by time, from the session files), newest first. Each line says who acted when it can tell: `user`, `AFK` (a tier 1 or 2 decision, an AFK answer) or `engine` (state moves, node results, merges, the merge, close, record and dispose records). A record shows its reason and the user's words it follows from. Filter chips at the top (`[all n] [state n] [nodes n] [asks n] [decisions n] [merges n]`) and `< >` show one kind. An older view shows the last 10 lines and says so.
- **events**: the lane's notifications from the event log (`${XDG_STATE_HOME:-~/.local/state}/herdr-graph/events.jsonl`, its last 256 KiB, read only while this sub-tab shows; `events.jsonl.1` is not read). They say what was sent to the orchestrator and to you; they are never lane facts.
- **charts**: the last run of each node as a bar, each node's run times per round as a sparkline (`▒` a run with no end record), the runs started each hour of the last 12 (`runs_hourly`) and the time in each lane state.
- **costs**: the estimated cost and tokens of the lane up to DONE. See "Costs".

The overview strip (`m`) and the stats popup (`M`) stay where they were: they count every lane in view, and the keys do not change.

## Top tabs: control and standup

The first line of the panel is always the top tabs: `▌control│standup`, and `▌control│epics│standup` when there are epics (under 24 columns the active name and the first letter of the others: `c│▌epics│s`). The active name is bold with `▌`. `` ` `` (backtick) or a click on a name switches; on the standup screen the line also says `since <Mon D>`. The choice is kept in `panel-ui.json` (key `screen`, beside `graph_view`; see "Remembered view"), so a restart opens the same screen. The control screen is the panel as before, under this line. The data is `src/model/standup-summary.ts`, the lines `src/model/standup-summary-cells.ts`, the view `src/ui/StandupView.tsx`.

The standup screen shows `view-standup.json`: every change since the start, in plain words, for a standup. "The start" is the oldest started change, at most 14 days back (`su_summary`). The layout is "Day by day" (`docs/ui-options/graph-standup-summary-r3.html`, Option A):

- **Day first** (`standupBlocks` in `src/model/standup-summary.ts`): **Still going** first, then one block per day, newest first. Under each block, one cyan heading per repository and project, `development-skills (herdr-graph-engineering)`, and under it, indented, its changes. In a monorepo the project is the conventional-commit scope of the change's PR title, else the one plugin or package folder its branch changes (the engine's `repo` and `project` of each item); a repository with one project shows its name alone. Under each block the groups go by repository, then project, the repository alone first; a blank line separates blocks only. The summaries of several repositories merge into the same groups; an older engine's file (no `repo`) goes under the name of its repository folder.
- **Still going** (started earlier, not finished), the first block, left out when nothing goes: two lines a change. Line 1: the mark (`◐` ongoing, `■` blocked), the name and its age on the right (`today`, `1 day`, `N days`). Line 2: where it stands now in words, `blocked:` first for a blocked one, and its `#N` on the right.
- Then one block per day with a change, newest first: `Today · Wed Dec 9`, `Yesterday · Tue Dec 8`, then `Mon Dec 7`, with `[copy]` at the right; each done change as `✓ <name>  #N`.
- **Folds**: each block heading and each project heading has a marker, `▾` open or `▸` folded; a folded heading shows its count, `▸ Today · Wed Dec 9  (3)`. A click on a heading or its marker, Enter or Space on the selected heading toggles it; `←` folds (on a change: its project, and the cursor goes to the project heading), `→` unfolds. `-` (or `[- collapse all]`) folds every block; `+` (or `[+ expand all]`) unfolds everything. The folds are kept in `panel-ui.json` (key `standup_collapsed`, at most 100 fold ids: `going`, a day `YYYY-MM-DD`, or a day, a slash and a project heading), so a restart and a refresh keep them.
- **[copy]** on a day heading (or `c` on a selected day heading) runs `lane.sh standup copy --day <YYYY-MM-DD>` for each repository: that day only, a title, a line with how many changes finished that day, then its projects and changes, in the Slack note format. It shows in the same popup as `c`; the footer says `copied the standup of <Wed Dec 9>: N changes`.
- The last line: the legend `✓ done  ◐ ongoing  ■ blocked`, `[? keys]`, `[- collapse all]`, `[+ expand all]` and `[c copy for Slack]`; when it is narrow, the legend goes first, then the fold buttons.
- A change's name is the title its implementer wrote (`lane.sh standup title`), else its PR title, else the first sentence of its idea. Changes of every lane count, closed and cleared ones too; a monitor or ingest lane, an abandoned change and an excluded entry do not.
- ↑ ↓, PgUp PgDn, g G and the wheel move the cursor over the headings and the changes, day by day, then project by project. Enter (or a click on the selected change) opens the details of its first lane on this screen, at its standup tab (6), as on the epics screen (see "The details open in place"); a lane that was cleared says `this change's lane was cleared`. A click on `#N` (or `o`) opens the pull request.
- `c` (or `[c copy for Slack]`) runs `lane.sh standup summary --note` for each repository and shows the note in a popup (day first the same way: **Still going**, then a bold block per day, each with an italic heading per repository and project), to select and copy; `c` or Esc closes it. Esc on the screen goes back to control.
- Older standups: once a day the updates older than the 14 days or already shared, and the days before the window, move to the archive (`lane.sh standup archive --run`; `references/view-contract.md`, "The standup archive"), so old days never grow the screen. When the archive holds anything, the screen ends with `Archive: N updates, M days before <Mon D> · A opens`. `A` (or a click on that line) runs `lane.sh standup archive` for each repository and shows it in a popup: one heading per repository and project, and under it each archived day, newest first, with its done changes and its archived updates; `A` or Esc closes it.
- Under 40 columns the age and the PR number go first; names end with `…` when they do not fit.
- An engine without the file: the screen says `the standup summary needs a newer engine`; the tabs still work.

The GUI front end does not have the top tabs yet: they are CLI-only until it is added.

## The epics screen

An epic is one result that two or more lanes make ("Epics" in the plugin's README). The tab `epics` is there when there is at least one open, parked or closed epic, or an initiative. With none, the panel is as before: two tabs and the same order on the card. The strip and the next move card stay above the screen. The data is `src/model/epics.ts`, the lines `src/model/epics-cells.ts`, the keys `src/state/epics.ts`, the view `src/ui/EpicsView.tsx`.

- **The order** is the order of the user, never an order by state: each initiative with its open epics, the epics with no initiative, the parked epics, `No epic`, then `Done` (folded at the start).
- **An epic row** has the state of its work, a bar with the closed and the total count, and the next step. Its open lanes are under it. A closed lane has no row: the bar counts it. From 90 columns these are columns; a narrower pane puts the bar and the next step on a second line. One empty line stands between two epics, also when they are folded. It is no row: the cursor and a click pass it.
- **The pull requests of a task**: a task with one or more has a marker, `▸` closed (the default) or `▾` open. A task with none has no marker, and its name has the same column. An open task has one line for each pull request, in the order of the lane: `● #712 · draft · checks pending`, the words and colours of the control screen (`prLabel`, `prTone`, `ui/PrLink.tsx`). The number is a link. The repository stands before the number (`shed#12`) only when it is not the one of the lane, or when two pull requests of the task have the same number. The data is the `prs` of the lane in the snapshot: no new read and no GitHub call.
- **The state** of the work and the counts come from `epic.sh show --json`. The panel computes none of them.
- **Keys**:

| Key | On an epic, `No epic`, `Done` | On a task (a lane) |
| --- | --- | --- |
| ↑ ↓ j k, PgUp PgDn, g G, the wheel | select, page, first and last, scroll | the same |
| Enter, a second click | fold or open; on a closed epic the footer shows its "done when" | open its details on this screen, at its graph; on a pull request line: open it in the browser |
| Space, ← →, a click on `▾` `▸` | fold, open | fold, open its pull requests; `←` on a folded task folds its epic and selects it; `←` on a pull request line folds its task |
| a click on `#712` | | open the pull request in the browser |
| - + | fold, open every group (not one that the filter holds open) | the same |
| a f o | act on the item of the card | act on this lane; `o` on a pull request line opens that one |
| s O | act on the item of the card | act on the card's item of this lane; with none, the footer says so. On an ingest lane `s` starts its next item, as on control |
| x | the footer says how to ask in the chat | moves a DONE lane to CLOSED, after a yes |
| n, b e d | the next item that needs you, the next blocked, failed or done lane; in a folded epic, that epic | the same |
| /, Esc | filter by the name of a task, an epic or an initiative (a folded epic with a match shows it; the card has the items of the tasks that show); Esc clears the filter, then goes to control | the same |

- A key that acts only on the control screen does nothing here, and the footer says so.
- **The details open in place** (`src/state/in-place.ts`), on this screen and on the standup screen: the detail view of the control screen, with the same tabs, keys and buttons. From 110 columns it is beside the list; in a narrower pane it is below the list. The list stays, with its folds, its selected row and its scroll. Esc closes the details, and you are on the same row. A click on another task shows the details of that task. While the details are open, ↑ ↓, PgUp PgDn, g G, the wheel and the keys of the detail act on them; a click on the list, `-` `+`, `n` `b` `e` `d`, `/` and the card act as before. Another top tab closes the details, and the control screen is as you left it. A lane in CLOSED opens its details too. For a lane with no data, or one that was cleared, the footer says why.
- **A second click**: the first click selects, the second one opens. A click on a marker or on a number is never the first one.
- **The next move card**: `[‹]` `[›]` and Shift+← → step its item and select the lane of it, or its folded epic. When you select a lane that has an item, the card shows that item. `[show]` opens the details of the lane on this screen.
- **The order on the card** is the same on control and epics: an orchestrator need, a lane with the priority `emergency`, then the lanes epic by epic, then the lanes with no epic, then the panel alerts. The card names the epic after the lane. The open NEEDS YOU list on control keeps its own order.
- **Kept after a restart**: the screen (key `screen`) and the folds (key `epics_folds`, at most 100; an open task is `+t:<repository folder>#<lane>`, and it goes away with its task). When the last epic goes away, the control screen shows. The epics screen stays the saved screen: it opens again after a restart, or with the next epic when no key and no mouse event came before it.
- To make, change, park or close an epic, say it in the orchestrator chat.

The GUI front end does not have the epics screen yet: it is CLI-only until it is added.

## Standup tab

Tab 6 shows the lane's standup timeline (`view.json` `standup`, written by `lane.sh standup`; `references/view-contract.md`). The data is `src/model/standup.ts`, the lines `src/model/standup-cells.ts`.

- The first line is `In progress:`, the one pinned line an agent replaces in place (`lane.sh standup progress`); `-` when there is none.
- Then `A · never shared` (every entry) or `B · N not shared since entry E` (the entries after the shared marker).
- Then every entry, oldest first: its box, the time (with the date when the times span more than a day), the type (`started`, `main`, `scope`, `review` with its human reviewer, `blocker`, `in_review`, `done`), the text and its link.
- The tab's badge (`6 standup·N`) counts the entries after the marker, or every entry when the lane was never shared.
- A click on an entry's `[ ]` runs `lane.sh standup mark --lane L --id E`: that entry and every older one show `[x]`. A click on an `[x]` moves the marker back: it marks the entry before it, or runs `lane.sh standup unmark` on the first. The box shows the write's mark as the action bar does: `[ …]` while it runs, then `✓` (2 s) or `✗` with the error. One write per lane runs at a time. These two commands are the only writers of the marker; the panel never writes the lane file.
- A link in an entry opens on a click.

The GUI front end (`gui/mods/`) does not exist yet: the standup tab is CLI-only until it is added.

## Costs

The costs sub-tab of tab 5 shows what the agents of one lane cost, per node run, in run order, up to DONE. Every $ is an estimate.

```
COST (estimate)                 total ~$17.75
plan         r1  $3.10  ███████
plan-review  r1  $1.05  ██
plan         r2  $4.20  █████████
plan-review  r2  $2.00  ████
impl         r1  $4.00  ████████
review       r1  $0.90  ██
rest             $0.40  █
orchestrator    ~$2.10  ▒▒▒▒
↻ plan ⇄ plan-review ×2 = $10.35 (59%)
```

- **Cost**: the header holds the total, with the orchestrator's share. Below it is one line for each node run, in run order. Each line has the node, its round and its cost.
  - The round is `r1`, `r2`, ...: each run of a node starts a new round (a retry or a loop edge).
  - A bar shows the cost of the line. The widest line gets the full bar (at most 40 cells); the other bars are in proportion to it. A line longer than the panel is cut at the edge. It does not wrap.
  - `rest`: the usage after the last agent run ended, up to DONE (merge, bump, ...). It shows when the lane is DONE or when it has such usage.
  - `orchestrator`: the orchestrator's share of the lane, with the bar `▒`.
  - `↻ <to> ⇄ <from> ×N = $X (P%)`: one line for each graph loop that ran more than once (a retry edge that fired). N is the number of rounds. $X is the sum of the runs of the nodes on the loop. P is its share of the lane total.
  - Below: the orchestrator's message count and its shared spend, the runs not read and why, and the models with no price.
- **Tokens**: the same lines in tokens (input + output + cache read + cache write). Below them, one line per run: input · output · cache read · cache write.
- **All lanes**: the sum of every lane shown that has costs.

`scripts/costs.sh` collects the numbers. The engine loop runs `costs.sh fetch` in the background, at most every 5 min (`HERDR_GRAPH_COSTS_EVERY`, seconds). To collect now, run `costs.sh collect --repo DIR --lane L`. The result is `<lane dir>/costs/<lane>.json`, and view.json sends it as `costs`.

Sources. The collector only reads them. It does not write to them, send them anywhere or make a model call.

| Client | What is read | Coverage |
| --- | --- | --- |
| Claude Code | `${CLAUDE_CONFIG_DIR:-~/.claude}/projects/*/<session id>.jsonl` and its `subagents/*.jsonl`: `message.usage` and the model of each assistant message | exact tokens; each message id counts once |
| Codex | `${CODEX_HOME:-~/.codex}/sessions/**/rollout-*-<session id>.jsonl`: the `token_count` events and the model of `turn_context` | exact tokens. Herdr gives no Codex session id: the collector takes the rollouts that started in the lane's worktree folder |
| OpenCode | nothing: its storage is a SQLite database | the run shows `?` with the reason |

The session id of each agent comes from the lane file (`.agents`, and the `agents recorded:` history lines). The orchestrator's session id comes from `herdr agent list`: the agent in the pane that the session file names.

Rules:

1. A node run starts at its `<node> running` history line. Each usage line of a node's agent goes to the latest run of that node that started before it. A retry is a new run.
2. Cost is tokens multiplied by the price of the model in `references/prices.json`. The file has a date and a source link. A model that is not in the file adds tokens and no cost; the sub-tab names it.
3. A run whose transcript cannot be read shows `?`, never $0. The totals then say `at least`.
4. Usage after the lane entered DONE is not counted. Usage after the last agent run ended and up to DONE is `rest`. It is in the total.
5. Orchestrator: each of its messages in the lane's time goes to the lanes its tool calls name (`--lane L`). A message that names two lanes gives each one half. A message that names no lane is shared spend: the sub-tab shows it for the lane's time and does not split it.
6. Loops come from the history lines `<from> failed, retry <to>` and `<from> asked for changes, retry <to>`. The loop's nodes are the nodes on the graph path from `<to>` to `<from>`. A loop line adds every run of these nodes.

What is exact: the token counts. What is an estimate: every $ figure. The price table holds list prices; a subscription or a discount bills differently. The orchestrator split is a rule, not a measurement.

The price table has no OpenAI model. A Codex run shows its tokens and `?` for its cost until you add its model to `references/prices.json`. A check: for a Claude Code session, the sum agrees with the `totalCostUSD` that Claude Code itself writes in the transcript (`cost-state`).

## MONITORING

A monitor lane (pattern `monitor`) has its own group, MONITORING, right under NEEDS YOU: monitors run for hours. Under the header a dim row holds the column titles; each monitor is one line, cut to the width: `▸ ◉ name  check  find  until  [stop] x`. `check` is the time of its last check line, `find` its open findings (the findings file, `view.json` `monitor.findings_open`, else the status summary's `open_findings`; never a count of questions; `check` falls back to the summary's `updated` the same way), `until` the time left when a `time` condition ends the watch, else the condition's words. Its attention (an agent that failed or is gone) shows in red under its line, folded or not. Enter unfolds the line (`└ watching: <targets>` and `└ last: <its last line>`) and folds it again. `S` stops it (to DONE), `x` moves it to closed after a confirm; a click on the `[stop]` or `x` mark of its row does the same. In its detail the buttons read `[S stop → done]` (MONITORING only) and `[x move to closed]`. The strip counts `N monitoring`. A monitor with an open request is under NEEDS YOU, with its request rows and one `◉ watching: … · check … · N findings · until …` line, and goes back to MONITORING (or DONE) once answered. A monitor never moves to any other group: it is never merged.

## NEEDS YOU

The section starts folded to its header under the next move card, which holds its items (see "Next move card"); Space, Enter or a click on the header opens it, and the choice is kept across restarts. Each entry starts with a title line of a few words and `[x]` at its right end; the detail stays below it. An orchestrator entry's title is its `--title` (`session.sh add --list needs`); a lane question's is its `--title` (`lane.sh ask`). An entry written without one shows the first 5 words of its text. A click on `[x]` (or `x` on the selected title) dismisses the entry: an orchestrator entry is removed (`session.sh del`); a lane question is withdrawn with the reason "dismissed by the user in the panel" (`lane.sh withdraw --id N --reason`), never answered as yes. ↑ ↓ and j k move into and through the NEEDS YOU items; Enter on an orchestrator title types its first prompt, on a lane question opens the answer popup. A lane in NEEDS YOU with no recorded question (an agent that asks on its screen, a stuck lane) has no `[x]`: nothing is recorded to withdraw. The card of a live ask has `[dismiss]`, which hides it.

**Alerts under NEEDS YOU.** A red footer alert that asks something of you is also one item under NEEDS YOU and on the next move card (`src/source/live-source.ts`). There is one item for each problem, never one for each repository or lane. It is information: it has only `[x]` (`[dismiss]` on the card) and no `[start]`, and `[address all]` leaves it out. Dismissing it hides the item and its red footer line, for this occurrence only. The dismissal is kept in `panel-ui.json` (`{"dismissed_alerts": {"gh-facts": "<stale since>"}}`), so it survives a restart and holds for every panel. The item also leaves by itself when the problem ends.

| Alert | Key | Shows again when |
| --- | --- | --- |
| GitHub facts are stale | `gh-facts` | the facts were fresh and go stale again |
| `view.json` is newer than the panel | `view-newer` | a still newer version is written |
| No lane folder found | `no-lane-folder` | the repository registry changed and there is still no folder |

The other alerts stay only in the footer: a missing, bad or too large file has no step for you (the last good data stays, and the line leaves when the file is good again), and `N that need you hidden by the filter` counts items that are already under NEEDS YOU. The grey `facts 46m (stale: <repository>)` status always shows the true state. A repository with no GitHub remote has no GitHub facts, so it is never stale.

**The files a question is about** (`questions[].files`, `asks[].files`, a session need's `files`; `model/file-refs.ts`). Under the title the item shows open buttons, on as many rows as they need, as `[open plan]` does: `[open]` for one file, `[open folder]` for one folder, `[open <label>]` for each of up to 4 files with `[open folder]` when they share it, `[open option A]` next to each answer option that has a file, and `[open all]` (5 to 12 files) with `[open folder]` for many. A click opens them, also under the question in the graph tab, which lists every path. On the next move card one button shows as it is, and several show `[open files]`, which opens the list of the `O` key. `open-files.sh open` checks each path again and picks the program; a refusal or a failure shows on the message line (`could not open <path>: <why>`). The format and the limits: `../references/file-refs.md`.

## Plan approval

A plan that waits for you (`lane.sh plan`: a plan node's plan at its approval node, or a plan an agent recorded) is a plan approval question too. Under its NEEDS YOU title: `[open plan] [approve] [decline] [steer] [fix]`.

- `[open plan]` opens the plan's HTML in the browser (an HTML plan itself, else the HTML beside its Markdown). It needs no listed report file.
- `[approve]` and `[decline]` send the answer at once.
- `[steer]` and `[fix]` open the answer popup, filled with `steer: ` or `fix: `, so you add the text for the agent.
- A new revision replaces the item. It leaves NEEDS YOU when you answer or the plan is withdrawn.

Only the plan approval question gets answer buttons. That is the question the orchestrator records with `lane.sh ask --purpose plan-approval --ref <plan.md> --option Approve --option "Request changes"`, and `view.json` marks with `approval_ok` while its node still needs a plan node. Any other question, also one with options or the same plan file, has free text only.

- **NEEDS YOU.** The rows under the question's title hold `[open plan]` (with a plan file), then one button per option, in order: `[open plan] [Approve] [Request changes]`. Options that do not fit on one row go on to the next rows; a label wider than the row is cut to `…]`. A click sends that option as the answer to that question id. `[Request changes]` opens the answer popup of that question, filled with `Request changes: `, so you add why. The list shows no file, so these buttons need no plan file match.
- **Answer popup.** The popup of the approval question shows the same option buttons above the draft, on as many lines as they need, only when a listed report file has the same real path as the question's plan file. The popup of any other question shows none.
- **Report tab.** A banner `Question 7 · Approve plan · waits for you` shows above the file line (`‹ 1/2 ›  node  path`) and the rendered file, only when a listed report file has the same real path as the question's plan file. It holds the option buttons, `[open HTML]` (the `.html` beside the plan; `no HTML yet: plan-view.sh render` when it is missing) and `[open MD]`. The open buttons never send an answer.
- **No options.** An approval question recorded without `--option` keeps its banner and its open buttons, with no answer buttons: `a` gives the free text answer.
- A button sends nothing when its question is no longer open, no longer an approval question, or its plan file changed. The footer says so. No new key: the buttons are clicks, and `a` still opens the free text answer.

## Platform

The model and state code (`src/model/`, `src/state/`) reach Node only through `src/platform/`: path helpers (`pathJoin`, `isAbsolute`, `basename`, `dirname`), `sha256Hex`, `utf8Bytes`, `later(ms, fn)` and `env(name)`. `platform/node.ts` holds today's Node calls; the Ink entry (`main.tsx`) sets it first, and the test and capture bundles inject it (`platform/install-node.ts`). `platform/mod.ts` is the same interface in pure JS for the Herdr app mod: it takes a timer and the pane's values from its host, and gives the same bytes for the CLOSED request (snapshot hash included) and the start message, and the results of `node:path` (`posix` for POSIX inputs, `win32` for Windows-form inputs). `test/platform.test.tsx` checks both; `tests/section-panel-ink.sh` fails on a `node:` import, `Buffer`, `setTimeout` or `process.` in `src/model/` or `src/state/`.

## Data and cells

Each module of `src/model/` and `src/state/` is data or cells, as `module-kinds.txt` lists it. A data module holds the state, the transitions and what the panel shows (lanes, buttons with their Intent and the action list in each form, stations, charts' windows, the bucket counts of a sparkline, Markdown blocks from `parseMarkdown`) with no terminal width, line or column. A cell module places that data in terminal cells (`Line`, `Seg`, tones, positions, hit tests, the action bar fitted to a width, sparkline glyphs, Markdown blocks laid out at a width); its name ends in `-cells.ts` when it is the cell part of a data module. A cell module imports its data part, never the reverse. `state/update.ts` is the data transition; `state/hit.ts` is the Ink panel's `update`: it maps a click or a hover at a line and column to the same transitions, and gives the graph tab's map drawing (`INK_MAP`). `tests/section-panel-ink.sh` fails on any data module that imports a cell module, directly or through other modules, and on a module that `module-kinds.txt` does not list; it also bundles the data modules alone with `platform/mod.ts` and fails on any cell module in the metafile.

## Check

```bash
npm run typecheck   # tsc --noEmit
npm test            # node --test: model, state, store, input, render, FileSource, LiveSource, facts age
npm run build && node bench/pty-bench.mjs --rounds 40 > bench/results.json   # input and view.json change to terminal output, in a PTY
node bench/pty-bench.mjs --files-only --rounds 10   # only the view.json rows (tests/section-panel-ink.sh checks their targets)
npm run build && node bench/data-bench.mjs [--base /mnt/f/...] [--monitors 8] [--streams 32] [--seconds 20]   # the data pane: poll cost per lane, RSS and CPU (watch, poll-only)
FORCE_COLOR=3 npm run capture   # text captures in $TMPDIR/herdr-graph/captures/<checkout>/
```

The `panel-tests` job of `.github/workflows/ci.yml` runs the type check and `npm test` on each pull request and on `main`. `npm test` sets `CI=false`: with `CI` set, Ink draws no frame before its end, and the PTY tests wait for frames.

`npm run capture` writes to a temporary folder, `$TMPDIR/herdr-graph/captures/<checkout folder>/` (the system temporary directory when `TMPDIR` is unset), so a lane's worktree keeps no ignored leftovers and its close can remove it. `CAPTURE_DIR=<dir>` picks another folder. To put the captures in a pull request, write them into the worktree: `npm run capture -- --in-tree` writes `panel/captures/`.
