# Monitor lanes

A monitor lane watches anything that can be read and reports to the orchestrator what happened. It only reads, and the read-only guard enforces that in code. Pattern `patterns/monitor.yaml`, role `roles/monitor.md`, facts and writes `scripts/monitor.sh`, guard and mask `scripts/src/probe.sh`, stream feeders `scripts/feeder.sh`.

Until the data rules of this computer are set, a probe, a `cmd` target or a feeder that reads an outside system (`mcp:`, `http:` or `page:` of an outside host, a `cmd:` of a built-in vendor or an outside URL) is refused ([Data rules](data-rules.md#the-block-before-setup)).

## When to offer it

The user asks to watch, monitor or keep an eye on something: other lanes, a pull request, a deploy, a process, a URL, a log, a cluster. `references/router.md` names it.

## Its name

A monitor lane is named `monitor-<slug>`, for example `monitor-deploy` (`references/router.md`, "3. Lane name"). `lane.sh new --pattern monitor` warns about another name and keeps it: the user may choose. The session monitor is `monitor-session-<session>`. `lane.sh rename` moves a monitor lane's own files with it: the status file (probes, findings, inbox), the findings file, the default probes file and the reads folder (`reads/<lane>/`, below). Its targets, until and session settings move with the lane file and the session file.

## Inputs

| Input | What it holds | Default |
| --- | --- | --- |
| `targets` | lane names, pull request URLs, or `cmd: <read command>` (a deploy or process), separated by `;` or `,` | required |
| `probes` | the probes file the orchestrator writes (below) | `<git common dir>/herdr-graph/reports/<lane>-probes.yaml` |
| `interval` | the wait between checks | `5m` |
| `until` | one condition for every target, or `TARGET=COND` pairs separated by `;`. COND: `merged`, `closed`, `merged-or-closed` (a DONE lane counts), `node NAME passed`, `time ISO-8601`. A `cmd:` target ends only by `time` | `merged-or-closed` |
| `report` | a second path for the report copy | none |

```bash
lane.sh new --lane watch-e2e --pattern monitor --idea "Keep an eye on e2e-tests until it merges" \
    --input targets="e2e-tests, flow-hotfix-2" --input until="flow-hotfix-2=node assert passed"
```

## Probes: watch anything

The user describes the target in plain words. The orchestrator writes the probes and shows them to the user once, at lane approval. A probe has three parts:

1. **read**: what to read. `cmd: <command>`, `http: [GET|HEAD] <url>`, `file: <path>`, `lane: <name>`, `pr: <url>` (the facts cache), `mcp: <server.tool>` and `page: <url>` (the agent reads them and passes what it saw), `panel:` (the graph panel's screen: see the table below), and `graph: health` (the engine's health as one JSON object: see "The read kind graph: health" below).
2. **parse**: how to get a value. `exit` (the exit code), `regex:<RE>` (the first group, else the match), `jq:<path>`, `json:<$.path>`, `text:<string>` (true or false), `judge` (the agent's verdict, with its evidence). Default: the output, the HTTP status, or the lane or pull request state.
3. **test**: the condition. `== V`, `!= V`, `< N`, `> N`, `<= N`, `>= N`, `contains S`, `matches RE`, `exists`, `count OP N` (matching lines, or the length of a jq array).

```yaml
probes:
  - name: health
    read: "http: https://staging.example.org/health"
    test: "== 200"
    stage: rollout
  - name: errors
    read: "cmd: kubectl logs deploy/api -n staging --since 10m | grep -c ERROR"
    test: "< 1"
    stage: app
    every: 120        # seconds between runs; never under 10
    limit: 30         # seconds; at most 60
  - name: prod-health
    read: "http: https://api.example.com/health"
    production: true
    production_ok: "yes, read the prod health endpoint"   # the user's words
```

`monitor.sh probe --monitor M` runs every probe of the file, or one (`--name`), and prints one JSON line per probe: `{probe, read, value, state, evidence, time, stage, test}`. State `ok`, `fail`, `error` (it could not read, or it timed out; a command that failed is an error, also with a test, unless `parse: exit` makes its exit code the value; `grep` with no match and a filter that stopped reading, such as `head`, are no failure), `refused` or `needs-approval`. A probe that ran within its interval is not run again: its last line comes back with `"cached": true`. `--read R --parse P --test T` runs one probe that no file declares. Exit 0 every probe ok, 1 one failed or erred, 6 one refused or needs approval.

**The whole read in a file.** A probe line keeps only the last 20 lines of a read (400 characters a line, 500 bytes of value). A probe with `save: true` (`--save` for one probe, with `--monitor M`) also writes the whole read, masked and after the guard, to the monitor lane's own reads folder: `<git common dir>/herdr-graph/reads/<lane>/<file name>.txt`. The file name is the probe name as a slug (lower case, other characters as `-`). When the name is not its own slug (`a.b`, `Panel Screen`), the checksum of the name is added (`a-b-<checksum>`), so two probe names never share a file. The read before it stays as `<file name>.1.txt`; there is no third copy. A file holds at most 256 KiB (the top of the read is kept, and the line says `cut: true` with `read_bytes`). The folder holds at most 4 MiB: the oldest files go first, hidden ones too (a temporary file that a killed run left), never the new one. The line stays short: `saved: {path, bytes, sha256}`, the evidence only names the file, and with no `parse` the value of a `cmd:`, `file:` or `panel:` read is the sha256 (so `!=` on it shows a change). An `http:`, `lane:`, `pr:` or `graph:` read keeps its own value (the status, the state, the health object): use `saved.sha256` in the line for a change in the body. A parse still sees the whole read. `save` is `true` or `false`, never a path: a read is written only there, and never through a link (a reads folder that is a link is a probe `error`; a link at a file's place is replaced). A refused or unapproved read saves nothing. Read the file with your own file tool: one read of the whole graph panel instead of one probe per lane.

## The read kind graph: health

`graph: health` reads the health of the herdr-graph engine for the monitor lane's repository (`--repo`), so a probe needs no file layout (the tick lock folder, `view.json`, the loop state). It prints one JSON object, its value. It is read-only: it writes nothing, takes no lock and runs no tick.

It is a **stable contract**: `version` names it. A later version may add keys; a key never changes its meaning or goes away without a new `version`. A probe parses it with `jq:`, for example `parse: "jq:.lock_age_s // 0"` and `test: "<= 120"`.

```json
{"version": 1, "time": "2026-12-05T04:30:00Z", "loops": 1, "live_loops": 1, "test_loops": 0, "tick_lock_held": true, "lock_pid": 4242,
 "lock_age_s": 12, "last_tick": "2026-12-05T04:29:40Z", "last_tick_epoch": 1796444980, "view_age_s": 20,
 "load1": 0.8, "load5": 0.6, "load15": 0.5, "cpus": 8, "engine_rss_mb": 42, "engine_procs": 3,
 "panel_crash": null, "panel_crash_epoch": null, "self_update_epoch": null,
 "tick_ms": 18400, "tick_at": "2026-12-05T04:29:40Z",
 "tick_scope": "full", "tick_wait_ms": 0, "tick_phases": {"build": 1800, "lanes": 12100, "view": 700},
 "tick_slowest": {"phase": "lanes", "ms": 12100}}
```

| Key | Value |
| --- | --- |
| `version` | `1` |
| `time` | the time of the read, UTC ISO-8601 |
| `loops` | top-level engine loops of this user (`engine.sh loop` whose parent is no loop), test runs included |
| `live_loops` | those loops that are no test run's; 1 is healthy. A loop whose environment holds `HERDR_GRAPH_TEST_RUN`, or an `XDG_STATE_HOME` other than the reader's, runs on its own state folder: a test loop. A loop whose environment `ps` cannot show counts as live |
| `test_loops` | the other top-level loops: test runs on their own state folder |
| `tick_lock_held` | `true` while the repository's tick lock holds a pid |
| `lock_pid` | that pid, else `null` |
| `lock_age_s` | seconds since the lock was taken, else `null` |
| `last_tick` | the end of the engine loop's last tick, UTC ISO-8601, else `null` |
| `last_tick_epoch` | the same in epoch seconds, else `null` |
| `view_age_s` | seconds since the repository's `view.json` was written, else `null` |
| `load1`, `load5`, `load15` | the load averages, else `null` |
| `cpus` | the CPU count, else `null` |
| `engine_rss_mb` | resident memory of this user's `engine.sh` processes, MB, rounded |
| `engine_procs` | how many `engine.sh` processes that is |
| `panel_crash` | the newest entry of the graph panel's crash log, `$XDG_STATE_HOME/herdr-graph/panel-crash.log`, else `null`. An entry starts `=== <UTC time> ...` and ends at the next one, its blank lines left out. It is the panel's own uncaught error (`=== <time with ms> uncaughtException pid <pid> version <v> mode <panel or data>`, the last action and the stack) or `scripts/panel-ink.sh`'s non-zero node exit (`=== <time> panel-ink.sh: node exit <code or unknown> pid <pid> mode <panel or data>` and the last 50 lines of stderr). A closed pane (exit 129, 130 or 143) writes no entry |
| `panel_crash_epoch` | the time of that entry in epoch seconds, else `null`; a new value means a new crash |
| `self_update_epoch` | the time of the last self-update that changed a plugin (the modification time of `$XDG_STATE_HOME/herdr-graph/sessions/reload.want`, written by `self-update.sh`), epoch seconds, else `null`. Its panel restart ends the old panel: a crash entry next to this time is that restart |
| `tick_ms` | the last tick run's total in ms, from the last line of `<lane folder>/ticktime.jsonl` (see [Tick timings](../docs/engine.md#tick-timings)), else `null` |
| `tick_at` | the end of that run, UTC ISO-8601, else `null` |
| `tick_scope` | `full` (every lane) or `lane` (`engine.sh tick --lane L`), else `null` |
| `tick_wait_ms` | that run's wait for the tick lock in ms, else `null` |
| `tick_phases` | that run's phases, `{name: ms}`, else `null` |
| `tick_slowest` | its slowest phase, `{"phase": name, "ms": ms}`, else `null` |

## Read only, enforced (the guard)

Every probe runs through `monitor.sh probe`, and every read passes the guard first. `monitor.sh guard --cmd "..."` shows the verdict without running anything.

A read that reaches a vendor or source marked in the data rules marks the lane first, runs only on a session profile that may handle the mark, and keeps its text only through the placeholders (references/data-rules.md, "Monitor marks").

| Layer | Rule |
| --- | --- |
| Known tools | only read verbs pass: `kubectl get/describe/logs/top/rollout status`, `aws ... describe*/list*/get*` (never secrets, never `--with-decryption`), `gh ... view/list/status/checks/diff` and `gh api` with GET only, `curl`/`wget` GET or HEAD to stdout, `docker ps/inspect/logs`, `git log/show/status/diff/rev-parse`, `ps`, `df`, `free`, `uptime`, `cat`/`head`/`tail`/`grep`/`jq` on files. Write verbs are refused: `apply`, `delete`, `patch`, `scale`, `edit`, `rollout restart`, `put*`, `create*`, `update*`, POST/PUT/PATCH/DELETE, `push`, `rm`, `mv`, `kill`, ... |
| Command names | a known tool is named alone, in every pipe segment: a path (`/tmp/cat`, `./jq`) runs whatever file is there and is refused. A path to an unknown command needs approval like any unknown command |
| Options | an option of an accepted command never writes a file, runs a helper or reads a config: `curl` and `wget` take only an allow list of options (`-o /dev/null` at most, no `-w %output`, no `-e`/`--execute`, `--config`, log or input files) and only http(s) URLs; `git` refuses `--ext-diff`, `--textconv`, `--filters`, `--upload-pack`, `--exec-path`, `-c` and `transport::` addresses; `awk` takes only `-F` and `-v` and no `@load`; `sort` no `--compress-program`; `grep` is never recursive; `gh` runs only its own commands (an extension is a program), never `auth status --show-token` or `api graphql`; `aws` refuses an output file word; `kubectl` refuses `config view --raw` and `cluster-info dump`, and `--kubeconfig` needs approval |
| Git config | `git` also runs helpers that its config names, with no option on the command line. The guard reads the config of the repository the command reads (its `-C`, `--git-dir` and `--work-tree`, with includes), resolved as git resolves them: each relative `-C` from the `-C` before it, a relative `--git-dir` or `--work-tree` from the last `-C`. A `-C` folder that is not there passes (git stops before it reads); a missing `--git-dir` or `--work-tree` still has its config read, the global one included. A file a git command names is checked for secret names and links from its `-C` folder too and refuses the command when it sets `diff.external`, a `diff.<driver>.command` or `textconv`, a `filter.<driver>` `clean`, `smudge` or `process`, `core.fsmonitor` (unless false), `log.showSignature` or a `pretty.<name>` with `%G`. For `ls-remote` it also refuses `core.sshCommand`, `core.askPass`, `core.gitProxy`, a credential helper, `remote.<name>.uploadpack` and `protocol.*allow`. A config it cannot read is refused. `--show-signature` and a `%G` format are refused (gpg runs). A `cmd:` probe runs without the helper variables of the environment (`GIT_EXTERNAL_DIFF`, `GIT_SSH`, `GIT_SSH_COMMAND`, `GIT_ASKPASS`, `SSH_ASKPASS`, `GIT_PROXY_COMMAND`, `GIT_EDITOR`), with `GIT_PAGER=cat`, `GIT_TERMINAL_PROMPT=0` and `GIT_OPTIONAL_LOCKS=0`, so `git status` writes no index |
| Shell shape | one line; no redirection, no `;`, `&&`, `\|\|`, `&`, backticks, `$`, globs or braces outside single quotes; a pipe only into read filters (`jq`, `grep`, `head`, `tail`, `wc`, `sort`, `cut`, `uniq`, `tr`, `awk` without `system`, `getline` or `print >`). Command runners (`sh`, `env`, `sudo`, `xargs`, ...) are refused. One bash command passes: the session monitor's own health target, `bash "<this plugin>/scripts/session-monitor.sh" health [--repo DIR]`, from the plugin's own folder only |
| Unknown commands | `NEEDS APPROVAL`: the user approves that exact command once, and `monitor.sh allow --cmd "..." --words "<their words>"` stores it as a `monitor_allow` rule in `<checkout>/.herdr-graph/settings.yaml`. A refused command or shape is never approved, also not by a rule written by hand |
| HTTP and MCP | `http:` GET or HEAD only; `mcp:` tools with a read verb in their name pass, a write verb is refused, any other needs approval (`--cmd "mcp: server.tool"`) |
| The graph panel | `panel:` (or `panel: herdr-graph-engineering.graph`) reads the graph panel's screen. Herdr gives the panel a new pane id at every restart (an update, `/reload-plugins`, a toggle), so the probe finds the pane at read time in `herdr pane list` (title `herdr-graph-panel`, no agent in it, its folder this plugin's folder) and runs `herdr pane read <that id> --lines <its viewport_rows>` (200 when `pane list` gives none), so it reads the whole viewport. A bare `herdr pane read` returns only the last part of a tall pane (79 of 88 rows, its top rows missing): a monitor agent that reads a pane itself passes `--lines <viewport_rows>` too. No other pane can be read through it. One approval holds for every pane id: `monitor.sh allow --cmd "panel:" --words "<their words>"` stores the rule `panel:`. Migration: an older rule `herdr pane read <pane id>`, approved for the graph panel, counts as approval of `panel:`. No panel running is a probe `error`, never a new approval. Any other `herdr` verb in `cmd:` is refused; `herdr pane read`, `pane list` and the other list verbs need approval of the exact command |
| The engine's health | `graph: health` runs no command and takes no path of the probe's: `monitor.sh` reads the engine's health itself (`scripts/src/health.sh`). It is always `ALLOWED` and needs no rule; any other `graph:` read is refused |
| Production | a probe with `production: true`, or a host on the repository's `browser-forbid` list, needs `production_ok`, the user's words (`--production-ok` for one probe) |
| Time | each probe stops at its limit (60 s at most) with a bash watchdog, never `timeout(1)`; a minimum interval between runs (`every`, never under `HERDR_GRAPH_PROBE_MIN`, 10 s) |
| Secrets | masked in every output, finding, event and message: secret-named environment values, private keys, Authorization and cookie headers, bearer tokens, known token shapes, `password=`-like pairs, passwords in URLs. The probe name, the read and the test are masked too, in the JSON line, the status file and every guard verdict. `monitor.sh mask` masks any text. A file that looks like a secret is never read, by any reader: by its name, the value of `--opt=value`, a revision path (`git show HEAD:.env`) or the file a link resolves to; `kubectl get` refuses any secret resource (`secrets,pods` too) |

A `cmd:` target of `monitor.sh check` passes the same guard.

## What each check reports

`monitor.sh check --monitor M --repo R` prints the orchestrator's unread messages, then one block per target, then the lane's probes, within a hard time limit (`--limit`, 60 s; `TIMEOUT` and exit 124 past it). It never takes the tick lock and never runs a tick: it reads the lane file, `view.json`, `gh-facts.json`, `engine.sh why` and Herdr. A block holds: state and reason, the nodes, who works now (agent, gate, or nobody), progress, the last history lines, the panel line and its symptoms, each agent's Herdr status with its last pane lines, and the pull request with its CI checks.

The monitor writes per target: who works now, then `moving`, `waiting on <named thing>`, or `STUCK`, with evidence. An idle agent of a finished node is normal while a gate works.

`monitor.sh sweep --monitor M --repo R` lists every open lane outside the watched set with a panel symptom (stopped without a RESULT line, a gone agent or gate, manual intervention, stuck N rounds or too old): `OUTSIDE <lane> ...`. The monitor runs it at least once per run.

## Findings: events, routes, tell and ack

The monitor never writes to NEEDS YOU. **The orchestrator alone decides whether a finding reaches the user.**

1. The monitor raises a finding: `monitor.sh finding raise --monitor M --id F3 --symptom "..." --evidence "..." --action "..." --tier safe|user --confidence low|medium|high --undo "..."`. It is an event `monitor-finding F3` (`notify.sh monitor-finding`) that wakes the orchestrator; its message carries the lane, the reason and the id, never the monitor's text. A second raise prints `ALREADY` until the finding is routed.
2. The orchestrator reads it (`monitor.sh status --monitor M`), checks the evidence and routes it, which also ends the event: `monitor.sh finding route --monitor M --id F3 --to act|user|dismiss --note "..."`.
   - `act`: a safe-tier finding only. Under AFK it is recorded with `decide.sh` (`--class` names the decide.sh class; a tier-2 class needs `--second-opinion`); with AFK off the user is here, and the route is recorded in the findings file.
   - `user`: one NEEDS YOU question (`lane.sh ask --kind finding`; a later round gets its own question). Its text is plain, in this order: what is wrong (the symptom), why it matters, 2 or 3 numbered options with the recommended one first (also offered as answer choices), then short details (at most 2 evidence lines, the confidence and the orchestrator's note) and a pointer to the findings file for the full evidence. With no proposed action, the options are "start a fix lane" and "dismiss".
   - `dismiss`: the note, which the monitor reads.
3. The orchestrator tells the monitor what it did, `monitor.sh finding ack --monitor M --id F3 --did "..."`, or tells it anything, `monitor.sh tell --monitor M --text "..." [--now]`. The monitor reads both at its next check (`monitor.sh inbox`), or at once with `--now` (report-now).
4. At its next check the monitor tests whether the action worked. It clears the finding (`monitor.sh finding clear`, which withdraws an open question of it) or raises it again with the new evidence: a new round, a new event.
5. Under AFK the same routing applies with the AFK tiers; a user-tier finding goes to NEEDS YOU, never to a dialog.

Which route, when:

| Route | When |
| --- | --- |
| `act` | tier `safe`, the evidence holds, and the action is one you may take now: a retry, a rerun of a gate, a prompt to the lane's own agent, a follow-up brief. Under AFK pass `--class` (the decide.sh class of the action; it is recorded with `decide.sh`); an action outside the AFK tiers is no `act` |
| `user` | tier `user`, anything that changes a system outside the lanes (a deploy, a rollback, a merge, a cluster), low confidence with a costly action, or a refused or `NEEDS APPROVAL` probe (the user approves that exact command once: `monitor.sh allow --cmd "..." --words "<their words>"`). Write the note in your own words, TL;DR first, with your recommendation |
| `dismiss` | the evidence does not hold, or the symptom is normal (an idle agent while its gate runs); the note says why |

Every step is appended to `<git common dir>/herdr-graph/reports/M-findings.md`. A fix lane can take that file as its brief.

No finding holds the lane out of DONE. When every target met its until and the final report passed, the lane moves to DONE, as after a STOP (below). A finding question the orchestrator routed to the user stays open and shows the lane under NEEDS YOU until the user resolves it. The row count of the panel (`find`) is the number of findings the file raised and did not clear: `monitor.sh findings --monitor M --count`.

## The status file

`<git common dir>/herdr-graph/M-status.json` holds, per probe, its last value, state, time and stage; each finding with its round, tier, route, note and what was done; and the inbox of messages. `monitor.sh status --monitor M` prints it. `view.json` carries a summary in the lane's `monitor` field (probes by state, stages, open findings), and the panel's watching line shows it: `watching: <targets> · probes 2 ok, 1 fail · 1 open finding`.

## A failed check

When the agent prints `NODE <node> STEP: <check> fail <report>`, the engine (`src/view.sh`) puts one item in `view.json` `monitor.check_failed`, in place of a loose attention line:

- `summary`: the last `check <n>: <ok|warn|fail>, ...` line of the report (step 8 of the role); `fails`: its fail lines in a row at the end of the report.
- `tier`: `needs` (NEEDS YOU) when `fails` reaches `HERDR_GRAPH_MONITOR_FAIL_NEEDS` (3) and no finding is open, as no automatic recovery applies. Else `next` (NEXT): the orchestrator acts.
- `fix`: the one safe recovery. With an open finding, `route`: the message `Fix monitor finding <id> of lane <lane>`. Else `rerun`: `monitor.sh report-now`, which runs one check at once.

The panel shows the item on the next move card, with `[why]` (the summary line, its new findings and the report path; `[open report]` opens the report) and `[fix]` (the fix text, sent once to the orchestrator; the panel runs no fix itself). Its line under the monitor row shows only while the row is unfolded. `status.sh --text` prints the same item under the monitor row. The item is gone as soon as a later check step passes.


## Watched set and report on demand

- `monitor.sh targets --monitor M --set "a, b, https://.../pull/7"` replaces the watched set (`lane.sh set --key targets`). The node brief changes with it; the panel shows `watching: <targets>`; the monitor reads the current set each check.
- `monitor.sh until --monitor M --set COND` replaces the until (`lane.sh set --key until`).
- `monitor.sh report-now --monitor M` asks the agent for a report at once.
- On a DONE lane, `targets --set`, `until --set` and `report-now` restart it (below).

## States: MONITORING, DONE, CLOSED

A monitor lane has one open state, `monitoring` (the panel's MONITORING group, right under NEEDS YOU). It moves only between MONITORING, DONE and CLOSED. It is never planning, working, reviewing or landable, and it is never merged: a merged pull request in its facts leaves it in MONITORING. A monitor lane made before this state moves to MONITORING at the next tick.

| Move | Trigger | Command |
| --- | --- | --- |
| queued -> MONITORING | the start condition holds; `lane.sh new` gives a monitor lane `monitoring` at once | the engine |
| MONITORING -> DONE | every target met its until, the final report is recorded; an open user question stays open, under NEEDS YOU | the engine |
| MONITORING -> DONE | the user stops it (STOP), the final report is recorded | `monitor.sh stop --monitor M` (panel: `S`) |
| queued -> DONE, an old lane (planning to merged) -> DONE | the user ends it before its first tick or before it moved to MONITORING; a refused move leaves no `user_done` behind | `engine.sh done --lane M --yes --text WHY`; `session-monitor.sh stop` |
| DONE -> MONITORING | the user restarts it, or sets new targets or a new until, or asks for a report | `monitor.sh restart --monitor M [--targets LIST] [--until COND]`; `targets --set`, `until --set`, `report-now` |
| MONITORING -> CLOSED | the user closes it (CLOSE) | `monitor.sh close --monitor M --yes` (panel: `x`, after a confirm); `engine.sh close --lane M --yes` does the same |
| DONE -> CLOSED | the user closes it (CLOSE) | the same commands |
| CLOSED -> MONITORING | the user restores it | `restore.sh --lane M`: the lane comes back open, not paused (a pause before the close is cleared) |

- **STOP.** `monitor.sh stop` writes `.stop` (only while the lane is MONITORING, checked under the lane lock; `NOT WATCHING` else) and asks the agent for its final report at once. Its pass with the report moves the lane to DONE, also while user questions are open: they stay open, under NEEDS YOU. A stuck question is withdrawn: it belonged to the watch. With no live agent, the script writes the final report itself (the check output and a copy of the findings file) and records the node.
- **Restart.** One update under the lane lock (`lane.sh restart`): the new targets or until, `.stop` and any pause cleared (a pause set while DONE too), the monitor node back to waiting with its old run in `closed_runs`, the close question withdrawn, the state MONITORING. A tick then starts a new run. A result of the old run is refused: `report.sh` says `NOT CURRENT`. When every target still meets its until, `restart` prints `UNTIL MET`: the monitor reports once and is DONE again.
- **CLOSE from MONITORING.** When the agent wrote no final report, the script writes one. `lane.sh stop-close` then records the node pass, sets `.stop` and moves the lane to DONE in one locked update, and `engine.sh close --yes` closes it: its agent is disposed of even while it works (it watches), and its open questions are withdrawn. The findings file stays. Both commands run this one path. `engine.sh close` refuses a paused monitor before anything changes. When it refuses after `stop-close` (an entry that does not release, an open pull request), it restarts the monitor (`lane.sh restart`) and says it watches again. When the user had stopped it before the close, it stays DONE.
- **A request under NEEDS YOU.** A monitor with an open user request shows under NEEDS YOU, in MONITORING and in DONE, and goes back to its group once the request is resolved.

## The engine

- A monitor lane in MONITORING is watching: no stuck timer, no "push your finished commit" ping, no stuck question. Between checks its agent may show `done` in Herdr; the view does not call that "stopped without a RESULT line".
- Each tick runs `monitor.sh until`. When every target met its until, the agent gets one prompt per run for its final report (`monitor.sh report-now --final`, noted "final report asked"). Its pass with the report file is recorded, and the lane moves to DONE.
- It is never closed by itself, even with auto-close on: the user closes it.
- In MONITORING the engine runs only what a monitor needs: records results, asks for the final report, starts its node, prunes, and the monitor stuck rule. Never a ready step, a merge-base line, auto-merge or the generic stuck rule.

## Data streams (the data pane)

A monitor may push the numbers, logs and tables it reads to **data streams**. The data pane (a Herdr pane beside the graph panel; `D` on a monitor row) shows them. `monitor.sh streams` lists and shows them too, but never the text of a locked stream ([data-rules.md](data-rules.md), "The data pane"). The writer and its rules are in `scripts/src/stream.sh`.

### Storage

`<git common dir>/herdr-graph/streams/lanes/<lane>/s/<stream>/`, one folder per stream:

| File | Holds | Written by |
| --- | --- | --- |
| `class.json` | Only in a marked lane: the data rules class, its tags, and the creation time of the lane that wrote it | A temporary file and a rename, before the other files |
| `meta.json` | The stream's meta record: kind, title, unit, series, style, retention, `created` | A temporary file and a rename |
| `state.json` | The latest state record | A temporary file and a rename |
| `active.jsonl` | Appended records, one a line | One append a push |
| `old.jsonl` | The one rotated file | `active.jsonl` is renamed at 1 MiB |

The lane folder also holds `counts.json` (display counters: dropped, evicted, deleted by age), `.lock/` (the lane lock) and `.closed` (the close time). `streams/.admit.lock/` is the admission lock. `streams/.pending/<lane>` marks a lane being admitted or restored: it counts as open while the admission runs. The files are the only truth: no file holds a copy of another file or a size.

### Push

```
monitor.sh push --monitor M --stream S [--kind K] [--title T] [--unit U]
                [--format json|lines] [--level L] [--value V [--series ID]]
                [--retention-age Nh|Nd] [--from-read READ] [--repo DIR]
monitor.sh streams --monitor M [--json]
monitor.sh streams --monitor M --show S [--tail N]
monitor.sh streams --monitor M --drop S
```

- stdin holds one record a line. `--format lines` reads plain text: a log stream makes each line a log record (`--level`); a chart stream reads `V` or `series=V series=V`. `--value` pushes one point with no stdin.
- The answer: `PUSHED n DROPPED m EVICTED k (why: n, ...) stream S, lane <bytes> of <budget> bytes`.
- Exit codes: 0 all written, 3 some records dropped, 2 usage (also a `--title` over 128 characters or a `--unit` over 16), 4 a lock stayed busy for 10 s (nothing written; push again), 6 refused, 1 a storage step failed: `FAILED: <step>; written before it: <what>; push again` (a full disk; the push removes its temporary files, and a cut line is ended by the next push or the engine). A copy of the batch that fails before the write (`input`, `value`, `truncate`, or the checked records, state and meta split into temporary files, each checked against its byte count: a read error, a full temporary folder) writes nothing: a part of a batch never passes as the whole.
- Refused (exit 6): a lane that is no monitor lane, a closed or renamed lane, a bad stream id, a 33rd stream when no stream was idle for 1 h, a 65th lane with data.
- Only a monitor lane pushes. A push writes no lane file, takes no tick lock and runs no tick.

### Feeders: two feed modes

A stream has one of two feed modes. Both are supported, and one lane may use both.

| Mode | Who pushes | When |
| --- | --- | --- |
| **agent** | the monitor agent, with `monitor.sh push`, at each check | its interval (5 min to 45 min) |
| **feeder** | a background process (`feeder.sh run`), not the agent | every `every` seconds (5 s to 1 h) |
| **mixed** | a feeder pushes its series, and the agent pushes the other series it is told (a preset's `agent_series`) | both cadences |

Use a feeder for a cheap, numeric, read-only reading with no judgement: memory (RSS), load, process counts, the tick lock age, a `ps` snapshot. A chart then moves in real time, and it keeps moving when the agent stops (an API error, a closed pane). Keep a stream with the agent when it compares, interprets or raises findings: a panel against `view.json`, a check's log line, alerts. The agent's probes still judge the values on its own cadence: a feeder only draws them.

**The declaration.** The probes file declares feeders next to its probes:

```yaml
probes:
  - {name: engine-rss, read: "graph: health", parse: "jq:.engine_rss_mb", test: "< 500"}
feeders:
  - stream: engine-rss          # one data stream id; one feeder per stream
    read: "graph: health"       # cmd: <command>, file: <path> or graph: health
    parse: "jq:.engine_rss_mb"  # jq:PATH or regex:RE; default the whole read
    as: value                   # value, lines or json (below)
    every: 10                   # seconds: at least HERDR_GRAPH_FEEDER_MIN (5), at most 3600
    limit: 10                   # seconds a read may take: default min(every, 30), at most 60
    stale: 3                    # silent past stale x every seconds with no point (2 to 20)
    changes: false              # true: push only when the read changed
    after: .ts                  # as: json only: push only records past the last one pushed
    kind: line                  # the stream's meta, as monitor.sh push --kind --title --unit
    unit: MB
    series: engine              # the series of a value
```

- `as: value`: a number is one point (`--value`, in `series`); a JSON object of numbers is one `pts` record (one series per key).
- `as: lines`: the read goes to `monitor.sh push --format lines` (a log line each, or `name=V name=V` for a chart).
- `as: json`: each line of the read is one record (`{"t":"table",...}`, `{"t":"gauge",...}`).
- `after: <jq path>` (with `as: json`): push only new records. The path (`.ts`, `.a.b`) gives each pushed record's key, a number or a string. The feeder pushes only records whose key is past the key of the last record it pushed, oldest first, and keeps that key in `<lane folder>/feeders/<lane>/<stream>.cursor`. With no cursor file (a first start, a lost file) the key of the stream's own last record is the cursor, so a restart never pushes a record again. Use it for an append-only file read with `tail -n N`: each record becomes one point at its own time (`ts`), never a sample. The check treats it as changes-only: no new record is no silence.
- `feeder.sh list --monitor M` prints each feeder with its defaults, and `BAD FEEDER <stream>: <why>` for a refused one: a bad stream id, a second feeder of one stream, a read that is no `cmd:`, `file:` or `graph: health`.

**The guard.** A feeder's read passes the same guard as a probe: `probe_guard`, the user's `monitor_allow` rules, the secret file rules and `production_ok` for a production target. It is checked before the feeder starts (`REFUSED <stream>: ...`, `NEEDS APPROVAL <stream>: ...`, exit 6, nothing starts) and again before every run: a rule the user removed stops the feeder. A command runs as a probe's does (`probe_run_cmd`: the time limit, no git helper of the environment, the exit code of each pipe segment). There is no other way around the guard: an unknown command needs the user's approval of that exact command (`monitor.sh allow`), as for a probe.

**Lifetime.** One feeder per stream, owned by the engine:

| Event | What happens |
| --- | --- |
| The lane watches (MONITORING) | each tick runs `feeder.sh ensure --no-wait` for a lane whose probes file declares `feeders:` (or that has a feeder folder): it starts a feeder that does not run, restarts one whose declaration changed, and stops one no longer declared. The agent need not run |
| A STOP, DONE, CLOSE, a rename | the engine's DONE step and `monitor.sh close` run `feeder.sh stop`. A feeder also ends itself within one interval when its lane is not open and watching (`.stop` set, DONE, moved to `closed/`, renamed) |
| A pause | a paused lane does not watch: its feeders end themselves within one interval, `check` says `stopped (lane M is paused)` and `start` refuses. After the resume the next tick starts them again |
| A plugin update, a second copy of the plugin | a feeder is found by its command line (`feeder.sh run --monitor M --stream S --repo DIR`), never by the plugin's folder: two copies (an installed one, a checkout) never start a second feeder of one stream, and never restart each other's. A feeder of a removed copy fails its pushes and ends after 3; the next tick starts one from the copy that is there |

When no pid file exists yet (a start under way), feeders started at once agree on the smallest pid: the others end. A start holds the stream's lock (`<lane folder>/feeders/<lane>/<stream>.lock`). The feeder writes its pid file (`<stream>.pid`: pid, start time, the checksum of its declaration, every, stale) and removes it when it ends; its last error is in `<stream>.err` until its next push. A push is `monitor.sh push`: no tick lock, no lane file write; the stream's budget, caps and eviction stay as above.

**The agent's wake-up.** `feeder.sh check --monitor M --repo R --restart` prints one line per feeder:

| Line | Means | Exit |
| --- | --- | --- |
| `FEEDER S ok pid N last Ks (every Es)` | it runs and its stream got a point within the bar | 0 |
| `FEEDER S ok pid N (changes only; ...)` | a changes-only feeder runs and its last read did not fail (a good read that pushes nothing new, the same value or an empty read, removes the last error) | 0 |
| `FEEDER S silent pid N (no point for Ks, the bar Bs; last error: ...)` | it runs, but no point for `max(stale x every, every + limit)` seconds (a changes-only feeder: its last read failed) | 1 |
| `FEEDER S dead (no feeder process)` | the lane watches and no feeder runs | 1 |
| `FEEDER S refused: <verdict>` | its read no longer passes the guard | 1 |
| `FEEDER S stopped (lane M is done)` | the lane does not watch (done, stopped, paused, closed): no feeder should run | 0 |
| `NO FEEDERS declared for M` | nothing to check | 0 |

`--restart` starts a dead feeder and restarts a silent one (`RESTARTED S pid N`). A silent, dead or refused feeder is a finding (tier `safe`), also after the restart: raise it with the line as evidence. While every feeder is ok, the check writes nothing about the feeder streams.

### Which streams are fed, and what the agent writes back

The rule: a cheap, numeric, read-only reading with no judgement is a **feeder** stream; anything that compares, interprets or raises findings stays with the **agent**'s timer. The write-back is what the agent writes for a stream at each wake-up:

- **none**: a feeder stream. The agent only checks that its feeder is alive and fresh, and writes nothing unless it is not (then a finding).
- **summary**: a value in the check's one summary line (`check <n>: ok, RSS 9-10 MB flat, ...`) or a table or log record, at the agent's cadence.
- **finding**: a problem report when a threshold or a comparison fails: `monitor.sh finding raise` (an F<n> in `M-findings.md`), one alert record, and NEEDS YOU only when the orchestrator routes it to the user.

| Monitor | Stream | Mode | Why | Write-back |
| --- | --- | --- | --- | --- |
| plugin-health | engine-rss | feeder, 10 s | `graph: health` (ps, files), numeric; a spike is missed at a 15 min check | none |
| plugin-health | load | feeder, 10 s | `graph: health` load1 and the CPU count | none |
| plugin-health | engine-procs | feeder, 10 s | `graph: health` loops and engine processes: a second loop shows within 10 s | none |
| plugin-health | tick-lock | feeder, 5 s | `graph: health` lock age, sampled: a stuck lock stays high. It is no tick time: ticks run back to back, so a sample inside a tick is any value from 0 to its length | none |
| plugin-health | tick-seconds | feeder, 10 s, `after: .ts` | `tail -n 50` of `ticktime.jsonl`: each full tick once, at its own time, in s, with its slowest phase as a second series (`slowest-<phase>`); a restart pushes no tick again | none |
| plugin-health | tick-phases | feeder, 30 s, changes only | the last tick's phases, a bar | none |
| plugin-health | alerts | agent | findings | finding |
| plugin-panel-truth | panel-diff | agent | the panel's screen against `view.json`: a comparison | summary |
| plugin-panel-truth | mismatches | agent | the count of that comparison | summary |
| plugin-panel-truth | alerts | agent | findings | finding |
| plugin-perf | rss | feeder, 10 s | `ps`, summed per script name | none |
| plugin-perf | cpu | feeder, 10 s | `ps`, summed per script name | none |
| plugin-perf | load | feeder, 10 s | `/proc/loadavg` or `uptime` | none |
| plugin-perf | mem | feeder, 30 s (Linux); agent on macOS | `free -m`; macOS reads `vm_stat`, which needs the user's approval | none (macOS: summary) |
| plugin-perf | top-procs | feeder, 30 s | a `ps` snapshot as a table | none |
| plugin-perf | disk | agent | `du` is a costly read of a slow value (growth a day) | summary |
| plugin-perf | alerts | agent | findings | finding |
| monitor-system-metrics | load | feeder, 10 s (Linux, WSL, macOS); agent on Windows | `/proc/loadavg` or `uptime`; PowerShell needs approval and starts slowly | none (Windows: summary) |
| monitor-system-metrics | mem | feeder, 10 s (Linux); mixed on WSL (the feeder pushes mem-used, the agent win-mem); agent on macOS and Windows | `/proc/meminfo`; the Windows host series needs PowerShell | none (WSL, macOS, Windows: summary) |
| monitor-system-metrics | cpu | agent | the Linux value is the change between two reads of `/proc/stat` | summary |
| monitor-system-metrics | disk, temps | agent | several readers merged into one table, with n/a lines | summary |
| monitor-system-metrics | log | agent | the check's own line | summary |
| monitor-system-metrics | alerts | agent | findings | finding |
| monitor-system-logs | log | agent | each check reads the window since the last one; a follow read (`journalctl -f`, `tail -f`) runs for hours, past the guard's 60 s limit | summary |
| monitor-system-logs | events, counts | agent | counts of each check's window | summary |
| monitor-system-logs | alerts | agent | findings | finding |
| monitor-networking | ping-gw, ping-isp, ping-tN | feeder, every `sample_every` s (30 s), every OS | `ping` (`ping.exe` on Windows) of the gateway, the ISP hop and each internet target: one summary line a sample (loss, RTT min, avg and max); ping exit 1 (no reply) is loss=100, a value | none |
| monitor-networking | ping6-tN | feeder, every `sample6_every` s, only with an IPv6 default route | `ping -6` (`ping6` on macOS, `ping.exe -6` on Windows) of each IPv6 internet target, the same line | none |
| monitor-networking | wifi | feeder, every 60 s, Linux (where `/proc/net/wireless` exists), WSL and Windows; agent on macOS | the Wi-Fi state: `netsh.exe wlan show interfaces` (WSL, Windows: connected, signal, rssi, channel, band, rx, tx), `/proc/net/wireless` (Linux: connected, link, level); on macOS the agent pushes the `system_profiler` read of each check | none (feeder), summary (agent) |
| monitor-networking | ping | agent | the loss and avg series of each target since the last check, one point a target at each check | summary |
| monitor-networking | adapters, dns, path, episodes, log | agent | the adapters with their error growth, the query time of each resolver, the per-hop path read at an episode start (on demand, at most 2 an hour), the loss episodes and their class, and the check's own line: comparisons against the baselines | summary |
| monitor-networking | alerts | agent | findings | finding |
| session monitor | (no preset streams) | agent | its host health is one `cmd:` target the agent judges. Its probes file may declare feeders for engine memory and load1 from `graph: health` (10 s), as plugin-health does | summary, finding |

Per monitor, the write-backs it owes at each wake-up:

| Monitor | Summary | Finding |
| --- | --- | --- |
| plugin-health | the check line: loops, ticks, lock age, tick median s, view age, load, panel RSS | a failed probe (a second loop, a stuck lock, a median full tick over its bar for 15 min (`tick-p50`; one slow tick is none), a stale view, orphans, zombies, panel memory, a panel crash), a dead or silent feeder |
| plugin-panel-truth | the mismatch count and the panel-diff table | each mismatch of the panel against the state (a lane in the wrong group, a stuck or stale mark, counts, pull request lines, an old view) |
| plugin-perf | the check line: top RSS and CPU, load, user processes, zombies; the disk stream | the CPU, RSS, load, process count, user process and disk bars; a dead or silent feeder |
| monitor-system-metrics | the log line and the cpu, disk and temps streams | the CPU, memory, disk, load and temperature bars; a dead or silent feeder |
| monitor-system-logs | the log, events and counts streams | a new critical event, a burst of one provider, the investigate window, a reader that turned n/a |
| monitor-networking | the log line and the ping, adapters, dns, path and episodes streams (and wifi on macOS) | a loss episode (with its Wi-Fi, adapter and path facts), a DNS resolver that failed 3 checks in a row while the pings were clean, a coverage gap, a default gateway other than the rendered one, an MTU fail, the ISP hop found while isp_hop is empty; a dead or silent feeder |

**A quiet wake-up.** When every feeder is ok, every probe is ok, no message came and no finding is new, the check writes its one summary line (to the check log, and to its log stream when it has one) and no narrative: no paragraph per feeder stream, no repeat of unchanged target lines.

### Record classes

| Class | Types | Where |
| --- | --- | --- |
| Appended | `pt`, `pts`, `cell`, `log`, `span`, `alert`, `pctl` | A line in `active.jsonl` |
| State (the last wins) | `table`, `kv`, `bar`, `gauge`, `progress`, `md`, `frame` | `state.json` |
| Meta | `meta` | `meta.json` |

### Schema v1

One JSON object a line. `t` is the type. `ts` is epoch milliseconds or RFC 3339 UTC (`2026-12-04T10:00:00.250Z`); the writer stamps a missing `ts`. A time more than 1 day ahead is dropped. Numbers must be finite. The writer keeps only the known fields of each type.

```jsonc
{"t":"meta","kind":"line","title":"API p95 latency","unit":"ms","series":[{"id":"p95","label":"p95","color":"cyan"}],
 "y":{"min":0},"retention":{"age":"24h"},"thresholds":[{"gte":500,"tone":"amber"}],"style":{"height":6,"format":"si"}}
{"t":"pt","ts":1796400000000,"s":"p95","y":412.5}                      // line, spark, scatter
{"t":"pts","y":{"p95":412.5,"p50":120}}                                  // several series at one time
{"t":"cell","x":"10:05","yk":"pod-a","v":0.7}                            // heatmap
{"t":"bar","cats":{"2xx":9120,"4xx":31}}                                 // bar (state)
{"t":"gauge","v":0.62,"max":1,"label":"disk /"}                          // gauge (state)
{"t":"log","level":"error","src":"api","msg":"upstream timeout","labels":{"pod":"api-7f"}}
{"t":"span","trace":"a1","span":"c3","parent":"b2","name":"GET /orders","start":1796400000000,"end":1796400000120,"status":"ok"}
{"t":"table","cols":["pod","cpu"],"rows":[["api-1","120m"]]}            // state
{"t":"kv","items":{"version":"1.4.2","replicas":"3/3"}}                 // state
{"t":"md","text":"## Rollout\n3 of 3 pods ready"}                       // state
{"t":"progress","done":42,"total":100,"label":"migration"}              // state
{"t":"alert","tone":"red","text":"5xx above 1% for 5m"}                 // any stream
{"t":"frame","text":"<a pre-drawn picture, SGR colours only>"}          // state; see the note
{"t":"pctl","wins":{"1h":{"full-tick":{"p50":2100,"p75":2900,"p95":4800,"p99":6100,"n":60}},"all":{}}}  // pctl; see below
```

- `kind` is one of `line`, `bar`, `spark`, `scatter`, `heatmap`, `gauge`, `log`, `trace`, `table`, `kv`, `md`, `progress`, `alert`, `frame`, `pctl`. Without `--kind` or a meta record, the first record type sets it. A record type that does not fit the kind is dropped (`kind`).
- Tones: `cyan`, `amber`, `red`, `green`, `grey`. `meta.style` keeps only known keys (`height`, `padding`, `format`, `line`, `colors`, `box`, `title_pos`, `unit_pos`, `spark`, `bar`, `gauge`, `heatmap`, `decimals`), finite numbers and text of at most 16 characters.
- `pctl` is one check of command time percentiles (see "The pctl record" below).
- `frame` is accepted by the writer. Whether the pane shows it is decided when the pane's renderers are built; if a frame cannot really be shown there, the writer will refuse frame records.

### The pctl record

One appended record a check: the command time percentiles of a monitor, per window and per command kind. The plugin-health preset of monitors-extended pushes it (stream `op-times`) from the operation time log below.

```jsonc
{"t":"pctl","ts":1797578400000,"wins":{
  "1h": {"full-tick":{"p50":2100,"p75":2900,"p95":4800,"p99":6100,"n":60}, "hook:standup":{"p50":300,"p75":410,"p95":900,"p99":950,"n":7}},
  "all":{"full-tick":{"p50":1900,"p75":2600,"p95":4100,"p99":5600,"n":980}}}}
```

- `wins`: the windows `1h` (the last hour) and `all` (since the monitor's start). The writer keeps only these two, and drops any other key.
- Each window: at most 32 kinds. A kind is `^[A-Za-z0-9:._-]{1,64}$`. Each kind has `p50`, `p75`, `p95`, `p99` (ms) and `n` (the sample count), all finite numbers of 0 or more. A record with any other kind or value is dropped (`pctl`).
- The percentiles are nearest-rank: the value at place `ceil(p / 100 × n)` of the sorted samples.
- A window with no samples is an empty object. The pane says "no samples in this window".

### The operation time log

`${XDG_STATE_HOME:-~/.local/state}/herdr-graph/optime.jsonl` holds one JSON line per timed command (`scripts/src/optime.sh`): `{"ts": <end, epoch s>, "start": <start, epoch s with ms>, "op": "<kind>", "ms": <run time>, "dir": "<lane folder>" | null}`. The start is the end less the run time. The lane folder is `<git common dir>/herdr-graph`; `null` when the command has no single repository. It costs no process: the clock is bash 5 `EPOCHREALTIME` and one appended line. Bash 3.2 times nothing. `HERDR_GRAPH_TICKTIME=0` turns it off with the tick timings. The file keeps its last 20,000 lines.

| Kind | Where | Lane folder |
| --- | --- | --- |
| `full-tick`, `lane-tick` | each tick run (`src/ticktime.sh`, the same `total_ms` as `ticktime.jsonl`) | yes |
| `hook:<name>` | each event hook run (`hook-run.sh`), also a failed or timed-out one | no |
| `agent-hook:<event>` | each client hook of a graph pane (`hook.sh stop`, `prompt`, `ask`, ...), from its start; a pane that is no graph pane's writes none | no |
| `lane-write` | each `lane.sh` command that takes the lane lock (not `show`, `list` and the other reads) | yes |
| `resume` | `resume.sh` (not `--hook`, not `--settings`) | no |
| `close` | `engine.sh close` that ends normally | no |
| `notify` | `notify.sh reconcile` | no |
| `facts-fetch`, `facts-fetch:failed` | `engine.sh facts --refresh`: the GitHub fetch (`ghfacts.sh refresh`), without the tick after it; `:failed` is a backoff, a busy fetcher or an error | no |
| `merge-run`, `merge-run:refused` | `merge.sh run` from start to end, every way it ends: merged, or `:refused` (any other end) | yes |
| `brief-send` | `brief.sh send`, every way it ends | no |
| `panel-refresh` | each refresh of the Ink panel's view that read a changed file, from the look at the files to the new view handed on (`panel/src/source/optime.ts`); a poll that finds no change writes none | no |

`panel-action.sh refresh` (the panel's `r`) only asks the engine loop for new facts and a tick, and returns at once: the tick that follows is a `full-tick`, and the read of its view a `panel-refresh`.

### Caps

| Cap | Value | Over the cap |
| --- | --- | --- |
| One record line, `meta.json`, `state.json` | 4 KiB | Dropped (`size`) |
| One push | 500 records, 256 KiB of stdin | The rest dropped (`batch`) |
| Labels, series | 16 labels of 128 characters, 32 series | Dropped |
| Stream id | `^[a-z0-9][a-z0-9_-]{0,63}$` | Refused (no dot, no slash) |
| Streams a lane | 32 | A new stream evicts the stream idle longest, when idle for 1 h; else refused |
| `active.jsonl` | 1 MiB | Rotated to `old.jsonl`: at most 2 MiB of JSONL a stream |
| A lane folder (every regular file) | `B = min(16 MiB, 128 MiB / L)`, `L` the open lanes with data | Eviction before the write, never a refusal |
| Every lane (`streams/`) | 128 MiB | Open lanes hold at most `L × B`; past it, closed lanes go before their grace, oldest close first |
| Open lanes with data | 64 | The 65th lane's first push is refused (`lane limit`) |

**Eviction.** Under the lane lock, the writer measures the whole lane folder from disk. While its bytes, the batch and a 32 KiB reserve pass `B`, it deletes one JSONL file of the stream with the most JSONL bytes (`old.jsonl` first). The evicted records are counted in `counts.json`.

**Admission.** A lane's first push takes `streams/.admit.lock/` and counts the open lanes. Under the same lock it writes `streams/.pending/<lane>`, so the new lane counts at once: a writer that takes a lane lock from then on reads the new budget. Then every open lane is evicted, under its lane lock, to the budget of the new count. Only then is the lane folder made: a second first push waits on the admission lock and never writes before the eviction ends. The open lanes never pass 128 MiB together. A failed admission leaves no lane folder and no `.pending` entry. A restore does the same before it deletes `.closed`. A `.pending` entry of a stopped writer is cleared by the next holder of the admission lock, at the latest the engine's next pass. The lock order is the admission lock, then a lane lock; nobody takes the admission lock while holding a lane lock.

**The meta under the lock.** The writer reads `meta.json` again under the lane lock and checks the batch against it, so two pushes never set two kinds or lose a meta change. A new stream whose meta would pass 4 KiB writes nothing: no stream exists without its kind.

**Stopped writers.** Every write is one atomic step: an append, or a temporary file and a rename. The next push repairs what a stopped writer left: it removes temporary files of dead writers and ends a cut line with a newline (the pane skips that line).

### Retention

The engine runs one pass a tick, inside the tick budget, under each lane's lock (a busy lane waits for the next tick):

- It repairs the lane, as a push does.
- An `old.jsonl` older than the stream's age is deleted. A stream whose newest file is older than its age is deleted. The age is `meta.retention.age` (read as decimal: `08h` is 8 hours), else 24 h, or 7 d for `log` and `trace`.
- Each open lane is evicted to its budget `B`.
- A DONE lane keeps its streams.
- At the close, the lane's folder gets `.closed`: its streams are read only and leave the open count. The folder goes 24 h after the close, sooner when `streams/` passes 128 MiB. The marker is written and deleted only with the admission lock and the lane lock held. A lock busy past 10 s leaves the streams as they were and prints one line (`STREAMS OPEN`, `STREAMS READ ONLY`); the engine's pass tries again each tick. `restore.sh` deletes `.closed` while fewer than 64 lanes hold data; past that, the engine opens them when fewer do, or they go at the end of their grace.
- `lane.sh rename` moves the folder; it refuses when a folder of the new name exists.
- An open lane folder with no stream for 1 h, and a folder of no lane after 24 h, are deleted.

### Sanitizing

At write, for every text value and key: whole escape sequences are removed (CSI, OSC, DCS, SOS, PM, APC, two-character `ESC x`; a sequence cut at the end is removed to the end), then C0 and C1 controls and DEL (`\n` stays only in `md` and `frame` text; a tab becomes 4 spaces), then bidi controls and zero-width characters. Then secrets are masked (the mask of `monitor.sh mask`), and the 4 KiB cap is checked on the result. The one exception: a `frame` keeps SGR sequences (`ESC [` digits and `;`, at most 32, then `m`). OSC 8 links, OSC 52 clipboard writes, title changes, cursor moves and their fragments never reach the disk.

### What the pane shows

- `D` on a monitor row of the graph panel opens or closes the data pane (`panel-action.sh data-toggle`). It runs the panel bundle with `--data` in its own process and sets its own terminal title, `herdr-graph-data`.
- Tabs: `All` (one section per monitor: its name, stream count, last update and dropped records, then its streams), then one tab per monitor with a folder in `streams/lanes/`. A closed monitor whose data is in its grace shows `(closed)`. The pane opens on the monitor selected in the graph panel, else on `All`.
- The pane finds streams by listing the folders (no index): an `fs.watch` and a poll every 1 s on `streams/lanes/`, on each lane's `s/` and on each stream folder. A change is on screen within 1 s, also with the poll only (`--poll-only`, or a file system without watch).
- A stream of a marked lane is `protected` (locked until `r` reveals it for 5 minutes) or `released` (`class.json`; references/data-rules.md, "Monitor marks"). `--from-read` on a push names the feeder's read for a release.
- It reads `meta.json`, `state.json`, then `old.jsonl` and `active.jsonl`, and afterwards only the appended bytes (by inode and offset, so a rotation repeats no line). It keeps the last 2,000 raw points a series and a 1-minute summary (24 h), the last 2,000 log lines and the last 50 alerts. A deleted file keeps what was read, labelled `older data deleted (lane cap)` or `(age)`.
- Text kinds are drawn: `kv`, `table`, `log` (filter, lowest level, follow), `md`, `progress`, `alert`.
- `pctl` is drawn as a table: one row per command kind, columns p50, p75, p95, p99 and n, of the newest check. Each value has a small bar on one shared scale (from 0 to the largest value, at least 7 s, in whole seconds), with the 5 s target as a marked line (`┃`). A value over 5 s is red and marked `!`; from 2.5 s to 5 s amber and marked `^`. With n under 20, p95 and p99 are dim and marked `~`. Under the table, for the selected row (`>`), a sparkline of p50 (`█`) and p95 (`▒`) over the checks, with the 5 s line (`─`). `J` and `K` move the row, `h` switches the window (last hour, since the start). A narrow card drops the bars first, then shortens the kind names. The details tab of the monitor shows the first row and the last hour.
- Chart kinds are drawn too: `line` (on `asciichart`, at most 4 series with a legend, y labels, the time axis below; or `"style":{"line":"braille"}`), `spark` (one row a series), `bar`, `gauge` (its tone from `thresholds`), `heatmap` (a row per `yk`, a column per `x`), `scatter` (braille dots). A chart draws the window's raw points where they cover it, else the 1-minute summary, downsampled to its width with the min and the max of each column, so a spike stays visible. `w` changes the window. A chart card is as tall as its `style.height` asks (8 by default); `Enter` zooms it to the whole pane.
- The look of every chart is in `panel/src/model/chart-style.ts`; `meta.style` overrides its names per stream (`height`, `padding`, `format` `auto` `fixed` `si`, `decimals`, `colors`, `line` `asciichart` `braille`, `box`, `title_pos` `top` `bottom`, `unit_pos` `title` `label` `none`, `spark`, `bar`, `gauge`, `heatmap`). The pane ignores any other key or value. `node panel/dist/panel.mjs --data --mock-streams` draws every chart kind from a fixture, with no repository, to see a look change.
- The user's Look (the graph panel's Look popup, `V`; `panel-ui.json` key `look`) picks a style per chart kind: line `today` `axes` `area` `area+axes`, bars and gauges `today` `eighths` `eighths+pie`, spark `today` `marks`, heatmap `today` `ramp`. Precedence: today's look, then the Look, then the stream's `meta.style`: a key the stream sets wins. `marks` reads `thresholds`: `≥n` shows the smallest `gte` in its tone, and each cell takes the tone of the highest `gte` it reaches. The data pane reads `look` at start and on each change of the file; it writes nothing.
- Each graph panel writes its selection to `${XDG_STATE_HOME}/herdr-graph/data-select/<its pane id>.json` (`HERDR_PANE_ID`), else to `tab-<its tab id>.json` (`HERDR_TAB_ID`). Herdr 0.9.5 sets both in a plugin pane. Its data pane follows only that file: the pane file (`DATA_SOURCE`), else the tab file (`DATA_TAB`). It opens on the monitor that file names, so the Herdr action (no lane) opens on the selected monitor too. With neither id, the data pane keeps the lane it opened with.
- A popup (a tab under 197 columns): Herdr 0.9.5 gives it no pane id, lists it in no pane list, gives it no keys and allows one at a time. `panel-ink.sh` records its pid in `data-popup.pid`, and `data-toggle` (`D`, the action) ends that process, only while it runs the data pane bundle; Herdr then closes the popup. The popup shows over the tab on screen, so `restore` never opens one: it logs `not reopened as a popup` in `data-pane.log`.
- The grid scrolls by whole rows. A stream whose files are still being read shows `loading <stream>…`. `p` freezes the picture: records still arrive, and they are drawn when `p` is pressed again.

## Waiting, per client

Never a foreground sleep loop.

| Client | How the agent waits between checks |
| --- | --- |
| Claude Code | the Monitor tool, or a background command (`run_in_background`) that wakes it when it ends |
| Codex | one shell call per check with its own timeout (`sleep 300`), never a loop that holds the turn for hours |
| OpenCode | the same as Codex |
| Antigravity (`agy`) | a command that goes on as a task (`sleep 300`); its end wakes it |

Feeders do not depend on the client: the engine starts them with bash, and `feeder.sh check` is one bash command in Claude Code, Codex and OpenCode alike.

## Not in this lane

- A state spec with stages, all-of, any-of and stable-for (`monitor.sh eval`), and presets for common systems: later phases.
- A per-node last-progress time recorded by the engine.
- A comparison of the rendered side panel with `view.json`.
