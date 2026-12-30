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

