# herdr-graph-engineering

Graph engineering on [Herdr](https://herdr.dev): you talk to one orchestrator chat, and it runs your ideas as lanes.

## Why

You give many ideas to one chat. Each idea becomes a **lane**: its own Herdr worktree and branch. Each lane runs a small graph of steps, copied from a **pattern**. The orchestrator starts the steps that are ready and checks their results. It retries within limits. It comes to you only when a lane needs you.

## What you need

- A Herdr pane. The orchestrator and every lane agent run inside Herdr.
- One or more clients: Claude Code, Codex or OpenCode.
- The `herdr` plugin from this marketplace.
- The `herdr` binary of the Herdr TUI. The Herdr desktop app (`herdr-app`, on herdr-core) is a separate product with no `herdr` CLI, agents or worktrees: the plugin does not run in it yet. How the scripts find the binary: [troubleshooting](docs/troubleshooting.md#install-and-start).
- `bash` 3.2 or later (the macOS default; WSL or Git Bash on Windows), `jq`, `yq` ([mikefarah/yq](https://github.com/mikefarah/yq) v4) and `git`.
- `gh`, logged in, for pull requests.
- Node.js 20 or later, for the side panel only.
- `curl`, only for the state of [servers](#servers) that are not local.

On WSL, keep your repositories on the Linux file system (for example `~/src`), not under `/mnt/c` or another Windows drive. The lane files, the locks and the temporary files live in the `.git` folder of the repository. On a Windows drive (`/mnt/*`, the 9p file system) each file operation is slower: a `cat` of a lane file takes about 2.5 times as long as on ext4. The engine also depends on `mkdir` and `rename` for its locks, and these were not tested on 9p.

## Clients

The orchestrator and every lane agent can each be Claude Code, Codex or OpenCode. A lane agent can also be `agy` (the Antigravity CLI of Google): [what works there](docs/agy.md). An orchestrator in agy works in part: [its permissions](docs/agy.md#the-orchestrator-in-agy). Install the plugin for each client you use.

### Claude Code

1. Add the marketplace: `claude plugin marketplace add Zugruul/development-skills`.
2. Install the plugin: `claude plugin install herdr-graph-engineering@development-skills`. This installs `herdr` too.

### Codex

1. Add the marketplace: `codex plugin marketplace add Zugruul/development-skills`.
2. Install both plugins. Codex installs no dependency by itself:
   - `codex plugin add herdr@development-skills`
   - `codex plugin add herdr-graph-engineering@development-skills`
3. Open `/hooks` and trust this plugin's hooks. Until then, none of them runs. Do this again after each update.

### OpenCode

1. Clone the repository: `git clone https://github.com/Zugruul/development-skills.git`.
2. Run `./development-skills/install-skills.sh opencode --global`. It links the skills, and it links `opencode/herdr-graph.js` into OpenCode's plugin folder.

Use `--global`. A lane agent works in a new worktree, and a project install does not reach it.

### A lane agent that you close and resume

When you close a lane agent and resume it (Ctrl+C, then `claude --resume ID`), Herdr shows it without its name. The next tick gives the name back, also when the step of the agent is already done. It finds the agent by the session id that Herdr shows. A Codex, OpenCode or agy agent without a session id, or an agent whose lane recorded none, is found by its pane, client and folder. An agent whose lane recorded no session id is also found by the tab of its step in the lane's workspace, or by the lane's own checkout. The engine names an agent only when exactly one fits and that agent has no name. Else name it yourself: `herdr agent list` shows its pane id, then run `herdr agent rename <pane id> <name>`.

### The standup skill's name

Your machine may already have a user-level skill called `standup`. Claude Code and Codex name this plugin's skill `herdr-graph-engineering:standup`, so both work side by side. OpenCode knows a skill by its bare name: `install-skills.sh` links this one as `standup` when that name is free in the client's skills folder, and as `herdr-graph-engineering-standup` (a pointer to the same file) when a `standup` folder is already there. A `standup` skill in another folder that OpenCode also reads (`.claude/skills`, `.agents/skills`) is not renamed: if two show up, call this one by its plugin name. Every client prints the same: the skill runs `lane.sh standup copy` (the note to paste into Slack), and `lane.sh standup show` for the full timeline on request.

### Herdr

The plugin folder is also a Herdr plugin: events, the push that wakes the orchestrator, and the panel. Install it for every client. It installs and updates apart from the client plugin.

1. Install it: `herdr plugin install Zugruul/development-skills/plugins/herdr-graph-engineering`.
2. Add the shortcuts, PREFIX then Alt+G (the graph panel) and PREFIX then Alt+D (the data pane): `bash scripts/install-keys.sh --write`, then `herdr server reload-config`. `install-keys.sh --check` prints one `KEYS` line per shortcut.
3. For Herdr to read an agent's state natively, run `herdr integration install <kind>` once for each client.

What differs per client (hooks, the waiter, questions, compaction) and what was tested: [Clients and requirements](docs/clients.md).

One copy runs. A client's plugin can point at a repository checkout while Herdr runs its installed copy. The engine loop and the panel run the installed copy. A hook (`hook.sh`, `await.sh`, `resume.sh`, `data-rules.sh`, `signal.sh`) or a script that hooks and monitors start (`notify.sh`, `drift.sh`, `feeder.sh`) from another copy hands over to that installed copy. A script in a lane's checkout (a linked worktree) does the same, as `engine.sh` does. With no installed copy known, the copy runs as it is. To run a checkout's own code while you develop, set `HERDR_GRAPH_USE_LOCAL=1`. `session-monitor.sh health` warns (`plugin copy: ... WARN: two copies run`) when the loop and the hooks run different copies.

Data rules (PHI, PII, BAA): an agent node of a marked lane starts only on an allowed profile, and the started agent checks its own profile with `data-rules.sh verify --self` before it gets its brief: a `SessionStart` hook in Claude Code and Codex (the engine passes it to Claude Code at the start, so the check does not need the plugin in that account; Codex runs it after you trust the hooks, and until then a marked node waits), and the plugin's load in OpenCode ([Agent profiles at start](references/data-rules.md#agent-profiles-at-start)). The tool guard, `data-rules.sh guard`, runs before a tool call in every session of every client, also outside Herdr. It denies a call to a marked vendor and a write to the rule file ([Data rules](references/data-rules.md#the-tool-guard)). An ingest lane sanitizes each item of a marked source before its buffer, in bash, with no model: no raw item is stored ([The intake sanitizer](references/data-rules.md#the-intake-sanitizer)). This works the same under the three clients.

- Claude Code: a `PreToolUse` hook in `hooks/hooks.json`.
- Codex: the same `PreToolUse` hook, after you trust the hooks (`/hooks`). Until then the guard does not run in Codex. Where Codex sends no MCP or web tool call to the hook, the guard sees only its shell calls: run protected work in Claude Code or OpenCode there.
- agy: no guard. An agent node of a marked lane never starts on agy.
- OpenCode: `tool.execute.before` in `opencode/herdr-graph.js`, the same script. OpenCode names an MCP tool `<server>_<tool>`, so the guard treats every tool that is not one of OpenCode's own as an MCP tool.

The guard is a hook, not a wall of the operating system: a script an agent writes and runs can still reach a vendor.

Chat rules: the orchestrator's chat answers you first, does not wait in the foreground, and registers each server that it starts for you ([`references/chat-rules.md`](references/chat-rules.md)). A hook stops a shell command of that chat that waits 5 s or more, for example `sleep 45` or `gh run watch`. It never touches lane agents or other sessions.

- Claude Code: a `PreToolUse` hook. A session that runs gets the rules with its next message. A session from before this feature also needs `/reload-plugins` for the hook.
- Codex: the same hook, after you trust the hooks. Start a new chat after the update.
- OpenCode: `tool.execute.before` in `opencode/herdr-graph.js`. Start OpenCode again after the update.

Turn it off with `/herdr-graph-engineering:settings wait-guard off`. See [Chat rules and the wait hook](docs/engine.md#chat-rules-and-the-wait-hook).

Data streams: a monitor lane pushes numbers, logs and tables with `monitor.sh push`, a bash command. Monitors in Claude Code, Codex and OpenCode use it the same way. `monitor.sh streams` lists the data. See [Data streams](references/monitor.md#data-streams-the-data-pane). A stream can also be fed by a background feeder (`feeder.sh`): one guarded read every few seconds, started by the engine while the lane watches, so a chart such as memory moves in real time and keeps moving when the agent stops; the agent's check then only confirms that the feeder runs and is fresh. See [Feeders](references/monitor.md#feeders-two-feed-modes).

The data pane shows the streams. It is a Herdr pane, as the graph panel is, so it works the same for Claude Code, Codex and OpenCode lanes:

- Press `D` on a monitor row of the graph panel to open or close it. The Herdr action `Graph: toggle data pane` (`data-toggle`) does the same, and so does PREFIX then Alt+D (set by `install-keys.sh --write`). A monitor row shows `▤ N streams`.
- It opens right of the graph panel. The work pane keeps at least 80 columns, the graph panel keeps its width (at least 48), and the data pane gets at least 60. A tab narrower than 197 columns gets a popup (90% × 80%) instead.
- The popup takes no keys in Herdr 0.9.5. Press `D` in the graph panel again, or run the action again, to close it. One popup can be open at a time.
- The Herdr action uses the repository of the focused pane, else of the workspace.
- It has an `All` tab, then one tab per monitor with data. It opens on the monitor selected in the graph panel and follows that selection.
- Its keys: `j` `k` focus a stream, `Enter` zooms it, `Tab` and `0` change the tab, `/` `L` `F` filter a log, `?` shows all keys, `Esc`, `D` or `x` closes the pane (`Esc` first leaves the filter input, a zoomed stream or the keys help).
- The mouse: a click on a tab shows that tab. A click on a stream focuses it, a second click zooms it. A log card is different: a click on a log line expands only that line (its whole text, wrapped over several rows), and a second click collapses it. The `[see all]` button beside a log card's title zooms the log (Enter does the same). A log line that ends with ` · report: <path>` shows a `[report]` button that opens that file. The wheel scrolls the grid by whole rows, and a zoomed log or table by 3 lines a notch. The popup runs the same code, but Herdr passes it input only when Herdr gives a popup input.
- After a Herdr restart, Herdr restores the pane as a plain shell labelled "Data". The startup hook closes that shell and opens the data pane again, but only a shell whose pane id and tab this plugin recorded. It never closes any other pane. If the tab is now too narrow, it opens no popup (a popup shows over the tab on screen, which can be another tab); press `D` in that tab. A popup is not restored.
- It draws text streams (kv, table, log, md, progress, alert), charts (line on `asciichart`, or braille; spark, bar, gauge, heatmap, scatter) and command time percentiles (pctl: a table of p50, p75, p95, p99 and n per command kind, with bars on one scale, the 5 s target line, and a sparkline of the selected row; `J` `K` move the row, `h` switches the window). A stream's `meta.style` adjusts its chart's look (`references/monitor.md`, "What the pane shows"). `node panel/dist/panel.mjs --data --mock-streams` previews every chart kind.

![The All tab of the data pane: line charts, a table and a log](docs/images/data-all.png)

## Start the orchestrator

1. Open a Herdr pane in a repository.
2. Start your client in that pane, for example `claude`.
3. Start the skill:
   - Claude Code: type `/herdr-graph-engineering:orchestrate`.
   - Codex: ask for the skill `herdr-graph-engineering:orchestrate`.
   - OpenCode names a skill without its plugin: ask for the skill `orchestrate`.
   - In any client, `start the graph` also starts it.
4. The orchestrator checks Herdr and the tools, then runs `start.sh`. It names itself `graph`.
5. It asks once whether to compact its chat at 40% of its context. "Compact at 40% (Recommended)" is the first option. Auto-compact is opt-in: only your yes writes it. No answer, a timeout or AFK writes nothing. On yes it writes `.claude/settings.local.json` in the folder the orchestrator starts in, never ~/.claude/settings.json. Lane agents keep the default.
6. It asks once whether to turn on the feedback loop (off by default).
7. It checks the panel shortcut and offers to add it.

## Give it a first idea

1. Type an idea in the orchestrator chat:

   ```text
   start task: add rate limiting to the public API
   ```

2. The orchestrator asks for the lane type (a pattern), the recommended one first. For a change in one area of one repository, `solo` fits: an implementer, then a tests gate (up to 3 retries), then a draft pull request.
3. Approve the lane: its name, pattern, repository, branch and gate command.
4. Choose the agent kind. The orchestrator offers every installed kind, the recommended one first.
5. Answer the agent's startup dialogs (folder trust, a login) when the orchestrator relays them.
6. Wait. The agent works in its own workspace. The gate runs in its own tab. The implementer pushes its branch and opens a **draft** pull request.

To ask a question instead of a change, type `investigate why the nightly sync got slow`. The `investigate` pattern writes a read-only report.

To do or fix something that is not a code change, type `task renew the expired TLS certificate of the test server`. In the `task` pattern, a read-only survey finds what the task needs (in mode `fix`, the root cause) and writes the lane's own graph of named steps: commands, waits for long jobs, agents, and the steps only you may do (a licence ACCEPT opens its window and waits for your "done"). You approve that graph once; the engine runs it. A checker then confirms the real outcome, and a report says what changed, how to undo it and what you must still do. No gate and no pull request. A folder with no git works too: its lane lives in `~/.local/state/herdr-graph/`. See [steps](references/steps.md).

To explore UI options with your picks and no code, ask for a design report: `design report for the billing screen`. The `design-report` pattern researches the design system and prior art, asks you on the ui-design hub, and writes a report in `docs/` with only the options you approved. It needs the [`ui-design`](../ui-design/README.md) plugin: install it for each client, because this plugin does not install it. The hub wait differs per client: Claude Code waits in the background, Codex and OpenCode in the foreground (see the ui-design README).

## Tickets

This is the one definition of a ticket; the skills, `lane.sh` and the repository's `AGENTS.md` point here.

A **ticket** is a unit of work: the deliverable. It holds every effort from the investigation (unless the ticket says otherwise) to completion or deployment. It can live in any tracker; a lane keeps only its id.

A **lane** is one step of work toward a ticket. Several lanes can carry the same ticket: an `investigate` lane looks into an implementation, then a `pair` or `solo` lane builds it, then follow-up lanes finish it. The standup reports by ticket: the entries of every lane of a ticket go under that one ticket, with all of its pull requests.

- Give a lane its ticket when it starts: `lane.sh new --input ticket=<id>`.
- A ticket made after the lane started (for example by its investigation) is attached with `lane.sh set --lane <lane> --key ticket --value <id>`. The same command changes it; `--value ""` clears it. The lane and its agents keep running.
- A ticket is optional. Work with no ticket (personal or open-source work) runs the same; the standup then names it by its pull request, else by its idea.

## Epics

A **lane** is one idea. An **epic** is one result that two or more lanes make, with a "done when" sentence. An **initiative** is the reason for several epics. A lane has at most one epic, and an epic at most one initiative. All of it is optional: a lane with no epic works as before and shows under "No epic".

In the orchestrator chat, "task" and "lane" mean the same. (The lane type `task` is one pattern, for work that is not a code change.)

| You say | What happens |
| --- | --- |
| `epic: faster checkout, done when a checkout takes under 2 seconds` | Makes the epic. With no "done when", the orchestrator writes a draft and shows it |
| `initiative: sell more` | Makes the initiative |
| `plan the epic faster checkout` | One list of its lanes with their lane types; your one answer starts them |
| `move task X to epic E`, `take task X out of its epic` | Changes the epic of a lane, also of a closed one |
| `rename epic E to N`, `merge epic A into B`, `epic E first` | The id stays, so no lane file changes |
| `park epic E`, `resume epic E` | A parked epic goes below the open ones, and its queued lanes wait. A lane that you paused yourself stays paused |
| `close epic E` | Closes it, or names its open lanes. With proof of the "done when", the orchestrator closes it and tells you one line |
| `undo` | Takes the last epic change back, and then the one before |
| `show the epics`, `what is next` | The epics with their state and counts; at most 3 next steps, and the epics that are `closeable` |

- **A new lane gets its epic without a question**, and the line about its start shows it. Small repairs go under "No epic". The rules: [the router](references/router.md#7-epics).
- **The state of the work and the counts are computed** from the lanes of every repository, the closed and cleared ones too. Nobody types them.
- **Files.** `~/.local/state/herdr-graph/epics/` holds `epics.yaml`, `epics.json` (the same data) and `history.jsonl` (every change). The epic of a lane is `inputs.epic` in its lane file. `epic.sh restore --at <time>` builds the list of a past time again. A lost or broken list stops no lane: the epics then show by their ids.
- **Clients.** Claude Code and Codex name the skill `herdr-graph-engineering:epic`; OpenCode names it `epic`. The scripts are the same for all three.
- **Front ends.** The data is in `view-epics.json` and `epic.sh show --json` ([the contract](references/view-contract.md#view-epicsjson-and-the-epics)). The side panel shows them on its epics screen ([the panel](panel/README.md#the-epics-screen)). Herdr's own spaces list stays as Herdr makes it ([Herdr's own lists](docs/herdr-lists.md#the-spaces-list)). The GUI front end does not show epics yet.

## What you see in the panel

Open the panel with `/herdr-graph-engineering:display` or PREFIX then Alt+G. Without the Herdr plugin, `display` prints the same picture as text.

![The orchestrator chat, the graph panel and the data pane side by side](docs/images/overall.png)

Left: the orchestrator chat. Middle: the graph panel, with the lanes by group and the detail of one lane. Right: the data pane, with the streams of the monitor lanes. Every screen, tab and popup: [What it looks like](docs/screenshots.md).

A lane row, folded or open and in every group, shows its pull request numbers after its pattern and repository (`dev-up-dist-race  solo · monorepo #3627`): the main one first, as many whole numbers as fit, and `+N` for the rest when that fits too. Each number is a link: one plain click opens its pull request. A lane without a pull request shows none. On every screen the colour of the number says where the pull request stands: green can be merged now, amber is open but blocked (a merge conflict, checks that failed or still run, a review that is required or asks for changes), grey is a draft, purple is merged, red is closed without a merge. A number whose state is not known keeps the blue of a link. A red `*` right after a number, on every screen (`#489*`), says that this pull request has a merge conflict; it goes when the conflict is solved. While one is on the screen, the bottom of the panel shows `* merge conflict`.

![The lane list with the graph tab of a reviewing lane](docs/images/graph-graph.png)

- **NEEDS YOU**: a lane waits for your answer. Press `a` to answer. NEEDS YOU starts folded to one line under the next move card, which holds its items. The card never folds: it always shows its title, Reason, buttons and pager. Space, Enter or a click on the header opens the section. Every lane row starts folded, in every section. `[N address all]` on its header and on the card (or `N`) hands every open item to its orchestrator in one message, grouped action items too; the card shows it at the right of its `also:` line with 2 or more items. It does not show when only you can do the items.
- **WORKING**: a lane runs. The chain shows each node: `✓` passed, `⟳` running, with its retry count.
- Other sections: `PLANNING`, `QUEUED`, `REVIEWING`, `MERGING`, `WAITING TO MERGE`, `MERGED`, `DONE` and `CLOSED`.
- **TERMINALS**: the steps that you started below the chat ([Prepared terminals](#prepared-terminals)).
- **SERVERS**: the servers that you can test, with their state and test list ([Servers](#servers)). The section starts open. It folds to one line as NEEDS YOU does, and that line keeps the number of servers and the counts.
- **NOTES**: the last group, after `CLOSED`. It shows your own notes (`/herdr-graph-engineering:note`), one line each, collapsed. Enter unfolds a note. The selected note shows `[delete]`. A click on it shows a red `[confirm deletion?]`, and a click on that deletes the note. Any other action cancels.

- **Standup of older lanes**: a lane made before the timeline has no entries. `bash scripts/lane.sh standup backfill --lane <lane>` (or `--all`) rebuilds only its automatic entries from what its lane file already records (history, questions, PR facts) and the facts cache: `started` (when the lane left the queue or was made; never for a lane still queued), `in_review` (PR marked ready, or the lane entered review), `done` (PR merged) and `blocker` (a node blocked, a pause until another lane merges, a red CI check), each at its event's own time, by the engine and marked `backfilled`. Every engine entry, live or backfilled, is one short line (at most about 100 characters, never cut in the middle: a longer text ends at its last ";" or " - " within that length, else it stays whole): `started` is the PR title, else the first sentence of the idea; a CI blocker says `CI failing on N checks`, with the PR as its link; brief pointers and local paths are dropped. No reason is invented. It never writes `main`, `review`, `scope` or In progress (they need an agent's own words) and never moves the shared marker: a lane with one is skipped. A second run adds nothing.
- **Standup tab (6)**: a lane's standup timeline. `In progress` is pinned on top, then every entry oldest first: its type (`started`, `main`, `scope`, `review`, `blocker`, `in_review`, `done`), time and text, and the human reviewer of a review. The tab's badge counts the entries you have not shared yet. A click on an entry's `[ ]` marks it and every older entry shared (`[x]`); a click on an `[x]` moves the marker back one entry. `[share all]` in its A or B line (shown while an entry is not shared) shares every entry at once: the marker at the newest entry, the same as a click on its `[ ]`; excluded entries stay as they are (`lane.sh standup share --lane <lane> --all`). Only these clicks set the marker. The `[-]` beside it excludes an entry you judge unnecessary (`lane.sh standup exclude --lane <lane> --id <entry>`): it stays recorded, dimmed at the bottom, and leaves the standup and the badge; `[+]` includes it again (`standup include`). Only you exclude: never an agent or the engine. A standup speaks to humans: entries say PR, ticket, change or review, never a tool word, and a `blocker` is only what needs someone or something outside the agent's control, never a local hiccup it can fix. The CLI panel has it; the GUI front end does not exist yet.
- **Epics screen**: the tab `epics` on the first line of the panel (`` ` `` or a click). It shows each initiative with its epics: the state, how many lanes are closed, the next step and the open lanes. Enter folds an epic, and opens the details of a lane on this screen (Esc closes them). A lane with pull requests has `▸`: a click, Space or `→` shows them, one a line, each number a link. The next move card then goes through the items that need you epic by epic, an emergency first. With no epic and no initiative, it says what they are and has `[set up epics]`: type what you want to reach, and the orchestrator proposes initiatives and epics and asks you once. An empty text works too.
- **Top tabs**: the panel's first line switches the control screen (the lanes, as before), the epics screen and the standup screen (`` ` `` or a click). The standup screen is a reminder of everything since the start (the oldest started change, at most 14 days back): **Still going** first (the changes started earlier and not finished, each with where it stands now, `blocked:` when blocked, and its age), then each day newest first with the changes done that day and their PRs. The screen is day first: Still going, then each day, and under each of them one heading per repository, such as `development-skills`, with its changes ordered by project (no project heading; a change with no project last). In a monorepo the project is the conventional-commit scope of the PR title (`feat(<scope>): ...`), else the one plugin or package folder (`plugins/X`, `packages/X`, ...) the branch changes. `standup summary` and `standup copy` order the same way; `standup archive` groups by repository, then its days. Each change has one human name: the title its implementer wrote, else its PR title (an old PR's title from its squash-merge subject on the main branch), else its implementer's approach line, else its idea's first sentence without a `User <date>:` prefix, quotes or a `new lane ...:` label. A lane with no PR of its own that only holds another lane's action items, or a finished investigate or plan lane, is left out. An item with no scope and no branch folder goes under the one project folder its idea names. `lane.sh standup settings --since start` makes the screen show everything since the start (the day the oldest closed lane was made, every lane file and the archived days; `--since window` goes back), and `--drop-project <project>` leaves a removed project out (`/herdr-graph-engineering:regenerate-standup`). Enter opens the details of the change's lane on this screen, at tab 6 (Esc closes them); `c` shows the same as a note to paste into Slack. Each day heading has `[copy]`: that day only (`lane.sh standup copy --day <YYYY-MM-DD>`), and the footer says how many changes it copied. A change with updates not shared yet has `[share]` at the right, and so does its day heading, beside `[copy]`: one click (or `s` on the selected change or heading) shares every update of that change, or of every change under the heading, with `lane.sh standup share --lane <lane> --all` per lane; the button goes once nothing is left to share. A day and a repository under it fold (a click on the heading or its marker, Space, ← →); `-` and `+` (or `[- collapse all]` `[+ expand all]`) fold every day and unfold everything; the folds are kept in `panel-ui.json`. The engine writes it to `view-standup.json` on a tick only when something changed. A lane with several PRs gets a `started` and a `done` entry per PR of its own branch, at the PR's times (`facts.own_prs`). The GUI front end does not have it yet.
- **Standup archive**: older standups never grow the views. At the first tick of each day the engine runs `lane.sh standup archive --run`: the updates older than the 14 days or already shared, and the summary days before the window, move out of the lane files into `standup-archive.jsonl` beside them, never deleted. A lane keeps the newest update of each type while it runs, so its status and now line stay right. A second run changes nothing; you can also run it by hand. The standup screen, `standup summary`, `standup copy` and `standup show` show only the current part. Read the archive with `bash scripts/lane.sh standup archive [--since <YYYY-MM-DD>] [--json]`, or `A` on the standup screen (its last line says what the archive holds). The GUI front end does not have it yet.

Press `?` in the panel for every key. Full detail: [The Herdr panel](docs/panel.md) and [`panel/README.md`](panel/README.md).

## Prepared terminals

Some steps need you: a password for `sudo`, a secret, a sign-in, or your own YES before a change that cannot be undone. An agent cannot do them. For such a step, and **only when it is strictly necessary**, the orchestrator opens a pane directly below the chat. You read it, start it, and type there. For several steps, or a value of another site, it opens a [guided set-up](#guided-set-up). Which one: the table [Which screen](references/orchestrator-needs.md#which-screen).

- **The pane says all that you need**: why, what will happen, on which computer, in which folder, what you type, and the full command.
- **Nothing runs before you start it.** Enter starts a normal step. A step that cannot be undone starts only when you type its exact word, for example YES. `q` declines, and the orchestrator does not ask for that step again. A pasted text starts nothing. A file that changed is shown again.
- **It takes the focus only when it runs.** Text that you type for the chat until then does not reach a shell.
- **One at a time.** A second step waits until the first is finished. In a small window the pane is a tab.
- **When you are away (AFK), nothing opens.** The step waits under NEEDS YOU, and `[focus]` opens it below the chat. AFK mode never starts one.
- **The end** wakes the orchestrator with the exit code. It reads the last lines of the pane, with the secrets that it finds masked, and checks what the step changed. Then it tells you in the chat, in one or two lines, what happened and what comes next. After a success the pane then closes by itself, after 5 minutes at most. After a failure it stays open for you to read.
- **No agent types there**, and none reads the pane while the step runs. Only the orchestrator of the session can make one. An action that a check refused cannot come back in this way.
- **One notification** says it too, for example `Terminal done: <title>` or `Terminal failed: <title> (exit 2)`. It takes no focus. The row under TERMINALS keeps the final state until the result is handled.
- **The section TERMINALS** of the panel lists the steps that you started: `●` running, `✓` done, `×` failed, `–` declined, `?` lost (its pane was closed). Enter or `f` shows the pane, `x` closes it (twice while it runs), and `s` lets a failed or lost step wait for you again.
- **The pane and its item under NEEDS YOU live and end together.** The item stays while the pane is open, and says `Your turn`, `Failed` or `Done`. When you close the pane, the item goes. `[x]` on the item closes a pane whose program ended. While a program runs or waits there, `[x]` is refused and says why. After a success both go by themselves.
- **There is no other way.** The orchestrator cannot make such a pane by hand: a hook stops it, and the item for it is refused.
- **What is kept**: the command, its state and its exit code. No typed text is stored or recorded, and no output either. The one exception is a step whose pane says `Keeps`: its last lines stay in a private file, with the secrets that are found masked, until the chat handled the result. `sudo -k` runs before and after the command, so the permission of `sudo` does not stay.
- **A running command is never stopped without your word**, also not when its lane closes.

This works the same with Claude Code, Codex and OpenCode as the orchestrator: it is a script and a Herdr pane.

## Side panes

A long program does not open a pane by default. An agent runs a build, a test or a download in the background shell of its own client, and reads the result there.

Some programs are for you to watch or to use: a dev server, a play session, a live log. Such a program opens in a **side pane, beside the agent of the lane that owns it**.

- **It has the name of the task**, starts at once, and never takes the focus. The agent keeps the larger part of the window.
- **In a narrow window** it opens below the agent, or in a tab of the lane. A second program of the lane opens below the first one.
- **You can type in it.** No agent does.
- **When the program ends**, its last lines and the exit code stay. Enter closes the pane. Ctrl+C ends the program.
- **When you close the pane**, the program ends too.
- **A running program is never stopped without your word.** The close of its lane asks first, and the tab of a finished agent stays open while a program runs beside it.
- **The section TERMINALS** of the panel lists it. When the program is a server, the section [SERVERS](#servers) shows it too, with its port and its lane, until the program ends.

The table [Where a task runs](references/orchestrator-needs.md#where-a-task-runs) has the rule for the agents, and the background shell of each client.

## Servers

The section **SERVERS** of the panel lists the servers where you can test a change: a server on this computer, or an environment such as production, preview or staging. A lane agent registers the servers that it starts. When it forgets one and its report names the address (`http://localhost:4300`), `report.sh` adds the server if it answers, and says it in one line. The same holds for `127.0.0.1:4000/udp`. You, a chat (`/herdr-graph-engineering:servers`) or a deploy job can add one at any time:

```bash
bash scripts/servers.sh add --type ephemeral --id pr-1234 --project shop --version a1b2c3 --link app=https://pr-1234.example.test --link logs=https://logs.example.test/pr-1234
bash scripts/servers.sh item add --type ephemeral --id pr-1234 --text "Search finds a product by name"
bash scripts/servers.sh item add --type ephemeral --id pr-1234 --text "Payment" --cannot "no test card here"
bash scripts/servers.sh list
```

A server that is not a web page, such as a game server or a database, has a port and a protocol in place of a link. `run` registers it, starts it, and takes it off the list when it ends. Use it for each server on this computer, also for a web page (`--link`):

```bash
bash scripts/servers.sh run --id game --port 4000/udp -- ./game-server --map test
```

The type is the name of the environment:

| Type | Use it for | Example link |
| --- | --- | --- |
| `local` | A server on this computer | `http://localhost:4300` |
| `production` | The environment with that name | `https://shop.example.test` |
| `preview` | The environment with that name | `https://preview.example.test` |
| `staging` | The environment with that name | `https://staging.example.test` |
| `development` | The environment with that name | `https://dev.example.test` |
| `ephemeral` | Only an environment that is made for a short time and then goes away, such as one of a pull request | `https://pr-1234.example.test` |

`servers.sh add` refuses `ephemeral` when each link is on this computer or on a private address. It gives a warning when `local` has only links of another host. A server that is in the list keeps its type.

- **The list** shows each server as `type - id` with its state (`●` up, `×` down, `?` unknown, `–` ended) and its test list as `2/5`.
- **The ports**: a `local` server shows the ports of its links, for example `local - my-feature  :4300`. One press on a port opens its first link in the browser. In a narrow pane the last ports become `+2`, and the name stays whole. `o` opens the first link of the selected server. `servers.sh list` prints the ports too.
- **A server that is not a web page** shows its port with the protocol, for example `local - game  :4000 udp`. Nothing opens it in a browser. In the detail, `y` or `[copy]` copies `127.0.0.1:4000`.
- **The detail** shows its project, lane and version, its links and what to test. In a wide pane it is beside the list. In a narrow pane, Enter shows it on the whole pane, and Esc goes back.
- **Keys in the detail**: `↑` `↓` select a link or a check, Space ticks a check, `o` opens a link, `y` copies it. A click on `[open]`, `[copy]` or a box does the same. `x` twice removes the server.
- **A tick is for one version.** After a new version, an old tick shows "tested on the version before", and it is not counted.
- **The state** comes from the first link, or from the link with `--check`. With no link, it comes from the first port. A link of a `local` server is checked by its port, each other link by HTTP. The engine loop checks once a minute, and `r` in the panel checks now.
- **The state of a `--port`** comes from the list of open sockets of this computer. No packet goes to the server. Linux and macOS need no permission for it. On WSL the list of Windows is read too (`netstat.exe`), and only when Linux does not have the port: WSL must be able to start Windows programs, which it can by default. When a list cannot be read, for example in a sandbox, or the host is not this computer, the state is `unknown` with the reason. Another program on the same port shows as `up` too: the list does not say whose it is.
- **Another host is asked only after you permit it**: `servers.sh allow pr-1234.example.test`. Until then the state is `unknown`.
- **The end**: a `local` entry of `run`, or of `add --pid <process id>`, leaves the list when that process ends. One with a test list shows `ended` and keeps its checks and ticks for the next start; it leaves the list 24 hours later. `servers.sh end` ends an entry by hand in the same way. `--until +8h` (or a UTC time) shows the server as ended after that time, and removes it 24 hours later. When a lane is DONE or closes, its `local` servers stop and leave the list (`servers.sh cleanup`): only a process that `run` or `--pid` recorded is stopped. A `local` server also leaves when its worktree is gone.
- **A dev server with no registration is refused**: in the chat of the orchestrator and of a lane agent, a hook stops `next dev`, `vite`, `npm run dev`, `python3 -m http.server` and the like, and names the `servers.sh run` command ([docs/engine.md](docs/engine.md#chat-rules-and-the-wait-hook)).
- **Copy** uses `clip.exe`, `pbcopy`, `wl-copy` or `xclip`. With none of them, the panel asks the terminal (OSC 52) and shows the link, because the terminal gives no answer.
- **No secret is stored.** A text or URL that looks like one is refused. A secret in the path of a URL cannot be found: do not register such a link.

## Guided set-up

Some work only you can do: make an application on another site, copy an ID and a secret, invite a bot. The orchestrator then opens a screen below the chat:

- It shows all steps with their state, and the active step with its instructions.
- `↑` `↓` choose, `Enter` does it, `←` `→` go to another step at any time. You can do a step again.
- It opens an address in your browser and copies a text to your clipboard.
- You paste a value on any line. A secret never shows: the screen says how many characters came in.
- A step can be a command, for example with `sudo`. The screen opens it in the same place as a [prepared terminal](#prepared-terminals): you read it, and only you start it. Then the set-up comes back, checks the result and goes on.
- A check asks the site if the value is good. When another step is wrong, it takes you there.
- `Ctrl+C` stops. All that you gave is saved, and the next start goes on from there.
- At the end it can add the values to an env file of your project that Git ignores. It asks first.

The values are in one file for you alone (`~/.local/state/herdr-graph/setups/<id>/values.json`). The agents get the states of the steps, never a value. It needs Node.js 20; without it, the orchestrator gives you the steps in the chat. The rules for the orchestrator: [guided-setup.md](references/guided-setup.md).

## How a lane ends

1. The gate and the reviews pass. The draft pull request is open.
2. You merge the pull request on GitHub. With auto-merge on, the orchestrator merges it through `merge.sh`.
3. The merged lane stays in **DONE**, with its worktree and its agent.
4. You close the lane in the panel, or say it in the chat. With auto-close on, the engine closes it.
5. The close closes the tabs and removes the worktree (never with `--force`). The branch stays. The lane moves to **CLOSED**. A worktree with work that is not saved elsewhere stays on disk. To remove such old worktrees later and keep the lanes in the list, press `W` twice in the panel (`[dispose all worktrees]`), or use `[dispose of worktree]` on one lane.

Nothing is removed without your yes. The exception is auto-close, and only after its checks pass. Full detail: [How a lane ends](docs/lane-end.md).

## Common tasks

| Task | Command |
| --- | --- |
| Show the lanes | `/herdr-graph-engineering:display` |
| Show every setting | `/herdr-graph-engineering:settings` |
| Let the orchestrator work every lane to its end while you are away | `/herdr-graph-engineering:afk on` |
| Let the orchestrator merge after the gate and reviews pass | `/herdr-graph-engineering:auto-merge on` |
| Open each finished plan in your browser at once | `/herdr-graph-engineering:auto-open-plans on` |
| Stop files from opening before a question about them | `/herdr-graph-engineering:auto-open-files off` |
| Set what must pass before a lane is done | `/herdr-graph-engineering:gate-policy strict` |
| Attach screenshots and test logs to pull requests | `/herdr-graph-engineering:artifact-proofs on` |
| Let the owning agent fix a pull request that conflicts after another merge | `/herdr-graph-engineering:auto-resolve-conflicts on` |
| Set what done means for lanes | `/herdr-graph-engineering:definition-of-lane-done` |
| Set your own stages from start to production (tracker statuses, lanes kept open until the last stage) | `/herdr-graph-engineering:lifecycle` ([Lifecycles](references/lifecycle.md)) |
| Close one lane now, from any state | `/herdr-graph-engineering:force-close-lane <lane>` |
| Start a lane with the reason of its type (a `hotfix` needs your words) | `bash scripts/lane.sh new --lane <lane> --pattern <type> --why "<reason>" [--words "<your words>"] --idea "<idea>"` ([Lane types](docs/lane-types.md)) |
| Get the state back after a compaction | `bash scripts/resume.sh` |
| Find where lane files, agents and gates disagree | `bash scripts/drift.sh` |
| See how the lanes went | `bash scripts/measure.sh` |
| Push a monitor's numbers to a data stream | `bash scripts/monitor.sh push --monitor <lane> --stream <name> --value <n>` |
| List a monitor's data streams | `bash scripts/monitor.sh streams --monitor <lane>` |
| Check a monitor's stream feeders (and restart a dead or silent one) | `bash scripts/feeder.sh check --monitor <lane> [--restart]` |
| Start or stop a monitor's stream feeders | `bash scripts/feeder.sh start\|stop --monitor <lane>` |
| Feed work from a source as ongoing work runs out (an ingest lane) | `bash scripts/ingest.sh new --source <slug> --scope <scope> --command <adapter> --gate <approved gate>` ([Ingest lanes](references/ingest.md)) |
| See an ingest lane's buffer, or start, skip, stop or close | `bash scripts/ingest.sh status\|items\|start\|skip\|stop\|close --lane <lane>`, or `/herdr-graph-engineering:ingest` |
| Set up this computer's data rules (PHI, PII, BAA), in a terminal | `/herdr-graph-engineering:data-rules`, or `bash scripts/data-rules.sh setup` in a terminal ([Data rules](references/data-rules.md)) |
| See this computer's data rules and the agent profiles found on it | `bash scripts/data-rules.sh status`, `bash scripts/data-rules.sh profiles --detect` |
| What to say at standup: per lane, what is new since your last share, and In progress | `/herdr-graph-engineering:standup [lane]`, or `bash scripts/lane.sh standup show [--lane <lane>] [--unshared] [--all]` (read-only) |
| The standup as a note to paste into Slack | `bash scripts/lane.sh standup copy [--lane <lane>]` (read-only; what `/herdr-graph-engineering:standup` prints): `**Standup, <Mon D>**`, the summary, then, day first, **Still going** (each open ticket once with one bold status line, **In progress:**, **In review:** or **Blocked:**, then Fixed, Scope change, Review changes, Approach), one bold block per day of merged tickets (**Today · <Wed Dec 9>**, no summary), newest first, and **Next** (work tied to no ticket); under each block one italic heading per repository (`_development-skills_`), its items ordered by project; grouped by ticket, PRs as `[#N](url)`, empty blocks left out. `--day <YYYY-MM-DD>`: that day only, its title, a line with how many changes finished, then its block (the panel's `[copy]` on a day) |
| Everything done since the start, day by day, and what is still going | the panel's standup screen (`` ` `` or a click on `standup` in its first line), or `bash scripts/lane.sh standup summary [--json\|--note] [--day <YYYY-MM-DD>]` (read-only; day first, then by project; `--note` is the Slack note, `--json` what the engine writes to `view-standup.json`) |
| The standup since the start of the work (or a day), regenerated from every lane file and the archive, without removed projects | `/herdr-graph-engineering:regenerate-standup [start\|YYYY-MM-DD]`, or `bash scripts/lane.sh standup summary --since start\|YYYY-MM-DD` (read-only); `bash scripts/lane.sh standup settings --since start` shows the whole history in the panel's standup screen, `--drop-project <project>` leaves a removed project out |
| Choose how Herdr's agents list shows each agent, with a preview | `/herdr-graph-engineering:agents-sidebar-layout [default\|type\|type-cli\|status]` ([layouts](docs/herdr-lists.md#choose-the-rows-of-the-agents-list)) |
| Your own agent command (`claude-unsloth`, `claude-enterprise`) as an agent kind of this computer | `/herdr-graph-engineering:kind-register <name> <claude\|codex\|opencode> [command]`, `/herdr-graph-engineering:kind-unregister <name>`, or `bash scripts/kind.sh register\|unregister\|commands` |
| Older standups: the archive of updates older than 14 days or already shared, and of older days | `bash scripts/lane.sh standup archive [--since <YYYY-MM-DD>] [--json]` (read-only), or `A` on the panel's standup screen; `bash scripts/lane.sh standup archive --run` archives now (the engine does it once a day) |
| Name a change for the standup (implementers, at lane start) | `bash scripts/lane.sh standup title --lane <lane> --text <short name in words>` |
| Attach, change or clear a lane's ticket after it started (the standup groups by it) | `bash scripts/lane.sh set --lane <lane> --key ticket --value <id>` (`--value ""` clears it; one line, at most 200 characters); at creation, `lane.sh new --input ticket=<id>`; what a ticket is: [Tickets](#tickets) |
| Record a standup entry (agents, orchestrator) | `bash scripts/lane.sh standup add --lane <lane> --type main\|scope\|review\|blocker --text <words> [--reviewer <human>]`; `bash scripts/lane.sh standup progress --lane <lane> --text <one line>` |
| Note down an idea that is not a lane yet, or add to a note | `/herdr-graph-engineering:note <name>: <text>`; `/herdr-graph-engineering:note` lists the notes |
| Open a long program that you watch, beside the agent of its lane | `bash scripts/terminal.sh side --lane <lane> --title <task> --cwd <folder> --cmd <command> [--port <port>/udp] [--link app=<url>]` ([Side panes](#side-panes)) |
| Prepare one step that only you can do, in a pane below the chat (the orchestrator does this) | `bash scripts/terminal.sh add\|set\|restage\|wait\|result\|close\|list` ([Prepared terminals](#prepared-terminals)) |
| Add a server that you can test, with its links and its test list | `/herdr-graph-engineering:servers`, or `bash scripts/servers.sh add\|run\|end\|cleanup\|link\|port\|item\|del\|list\|apply\|check\|allow` ([Servers](#servers)) |
| Make, change, show or close an epic or an initiative | `/herdr-graph-engineering:epic`, or `bash scripts/epic.sh make\|set\|rename\|merge\|order\|park\|open\|close\|undo\|show` ([Epics](#epics)) |
| Put a lane in an epic, or take it out | `bash scripts/lane.sh set --lane <lane> --key epic --value <epic>` (`--value ""` takes it out; a closed lane: `--closed`); at creation, `lane.sh new --input epic=<epic>` |
| Start an ingest lane from a preset (GitHub issues, Jira, ClickUp) | `/herdr-graph-engineering:ingest`; the presets are in the `monitors-extended` plugin (`preset.sh ingest-render`) |

## Stop the engine timer

The engine timer (`engine.sh loop`) runs one tick a minute in the background. One loop runs per user. To stop it, run this command. It starts no other process, so it also works when the machine is out of processes:

```sh
bash scripts/engine.sh loop --stop
```

Every loop ends at its next step (about 5 s). Hooks and the panel do not start it again. To start it again:

```sh
bash scripts/engine.sh loop --start
```

If the panel stays blank after processes were killed:

1. Stop the timer with `loop --stop`.
2. If old copies of the plugin still run loops, end them: `pkill -f 'herdr-graph-engineering/[0-9.]*/scripts/(engine|ghfacts)\.sh'`.
3. Run `bash scripts/engine.sh tick --wait`. It removes a dead tick lock and writes `view.json` again.
4. Start the timer with `loop --start`.

## Settings

Every setting is off by default unless the table says so.

| Setting | While on |
| --- | --- |
| `afk` | Nobody is here: no dialog opens, and what only you can do waits under NEEDS YOU. With AFK on and off, the orchestrator decides everything else and records it ([the list](references/needs-person.md)). |
| `auto-merge` | The orchestrator may merge a lane's pull request after its gate and reviews pass. |
| `auto-done` | A finished lane's agent is disposed of without asking. |
| `auto-close` | A DONE lane's worktree is removed without asking. |
| `auto-open-plans` | A lane's finished plan opens in your browser once per revision, never while AFK is on. |
| `auto-open-files` | The files a question is about open right before the orchestrator asks it, at most 4, never while AFK is on. **On by default.** |
| `auto-update` | A merge in the plugins' source repository updates the installed plugins. |
| `auto-compact` | The orchestrator's chat compacts at a share of its context (40% recommended). Off by default, opt-in: it writes only on your command, in `<folder>/.claude/settings.local.json`. |
| `feedback-loop` | Lessons from lanes become improvement pull requests, never with task details. |
| `session-monitor` | One monitor lane per orchestrator session watches every open lane and the host health (engine loop count, tick lock age, load, engine memory, main's CI). While on, `start.sh` and `resume.sh` start it when it is missing. |
| `ignore-ci-gates` | A failed or running GitHub CI check does not stop auto-merge. |
| `preferred-agents` | Limits which agent kinds run which scenario, e.g. `claude only`, `claude except review`, `claude; review: codex`. Default: every installed kind. A command of your own, such as `claude-unsloth`, can be [registered as a kind](docs/agents.md#your-own-agent-commands). |
| `gate-policy` | A preset (`hotfix`, `fast`, `strict`, `ci-browser`, `ci-only`, `none`) or your text. Each lane type has a default: focused tests for `solo` and `fast`, the full suite for `pair`, `preview`, `atomic` and `improve`. |
| `artifact-proofs` | A lane agent attaches the proof of its change (a screenshot, a test log, a benchmark) to its pull request as GitHub pull request artifacts, with optional extra instructions per scope. |
| `auto-resolve-conflicts` | When another merge makes a lane's open pull request conflict with its base, the agent that owns it gets one brief to merge the latest base (or rebase, with `--method rebase`), resolve, run the gate and push. |
| `settings wait-guard` | On by default. A hook stops a shell command of the orchestrator's chat that waits 5 s or more in the foreground. |
| `settings gates` | On by default. While off, the engine skips each ready gate node, and `merge.sh` counts the skip as passed. |

Scopes, defaults and rules: [Settings](docs/settings.md).

## Reference

| Page | Content |
| --- | --- |
| [Clients and requirements](docs/clients.md) | Per-client behaviour and tests |
| [Settings](docs/settings.md) | Every skill and setting |
| [Lanes, patterns and lane types](docs/lane-types.md) | Shipped patterns; queued, atomic, browser-check lanes |
| [Agents](docs/agents.md) | Agent kinds, dialogs, adopting, limits of the orchestrator |
| [The engine](docs/engine.md) | Phase goals, gates, results, waking, events |
| [GitHub calls](docs/github.md) | Rate limits and the facts cache. When the panel says `rate limited`, look in `~/.local/state/herdr-graph/gh/limits.log` ([what the limit was](docs/github.md#what-the-limit-was)) |
| [The Herdr panel](docs/panel.md) | Install, shortcut, actions |
| [Files and state](docs/files-and-state.md) | State files, repositories shown, compaction |
| [How a lane ends](docs/lane-end.md) | Cleanup and CLOSED |
| [Feedback loop](docs/feedback-loop.md) | Lessons and the no-leak rule |
| [Scripts](docs/scripts.md) | Every script; tests; measuring |
| [Troubleshooting](docs/troubleshooting.md) | Symptom, cause, fix |

## Tests

```bash
bash plugins/herdr-graph-engineering/tests/run-tests.sh
```

The tests are hermetic: throwaway repositories and a stub `herdr`, no live session.

A run uses at most max(2, CPUs / 2) jobs (`HERDR_GRAPH_TEST_JOBS` sets N). N is one pool for the whole host: runs that overlap share it.

To run only some sections, name them: `bash plugins/herdr-graph-engineering/tests/run-tests.sh gate e2e-code`. More: [Scripts](docs/scripts.md#tests).
