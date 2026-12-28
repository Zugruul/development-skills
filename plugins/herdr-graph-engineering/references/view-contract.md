# The view contract

This file is the contract between the engine and a front end. A front end is a program that shows the lanes: the Ink side panel today, a GUI front end later. The contract names the files that the engine writes for a front end, their fields and their rules.

- [`view.schema.json`](view.schema.json) gives the type of every field (JSON Schema, `$defs`).
- This file gives the rules that a schema cannot give.
- `view_version` 1 is the version of this contract.

## Rules

1. The engine writes the data files. It never calls, waits for or checks a front end.
2. A front end reads the data files. It never writes a lane file, a session file, a view file or a stream file.
3. A missing, old or stopped front end changes no engine result.
4. The engine writes each file to a temporary file and renames it. A reader never sees half a file. When the text of `view.json`, `view-panel.json` or `view-repos.json` did not change, a tick moves only the modification time of the file.
5. A file can hold more fields than the schema names. A reader ignores a field that it does not know.
6. A new field is optional. It comes in with no change of `view_version`.
7. A change of the meaning or the type of a field, or a removed field, raises `view_version`.
8. A reader that finds a `view_version` above the one it knows keeps its last good data and tells the user to update the plugin.

## The files

`<lane dir>` is `<git common dir>/herdr-graph` of a repository (`scripts/panel-sources.sh` lists them).

| File | Holds | Writer | Schema |
| --- | --- | --- | --- |
| `<lane dir>/view.json` | One entry per lane, open and closed, in full | `engine.sh write_view` (`src/view.sh` `view_build`, `view_cache_assemble`), each tick | `view` |
| `<lane dir>/view-panel.json` | The same lanes; a CLOSED lane only as its summary | `engine.sh write_view` (`src/view.sh` `view_slim`), right after `view.json` | `viewPanel` |
| `<lane dir>/view-repos.json` | The live orchestrators, the closed-keep of each repository and the state of the GitHub facts | `engine.sh write_view`, right before `view.json` | `viewRepos` |
| `<lane dir>/view.d/<file>.json` | One lane's `view.json` entry, one line | `engine.sh write_view` (`src/view.sh` `view_d_write`), right after `view.json`, only when the entry changed | `view` (an item) |
| `<lane dir>/view.d/index.json` | The file, hash, section and size of each lane, in `view.json` order | `engine.sh write_view`, after the lane files, only when it changed | `viewIndex` |
| `<lane dir>/view.seq` | One number, raised after each write of `index.json` | `engine.sh write_view`, after `index.json` | none |
| `<lane dir>/view-epics.json` | The counts per epic ([The epics](#view-epicsjson-and-the-epics)) | `engine.sh write_view` (`src/epics.sh` `epics_view_write`), after `view-panel.json`, only when it changed | `viewEpics` |
| `<lane dir>/streams/lanes/<lane>/s/<stream>/class.json` | The data rules class of a stream of a marked lane | `monitor.sh push` (`src/stream.sh`) | none |
| `<lane dir>/streams/lanes/<lane>/s/<stream>/meta.json` | The meta record of a data stream | `monitor.sh push` (`src/stream.sh`) | `streamMeta` |
| `<lane dir>/streams/lanes/<lane>/s/<stream>/state.json` | The latest state record of a data stream | `monitor.sh push` | `streamState` |
| `<lane dir>/streams/lanes/<lane>/s/<stream>/active.jsonl`, `old.jsonl` | The appended records, one per line | `monitor.sh push` | `streamRecord`, each line |

The engine also writes `view-closed.json`, `view-closed-slim.json` and `view-closed.idx` (the cache of the closed lanes, `docs/engine.md`). These files are for the engine only. A front end does not read them.

A front end also reads files that are not in this contract: the session files (`$XDG_STATE_HOME/herdr-graph/sessions/*.yaml`, NEEDS YOU and NOTES; each writer of a session file (`session.sh`, `decide.sh`, through `write_session` in `src/common.sh`) writes `<session>.json` beside it after each write, with the same data, for a reader with no YAML parser), the facts fetcher's `gh/status.json`, `panel-ui.json`, the data mark in a cleared lane's file (`closed/cleared/<lane>.yaml`, `<lane>.2.yaml`, ...: the lines of the top-level keys `created` and `data`), and a report file that a node names. `panel/README.md` names them.

## view.json

`view.json` is a JSON array. Each item is a lane entry or a bad-file entry.

**A lane entry** (`$defs/lane`) has every field in its `required` list. These fields come only in some entries:

| Field | Present when |
| --- | --- |
| `costs` | `costs.sh` collected the lane |
| `monitor` | the lane is an open monitor lane; `monitor.check_failed` while its agent's last check step failed (`{node, agent, check, ref, at, summary, fails, finding, tier, fix: {kind, text}}`): a front end shows it as one item, under NEXT (tier `next`) or NEEDS YOU (tier `needs`), with [why] and [fix] ([monitor.md](monitor.md), "A failed check") |
| `ingest` | the lane is an ingest lane with a status file; `ingest.board` holds every task of its last fetch with its upstream `status` and the `lanes` that work on it, and `ingest.board.statuses` the statuses to show, in order. Optional: each task's `assignees` and `group`, and the board's `me`, `done_days`, `workflow` and `sections`; a front end shows the board only in the lane's detail (references/ingest.md, The view) |
| `ingest_from` | an ingest lane fed the lane |
| `waiting_needs` | the view was built by a release that knows it (an empty list when none): the session needs linked to the lane (`session.sh add --list needs --lane L --repo R`) while the lane is not settled (an agent of it works, or a node or gate runs that is not a human node or an agent blocked on the user), as `{session, id, title}`; each also adds the attention line `waiting for the lane: <title>`. A front end leaves them out of NEEDS YOU and shows that line under the lane; once the lane settles they are back under NEEDS YOU |
| `lifecycle` | the lane joined a lifecycle ([lifecycle.md](lifecycle.md)): `{name, file, items, index, count, since, stages: [{id, on, by, status, manual, lane, done, at, who}], stage, status, lane, next: {id, on, by, status, manual}, problem, deploy_window}`; the panel shows the stage and, when `next.by` is `me`, the user's button for `next.on` (and `[problem]`) |
| `review` | the lane is open and a review summary exists (it can also be null) |
| `finish` | the engine built the entry with this field (an older view has none: a front end treats the lane as the user's) |
| `ci_ignored`, `stuck_after` | the engine built the entry with these fields (an older view has none: every check counts, 7200 seconds) |
| `model` | the engine built the entry with this field (an older view has none): the lane's model override (`lane.sh --input model[.<node>]=M`) as `lane M · <node> M`, empty when none; `status.sh --text` shows it as a `model:` line |
| `blocks` | the engine built the entry with this field (an older view has none): the agents that wait for the user in their own pane |
| `dismissed_cards` | the user dismissed a card of the lane |
| `manual` | an event that waits for the user stayed unhandled after two reminders (then always `true`; the lane is under NEEDS YOU). An orchestrator event adds only an `‼ orchestrator:` attention line |
| `decisions`, `decisions_total`, `action_items`, `closed_keep`, `orchestrators`, `queue` | always, unless the build step that adds them failed: that step then keeps the entries as they were |
| `gh` | an older engine wrote the entry; `view-repos.json` has it now |

Rules of a lane entry:

- `section` is the place to show the lane: a lane state, or `needs` (something waits for the user: a question with a `person` reason, a live ask that starts `NEED ACCESS:`, `CALL`, `MONEY`, `SECRET`, `FINAL`, `LIMIT` or `DATA`, an open permission prompt), or `paused`. `base_section` is the section without `needs`. A lane whose start did not end in 3 minutes has the section `needs`: `question` holds the reason and the command that repairs it, `question_live` is false, and `questions` has no entry for it. A DONE lane with an open question of the kind `merge` (an old one: none is made now) has the section `needs`.
- `asks` lists the live asks of the lane's agents. An ask the user dismissed (`ui-asks.sh dismiss-live`, by lane, node, agent and `gen`) is left out of `asks`, `question`, `attention` and the section. The agent's next ask has a new `gen` and shows again.
- `blocks` lists the agents that wait for the user in their own pane (`$defs/block`). An open or paused lane is under NEEDS YOU while it has one that is no `refused` (the engine tells that agent to leave the action out). A merged or done lane stays in its section and shows the item there. The kinds:
  - `refused`: the client's own check refused an action, and the agent then ended its turn with no result, step or question. `action` is the last refused action of that turn, and `count` is how many there were. It is not always the cause of the stop, so a front end says "last refused action". `judged` is false when the check gave no answer. The item ends when the agent works again or the node ends.
  - `permission`: a permission prompt is open. `action` names what the agent wants to do.
  - `dialog`: Herdr says that the agent is blocked, and no hook says on what. A dialog of a node with an open question has no item, because the question is the item.
- A front end shows `[focus]` for an item of `blocks` and nothing else: no `[start]`, no `[send]`, no answer box, and "address all" leaves it out. `action` and `reason` are text of an agent and of a check: never a command to run and never a button. Only the user answers a permission prompt.
- `ui_asks` lists the ui-design hub decisions an agent of the lane waits on: the card `id` and `title`, the hub page `url` and the ask time `created`. It is absent when there are none.
- The engine reads them from the hub folder of the lane's repository, `.claude/ui-hub`: the port from `port`, the open cards from `inbox/`. A hub whose `pid` is not alive counts as none.
- A card belongs to the lane whose worktree asked it (the card's `worktree`). An older card without one belongs to the lane its id starts with (`<lane>-`).
- While a lane has one, it is under NEEDS YOU. A front end shows one item per card, with `[open]` (the `url`) and `[x]` (`ui-asks.sh dismiss`).
- An item clears when the pick is sent back, when the card goes back to a draft, when the lane closes, or after `[x]`. A new round of the card shows again.
- `ci_ignored` is true while a failed or running GitHub check does not block the lane's merge (`src/ci.sh` `ci_ignored`: ignore-ci is on, or the gate policy does not wait for CI). `next_step` then passes over the step `ci`. A front end shows no failure for these checks, and says that they are ignored.
- `stuck_after` is the stuck limit in seconds. A front end shows a problem that the orchestrator or an agent handles only in the list. It becomes a card once no agent works and the last sign of work is older than this limit (`panel/src/model/lane-next.ts` `unhandled`).
- `dismissed_cards` lists what the dismissed cards of the lane are about (`ui-asks.sh dismiss-card --repo --lane --card <id>`). The front end makes the id: the kind, and the failed step with its run, or the pull request with its head and its failed checks (`panel/src/model/lane-next.ts` `cardId`). It holds no time that passes. The front end hides the card while its id is in the list. The engine only keeps the id: the section, the merge and the events of the lane do not change.
- `questions[].files` and `asks[].files` (`$defs/fileRef`) are the files that a question or a live ask is about: `path`, `kind` (`file`, `folder`, or `blocked` for a file that never opens) and an optional `label`. The field is absent when there are none. A front end shows open buttons for them and opens them with `open-files.sh open` (`file-refs.md` has the buttons and the limits). A session need has the same field in its session file.
- `questions[].person` says why only the user can settle a question ([`needs-person.md`](needs-person.md)). It is an empty text for a question that the orchestrator decides, with AFK on and off: that one has `waits` false and never makes the section `needs`. A session need has the same field in its session file. A front end does not show a need without it, except the item of a prepared terminal: the orchestrator gets the event `decide-need` for it.
- `asks[].text` is the agent's own question in words, never only the path of a report. Several asks are numbered: `(1) ...? (2) ...?`. An ask with no words is not in `asks` and not in `question`: a line of `attention` says that the orchestrator writes it.
- `closed` is the close time. It is an empty text while the lane is open.
- `queue` is the place in the merge queue as a text, `queue N/M`. It is an empty text when the lane has no place.
- `history` is the count of all history lines. `audit` holds only the last 200 lines, and `recent` the last 10. Both leave out the repeated advice notes of an older release (`src/state.sh`, `repeats_advice`).
- Every time is an RFC 3339 UTC text. An unknown time is `null`.
- `orchestrators` and `closed_keep` are the same on every entry of the folder. Each orchestrator has `afk`: true while its session's AFK is on and its `until` time has not passed (`src/afk.sh` `afk_json`). The panel's AFK card shows while one has it; an older view has no `afk`: off. `digest` is the number of its unseen digest lines for the user (`decide.sh`, class `needs-person`: a kept folder, a suggested split, a line of an older release); the card shows it. What the user must do is a NEEDS YOU item, with AFK on and off, and is not in this number.
- `nodes` is in graph order. `nodes[].runs` holds the last 10 runs, newest first. `nodes[].runs_total` counts every run.
- `nodes[].starting_at` is the time since when the start of the node's agent runs, as a job of the engine (`engine.sh start-job`). It is `null` when no start runs, also when a stopped start still has to go on. `progress` then says `its start runs; waits for its brief`, without a time; a front end makes the time from `starting_at`. An older view has no `starting_at`.
- A node's `gate` is the raw heartbeat of its gate run (`src/gatefile.sh` `gate_facts`). A front end makes its own counts and times from it.
- `standup` is the lane's standup timeline (`lane.sh standup`, `src/standup.sh`): `entries` (every current entry but a `title` entry, which only names the item in `view-standup.json`, oldest first; older and shared entries move to the archive, see "The standup archive"; each `{id, type, at, text, by, node?, reviewer?, ref?, backfilled?, excluded?}`), `in_progress` (the pinned line, or null), `shared` (the id of the newest entry the user marked shared, or null) and `unshared` (the entries after `shared`, or every entry when `shared` is null, excluded entries left out: the standup tab's badge). A lane with no timeline has `entries: []`, `in_progress: null`, `shared: null`, `unshared: 0`. Only `lane.sh standup mark` and `unmark` change `shared`, and only `exclude` and `include` change an entry's `excluded`; a front end calls them for the user's `[x]` click and never writes the lane file. A CLOSED lane's summary in `view-panel.json` leaves it out.
- `data_requests` lists the lane's data requests ([`data-rules.md`](data-rules.md), "Data requests"): `id`, `node`, `source` and `state` only, never what, why or fetched data. A node with an open request (`asked`, `allowed`, `starting`, `fetching`, `written`) shows `waits for data <id>` in `next_step.waits_for`. The data-request question itself is in `questions` (kind `data-request`) and so under NEEDS YOU.
- `finish` says who moves an open `merged` or `done` lane on (`src/afk.sh` `finish_owner`, the rule of the engine's merged and done steps): `{"by": "engine", "why": ...}` when the engine does it by itself (`close-on-merge (default)`, `auto-done (lane)`, `auto-close (session)`, `after-merge work`, and `after-merge entry open` for a merged lane that waits for `lane.sh done-extra --met`), else `{"by": "user", "why": ...}` (`auto-done off`, `paused`, `report lane`, `lane file unreadable`). It is `null` for every other lane. The settings say only who may finish the lane: a stop the lane file shows (agent entries not confirmed, review findings not forwarded, a close that stopped or its open close question) makes it the user's, with `why` such as `auto-done (lane), but agent entries not confirmed`; so does an open after-merge entry of a done lane (`auto-close (lane), but after-merge entry open`), and a lane still `merged` or `done` `FINISH_GRACE` seconds (600; `HERDR_GRAPH_FINISH_GRACE` sets it) after `state_since` (`..., but waits since 12m: the engine did not finish it`), a stop the view build cannot see (a busy agent, feedback due). The Ink panel's next move card leaves out a lane with `by: "engine"`; the `d` key still jumps to it.
- `prs` and `flow.post` come from the GitHub facts cache. A front end never calls `gh`. To get new facts, it runs `ghfacts.sh request`.
- `prs[].conflict` and `flow.post.pr.conflict` are true when the pull request is open and GitHub said last that it conflicts with its base (`src/prconflict.sh`; `ghfacts.sh` records it). GitHub answers `UNKNOWN` for some time after each push to the base: a recorded conflict stays while the head commit is the same, and goes at the next answer or with a new head. A merged or closed pull request, and a state that was never read, is false. `prs[].mergeable` is the raw word of GitHub. A front end draws the mark from `conflict` and makes no rule of its own; the panel shows a red `*` after the number.
- `prs[].merge_status` says what the pull request waits for (`src/prconflict.sh` `pr_status`), from the facts that are fetched anyway: `ready` (open, no draft, GitHub says `MERGEABLE`, no check failed or still runs, no review is required or asks for changes), `blocked` (open, no draft, one of these is in the way), `draft`, `merged`, `closed`. It is `null` when it is not known: never read, or GitHub still works out `mergeable` (a `ready` of the same head commit stays until it answers). In a closed lane an open pull request that is no draft has `null`, because its facts are not read again. `view-panel.json` leaves the field out for a closed lane; a front end then takes `merged`, `closed` and `draft` from `state` and `isDraft`. A front end only maps the word to a colour; the panel: green, amber, blue, purple, red, and the link colour for `null`.

**A bad-file entry** (`$defs/laneNotMigrated`) is the entry of a lane file that the engine cannot read. It has only `view_version`, `lane`, `root`, `section` (`not migrated`), `error`, `nodes` (empty), `attention` and `prs`. A front end shows the error.

## view-panel.json

`view-panel.json` holds the same lanes as `view.json`, in the same order.

- An open lane is as in `view.json`.
- A CLOSED lane is its summary (`$defs/laneSlim`), with `slim: true`. The summary leaves out a field that is null. `idea`, `why` and `question` have at most 200 characters. `prs` keep only the checks that do not pass. `nodes` keep only `node`, `status`, `runs_total` and the times of the newest 10 finished runs. `costs` keep only their totals.
- A front end reads `view-panel.json` while it exists and is at most 30 s older than `view.json`. Else it reads `view.json`. The engine writes `view-panel.json` some seconds after `view.json`: a front end that already shows it may wait up to 30 s for the new one. The panel reads at most 8 MiB of a view file: when `view.json` is larger, it keeps the older `view-panel.json` and says so on the screen.
- For the full record of a CLOSED lane, a front end reads the lane's file in `view.d/` (found by `index.json`) when that file agrees with the summary, else the lane's entry in `view.json`. A lane file can be old: a tick that does not get the lock of `view.d/` writes none, and `HERDR_GRAPH_VIEW_D=0` stops the writes and keeps the files. Compare the fields that the summary copies, and the first 200 characters of `idea`, `why` and `question`; leave out `gh`.
- The scripts read only `view.json`.

## view-repos.json

`view-repos.json` is one object: `view_version`, `orchestrators` (the live orchestrators, by name) and `repos` (each repository root with its `closed_keep`). It also names a repository that has no lane file. The engine writes it before `view.json`, so a reader that reads it when `view.json` changes gets the facts of the same tick or a newer one.

`gh` is the state of the GitHub facts cache of the folder's repository, with the times of its last read. It is only here: a GitHub read that changes no lane writes no lane entry. A front end takes the `gh` of a lane entry when there is one (an older engine), else this one.

## view-standup.json

`view-standup.json` (`$defs/standupSummary`) is the standup summary of every lane: open, CLOSED, and cleared lanes (`closed/cleared/`) changed in the last 15 days. Monitor and ingest lanes never count. `src/standup.sh` `su_summary` makes it, and `lane.sh standup summary --json` prints the same object. The engine writes it after `view-panel.json`, only when its content changes. When the build fails (a jq error, for example), the engine keeps the last good file, prints one line `standup summary failed: <reason>` and writes the reason, one line, to `view-standup.error` beside it; a good build removes that file. A front end with no summary shows `standup summary failed: <reason>` while `view-standup.error` is there, and says the summary needs a newer engine only when neither file is.

- `since` is the local day of the oldest `started` entry, at most 14 days back (`STANDUP_SUMMARY_DAYS`, a constant). `today` is the local day of the write. Days are local days, by the UTC offset of the engine.
- `still_going` holds every item that is not done, newest start first. `days` holds one block per day with a finished change, newest first. A front end only lays them out, and makes the `Today`, `Yesterday` and weekday labels from `day` and `today`. `pr.conflict` is true, else absent, for the pull request of an open lane that conflicts (see `prs[].conflict`). `pr.merge_status` is as `prs[].merge_status`, and absent when it is not known.
- An item is one ticket, else one own pull request, else one lane. Its `name` is the newest `title` entry (`lane.sh standup title`), else the title of its first own pull request without its `type(scope):` prefix, else the first sentence of the idea. `name_from` says which one; a front end does not show it.
- An item is done when every lane of it is finished (state `merged`, `done` or `closed`, or a file in `closed/`) and, with own pull requests, each one is merged or closed and at least one is merged. Each merged own pull request is one line in the day of its `done` entry, else its `mergedAt`, else the finish time. An excluded `done` entry hides its line. An item whose own pull requests all closed unmerged is left out.
- `lanes` lists the item's lanes: open first, then CLOSED, then cleared, each newest first. `where` is the folder only.
- Each item names its group: `repo` (the name of its repository: the folder of its main checkout, which git gives, so a worktree gives the repository's own name) and `project`. In a monorepo the project is the conventional-commit scope of the item's pull request title (`feat(herdr-graph-engineering): ...`), else the one plugin or package folder (`plugins/X`, `packages/X`, `apps/X`, `libs/X`, `services/X`, `crates/X`, `modules/X`) its branch changes; else `null`, the repository alone.
- `summary` is the plain summary on top: 1 to 3 sentences (what finished, what is still going, each blocker, else "No blockers."), written by the engine (`su_brief`). A front end shows it above the groups, as it is. A file of an older engine has none: nothing is shown.
- `groups` (`$defs/standupGroup`) lists the groups of the items, one per repository, in order by `repo`. `label` is the heading: `repo`; `project` is `null` (no project heading). A front end shows one heading per group and, under it, the group's Still going items, then its days, newest first; inside a group the items are ordered by `project`, an item with no project last, else they keep the order of `still_going` and `days`. Each item keeps its `project`. The panel merges the summaries of several repositories and groups them the same way (`panel/src/model/standup-summary.ts` `standupGroups`). A file of an older engine has no `groups` and no `repo`: the panel puts its items under the name of its repository folder.
- `archive` (`$defs/standupArchiveCounts`) is what the standup archive holds, from `standup-archive.json`: `entries` (the archived entries, a `title` entry not counted), `days` (the archived summary days) and `through` (the window start of the newest archive run). It is absent before the first run. A front end shows one line for it and asks `lane.sh standup archive` for the archive itself (`$defs/standupArchive` with `--json`); it is not a view file.

## The standup archive

Older standups do not grow the views. `lane.sh standup archive --run` (the engine runs it at the first tick of each local day, recorded in `standup-archive.day`) moves two things out of the current part, never deleting them:

- An entry of a lane file (open, CLOSED or cleared) that is shared (at or before `standup.shared`) or whose local day is before the window (today minus `STANDUP_SUMMARY_DAYS`). A lane keeps the newest entry of each type while it runs or while that entry is in the window, and its newest `title`: the summary reads the status, the now line and the done lines from them. The lane file records `standup.archived` (`n`, the count; `top`, the highest archived id, so an id is never used twice; `at`). Monitor and ingest lanes are never archived.
- A summary day before the window that no run archived yet, with its done lines.

An archived entry record names its item's `repo` and `project`, and an archived day keeps its done lines as the summary had them. `lane.sh standup archive` groups the archive the same way (`groups`, one heading per group, then its days); a record from before the groups counts for the repository of the lane folder, with no project.

Both go to `standup-archive.jsonl` beside the lane files, one record a line, appended and never rewritten (`kind` `entry`, `day` or `run`). A second run changes nothing. `standup-archive.json` holds the counts that `view-standup.json` shows. The view of a lane (`view.json` `standup`) holds only its current entries.

The own pull requests of a lane are its file's `facts.own_prs` (`$defs/laneFileFacts`), oldest first. Only `engine.sh` `own_pr` writes it, after its identity checks, and an entry is never removed. A lane without it counts `facts.pr`. A pull request that the lane only mentions (`facts.mentioned`) never counts.

The lane's other pull requests, in any repository, are listed too (`prs` of the lane entry, from `facts.mentioned`): every pull request URL in the lane file outside `facts`. The lane file's `attached_prs` keeps the ones the lane made or works on: `lane.sh pr --lane L --add <URL>` (`--remove` drops it), each PR URL of a recorded node result (`lane.sh node --ref`, kept when a retry records another ref) and of a late follow-up result (`report.sh`). A recorded `pr` of another repository (a review lane's target) is read the same way. Each shows with its facts (state, draft, checks) from the same batched query as the repository's own pull requests: the attach's own tick lists it (UNKNOWN until read), its write leaves a refresh request, and a forced refresh (`engine.sh facts --refresh`) inside the 15 s gap still fetches a URL the last query did not hold. A merged or closed one stays listed with its state; none is an own pull request, so none makes the lane merged or done. The standup copy links them beside the own ones, never as a started or done entry. Write a pull request that the orchestrator learns of with `lane.sh pr --add`, never only in a note: a `repo #N` without the URL is not read.

## servers.json and servers-state.json

The servers that the user can test: the SERVERS section of the panel. Both files are in `${XDG_STATE_HOME:-~/.local/state}/herdr-graph/`, one pair for the computer, not one for each repository. `scripts/servers.sh` is the only writer. A missing file means no server, or no check result.

| File | Holds | Schema |
| --- | --- | --- |
| `servers.json` | The servers with their links, their test list and its ticks | `serversFile` |
| `servers-state.json` | The last check result of each address | `serversState` |

A front end calls `servers.sh` for each change: `item tick`, `item untick` and `del`. It gives the version on the screen with a tick (`--version`), and exit code 6 means that the server has a new version. It names a server of type `local` with `--repo`, and each other one with `--project`, also when the value is empty.

The rules of what a front end shows:

- **The state** comes from one link or one port: the one with `check: true`, else the first link, else the first port. The result of a link is the one with the same `url`, and with `how` equal to `port` for the type `local`, else `http`. The result of a port has `how` `socket` and the `url` `<proto>://<host>:<port>`.
- **ended**: `until` is not empty and is in the past. This comes before each other state.
- **unknown**: no link and no port; no result; a result whose `started` is absent or earlier than that of the server; a result older than 5 minutes. A result with `denied: true` has no age: the host waits for `servers.sh allow`, which only the user decides.
- **The ports** of a server of type `local` are those of its links on this computer or on a private address, each one time, in the order of the links. The port of a link with no written port is 80 or 443. A press on a port opens the first link with it. Another type has no ports of links.
- **The port of a server that is not a web page** (`ports`) shows after those, with its protocol: `:4000 udp`. A `tcp` one that a link shows too is left out. A front end never opens it: a copy gives `host:port`.
- **The count** has the items without `cannot`. An item is done when `tick.version` equals the `version` of the server. Another tick means "tested on the version before".
- A front end checks again that a link is an http or https URL before it opens it.

## terminals.json

The prepared terminals: the TERMINALS section of the panel ([rules](prepared-terminals.md)). One file for the computer, beside `servers.json`. `scripts/terminal.sh` is the only writer. A missing file means no terminal. Schema: `terminalsFile`.

A front end calls `terminal.sh show`, `restage` or `close` with `--id N --panel`, and nothing else. Exit code 6 is a refusal with its reason. **It never types into the pane of a terminal**: only the user starts the step, there.

The rules of what a front end shows:

- **Where it shows.** A terminal has a NEEDS YOU item as long as it waits or its pane is open: the entry of the session list with the same number in its field `terminal`. Its title says the state. A `waiting` one shows only there. The same with AFK on. Each other state shows under TERMINALS too.
- **The removal of the item** (`session.sh del`) closes the terminal and its pane when the program ended. While it runs or waits there for the user, exit code 6 is a refusal with its reason, and the item stays.
- **The NEEDS YOU item** has no `[start]`. Its `[focus]` is `terminal.sh show`. `OPENED <pane>`: the pane opened below the chat and has the focus. `FOCUS <pane>`: it is open already, and the front end moves the focus there. The item is not sent to an orchestrator, also not with "address all". It is never held back by a working lane.
- **Close**: a `running` one needs a confirmation of the user, then `--yes`. The script refuses a close without `--yes` when the command started after the screen was drawn.
- **Restage** is only for `failed` and `lost`, never for `declined`.
- **The final state stays** until the entry is closed. An entry can have an empty `pane`: AFK is on, or another one is open first (`queued`).
- **A step of a guided set-up** (`setup` is not empty) is shown and run in the pane of that set-up. It has no NEEDS YOU item and no event. No front end lists it, and `show`, `restage` and `close` refuse it.
- **A side pane** (`side` is true) is a long program beside the agent of its lane. It starts by itself, so it has no NEEDS YOU item, no event and no **restage**. It shows under TERMINALS in each state, with the same **close**. It leaves the list when its pane closes. When its program is a server, that server is an entry of `servers.json` too, and ends with the program.
- **A node that waits for one** has its number in the field `terminal` of the view. Its agent did not stop.
- With no terminal, the section is hidden.

The Ink panel has all of this. The GUI front end does not exist yet: it adds the same section when it is made.

## view-epics.json and the epics

An epic is one result that two or more lanes make; an initiative is the reason for several epics ([Epics](../README.md#epics)). Four kinds of data, each with its schema:

| Data | Holds | Writer | Schema |
| --- | --- | --- | --- |
| `<lane dir>/view-epics.json` | The counts per epic id for the lanes of **one** repository | `engine.sh write_view` (`src/epics.sh` `epics_view_write`), after `view-panel.json`, only when its content changes | `viewEpics` |
| `epic.sh show --json`, on stdout | The epics and initiatives with their names, their order and the counts of **every** repository | none: made when asked | `epicsShow` |
| `${XDG_STATE_HOME:-~/.local/state}/herdr-graph/epics/epics.yaml`, and `epics.json` with the same data | The names, "done when", order and state that the user decided | `epic.sh` (`lane.sh` only opens a closed epic that gets an open lane, and the closed initiative of that epic) | `epicsFile` |
| `.../epics/history.jsonl` | One line per change, with every old and new value | `epic.sh`, `lane.sh` | `epicsHistory`, each line |

**A front end reads `view-epics.json` and `epic.sh`, nothing else.** It calls `epic.sh` for a change, and never writes a file of this section. `view-epics.key`, `view-epics.cleared`, `week.jsonl` and `epics.yaml.before-restore` are for the scripts only.

How to read it:

1. Watch the `view-epics.json` of each repository for a change of a count. For a change of a name, an order or a state, watch `epics.json`.
2. Run `epic.sh show --json` after a change. It adds the repositories up. Do this rather than adding them up yourself.
3. A front end that adds up itself: take `epics.json`; follow `into` from id to id to the last epic (a merged epic is no entry of its own); add `total`, `closed` and each count of `open` over the repositories; take the first `work` of the order below; take the oldest `since` and the newest `last_closed` that are not empty.

Rules:

- **`work` is computed**, for one lane from its `section`: `needs`, `landable` and `queued` are the same; `planning`, `working` and `reviewing` are `working`; every other section is `quiet`. A group takes the first that one of its open lanes has, in this order: `needs`, `working`, `landable`, `queued`, `quiet`. `close` is a group with lanes and no open or queued lane: a front end shows `closeable`, and only for an epic whose `state` is not `closed`. A group with no lane is `quiet`.
- `total` counts open, closed and cleared lanes. `closed` counts the closed and the cleared ones. `3/5` is a count of lanes, not a percentage of the goal.
- An `id` in `view-epics.json` is the text of the lane file. It can be an id that `epics.json` does not have (a lost file, a wrong id): show the id as the name. In `epicsShow` such an entry has `known: false`. Never hide or stop a lane for it.
- The entry with the id `""` holds the lanes with no epic, and lists only its open lanes. A monitor or ingest lane with no epic is not counted.
- The order of `epics` and `initiatives` in `epicsShow` and `epics.json` is the order of the user. Do not sort them by state of the work: the list must not jump.
- `warning` in `epicsShow` is one sentence when the list is lost or broken: show it once. `missing` names the repositories whose engine did not write the file yet.
- `pr_abbrevs` in `epicsShow` holds the short names that the user set (`session.sh setting pr-abbrev`, or the key `pr-abbrev` of `.herdr-graph/settings.yaml`), by the repository name of its pull request URLs. A front end puts the short name before each number of the PRs column (`ds#12`), and makes one from the name for a repository without one (panel `model/pr-abbrev.ts`). With one repository on the whole screen a number stays bare (`#12`).
- `epic` in a lane entry of `view.json`, `view-panel.json` and `view.d/` is the same id; `created` is when the lane was made. `priority` is the lane's priority (`emergency`, `high`, `normal` or `low`), empty when the user set none: a front end puts an `emergency` lane first. All three are absent in an older view.

## view.d and view.seq

A reader that reads at most 1 MiB a file (a Herdr app mod) reads one lane at a time from `view.d/`, and only the lanes that changed.

1. Watch `view.seq`. When its number changes, read `view.d/index.json`.
2. Read the file of each lane whose `hash` changed. A lane file holds the same entry as `view.json`.
3. A lane that is not in `index.json` left the view. Its file is removed.

The write rule:

- A lane file is written only when its entry changed. A tick with no change writes no file of `view.d` and does not raise `view.seq`.
- The files of lanes that left the view are removed before `index.json` is written. `index.json` goes last, then `view.seq`.
- A lane keeps its file while it is in `view.json`: a CLOSED lane while the closed-keep keeps it.
- `HERDR_GRAPH_VIEW_D=0` turns the files off. `view.json` and `view-panel.json` do not change.

The file name is the lane name, with each character outside `A-Z a-z 0-9 . _ -` made `_`. A name that is already taken (case ignored; `index` too) gets `~2`, `~3`, ... in `view.json` order. Read the name from `index.json`; do not build it.

## Stream files

The data streams of the data pane. [`monitor.md`](monitor.md), "Data streams", is the writer's contract: the push command, the caps, the retention and the sanitizing. This section gives what a reader finds on disk.

| File | Holds | Records |
| --- | --- | --- |
| `class.json` | One object | `{class, tags, lane}`: `protected` or `released`, and the creation time (`created`) of the lane that wrote it; a class from an older version has no `lane` ([data-rules.md](data-rules.md), "The data pane"). Only in a marked lane. The writer makes it before the other files, so a reader can find it alone |
| `meta.json` | One object | The meta record as stored: no `t` field; the writer adds `v` (1), `stream` and `created` |
| `state.json` | One object | `table`, `kv`, `bar`, `gauge`, `progress`, `md`, `frame` (the last one wins) |
| `active.jsonl` | One object per line | `pt`, `pts`, `cell`, `log`, `span`, `alert`, `pctl` |
| `old.jsonl` | The same as `active.jsonl` | The one rotated file, older records |

- The writer stamps every record with `ts`, in epoch milliseconds.
- A front end locks a stream with no readable class when its lane has a data mark (`data.tags` of the lane entry; a CLOSED lane's summary has it too) or when `class.json` is there. A `released` class holds only while the lane that it names is the last one of its name. What cannot be read counts as marked. A locked stream shows only its lock line. [data-rules.md](data-rules.md), "The data pane", says whose mark holds when lanes share a name.
- A line that a stopped writer cut is not JSON. A reader skips it.
- `counts.json` (display counters), `.lock/` and `.closed` are in the lane's stream folder too. They are not records.

## The panel's types

`panel/src/model/types.ts` is the panel's typed copy of these files. The panel reads each file through `panel/src/source/parse-view.ts`, and some fields change on the way:

| View file | The panel's model |
| --- | --- |
| `queue`, a text `queue N/M` | `queue`, `{place, of}` or null |
| `closed`, empty while open | `closed`, null while open |
| `epic`, `created`, `priority`, empty when not set | absent when empty |
| `history`, a count | `history_total` |
| `costs`, the `costs.sh` cache with `snake_case` names | `LaneCosts`, with `camelCase` names |
| a node's `gate`, the raw heartbeat | `GateView` |
| `view-repos.json` | `RepoFacts` |

`addressedNote` is the panel's own field ("answer sent 12s ago"). It is in no view file.

`panel/test/view-contract.test.tsx` checks that every field of `types.ts` and of the panel's fixture (`src/model/fixture.ts`) has its name in the schema, with the changes above. A new interface in `types.ts` must be named there as a copy of a schema definition or as no copy.

## Check a file

`tests/view-schema.jq` checks JSON values against one schema definition, with jq alone:

```bash
jq -r --slurpfile s references/view.schema.json --arg def view -f tests/view-schema.jq <lane dir>/view.json
```

- `--arg def` takes `view`, `viewPanel`, `viewRepos`, `viewIndex`, `viewEpics`, `epicsShow`, `epicsFile`, `epicsHistory`, `streamMeta`, `streamState` or `streamRecord`.
- A JSONL file gives one value per line, and each line is checked.
- Each problem is one line, `<path>: <what>`. No output means that the file matches.
- The checker knows the keywords that the schema uses: `$ref`, `anyOf`, `type`, `const`, `enum`, `properties`, `required`, `additionalProperties` and `items`. It ignores other keywords.

`tests/section-panel.sh` ("the view contract") makes lanes of each kind, a CLOSED lane and one stream for each record type of `tests/fixtures/view-contract/streams.jsonl`. It runs a tick and checks every file against the schema. It also fails when the engine writes a lane or node field that the schema does not name. `tests/section-epics.sh` checks the four definitions of the epics.

## Change the contract

1. Add the field to `view.schema.json`, with its type and a description. Add it to `required` only when every entry has it.
2. Write it in the engine.
3. Read it in the front end. If the front end changes its name or type, add a line to "The panel's types".
4. Run `bash tests/run-tests.sh panel panel-ink`.

A change that is not additive (rule 7) raises `view_version` in the engine, in the schema and in every front end, in one pull request.
