# Scripts

Purpose: every script in `scripts/`, with its arguments; how to run the tests and measure the lanes.

Back to the [quick start](../README.md). All reference pages: [index](README.md).

## Scripts

```text
lane.sh new|show|list|node|step|reject|retry|ask|asked|answer|withdraw|offer|dismiss|note|done-extra|set|close|clear|restore   the only writer of lane files
epic.sh make|set|rename|merge|order|park|open|close|undo|restore|show|find|count|week   the only writer of epics and initiatives (README.md, "Epics"); lane.sh and engine.sh also take --task for --lane
herdr-lists.sh config|status|write|startup|event|agents  Herdr's agents list (herdr-lists.md): config prints the text for the user's Herdr configuration; status the state of the display settings; agents prints each agent as JSON; the others write the list
spaces-default.sh [--replace]                            takes the epic rows of an older release out of Herdr's spaces list (herdr-lists.md, "The spaces list")
agents-sidebar-layout.sh show|status|apply LAYOUT        the rows of Herdr's agents list (herdr-lists.md, "Choose the rows of the agents list"): previews and the current layout; it writes Herdr's configuration, as only spaces-default.sh does too
terminal.sh side --lane L --title T --cwd D --cmd C     a side pane: a long program that a person watches, beside the agent of its lane (references/orchestrator-needs.md, "Where a task runs")
terminal.sh add|set|restage|wait|result|close|list      the only writer of the prepared terminals: one step that only the user can do, in a pane below the chat (README.md, "Prepared terminals")
servers.sh add|run|end|cleanup|link add|link del|item add|item set|item del|item tick|item untick|del|list|apply|check|allow   the only writer of the servers you can test (README.md, "Servers"); check finds their state and removes the ended ones; run starts a program, and its entry leaves with it; cleanup stops and removes the local servers of a lane (dispose.sh, engine.sh close); report.sh adds the local ones that a report names (lane-report)
setup.sh check|trial|open|result|list|close|plain       a guided set-up: steps and values that only the user can give, in a screen below the chat (../references/guided-setup.md); run, open-url and sweep are for the plugin itself
session.sh set|add|del|show|find|stamp|chat-rules|afk|automerge|autoupdate  the only writer of the orchestrator's session file (decide.sh writes its decisions)
start.sh [--scratch DIR]                                the orchestrator's first command: its session file, then preflight.sh
preflight.sh [--session S]                              the tools the installed plugins need (socat for ui-design): install without a prompt, else one NEEDS YOU item
notify.sh reconcile|take|push|signal|tick|sweep|list|gate|promptwhat wakes the orchestrator, once, and the push fallback
events.sh log|watch|hook add|list|remove|log [filters]   follow the events from outside: print, watch, or run a command for each match
await.sh [--session S] [--hook [--client claude|opencode]]
                                                        the waiter: ends with the next event, which wakes the chat
hook.sh stop|prompt|ask|ask-done|permission|denied|stop-failure|tool|send    the client hooks (and the OpenCode plugin's calls): observe lane agents, guard unasked questions, stop a foreground wait of the orchestrator's chat
signal.sh herdr                                         the Herdr plugin's event hook
adopt.sh --agent A --idea T --access read|write         watch an agent started outside the graph
decide.sh add|list|digest|seen                          decisions made without you, and the list you see
merge.sh check|run --lane L | sweep                     the only way the orchestrator merges (auto-merge on)
bump-at-merge.sh [--repo CHECKOUT] [--base REF] [--plugin NAME] [--exclude REF]   set plugin versions from the base, right before a merge (--plugin: that one only; --exclude: leave the commits REF has out of the step)
commit-check.sh [--lane L --repo R] [--commit SHA]      atomic: the quick command passes at each commit alone (no --commit: the commits gate)
findings-check.sh --commit SHA --open IDS | --lane L --repo R --require IDS   atomic: one review finding, one commit
monitor.sh check|sweep|until|targets|probe|guard|allow|mask|finding raise|route|ack|clear|tell|inbox|status|report-now|findings|stop|restart|close --monitor M   a monitor lane: its facts per target (never the tick lock), read-only probes (the guard checks each), lanes with symptoms outside the watch, its until (--set), watched set, findings as events the orchestrator routes, tell and ack, its status file, a report now, the open findings count, STOP (MONITORING -> DONE), restart (DONE -> MONITORING), CLOSE (--yes)
ingest.sh new|set|fetch|tick|start|skip|stop|close|status|items|list|slug-check --lane L   an ingest lane (references/ingest.md): its buffer of items from one source, the idle pick that proposes or queues a lane for the next item, the user's start, skip, stop (MONITORING -> DONE) and close (--yes)
data-rules.sh status|profiles [--detect]|check|hash --read  this computer's data rules (references/data-rules.md): the state (missing, unconfirmed, none, protected), the agent profiles found, may a profile handle phi, pii or baa, the mark of a source or vendor, a declaration; read only
fetch.sh start|handoff|deliver|tick --lane L [--id ID]  a data request's fetch agent (references/data-rules.md, "Data requests"): starts it on the allowed profile, hands the anonymized inbox file to the requesting agent, disposes of it
self-update.sh run|merged --pr URL|report               update the installed plugins from their marketplace repository (auto-update)
resume.sh [--fetch] [--out FILE]                        everything the orchestrator needs after a compaction, one block
autocompact.sh [print|check|on|off|status] [--pct N] [--write]          compact the orchestrator at 40% of its context: how, per client; is it on
agy-permissions.sh status|check|on|off|print            an orchestrator in agy: the allow rules for its routine commands (docs/agy.md)
ready.sh --lane L                                       which nodes can start now
kind.sh register NAME --schema claude|codex|opencode [--command C] | unregister NAME | commands   your own agent commands (claude-unsloth) as kinds of this computer
kind.sh --role R [--not K] [--without K] [--lane L] [--scenario S] --list|--kind K|--remember K   the installed kinds preferred-agents allows (recommended first), the chosen one's arguments, standing choices
gate.sh --lane L --node N --pane P [--detach]           run a gate in a visible tab; the tab records its own result
gate.sh --wait | --collect --lane L --node N            block until a gate finishes; record a finished one after the fact
brief.sh send --agent A [--pane P] --file F [--steer]    send a brief or follow-up as the file's raw text, submitted once (never as a path to read)
close-done.sh --lane L [--dry-run]                      close the tabs of finished agent and gate nodes (CLOSE/KEEP per node)
restore.sh --lane L                                    a closed lane back: record, worktree from the kept branch, agent from its session id
dispose.sh --lane L [--yes]                            dispose of a finished lane's agents (your yes, or auto-done): the lane shows DONE
prune.sh --lane L [--dry-run]                           keep only the agents a running lane needs (the tick runs it; setting prune, on)
reopen.sh --lane L --agent NAME [--pane P]             bring back a pruned or disposed agent, resuming its chat, to ask it
costs.sh collect --repo DIR [--lane L] | fetch | show --repo DIR --lane L   the estimated cost and tokens of each lane per node run, read from the agents' transcripts (panel tab 5, costs; panel/README.md "Costs")
cleanup.sh run --lane L [--repo DIR] [--yes]             an alias of engine.sh close for one release; check and facts are gone (exit 6): engine.sh tick settles a merged lane, engine.sh why --lane L says what it waits for
feedback.sh state|add|due|lesson|lessons|proposed|used|reopen|show|sanitize   the feedback loop: raw notes outside every repository; the sanitiser that refuses task details (--target plugin|repo keeps the plugin's lessons and a repository's documentation lessons apart; --strict for the latter)
guard.sh check --repo DIR --base REF [--allow FILE]     the preservation check: every instruction sentence removed, changed or moved since the base, unless allowed with a reason
status.sh [--text|--line|--json [--open]] [--tokens] [--fetch]   the picture of every lane (display, tab bar), lane files plus live agents; gh only with --fetch; --open: the open lanes only; --tokens writes each live agent's step into the sidebar (alone: nothing printed, with a picture: after it)
drift.sh [--repo R] [--quiet] [--gate-stall M]          where lane files, live agents and gates disagree, with the command to fix it
report.sh --lane L --node N --result R [--ref X] [--run ID]  an agent reports its own result (each role brief ends with it): recorded at once, the orchestrator woken
wait.sh --timeout S (--pid P | --file F [--contains T] | --gone F)  an agent's one safe wait (each role names it): on a pid or a file, always with a time limit, never pgrep -f on its own command line
pr-ci.sh --pr URL [--repo DIR] [--head SHA] [--wait --timeout S]   the CI state of a pull request, or a wait for it, from the facts cache alone, with the facts' age; no gh call (each role that meets CI names it)
check-pattern.sh (FILE | --name P)                      validate a pattern
video-preflight.sh [--cli CMD]                          browser-check video: install Playwright's bundled ffmpeg, VIDEO READY or VIDEO UNAVAILABLE
lane-types.sh --recommend P [--stack] [--custom N]      every lane type for the lane type question, ranked, recommended first
make-review-stack.sh --pr URL --pr URL ... --out FILE    the graph for reviewing related pull requests
review-owner.sh --pr URL                                the open lane (any repository) and live agent that own a reviewed pull request
check.sh                                                inside Herdr?
panel-ink.sh / panel-action.sh / popup.sh               the Herdr panel, its actions and popups
install-keys.sh [--check | --write]                     the Herdr shortcuts: PREFIX then Alt+G (panel), PREFIX then Alt+D (data pane)
measure.sh [--json]                                     how the lanes went: outcome, minutes, retries, questions
```

## Tests

```bash
bash plugins/herdr-graph-engineering/tests/run-tests.sh
```

The tests are hermetic. They use throwaway repositories and a stub `herdr`. They need no live session.

- Each `section-*.sh` runs in its own process.
- The largest sections run first.
- At most N sections run at a time. N is `--jobs N`, else `HERDR_GRAPH_TEST_JOBS`, else max(2, CPUs / 2).
- N is one pool for the whole host. Each section takes a token before it starts and gives it back when it ends, also on a timeout, INT or TERM. The tokens are in `${XDG_CACHE_HOME:-~/.cache}/herdr-graph/test-pool/` (`HERDR_GRAPH_TEST_POOL`). Runs that overlap share N. A run alone uses all N.
- A token of a dead run (or of a pid that is no longer a `run-tests.sh`) is stale. The next run removes it.
- The first line of a run names its job count.
- Each section has a hard time limit (`--timeout S`, `HERDR_GRAPH_TEST_TIMEOUT`, default 900 s). A section that passes the limit ends in one FAIL line.
- To run only some sections, name them: `run-tests.sh gate e2e-code`.
- Each section prints a `SECTION <name> <seconds>s <ok|N FAIL>` line. `, N SKIP` at its end counts its `SKIP` lines: each one names checks that did not run, and why. The run ends with the 10 slowest sections.

The `section-e2e-*.sh` sections drive every lane type from `lane.sh new` to closed. They use the real `engine.sh tick`, with stub herdr, gh and agents. Their helpers are in `tests/_e2e.sh`. A check marked `KNOWN` is a real engine bug that stays visible. It is not counted. It fails when the bug is fixed.

## Measuring

1. Run the plugin on 10 to 20 real ideas.
2. Run `measure.sh`, or ask the orchestrator "how did the lanes go".
3. Read the result. For each lane it gives the outcome, minutes, retries, questions to you and failures. It also gives totals per pattern.

Judge by the end state:

- Did the lanes finish?
- How often did the orchestrator ask you?
- Did retries run out?

Remove a part (a node, a pattern, a check) that does not earn its place.
