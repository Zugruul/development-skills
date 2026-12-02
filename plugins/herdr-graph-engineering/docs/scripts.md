# Scripts

Purpose: every script in `scripts/`, with its arguments; how to run the tests and measure the lanes.

Back to the [quick start](../README.md). All reference pages: [index](README.md).

## Scripts

```text
lane.sh new|show|list|node|step|reject|retry|ask|asked|answer|withdraw|offer|dismiss|note|done-extra|set|close|clear|restore   the only writer of lane files
session.sh set|add|del|show|find|afk|automerge|autoupdate  the only writer of the orchestrator's session file (decide.sh writes its decisions)
start.sh [--scratch DIR]                                the orchestrator's first command: its session file, then preflight.sh
preflight.sh [--session S]                              the tools the installed plugins need (socat for ui-design): install without a prompt, else one NEEDS YOU item
notify.sh reconcile|take|push|signal|tick|sweep|list|gate|promptwhat wakes the orchestrator, once, and the push fallback
events.sh log|watch|hook add|list|remove|log [filters]   follow the events from outside: print, watch, or run a command for each match
await.sh [--session S] [--hook [--client claude|opencode]]
                                                        the waiter: ends with the next event, which wakes the chat
hook.sh stop|prompt|ask|ask-done|permission|stop-failure    the client hooks (and the OpenCode plugin's calls): observe lane agents, guard unasked questions
signal.sh herdr                                         the Herdr plugin's event hook
adopt.sh --agent A --idea T --access read|write         watch an agent started outside the graph
decide.sh add|list|digest|seen                          decisions made without you, and the list you see
merge.sh check|run --lane L | sweep                     the only way the orchestrator merges (auto-merge on)
bump-at-merge.sh [--repo CHECKOUT] [--base REF] [--plugin NAME] [--exclude REF]   set plugin versions from the base, right before a merge (--plugin: that one only; --exclude: leave the commits REF has out of the step)
commit-check.sh [--lane L --repo R] [--commit SHA]      atomic: the quick command passes at each commit alone (no --commit: the commits gate)
findings-check.sh --commit SHA --open IDS | --lane L --repo R --require IDS   atomic: one review finding, one commit
monitor.sh check|sweep|until|targets|finding raise|finding clear|report-now --monitor M   a monitor lane: its facts per target (never the tick lock), lanes with symptoms outside the watch, its until, watched set, findings, a report now
self-update.sh run|merged --pr URL|report               update the installed plugins from their marketplace repository (auto-update)
resume.sh [--fetch] [--out FILE]                        everything the orchestrator needs after a compaction, one block
autocompact.sh [print|check|on|off|status] [--pct N] [--write]          compact the orchestrator at 40% of its context: how, per client; is it on
ready.sh --lane L                                       which nodes can start now
kind.sh --role R [--not K] [--without K] --list|--kind K|--remember K   the installed kinds (recommended first), the chosen one's arguments, standing choices
gate.sh --lane L --node N --pane P [--detach]           run a gate in a visible tab; the tab records its own result
gate.sh --wait | --collect --lane L --node N            block until a gate finishes; record a finished one after the fact
brief.sh send --agent A [--pane P] --file F [--steer]    send a brief or follow-up as the file's raw text, submitted once (never as a path to read)
close-done.sh --lane L [--dry-run]                      close the tabs of finished agent and gate nodes (CLOSE/KEEP per node)
restore.sh --lane L                                    a closed lane back: record, worktree from the kept branch, agent from its session id
dispose.sh --lane L [--yes]                            dispose of a finished lane's agents (your yes, or auto-done): the lane shows DONE
prune.sh --lane L [--dry-run]                           keep only the agents a running lane needs (the tick runs it; setting prune, on)
reopen.sh --lane L --agent NAME [--pane P]             bring back a pruned or disposed agent, resuming its chat, to ask it
cleanup.sh check | run [--afk|--auto] | facts | reopen --lane L  find lanes ready for cleanup and ask (check without --repo: every repository); clean one up after your yes (--afk: nine checks)
feedback.sh state|add|due|lesson|lessons|proposed|used|reopen|show|sanitize   the feedback loop: raw notes outside every repository; the sanitiser that refuses task details (--target plugin|repo keeps the plugin's lessons and a repository's documentation lessons apart; --strict for the latter)
guard.sh check --repo DIR --base REF [--allow FILE]     the preservation check: every instruction sentence removed, changed or moved since the base, unless allowed with a reason
status.sh [--text|--line|--json] [--fetch]              the picture of every lane (display, tab bar), lane files plus live agents; gh only with --fetch
drift.sh [--repo R] [--quiet] [--gate-stall M]          where lane files, live agents and gates disagree, with the command to fix it
report.sh --lane L --node N --result R [--ref X] [--run ID]  an agent reports its own result (each role brief ends with it): recorded at once, the orchestrator woken
check-pattern.sh (FILE | --name P)                      validate a pattern
video-preflight.sh [--cli CMD]                          browser-check video: install Playwright's bundled ffmpeg, VIDEO READY or VIDEO UNAVAILABLE
lane-types.sh --recommend P [--stack] [--custom N]      every lane type for the lane type question, ranked, recommended first
make-review-stack.sh --pr URL --pr URL ... --out FILE    the graph for reviewing related pull requests
review-owner.sh --pr URL                                the open lane (any repository) and live agent that own a reviewed pull request
check.sh                                                inside Herdr?
panel-ink.sh / panel-action.sh / popup.sh               the Herdr panel, its actions and popups
install-keys.sh [--check | --write]                     the Herdr shortcut for the panel: PREFIX then Alt+G
measure.sh [--json]                                     how the lanes went: outcome, minutes, retries, questions
```

## Tests

```bash
bash plugins/herdr-graph-engineering/tests/run-tests.sh
```

Hermetic: throwaway repositories and a stub `herdr`; no live session. Each `section-*.sh` runs in its own process, the largest first, as many at a time as the machine has CPUs (`--jobs N`, `HERDR_GRAPH_TEST_JOBS`), each with a hard time limit (`--timeout S`, `HERDR_GRAPH_TEST_TIMEOUT`, default 900 s) that ends in one FAIL line. Name sections to run only those: `run-tests.sh gate e2e-code`. Each section prints a `SECTION <name> <seconds>s` line, and the run ends with the 10 slowest. The `section-e2e-*.sh` sections (helpers in `tests/_e2e.sh`) drive every lane type from `lane.sh new` to closed through the real `engine.sh tick`, with stub herdr, gh and agents; a check marked `KNOWN` is a real engine bug kept visible, not counted, and fails once the bug is fixed.

## Measuring

Run it on 10 to 20 real ideas, then `measure.sh` (or ask the orchestrator "how did the lanes go"): per lane the outcome, minutes, retries, questions to you and failures, and totals per pattern. Judge by the end state: did the lanes finish, how often were you asked, did retries run out. Remove a part (a node, a pattern, a check) that does not earn its place.
