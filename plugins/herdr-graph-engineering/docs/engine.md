# The engine

Purpose: how the engine moves lanes, records phase goals, runs gates, reads agent results and wakes the orchestrator.

Back to the [quick start](../README.md). All reference pages: [index](README.md).

## The engine

`scripts/engine.sh` moves every lane: one stored state per lane (queued, planning, working, reviewing, landable, merged, done, closed; a queued lane starts when its start condition holds, see [Queued lanes](lane-types.md#queued-lanes)), one writer, one tick that reads the facts (the lane's own pull request, Herdr, the gates), applies the moves they prove, starts ready agents and gates, prunes the finished agents a lane no longer needs (`prune.sh`, setting `prune`, on by default; `reopen.sh` brings one back), lands what auto-merge may merge, settles merged lanes and closes them when auto-close is on (and, with close-on-merge, on by default, a merged lane with no work planned after the merge: its unmet done criteria are superseded by the merge, never met; `references/closing.md`), and prints one line per lane that names who acts. It runs after every event and on a one-minute timer (`engine.sh loop`, started by Herdr and by every client's session start). After a self-update that changed a plugin, the timer hands over to the newest installed copy within 5 s, so it never keeps running old code. The readers (`status.sh`, the panel, `resume.sh`) read the `view.json` it writes. `engine.sh replaces` the scripts an orchestrator kept outside the repository to land, bump, merge or loop over lanes: none is needed.

Old plugin versions are sunset: update every client (auto-update does all four: Claude Code, Herdr, Codex and OpenCode); `engine.sh migrate` converts each old lane file once.

## Phase goals

A phase is a node of a lane's graph. A goal is one sentence for one piece of work on that node: what is true when the work ends. `lane.sh` keeps the goals in the lane file's `.goals` list. It adds and closes them, and never removes one (`scripts/src/goals.sh` has the rules).

- **Open.** `lane.sh node ... --status running` opens the node's goal, or keeps the open one. A new `--goal` text closes the old one as `replaced`. `--why follow-up|finding|user|rerun`, `--from PATH|URL` (the evidence it answers) and `--brief PATH` describe it. Without `--goal`, the goal is a default: the gate command, the pull request, the human question or the pattern's brief. An agent's default prints `NO GOAL <node>: pass --goal`. A default never fails a call, and a source that looks like a secret is not shown.
- **Close.** `done`, `failed` and `skipped` close it with that call's result, ref and exit code. `waiting` closes it as `stopped`. A human node keeps its goal from the question until its result. `retry` closes the open goals of the nodes it resets as `reset`, and gives the target the failed node's last evidence. `close` and `restore` close and reopen them.
- **Evidence.** Each goal keeps its own report (`--output`, one file for each goal) and gate log. When it closes, `lane.sh` stores the `cksum` of each file, so a later change shows.
- **Where it shows.** `status.sh --json` gives each lane only a small `goal` summary; the history stays in the lane file. `status.sh --text` prints a `goal:` line and `resume.sh` the open goals. In the panel, an unfolded lane starts with `◎ <node>: <goal> (retry 1/3) · 12m`, at most two rows, with `+N more` for other open goals. With none open after a failure, a request for changes or a stop, a grey `◎ last <node>: <goal> · <result>` shows. A folded lane shows its goal, on one row, only while it is selected.
- **History.** The goals tab of the panel's detail (`panel/README.md`) shows the current and past goals of a lane. Without the panel (the same for all three clients), read it with `lane.sh show --lane <lane> --json | jq .goals`.
- **Old lanes** have no recorded goals; recording starts at their next `lane.sh node` call.

The scripts, the lane file and the skill text are the same for Claude Code, Codex and OpenCode; no hook or OpenCode plugin changes.

## When a node's tab closes

Every agent and gate node runs in its own tab, recorded in the lane file (`lane.sh node --tab`). After each node record and at lane done the orchestrator runs `close-done.sh`, which decides from the lane's graph:

- an agent tab closes once its node is `done` and passed, no `retry` edge that has not passed can still send work back to it (an implementer stays until its gate and reviewer pass), and no `human` node after it is still undecided (a reviewer stays until `approve`, so it can be asked about its draft);
- a gate tab closes once its result is recorded as passed; a failed gate stays visible until the retry runs;
- at lane done or close, every agent and gate tab of the lane closes.

Never closed: a tab not recorded for a node, a running or blocked node, an agent Herdr shows working or blocked, the first tab of the lane's workspace, a tab outside it. The worktree stays until you agree to cleanup.

## Gates

A gate node's command runs in its own tab through `gate.sh --exec`, not typed bare into the shell:

- **It records itself.** The tab's process records `pass` or `fail` with `lane.sh` when the command ends, so an orchestrator that is interrupted, or whose background call ended, loses nothing. `gate.sh --wait` blocks until it finishes (exit 5 on its timeout: still running, wait again); `gate.sh --collect` records a run after the fact, from its heartbeat or else the `GATE <node> <run> EXIT=<n>` line in the tab.
- **Each run keeps its log**, `gates/<lane>/<node>.<run>.log`, so the evidence of an earlier run is not overwritten. A start keeps the newest 20 logs of a node.
- **It shows that it is alive.** A heartbeat, `<git common dir>/herdr-graph/gates/<lane>/<node>.json`, and the output log of the run hold the start time, the process id, the exit code and the counts. The panel and `status.sh` show a running gate as `tests: running 12m 04s · 340 ok · 2 FAIL · last: <its last output line>`. A gate whose process is gone without an `EXIT` line, whose output stopped for `HERDR_GRAPH_GATE_STALL` minutes (default 10), or that finished without a record goes under NEEDS YOU, and `drift.sh` prints the command that fixes it.
- **Nothing interactive.** The command runs with `PAGER=cat`, `GIT_PAGER=cat`, `MANPAGER=cat`, `GIT_TERMINAL_PROMPT=0` and stdin from `/dev/null`, so a `git grep` cannot stop in `less`. It runs in `bash -c` in the tab's directory, not in your interactive shell.
- **It knows its lane.** The command sees `GRAPH_SCRIPTS` (this plugin's `scripts/`), `GRAPH_LANE`, `GRAPH_REPO` and `GRAPH_NODE`; `atomic`'s `commits` gate uses them.
- **It reports what it changed.** `git status` before and after: a gate that changes the checkout (a fixture's file mode, a generated file) says so in its result (`GATE CHECKOUT CHANGED tests: M path | restore: git -C DIR checkout -- path`) and in the lane record, and `cleanup.sh` names it when a dirty checkout blocks a cleanup.
- **It names its failures.** Lines starting `FAIL` or `not ok` are counted and kept in the heartbeat (`failed`), so a gate on a repository whose base already fails can be compared with the base's failures.

## When a lane file is behind

A lane file changes only when the orchestrator records a node. So the picture does not trust the file alone. For every node recorded `running`, `status.sh` (and the panel through it) looks at its agent in Herdr: blocked, gone, finished, asking, failed or stopped all get an attention line (`!`). Only a question or a blocked agent moves its lane to NEEDS YOU: the rest is the orchestrator's to handle.

What a finished agent claims is read in this order (`src/result.sh`):

1. **Its own report** (`report.sh`, the last command of every role brief): the node, its run, its result and ref. It counts at once, also while the agent still works, and its tick records the node and wakes the orchestrator. The ways below stay the fallback.
2. **Its client's hooks** (`hook.sh`, from the Claude Code and Codex hooks and the OpenCode plugin): the last non-empty line of the final message at turn end; the exact question and options of a question dialog; the tool of a permission request; the client's own error. With a hook claim the screen is not read. Background tasks or crons with no result mean "not finished". A new turn drops the old claim.
3. **Its result file**, `<output file>.result.json`: `{node, run, result, ref, final}`. Each start of a node has a run id (`lane.sh node` prints `RUN <id>`); a file of another run or node is ignored.
4. **Its screen**, strictly: only a line that *is* `NODE <node> RESULT: pass|fail|question <ref>` (after spaces or a known bullet) counts (a question only while no newer prompt follows it). Quotes, examples, the brief's template and text after two spaces do not.

`NODE <node> STEP: <name> <pass|fail> <ref>` (or `"final": false`) is a step: it never finishes a node. Every claim shows its source (`# source: stop-hook`); a claim is never proof, and one that does not hold is rejected with `lane.sh reject`, after which that ref is not reported again.

`drift.sh` prints each mismatch with the command that fixes it. It never writes a lane file.

Only a lane's **own** merged pull request counts: the recorded one (`lane.sh set --key pr`, or a pr node's). With none recorded, its branch's, only while no pull request on the branch is open and only if the pull request is newer than the lane. The panel says what is true: "checking cleanup", "waiting for cleanup confirmation" (only once the question is asked), "cleanup blocked: ...", or "merged but the lane is unfinished". A wrong entry can be hidden for that pull request alone (`lane.sh dismiss`).

## Waking the orchestrator

The orchestrator does not poll. It ends its turn and is woken.

```text
fast:   lane agents' hooks · Herdr plugin events · a gate that ends in its tab
slow:   a full sweep every 300 s (the waiter; the panel while it is open; Herdr startup)
            -> notify.sh reconcile: read the facts again, one event per real change
            -> delivery: the waiter (types nothing), else the push onto an empty input box
```

- **An event only means "look".** Hooks, Herdr events and the sweep call one function, so they agree. Only lanes the session owns count.
- **Once.** The key is repository, lane, node, reason, run, record count and ref. A flapping agent does not resend: a state that clears and returns within 60 s is the same event. Recording the node arms it again. "Stopped" must hold for 30 s. Changes within 5 s make one message.
- **The waiter** (`await.sh`) is armed after every turn of the orchestrator, by a Claude Code `Stop` hook with `asyncRewake` or by the OpenCode plugin: it waits in the background, costs no tokens, and when an event is pending it exits 2, which wakes the idle chat. One per session: a newer one takes over. It never touches what you are typing. It survives `/compact`. It ends quietly after 23 h 50 min (Claude kills a hook silently at its 24 h timeout); the push then covers. In Codex the hook returns at once. In OpenCode the plugin sends the message with `promptAsync`.
- **The push** (the Herdr plugin; the only wake for Codex) types the message with `herdr agent prompt` only when no waiter is alive, the orchestrator's pane **and** name still match, it is idle or done, and its input box is recognisably empty (dim placeholder text counts as empty). On a draft, a dialog or an unknown screen it sends you a notification instead. At most one push a minute.
- **The message is short and safe**: `graph: lane/node reason, lane/- reason (reminder 1)`. It carries the fixed prefix, lane and node names and reason codes, never any text of an agent. What to do with it is in the orchestrate skill, "When an event arrives". `hook.sh` knows the watcher's message by this whole shape (`EVENT_MESSAGE_RE`, `src/common.sh`), so your own words starting with `graph:` stay yours.
- **Acknowledge**: `notify.sh ack --session S --lane L [--node N] [--reason R] [--note T]` marks an event handled: no reminder, no second message and no "manual intervention" mark until the lane's facts change (a new RESULT line, a new question, a new gate run, a status change). Writing the lane (a note, `node --status running`) is no change. `lane.sh answer` acknowledges the question it answers. An acknowledgement of evidence that carries no write time (a screen, Herdr's state) also ends when the agent is seen working again; a result file or hook claim written again is new by its time. So an agent that works and stops again between two looks, with the very same screen line, is not reported again.
- **Finished waits for background work**: a `pass`, `fail` or `changes` claim of an agent whose screen shows background work is not said anywhere (no event; `drift.sh`, `status.sh`, the panel and `resume.sh` agree: `drift.sh` is the one judge, `<lane folder>/busy.json`). Single reads of an unchanged agent can differ, so after a busy read the same agent turn stays busy until its screen read clear for `HERDR_GRAPH_BUSY_HOLD` seconds (600); a new turn is judged at once. A failed screen read holds for that long at most. The first read that differs is kept in `<lane folder>/busy-miss-<agent>.txt`.
- **Stopped means nothing runs**: an idle agent whose status line shows background work is not stopped. Claude Code: "N shell(s) still running", a shell, monitor or background task in the footer, "Waiting for N background agent". Codex: "N background terminal(s) running · /ps to view · /stop to close" ([`unified_exec_footer.rs`](https://github.com/openai/codex/blob/main/codex-rs/tui/src/bottom_pane/unified_exec_footer.rs)). The Claude Code footer texts are from what its screen showed, not from its documentation. For OpenCode no status text for background work is known, so none is detected.
- **An answered question is no question**: a screen's `RESULT: question` line followed by a newer prompt (a line starting `❯` or `›`, above the input box) counts no more. Other prompt styles (OpenCode) are not recognised; there `lane.sh answer` keeps it quiet.
- **A quiet gate is stalled only when idle.** Past `--gate-stall` minutes without output, `status.sh` measures the CPU time of the gate's process tree for `HERDR_GRAPH_CPU_SAMPLE` seconds (1). At a tenth of a core or more it is still working, and its progress line says "using the CPU". It reads `/proc` (ended children count, so many short compiler runs do); without it (macOS) `ps`, which sees only live processes. Work outside the tree (a build daemon, a container, a remote runner) does not count.
- **The sweep interval is 300 s** (`HERDR_GRAPH_SWEEP`). Events carry everything that has an event; the sweep only covers what has none: pull request merges, stalled or lost gates, events lost while the plugin was off or Herdr restarted, and what auto-merge can merge. 300 s keeps `gh` calls low and bounds a missed change to five minutes. Reminder times are checked against stored timestamps, not by the sweep.
- **Reminders**: after 5 and 15 minutes unhandled, to the orchestrator and as a Herdr notification; with the second one, at 15 minutes, the lane is marked **‼ needs manual intervention** in the panel. A question waiting for you reminds only you. Herdr shows no notification with its default config (`shown: false`); `notify.sh list` says so.
- **Questions** are put to you at once, in a dialog, one decision per question. A lane keeps every open question. Answering one never sends a node with a live agent back to `waiting`. The `Stop` hook (or the OpenCode plugin) refuses (once) to end a turn that leaves a question unasked.

**The lane hooks only observe.** The plugin's hooks load in every chat where the plugin is enabled. In a pane that is neither a lane agent's nor the orchestrator's they exit after one file test. In a lane pane they print nothing, decide nothing and always exit 0. No hook guards or blocks a command.

Both parts must be installed and current: the client's plugin (hooks or OpenCode plugin, waiter) and the Herdr plugin (events, push, panel), which is installed and updated separately. Codex asks you to review and trust plugin hooks; until then only the sweep, result files and screens report for Codex agents.

## Watching events from outside

Any tool can follow the events of graph engineering with `events.sh`. It reads the event log; it starts no process that stays, and the engine does not know who watches.

- **The event log**: every change of a session's events is one JSON line in `${XDG_STATE_HOME:-~/.local/state}/herdr-graph/events.jsonl`: `{at, time, session, kind, repo, lane, node, reason, run, ref, reminders, manual}`. The kinds are `opened`, `delivered`, `reminder`, `acked` and `closed`; the reasons are the codes of "Waking the orchestrator". `notify.sh` writes it under the session's state lock, one append per change. A line holds names, reason codes, the run and the ref, never an acknowledgement note or any text of an agent. Past 1 MB (`HERDR_GRAPH_EVENT_LOG_MAX`) the log moves to `events.jsonl.1` and starts again.
- **Filters**, the same for every command, each a comma list (any of them), all together: `--session`, `--repo`, `--lane`, `--node` (`-`: a lane's own events), `--reason`, `--kind`.
- **`events.sh log [filters] [--last N] [--json]`** prints the logged events that match, the oldest first. Exit 1: none matches.
- **`events.sh watch [filters] [--from-start] [--count N] [--timeout S] [--json]`** prints each new event that matches, until Ctrl-C. `--count N` stops after N; `--timeout S` stops after S seconds, with exit 1 when fewer matched. It reads the log every second (`HERDR_GRAPH_WATCH_POLL`). Example: `events.sh watch --reason question,blocked` shows each lane that needs someone; `events.sh watch --lane L --kind opened --reason finished-pass --count 1 --timeout 3600` waits in a script for one lane to finish.
- **`events.sh hook add --name NAME --command CMD [filters] [--timeout S]`** runs `CMD` for each new event that matches. `hook-run.sh` runs it detached (`nohup`, in the background), in its own process group, with `bash -c`. It gets the event's JSON line on stdin and in `HERDR_GRAPH_EVENT_JSON`, and its fields in `HERDR_GRAPH_EVENT_KIND`, `_SESSION`, `_REPO`, `_LANE`, `_NODE`, `_REASON`, `_RUN` and `_REF`. Its output goes nowhere. After `S` seconds (30) the group gets TERM, and KILL 2 s later. A hook that fails or hangs never holds the engine, a tick or the panel: nothing waits for it. Each failure (an exit code other than 0, or the timeout) is one line in `herdr-graph/hooks.log` (`events.sh hook log`, the last 500 kept). `hook list` and `hook remove --name NAME` manage the hooks (`herdr-graph/hooks/NAME.json`). The same name again replaces a hook. A command that looks like a token, key or password is refused. Example: `events.sh hook add --name desk --reason question --command 'notify-send "lane $HERDR_GRAPH_EVENT_LANE asks"'`.
- **Clients**: the same for Claude Code, Codex and OpenCode. The log is written by `notify.sh`, whichever client runs the orchestrator; `events.sh` is plain bash and `jq`.
