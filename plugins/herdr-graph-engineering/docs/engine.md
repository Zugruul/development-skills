# The engine

Purpose: how the engine moves lanes, records phase goals, runs gates, reads agent results and wakes the orchestrator.

Back to the [quick start](../README.md). All reference pages: [index](README.md).

## The engine

`scripts/engine.sh` moves every lane. It has one writer. Each lane has one stored state:

- queued, planning, working, reviewing, landable, merged, done, closed.
- monitoring: the one open state of a monitor lane. It moves only between monitoring, done and closed, and it is never merged. See [`references/monitor.md`](../references/monitor.md).
- A queued lane starts when its start condition holds. See [Queued lanes](lane-types.md#queued-lanes).

One tick reads the facts: the lane's own pull request, Herdr and the gates. Then the tick does these steps:

1. It applies the moves that the facts prove.
2. It starts the agents and gates that are ready.
3. It prunes the finished agents that a lane no longer needs (`prune.sh`, setting `prune`, on by default). `reopen.sh` brings an agent back.
4. It lands what auto-merge may merge.
5. It settles merged lanes. It closes them when auto-close is on.
6. With close-on-merge (on by default), it also closes a merged lane that has no work planned after the merge. The merge supersedes the unmet done criteria of that lane: they are never met (`references/closing.md`).
7. It prints one line per lane. The line names who acts.

The tick runs after every event and on a one-minute timer (`engine.sh loop`). Herdr and the session start of every client start the timer. After a self-update changes a plugin, the timer hands over to the newest installed copy within 5 s. Thus it never keeps old code running.

The timer runs only the newest copy of the plugin. Each copy (a checkout, the Herdr install, the cache of each client) records itself in the state file `copies` when it ticks. A timer of an older copy, or of a removed copy, hands over to the newest copy that it knows. When no copy is left, it ends and frees its lock. `loop.log` names the copy that started the timer and the command that asked for it. A watchdog stops a loop child that hangs: `herdr agent list` after 10 s, `ghfacts.sh fetch` after 60 s, a tick after its budget plus 75 s.

A tick skips a lane whose inputs did not change since its last full run, and prints the lines of that run again (what a reader sees of them: the next paragraph). The inputs are the lane file, the view, the GitHub facts cache, the `HERDR_GRAPH_*` settings and the watched files (the other files of the lane folder, the git refs, the state folder and the config folder). The files that the tick and its helpers write on every tick are not watched files: the standup view (`view-standup*`), the counts per epic (`view-epics*`) and the epics folder, the agent reads (`live.json`, `busy.json`: the view holds them), the monitors' data streams (`streams/`), the hooks' pane index (`panes/` in the state folder), git's reflogs and `ORIG_HEAD`/`FETCH_HEAD`. In `claims/`, `gates/` and `merge/` only the files of the open lanes count: the sweep does not look at the files of closed lanes there, nor in `closed/cleared/`. The sweep also removes the `.tick-skip` entries of lanes that are not open. Before, they made every next tick see a change, so no lane was ever skipped. A lane runs fully again at least every `HERDR_GRAPH_TICK_SKIP_MAX` seconds (300). Thus a rule that waits for time fires at most 300 s later. `HERDR_GRAPH_TICK_SKIP_MAX=0` turns the skip off. A tick of 50 unchanged lanes takes about 2 s and 4 `jq` starts per lane (before: about 18 s and 66 `jq` starts per lane).

What a pass prints depends on who reads it. A pass over all repositories that a reader runs (a terminal, or a caller that captures the lines) shows each lane's lines once: a lane whose step was skipped comes back only when its lines differ from what the last printed pass showed for it. Those hidden lanes are named in one line instead, `SAME <n> lanes unchanged since their last tick: <names> (--full prints their lines)`. A lane with a `DO` or an `ASK` line is never folded: its lines print on every pass (`skip_acts`). `--full` (`HERDR_GRAPH_TICK_FULL=1`, for a loop or a whole checkout) prints every lane's lines again. A tick of one lane (`--lane`) always prints its lane whole: it answers a question about that one lane. A run whose lines go where no one reads them — a script calling it with `>/dev/null` (`drift.sh`, `merge.sh`, `report.sh`, `resume.sh`, `status.sh`), the loop's own run into `loop.log` — shows every lane too, and records nothing: only a pass that hides keeps the record of what it showed (`scripts/src/tickskip.sh` `skip_seen`, `skip_shown`), so a silent run cannot hide a line from the reader that comes after it. Each lane's `DO` lines reach `notify.sh do` on every pass: an action the engine waits for is kept while the tick says it again and dropped once it does not (`references/running/04-when-an-event-arrives.md`).

`status.sh --text --tokens` gives the picture of every lane and writes each live agent's step into the sidebar in one call, from one `view.json` read (before: two calls, so two ticks asked for). A bare `--tokens` still writes the sidebar and prints nothing.

An event (`notify.sh signal`, the orchestrator's look: `notify.sh reconcile`) ticks only the repositories whose inputs changed since their `view.json` (`drift.sh` event_tick). A repository is ticked when its `view.json` is missing or older than `HERDR_GRAPH_EVENT_TICK_AGE` seconds (two loop intervals, 120), when a file of its lane folder (also `live.json` or `busy.json` with new claims or verdicts), of the state folder or of the config folder is newer than its `view.json`, or when an agent of its open lanes is not in the state (status, seq) that its view shows. The other repositories keep their view; the engine loop ticks every repository with an open lane anyway. Before, each event ran a full tick of every repository: with 15 lanes over 4 repositories, about 10 s a pass in a trial. Now an unchanged pass takes about 1 s, and a pass with one changed agent about the tick of its one repository. The time log records each event tick as `event-tick:N` (N repositories ticked; `all` with `HERDR_GRAPH_EVENT_TICK_ALL=1`, the old path).

A repository is idle when it has no open lane and no queued lane. A pass over all repositories (the engine loop, `engine.sh tick` and `facts --refresh` with no `--repo`, `status.sh`, the event tick) ticks an idle repository in these cases (`scripts/src/tickskip.sh` `idle_due`):

- Something in it changed since its last full tick: a file of its lane folder that the tick itself does not write, a closed lane, or its git folder (a branch, a commit, a worktree).
- A tick request waits, or it has no `view.json` yet.
- Its last full tick is `HERDR_GRAPH_IDLE_TICK` seconds old (540; `0` ticks it on every pass). With the 60 s timer, late work there (the cleanup of a closed lane) waits 10 minutes at most.

A new, queued, restored or adopted lane makes the repository not idle, so the next pass ticks it. A command that names the repository (`--repo`, a lane write, `engine.sh close`) ticks it at once. A change in the state folder or the config folder (a session, a setting of all repositories) does not make an idle repository due: it follows at its next tick.

The lanes pass (`signal.sh`, coalesced as `lanes`) runs `notify.sh signal`, which waits the gap of the event chain (5 to 10 s). While a "stopped" event waits for its hold, the pass also sleeps the hold (31 s) and looks once more. `coalesce/lanes.jsonl` counts these waits as `wait_ms`, not `work_ms` (`src/coalesce.sh`: the holder's note `COALESCE_NEST`, `coalesce_sleep`). Before, they counted as work: 6 to 9 s a pass with the gap, 32 to 41 s with the hold, while the real work of a pass with 15 lanes over 4 repositories was about 0.7 s in a trial. The pass waits for no engine tick. `drift.sh` (the agents' screens and the event tick) took 20 to 92 s of the pass on a busy host, so `notify.sh signal` starts it as a background job, coalesced as `signal-drift` (its times: `coalesce/signal-drift.jsonl`). The pass reads `view.json` as it is. When the job ends, it runs `notify.sh signal --read`, a look that starts no job, and that look brings the events of what the job changed. A signal asks for the job with the file `coalesce/signal-drift.want`, so a signal that folds into a running pass also gets its job. The time log records the steps of each scan as `step:scan-drift` (about 0 in `notify.sh signal`), `step:scan-view`, `step:scan-panes`, `step:scan-feedback`, `step:scan-events`, `step:scan-remind` and `step:scan-refresh`, and those of `notify.sh signal` as `step:push` and `step:reload-push`.

A tick builds the `view.json` entries of the open lanes only. The entries of the closed lanes come from a cache in the lane folder: `view-closed.json`, `view-closed-slim.json` (the form for `view-panel.json`) and `view-closed.idx`. The tick builds the entry of a closed lane again in these cases:

- Its lane file or its cost file changed, or the lane closed.
- A script that builds the view changed: one of the files that `VIEW_CODE_FILES` in `scripts/src/view.sh` names. An update that changes none of them keeps the cache. `engine.sh` is not one of them. The rules by which the migrate step and the closed-lane step skip a cached lane are in `scripts/src/common.sh` (`MIGRATE_JQ`), so a change to them builds every closed lane again.
- The stats window moved to the next hour or day, and the lane has history in the old window or the new window. A history line of an epic change (`epic = ...`) does not count.

A lane-scoped tick (`--lane`) and a full tick both use the cache. The migrate step and the closed-lane step skip a cached lane too. In a lane folder with 247 closed lanes, a lane-scoped tick takes about 3 s on a local disk (before: about 11 s). Its view part takes about 2.5 s (before: about 10 s). A closed lane keeps the decisions and action items of its last build.

Beside `view.json` the tick writes one file per lane, `view.d/<file>.json`, with `view.d/index.json` and `view.seq` (`references/view-contract.md`, "view.d and view.seq"). It writes a lane file only when the entry changed, so a tick with no change writes none of them. The times of the last GitHub read are only in `view-repos.json`, so a read that changes no lane writes no lane entry. When the text of `view.json` or `view-panel.json` did not change, the tick moves only its modification time. The same `jq` that builds `view.json` gives the lines of the lane files. On a folder of 292 lanes the tick takes about 26 ms more (`tests/section-viewdcost.sh`). `HERDR_GRAPH_VIEW_D=0` turns the files off.

Every lock folder holds the pid of its owner and the identity of that process (`ident`: the boot id and start time from `/proc`, else `ps -o lstart=`). A live process that reuses the pid of a dead owner does not hold the lock. One rule removes a stale lock (`lock_reap`, `src/lockid.sh`), with one remover at a time. The maximum age of a live coalesce holder counts by its own run time (`ps -o etime=`), so a jump of the wall clock after a sleep does not take its lock.

The engine writes `view.json`. The readers (`status.sh`, the panel, `resume.sh`) read it. `engine.sh replaces` the scripts that an orchestrator kept outside the repository to land, bump, merge or loop over lanes. You need none of them.

Old plugin versions are sunset: update every client. Auto-update updates all four: Claude Code, Herdr, Codex and OpenCode. `engine.sh migrate` converts each old lane file one time.

## Tick timings

Each tick run appends one JSON line to `<lane folder>/ticktime.jsonl` (`scripts/src/ticktime.sh`). The line holds:

- `total_ms`, `wait_ms` (the wait for the tick lock), `scope` (`full` or `lane`), `lane` and `event`.
- `phases`: the ms of each step: `sweep` (the temporary-file sweep, the skip check and the read of the closed-lane cache), `migrate`, `resources`, `monitors`, `gh_cache`, `own_pr`, `build`, `lanes`, `closed`, `closed_keep`, `spaces`, `streams`, `land`, `rebuild`, `view`, `recorded` and `notify`.
- `lanes`: each open lane's step, with its ms and `skip` (the last run's lines printed again).
- `calls`: each external tool (`git`, `yq`, `jq`, `gh`, `herdr`, and the plugin's own scripts as `bash:<name>`), with its call count and ms. Empty unless call timing is on.
- `top`: the 15 heaviest pairs of a phase or lane and a tool. Empty unless call timing is on.

The file keeps its last 500 lines. `HERDR_GRAPH_TICKTIME` sets what is timed:

- `1` (the default): the phases and the lane steps. A clock read costs no process (`EPOCHREALTIME`), so this costs almost nothing.
- `calls`: also each external call. The tools become shell functions, so each call costs one more fork of the engine process and one appended line, about 6% of a tick. Use it to investigate, then turn it back.
- `0`: nothing.

Bash 3.2 has no `EPOCHREALTIME`: there the phases count whole seconds and the calls are never timed.

While the timer's loop runs, a lane write (`lane.sh`) and `engine.sh close` end before their tick: it runs detached. A plain `engine.sh tick` directly after them can find the tick lock held. It then prints no line, and the running tick does the work and sends each `DO` line as an event. `engine.sh tick --wait` waits for the lock and prints the lines.

The lane steps keep time for the steps after them (closed lanes, spaces, streams, land, the second build, `view.json` and the events). A run starts no more lane steps when the time it used plus the least time those steps took in the last 3 full runs (at most half the budget) reaches the tick budget (60 s), so the tick lock ends within the budget. The lanes left go to the next run (`WAIT <lane> tick budget of 60s spent`).

A tick also starts fewer processes per lane. `ready.sh` runs only for a lane with a node that can start (a waiting node whose needs are done or skipped, a node with an input, or a poster). `prune.sh` runs only for a lane that owns a live agent that is idle or done, and not again while its inputs (the lane file, its agents' live states, the session file) are what they were at its last run that pruned nothing (at most `HERDR_GRAPH_TICK_SKIP_MAX` seconds, 300). The watchdog of a lane step stops without `pgrep`. The call watch writes `calls/<agent>.json` only on a change, so the next tick can still skip unchanged lanes.

`engine.sh ticktime [--repo DIR] [--last N] [--json]` prints a summary of the last N runs (100): the total (p50, p90, max), each phase, each tool, the heaviest pairs and each lane. `graph: health` gives the last run (`tick_ms`, `tick_phases`, `tick_slowest`) to the `plugin-health` monitor, which charts it in the data pane.

## Phase goals

A phase is a node of a lane's graph. A goal is one sentence for one piece of work on that node. It says what is true when the work ends. `lane.sh` keeps the goals in the `.goals` list of the lane file. It adds goals and closes them. It never removes a goal. `scripts/src/goals.sh` has the rules.

- **Open.**
  - `lane.sh node ... --status running` opens the goal of the node, or keeps the open goal.
  - A new `--goal` text closes the old goal as `replaced`.
  - These options describe the goal: `--why follow-up|finding|user|rerun`, `--from PATH|URL` (the evidence that the goal answers) and `--brief PATH`.
  - Without `--goal`, the goal is a default: the gate command, the pull request, the human question or the brief of the pattern.
  - For an agent node, the default prints `NO GOAL <node>: pass --goal`.
  - A default never makes a call fail. A source that looks like a secret does not show.
- **Close.**
  - `done`, `failed` and `skipped` close the goal with the result, ref and exit code of that call.
  - `waiting` closes it as `stopped`.
  - A human node keeps its goal from the question until its result.
  - `retry` closes the open goals of the nodes that it resets, as `reset`. It gives the target the last evidence of the failed node.
  - `close` and `restore` close and reopen the goals.
- **Evidence.** Each goal keeps its own report (`--output`, one file for each goal) and its own gate log. When the goal closes, `lane.sh` stores the `cksum` of each file. Thus a later change shows.
- **Where it shows.**
  - `status.sh --json` gives each lane only a small `goal` summary. The history stays in the lane file.
  - `status.sh --text` prints a `goal:` line. `resume.sh` prints the open goals.
  - In the panel, an unfolded lane starts with `◎ <node>: <goal> (retry 1/3) · 12m`. This uses at most two rows, with `+N more` for the other open goals.
  - When no goal is open after a failure, a request for changes or a stop, a grey `◎ last <node>: <goal> · <result>` shows.
  - A folded lane shows its goal on one row, only while you select the lane.
- **History.** The goals tab of the panel's detail view (`panel/README.md`) shows the current and past goals of a lane. Without the panel, use `lane.sh show --lane <lane> --json | jq .goals`. This is the same for all three clients.
- **Old lanes** have no recorded goals. Recording starts at their next `lane.sh node` call.

The scripts, the lane file and the skill text are the same for Claude Code, Codex and OpenCode. No hook and no OpenCode plugin changes.

## When a node's tab closes

Every agent node and gate node runs in its own tab. The lane file records the tab (`lane.sh node --tab`). After each node record, and when the lane is done, the orchestrator runs `close-done.sh`. It decides from the graph of the lane:

- An agent tab closes when all of these are true:
  - Its node is `done` and passed.
  - No `retry` edge that has not passed can send work back to it. Thus an implementer stays until its gate and its reviewer pass.
  - No `human` node after it is still undecided. Thus a reviewer stays until `approve`, so that you can ask it about its draft.
- A gate tab closes when its result is recorded as passed. A failed gate stays visible until the retry runs.
- When the lane is done or closed, every agent tab and gate tab of the lane closes.

These tabs never close:

- a tab that is not recorded for a node;
- the tab of a running or blocked node;
- the tab of an agent that Herdr shows as working or blocked;
- the first tab of the lane's workspace;
- a tab outside that workspace.

The worktree stays until you agree to cleanup.

## Gates

A gate node's command runs in its own tab through `gate.sh --exec`. It is not typed bare into the shell.

- **It records itself.**
  - When the command ends, the tab's process records `pass` or `fail` with `lane.sh`. Thus nothing is lost when the orchestrator is interrupted or its background call ended.
  - `gate.sh --wait` blocks until the gate finishes. Exit 5 means its timeout came first: the gate still runs, so wait again.
  - `gate.sh --collect` records a run after it ended. It reads the heartbeat, else the `GATE <node> <run> EXIT=<n>` line in the tab.
- **Each run keeps its log**, `gates/<lane>/<node>.<run>.log`. Thus a new run does not overwrite the evidence of an earlier run. A start keeps the newest 20 logs of a node.
- **It shows that it is alive.**
  - A heartbeat, `<git common dir>/herdr-graph/gates/<lane>/<node>.json`, and the output log of the run hold the start time, the process id, the exit code and the counts.
  - The panel and `status.sh` show a running gate as `tests: running 12m 04s · 340 ok · 2 FAIL · last: <its last output line>`.
  - A gate goes under NEEDS YOU in these cases: its process is gone without an `EXIT` line; its output stopped for `HERDR_GRAPH_GATE_STALL` minutes (default 10); it finished without a record. `drift.sh` prints the command that fixes it.
- **Nothing interactive.**
  - The command runs with `PAGER=cat`, `GIT_PAGER=cat`, `MANPAGER=cat`, `GIT_TERMINAL_PROMPT=0` and stdin from `/dev/null`. Thus a `git grep` cannot stop in `less`.
  - It runs in `bash -c` in the tab's directory, not in your interactive shell.
- **It knows its lane.** The command sees `GRAPH_SCRIPTS` (the `scripts/` folder of this plugin), `GRAPH_LANE`, `GRAPH_REPO` and `GRAPH_NODE`. The `commits` gate of `atomic` uses them.
- **It reports what it changed.**
  - It runs `git status` before and after the command.
  - A gate that changes the checkout (for example a file mode of a fixture, or a generated file) says so in its result: `GATE CHECKOUT CHANGED tests: M path | restore: git -C DIR checkout -- path`. The lane record also holds it.
- **It names its failures.** It counts the lines that start with `FAIL` or `not ok` and keeps them in the heartbeat (`failed`). Thus you can compare a gate on a repository whose base already fails with the failures of the base.

## When a lane file is behind

A lane file changes only when the orchestrator records a node. Thus the picture does not trust the file alone.

- For every node recorded as `running`, `status.sh` (and the panel through it) looks at its agent in Herdr.
- An agent that is blocked, gone, finished, asking, failed or stopped gets an attention line (`!`).
- Only a question that needs you ([the five reasons](../references/needs-person.md)) or an open permission prompt moves its lane to NEEDS YOU. The orchestrator handles the rest. A question that it does not answer or acknowledge within the stuck limit (60 minutes while working, 45 while reviewing) moves the lane there too.
- **A refused action**: the check of the client refused an action, and the agent ended its turn with no result, step or question. The engine sends that agent one message: leave this action out, do the rest, and name it as not done. Nobody tries the action in another way. The lane shows the last refused action, its time and the count of this turn. It goes when the agent works again.
- **An open permission prompt** is only yours. Neither the engine nor the orchestrator answers it. Both items have `[focus]` only.

`src/result.sh` reads what a finished agent claims, in this order:

1. **Its own report** (`report.sh`, the last command of every role brief). It gives the node, its run, its result and its ref. It counts at once, also while the agent still works. Its tick records the node and wakes the orchestrator. The sources below stay as the fallback.
2. **The hooks of its client** (`hook.sh`, from the Claude Code and Codex hooks and the OpenCode plugin). They give:
   - the last line of the final message that is not empty, at turn end;
   - the exact question and options of a question dialog;
   - the tool of a permission request;
   - an action that the check of Claude Code refused (`PermissionDenied`). It is kept beside the claim, because the claim of the turn end replaces the old one. The hook prints nothing, so it never asks for a retry;
   - the client's own error.

   With a hook claim, the screen is not read. Background tasks or crons with no result mean "not finished". A new turn drops the old claim.

   **An answer in the agent's own tab.** When the user sends a message there, or answers the dialog there, the recorded questions of that agent are answered (`lane.sh tab-answer`), with the user's words and "answered in the agent's tab". An answer to a live ask is a note in the lane file. Rules:
   - Only the questions of that node that were asked before the message close. Plan approvals, data requests, failures and the engine's own questions stay.
   - A message that the orchestrator or the engine sent does not count. `brief.sh` and the engine mark the text they send. The `hook.sh send` hook marks a direct `herdr agent prompt` or `send-keys` of a graph agent; that mark holds 120 seconds. Notifications of the client do not count.
   - Text in the input box that is not sent does not count.
   - A client with no hooks (agy, for example): the question closes when the agent works again after it asked and nothing was sent to it. The text is not known then.
3. **Its result file**, `<output file>.result.json`: `{node, run, result, ref, final}`. Each start of a node has a run id (`lane.sh node` prints `RUN <id>`). A file of another run or another node is ignored.
4. **Its screen**, strictly. Only a line that *is* `NODE <node> RESULT: pass|fail|question <ref>` counts. Spaces or a known bullet may come before it. A question counts only while no newer prompt follows it. Quotes, examples, the template of the brief and text after two spaces do not count.

`NODE <node> STEP: <name> <pass|fail> <ref>` (or `"final": false`) is a step. A step never finishes a node.

Every claim shows its source (`# source: stop-hook`). A claim is never proof. The orchestrator rejects a claim that does not hold with `lane.sh reject`. After that, that ref is not reported again.

`drift.sh` prints each mismatch with the command that fixes it. It never writes a lane file.

Only the **own** merged pull request of a lane counts:

- the recorded one (`lane.sh set --key pr`, or the one of a pr node);
- with none recorded, the pull request of its branch. This counts only while no pull request on the branch is open, and only if the pull request is newer than the lane.

The panel says what is true: "checking cleanup", "waiting for cleanup confirmation" (only after the question is asked), "cleanup blocked: ...", or "merged but the lane is unfinished". You can hide a wrong entry for that one pull request (`lane.sh dismiss`).

## Waking the orchestrator

The orchestrator does not poll. It ends its turn, and an event wakes it.

```text
fast:   lane agents' hooks · Herdr plugin events · a gate that ends in its tab
slow:   a full sweep every 300 s (the waiter; the panel while it is open; Herdr startup)
            -> notify.sh reconcile: read the facts again, one event per real change
            -> delivery: the waiter (types nothing), else the push onto an empty input box
```

- **An event only means "look".** Hooks, Herdr events and the sweep call one function. Thus they agree. Only the lanes that the session owns count.
- **Once.**
  - The key of an event is: repository, lane, node, reason, run, record count and ref.
  - An agent that flaps does not send the event again. A state that clears and returns within 60 s is the same event.
  - When the orchestrator records the node, the event can fire again.
  - "Stopped" must hold for 30 s.
  - Changes within 5 s make one message.
  - A pass reads the open lanes only. After a pass, the next one waits as long as that pass took: at least 5 s (`HERDR_GRAPH_SIGNAL_GAP`), at most 10 s. The changes of the wait go into the next pass.
  - The passes, the waiter and the ticks of the timer run at low priority (nice 10).
- **The waiter** (`await.sh`).
  - It is armed after every turn of the orchestrator. In Claude Code a `Stop` hook with `asyncRewake` arms it. In OpenCode the OpenCode plugin arms it.
  - It makes a pass of its own only when there was no pass for 60 s.
  - It waits in the background and costs no tokens. When an event is pending, it exits 2. This wakes the idle chat.
  - There is one waiter per session. A newer one takes over.
  - It never touches what you type. It survives `/compact`.
  - It ends quietly after 23 h 50 min, because Claude kills a hook silently at its 24 h timeout. Then the push covers.
  - In Codex the hook returns at once. In OpenCode the plugin sends the message with `promptAsync`.
- **The push** (the Herdr plugin; the only wake for Codex).
  - It types the message with `herdr agent prompt` only when all of these are true: no waiter is alive; the pane **and** the name of the orchestrator still match; the orchestrator is idle or done; its input box is clearly empty. Dim placeholder text counts as empty.
  - On a draft, a dialog or an unknown screen, it sends you a notification instead.
  - It pushes at most one time per minute.
- **The message is short and safe**: `graph: lane/node reason, lane/- reason (reminder 1)`.
  - It holds the fixed prefix, the lane and node names and the reason codes. It never holds text of an agent.
  - The orchestrate skill, "When an event arrives", says what to do with it.
  - `hook.sh` knows the message of the watcher by this whole shape (`EVENT_MESSAGE_RE`, `src/common.sh`). Thus your own words that start with `graph:` stay yours.
- **Acknowledge**: `notify.sh ack --session S --lane L [--node N] [--reason R] [--note T]` marks an event as handled. Without `--reason`, it does not mark a question that only waits for you (`awaiting-user`).
  - Then no reminder, no second message and no "manual intervention" mark come until the facts of the lane change. A change is a new RESULT line, a new question, a new gate run or a status change.
  - A write to the lane (a note, `node --status running`) is no change.
  - `lane.sh answer` acknowledges the question that it answers.
  - Some evidence has no write time (a screen, the state in Herdr). An acknowledgement of it also ends when the agent is seen working again.
  - A result file or hook claim that is written again is new by its time.
  - Thus an agent that works and stops again between two looks, with the same screen line, is not reported again.
- **Finished waits for background work.**
  - An agent can claim `pass`, `fail` or `changes` while its screen shows background work. Then nothing says the claim: no event. `drift.sh`, `status.sh`, the panel and `resume.sh` agree. `drift.sh` is the one judge (`<lane folder>/busy.json`).
  - Single reads of an agent that did not change can differ. Thus after a busy read, the same agent turn stays busy until its screen reads clear for `HERDR_GRAPH_BUSY_HOLD` seconds (600). A new turn is judged at once.
  - A failed screen read holds for that time at most.
  - The first read that differs is kept in `<lane folder>/busy-miss-<agent>.txt`.
- **Stopped means nothing runs.** An idle agent whose status line shows background work is not stopped. These texts show background work:

  | Client | Text |
  | --- | --- |
  | Claude Code | "N shell(s) still running"; a shell, monitor or background task in the footer; "Waiting for N background agent" |
  | Codex | "N background terminal(s) running · /ps to view · /stop to close" ([`unified_exec_footer.rs`](https://github.com/openai/codex/blob/main/codex-rs/tui/src/bottom_pane/unified_exec_footer.rs)) |
  | OpenCode | none known, so none is detected |

  The Claude Code footer texts come from what its screen showed, not from its documentation.
- **An answered question is no question.** A `RESULT: question` line on a screen no longer counts when a newer prompt follows it. A prompt is a line that starts with `❯` or `›`, above the input box. Other prompt styles (OpenCode) are not recognised. There, `lane.sh answer` keeps it quiet.
- **A quiet gate is stalled only when idle.**
  - After `--gate-stall` minutes (`drift.sh`; default `HERDR_GRAPH_GATE_STALL`, 10) without output, the engine (`src/gatefile.sh`) measures the CPU time of the process tree of the gate for `HERDR_GRAPH_CPU_SAMPLE` seconds (1). `status.sh` shows the result.
  - At a tenth of a core or more, the gate still works. Its progress line says "using the CPU".
  - It reads `/proc`. Children that ended count, so many short compiler runs count.
  - Without `/proc` (macOS) it reads `ps`, which sees only live processes.
  - Work outside the tree (a build daemon, a container, a remote runner) does not count.
- **The sweep interval is 300 s** (`HERDR_GRAPH_SWEEP`).
  - Events carry everything that has an event. The sweep covers only what has none: pull request merges, stalled or lost gates, events lost while the plugin was off or Herdr restarted, and what auto-merge can merge.
  - 300 s keeps `gh` calls low. A missed change waits five minutes at most.
  - Reminder times are checked against stored timestamps, not by the sweep.
- **Reminders.**
  - A reminder comes after 5 minutes and after 15 minutes unhandled. It goes to the orchestrator and shows as a Herdr notification.
  - With the second reminder, at 15 minutes, an event that waits for the user marks the lane **‼ needs manual intervention** under NEEDS YOU. An event of the orchestrator adds an **‼ orchestrator:** line to the lane in its own section, out of the NEEDS YOU count.
  - A `gate-*` or `recorded-*` event never escalates. It closes by itself (`auto-acked: superseded by <what>`) when the lane state supersedes it, or once it was delivered and the next tick left no DO line for its node.
  - A question that waits for you reminds only you. With AFK on there is none.
  - Herdr can show no notification. Its config key `ui.toast.delivery` decides. Then `herdr notification show` answers `shown: false`, and `notify.sh list` says so.
- **Questions** that need you go to you at once, in a dialog, one decision per question. The orchestrator decides every other one and records it, with AFK on and off.
  - A lane keeps every open question.
  - An answer never sends a node with a live agent back to `waiting`.
  - The `Stop` hook (or the OpenCode plugin) refuses one time to end a turn that leaves such a question unasked.

**The lane hooks only observe.**

- The plugin's hooks load in every chat where the plugin is enabled.
- In a pane that is not a lane agent's pane and not the orchestrator's pane, they exit after one file test.
- In a lane pane they print nothing, decide nothing and always exit 0.
- No hook of the graph guards or blocks a command of a lane agent. In the orchestrator's chat, one hook stops a foreground wait (below) and a pane that the chat makes by hand for a step of the user ([Prepared terminals](../references/prepared-terminals.md)). The guard of the [data rules](../references/data-rules.md) is separate and runs in every session.

Both parts must be installed and current:

- the client's plugin: the hooks or the OpenCode plugin, and the waiter;
- the Herdr plugin: events, push and panel. You install and update it separately.

Codex asks you to review and trust plugin hooks. Until you trust them, only the sweep, result files and screens report for Codex agents.

## Chat rules and the wait hook

The chat of the orchestrator must answer you at once. [`references/chat-rules.md`](../references/chat-rules.md) holds its rules: answer the user first, no foreground wait, do not poll, register each server that it starts for you, never tell the user to run a command. The first line is their number (`RULES 5`). Raise the number with each change of the text.

**Each orchestrator session gets a version one time.** The session file records the number and the time. The rules come:

- with `start.sh`, at each session start and after a compaction, because the chat is then new;
- with the resume block, when `resume.sh` runs in the chat;
- in the wake after a plugin update, when the chat has an older number;
- with the next message, when the chat has an older number or none. A session that already runs gets them so, with no reload;
- with the first stopped wait, when the chat has no rules yet.

**The hook** (`hook.sh send`) stops a shell command of this chat that waits 5 s or more in the foreground. `src/waits.awk` reads the command as a shell does and adds up its waits:

| Counted | Not counted |
| --- | --- |
| `sleep`, with a unit, in a chain, a subshell, `$(...)`, `bash -c`, `eval`, `ssh HOST CMD` | Quoted text, a here-document, a comment, a file name, a commit message, a search |
| A loop: its count times its body. A count that is not known has no end | `CMD &`, until a `wait` in the same command |
| `wait.sh`, `await.sh`, `await-env.sh`, `pr-ci.sh --wait`, `gate.sh` without `--detach`, `listen.sh`, `events.sh watch`, `herdr agent wait`, `herdr agent prompt --wait` without `--until working` | A file that has a sleep in it: no file is opened |
| `gh run watch`, `--watch`, `npm run watch`, `tail -f`, `watch`, `journalctl -f`, `docker logs -f`, `kubectl wait`, `kubectl get -w`, `aws ... wait`, also with options before the subcommand | A command in the background of the client, a subagent, a call that the client stops before 5 s, `bash -n FILE` |

- It only denies, with the reason and the right way in two lines. It never answers "allow" and never changes a command. Thus the client's permission prompts and the data rules guard decide as before.
- It acts only in the pane of the orchestrator. A lane agent, a gate, the engine and each other session keep their behaviour.
- A harmless command starts no process: the hook first looks for the words of `src/wait-words`, with builtins only.
- A wait that `src/waits.awk` learns also needs a word in `src/wait-words`, else the hook never reads the command. A test compares the two.
- It is no complete wall. It does not see a wait in another language (`python -c`), an alias, a command name that the shell builds, or a command that runs in a container (`docker exec`, `kubectl exec`).

**The proof.** `status.sh --text` and the resume block show one line, for example `chat rules 5: in use, 0 waits stopped`. After 3 stopped waits in 10 minutes, the rules come again with the denial, one time. After 3 more in 10 minutes, one item comes under NEEDS YOU: reload the plugins or start a new chat. A new or compacted chat starts at 0.

**An update while a session runs.** The client keeps the hook files that it loaded. Those files give each call to the installed copy when the engine loop runs another version, so a later rule needs no reload. A copy from before this feature does not do that: it misses a command that names no `herdr`, such as a plain `sleep 45`, until `/reload-plugins` (Claude Code), a new chat (Codex) or a new start (OpenCode). Its rules still come with the next message.

The setting `wait-guard` turns the hook off (`/herdr-graph-engineering:settings wait-guard off`). It is on by default.

**The same hook refuses a server that the graph panel does not show.** It acts in the pane of the orchestrator and of each lane agent, also for a subagent and for a command in the background. agy has no such hook: there only the texts of the roles say it.

- Refused: `next dev`, `next start`, `vite`, `vite preview`, `npm run dev` (also `pnpm`, `yarn`, `bun`), `python3 -m http.server`, `uvicorn`, `flask run`, `manage.py runserver`, `rails server`, `nuxt dev`, `astro dev`, `ng serve`, `http-server`, `live-server`, `serve`. Also in a chain, with `bash -c`, `npx` or `nohup`.
- The refusal names the whole command to run in its place: `servers.sh run ... -- <command>`.
- Free: a command behind `servers.sh run` or `trial.sh`, a call that also has `servers.sh add --pid`, a build, a test runner, quoted text.
- Not seen: a server that a script or another `npm` script starts. `report.sh` still adds one that a report names.
- `src/waits.awk` (`servers=1`) reads the command. A server that it learns also needs a word in `src/server-words`.
- `HERDR_GRAPH_SERVER_GUARD=off` in the environment of the client turns it off.

**The same hook stops a second way to a pane for a step of the user.** It has no setting. It denies, in the pane of the orchestrator only:

- `herdr pane split` below the chat's own pane;
- a split at the right of it with `herdr pane run` or `send-text` in the same call;
- `herdr pane run` or `send-text` to a shell at its prompt in the tab of the chat.

It names `terminal.sh add` and `setup.sh open`. A pane for another agent, the tabs of the lanes, the side panes and the graph panel go on. A script that the call names is not opened. There `session.sh add --list needs --pane` is the wall: it refuses the item.

## Watching events from outside

Any tool can follow the events of graph engineering with `events.sh`. It reads the event log. It starts no process that stays. The engine does not know who watches.

- **The event log.**
  - Every change of the events of a session is one JSON line in `${XDG_STATE_HOME:-~/.local/state}/herdr-graph/events.jsonl`: `{at, time, session, kind, repo, lane, node, reason, run, ref, reminders, manual}`.
  - The kinds are `opened`, `delivered`, `reminder`, `acked` and `closed`. The reasons are the codes of "Waking the orchestrator".
  - `notify.sh` writes the log under the state lock of the session, one append per change.
  - A line holds names, reason codes, the run and the ref. It never holds an acknowledgement note or text of an agent.
  - Past 1 MB (`HERDR_GRAPH_EVENT_LOG_MAX`), the log moves to `events.jsonl.1` and starts again.
- **Filters** are the same for every command: `--session`, `--repo`, `--lane`, `--node` (`-` means the events of the lane itself), `--reason`, `--kind`. Each filter takes a comma list and matches any item of it. All filters apply together.
- **`events.sh log [filters] [--last N] [--json]`** prints the logged events that match, the oldest first. Exit 1 means none matches.
- **`events.sh watch [filters] [--from-start] [--count N] [--timeout S] [--json]`** prints each new event that matches, until Ctrl-C.
  - `--count N` stops after N events.
  - `--timeout S` stops after S seconds, with exit 1 when fewer events matched.
  - It reads the log every second (`HERDR_GRAPH_WATCH_POLL`).
  - Example: `events.sh watch --reason question,blocked` shows each lane that needs someone.
  - Example: `events.sh watch --lane L --kind opened --reason finished-pass --count 1 --timeout 3600` waits in a script until one lane finishes.
- **`events.sh hook add --name NAME --command CMD [filters] [--timeout S]`** runs `CMD` for each new event that matches.
  - `hook-run.sh` runs it detached (`nohup`, in the background), in its own process group, with `bash -c`.
  - The command gets the JSON line of the event on stdin and in `HERDR_GRAPH_EVENT_JSON`. It gets the fields in `HERDR_GRAPH_EVENT_KIND`, `_SESSION`, `_REPO`, `_LANE`, `_NODE`, `_REASON`, `_RUN` and `_REF`.
  - Its output goes nowhere.
  - After `S` seconds (30), the group gets TERM. KILL follows 2 s later.
  - A hook that fails or hangs never holds the engine, a tick or the panel. Nothing waits for it.
  - Each failure (an exit code that is not 0, or the timeout) is one line in `herdr-graph/hooks.log`. `events.sh hook log` shows it. The last 500 lines are kept.
  - `hook list` and `hook remove --name NAME` manage the hooks (`herdr-graph/hooks/NAME.json`). A second hook with the same name replaces the first.
  - A command that looks like a token, key or password is refused.
  - Example: `events.sh hook add --name desk --reason question --command 'notify-send "lane $HERDR_GRAPH_EVENT_LANE asks"'`.
- **Clients**: this is the same for Claude Code, Codex and OpenCode. `notify.sh` writes the log, whichever client runs the orchestrator. `events.sh` is plain bash and `jq`.
