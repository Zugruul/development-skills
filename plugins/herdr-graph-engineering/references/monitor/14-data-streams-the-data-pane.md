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
- A stream of a marked lane is `protected` (locked until `r` reveals it for 5 minutes) or `released` (`class.json`; references/data-rules/13-monitor-marks.md, "Monitor marks"). `--from-read` on a push names the feeder's read for a release.
- It reads `meta.json`, `state.json`, then `old.jsonl` and `active.jsonl`, and afterwards only the appended bytes (by inode and offset, so a rotation repeats no line). It keeps the last 2,000 raw points a series and a 1-minute summary (24 h), the last 2,000 log lines and the last 50 alerts. A deleted file keeps what was read, labelled `older data deleted (lane cap)` or `(age)`.
- Text kinds are drawn: `kv`, `table`, `log` (filter, lowest level, follow), `md`, `progress`, `alert`.
- `pctl` is drawn as a table: one row per command kind, columns p50, p75, p95, p99 and n, of the newest check. Each value has a small bar on one shared scale (from 0 to the largest value, at least 7 s, in whole seconds), with the 5 s target as a marked line (`┃`). A value over 5 s is red and marked `!`; from 2.5 s to 5 s amber and marked `^`. With n under 20, p95 and p99 are dim and marked `~`. Under the table, for the selected row (`>`), a sparkline of p50 (`█`) and p95 (`▒`) over the checks, with the 5 s line (`─`). `J` and `K` move the row, `h` switches the window (last hour, since the start). A narrow card drops the bars first, then shortens the kind names. The details tab of the monitor shows the first row and the last hour.
- Chart kinds are drawn too: `line` (on `asciichart`, at most 4 series with a legend, y labels, the time axis below; or `"style":{"line":"braille"}`), `spark` (one row a series), `bar`, `gauge` (its tone from `thresholds`), `heatmap` (a row per `yk`, a column per `x`), `scatter` (braille dots). A chart draws the window's raw points where they cover it, else the 1-minute summary, downsampled to its width with the min and the max of each column, so a spike stays visible. `w` changes the window. A chart card is as tall as its `style.height` asks (8 by default); `Enter` zooms it to the whole pane.
- The look of every chart is in `panel/src/model/chart-style.ts`; `meta.style` overrides its names per stream (`height`, `padding`, `format` `auto` `fixed` `si`, `decimals`, `colors`, `line` `asciichart` `braille`, `box`, `title_pos` `top` `bottom`, `unit_pos` `title` `label` `none`, `spark`, `bar`, `gauge`, `heatmap`). The pane ignores any other key or value. `node panel/dist/panel.mjs --data --mock-streams` draws every chart kind from a fixture, with no repository, to see a look change.
- The user's Look (the graph panel's Look popup, `V`; `panel-ui.json` key `look`) picks a style per chart kind: line `today` `axes` `area` `area+axes`, bars and gauges `today` `eighths` `eighths+pie`, spark `today` `marks`, heatmap `today` `ramp`. Precedence: today's look, then the Look, then the stream's `meta.style`: a key the stream sets wins. `marks` reads `thresholds`: `≥n` shows the smallest `gte` in its tone, and each cell takes the tone of the highest `gte` it reaches. The data pane reads `look` at start and on each change of the file; it writes nothing.
- Each graph panel writes its selection to `${XDG_STATE_HOME}/herdr-graph/data-select/<its pane id>.json` (`HERDR_PANE_ID`), else to `tab-<its tab id>.json` (`HERDR_TAB_ID`). Herdr 0.9.5 sets both in a plugin pane. Its data pane follows only that file: the pane file (`DATA_SOURCE`), else the tab file (`DATA_TAB`). It opens on the monitor that file names, so the Herdr action (no lane) opens on the selected monitor too. With neither id, the data pane keeps the lane it opened with.
- A popup (a tab under 197 columns): Herdr 0.9.5 gives it no pane id, lists it in no pane list, gives it no keys and allows one at a time. `panel-ink.sh` records its pid in `data-popup.pid`, and `data-toggle` (`D`, the action) ends that process, only while it runs the data pane bundle; Herdr then closes the popup. The popup shows over the tab on screen, so `restore` never opens one: it logs `not reopened as a popup` in `data-pane.log`.
- The grid scrolls by whole rows. A stream whose files are still being read shows `loading <stream>…`. `p` freezes the picture: records still arrive, and they are drawn when `p` is pressed again.

