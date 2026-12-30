## Monitor marks

A monitor lane reads outside systems with probes and feeders (references/monitor.md). When a read reaches a marked vendor or source, its text can hold protected data. These rules keep that text out of the orchestrator, the findings and the data pane.

### The match

`data-rules.sh check --match READ --key M/P [--approved]` matches one read against the marks:

1. Any read matches a vendor or source with a `match.hosts` name that its text holds as a host name (`api.datadoghq.com` holds `datadoghq.com`).
2. An `mcp:` read matches a `match.mcp` server name.
3. A `cmd:` read matches a `match.commands` word: the command word of any part of the command, wrappers such as `env` and `timeout` skipped, by its base name.
4. A `cmd:` read with a `declared.probes` entry for `M/P`, whose `cmd_sha256` is the hash of the command, adds the marks of its `reads` (none adds nothing).

It prints `MATCH <tags> <names>`, or `NO MATCH <read>`. With `--approved` (a command the user approved with `monitor.sh allow`) and any mark in the rules, a command that matches nothing and has no `declared.probes` entry prints `UNDECLARED PROBE M/P: ...` and exits 6: the guard cannot see where an approved tool reads, so it fails closed. Declare it with `data-rules.sh declare --probe M/P --reads none|NAME --cmd CMD`.

### Probes

`monitor.sh probe` runs the match before each `cmd:`, `http:`, `mcp:` and `page:` read (`src/probe.sh probe_mark`):

1. A match marks the monitor lane first (`lane.sh mark`, add only), with the tags and `monitor read <probe>: <names>`.
2. The read runs only when the session's profile (`HERDR_GRAPH_PROFILE`) may handle the tags (`check --profile`). Else the probe line is `refused`, with `PROTECTED READ <read>: it reaches <names> (<tags>), and this session (profile P) may not handle it`. An agent on an allowed profile reads it.
3. `UNDECLARED PROBE`: the probe line is `refused`, and nothing runs.
4. The text of a matched read always goes through the placeholders (`data-rules.sh scrub`), in every state. A saved read (`save: true`) holds that text. The probe line's evidence is only a pointer: `protected (<tags>): see reads/<lane>/<file>`, or `protected (<tags>): the read is not kept in the line`. The value goes through the placeholders too; a number stays a number.
5. `monitor.sh finding raise` on a marked lane sets the evidence to `protected (<tags>): see reads/<lane>`, and puts the symptom, the action and the undo through the placeholders.

### Feeders and streams

A feeder is bash with no model, so it needs no profile. Its read still marks the lane before it runs (`feeder.sh`, with `PROBE_NO_PROFILE=1`), and it passes its read to each push (`--from-read`).

`monitor.sh push` to a stream of a marked lane gives the stream a class, in `class.json` in the stream folder (`{class, tags, lane}`; `lane` is the creation time of the lane that wrote it):

| The push | Class | What is written |
| --- | --- | --- |
| `--from-read READ`, and a `declared.releases` entry `<lane>/<stream>` whose `read_sha256` is the hash of `READ` | `released` | Only `pt`, `pts`, `gauge` and `bar` records, with series names, labels and categories from the entry's `labels`, and a title, unit and series in `labels`. Anything else: `PROTECTED TEXT ...` (exit 6), nothing written, and a feeder stops. |
| any other push | `protected` | Every text through the placeholders first: the records (`scrub --json` keeps a JSON record's shape and scrubs its keys and its string values at every depth: bar categories, series names, `kv` keys, labels and attributes), the title, the unit and the series names. Two keys that become one placeholder merge: their values add when both are numbers, else the last one stays. |

A stream of a lane with no mark has no `class.json` and is written as before.

The push writes `class.json` before the stream's meta, records and state. So a push that stops halfway leaves a stream with its lock, or a class with no records.

A release opens only the records that it names:

- A `released` push to a stream that holds other records is refused (`REFUSED: released push: ...`, exit 6), with nothing written. Other records are protected records, records with no class, and records of another lane of that name. To release that stream, delete it (`monitor.sh streams --monitor M --drop S`) and push again, or release another stream.
- A push that is not released locks a `released` stream again, before its text. No later release opens it.
- A `released` class ends with its lane: when a new lane takes the name, the class of the earlier lane opens nothing.

A push to a lane whose file cannot be read is refused: its data mark is not known.

### The data pane

The data pane locks a `protected` stream: its card and its zoom show only `protected (<tags>) · r reveals it for 5 minutes`. `r` on the focused stream reveals it for 5 minutes; `r` again, or the end of the 5 minutes, locks it again. A `released` stream shows as before, with `released` on its title line.

The rule behind the lock: when it is not certain that text is free, it stays locked. A stream shows without a reveal only in two cases:

- Its class is `released`, and the lane that the class names is the last lane of that name.
- It has no `class.json`, and no data mark holds for it.

So a stream also locks when `class.json` holds no class that can be read, and when it has data from before the lane's mark. `r` reveals each of them in the same way.

A locked stream shows only its lock line: no title, no unit, no kind and no counts. This holds in the grid, the zoom and the data tab of the details. A lock that comes while the pane is paused applies at once; the data stays frozen.

The scripts use the same rule (`src/stream.sh`; one table of cases, `tests/fixtures/stream-lock.json`, runs against both):

- `monitor.sh streams --show S` refuses a locked stream (exit 6) with the same words, and prints no part of it.
- `monitor.sh streams` and `--json` show the lock in place of the kind and the title. The record count, the bytes and the times stay.

A streams folder goes by the lane's name, and a new lane can take the name of a closed or cleared one. These marks hold for a stream:

- The mark of the open lane, for every stream of the name.
- The mark of the lane that the stream was made in: the last lane of the name made before the stream. So a plain lane has no lock from an earlier lane with a mark, also after it closes.
- Every mark of the name, when the creation time of the stream, or that lane, is not known.

The pane reads the lanes from `view-panel.json`, else `view.json`. A cleared lane is in no view, so the pane reads its file in `closed/cleared/`. A close never overwrites the closed file of an earlier lane of the name: that file moves to `closed/cleared/` first.

What cannot be read counts as marked: a lane file, a cleared file, the folder of the cleared files, a view that was never read, and a stream whose lane has no file. The pane tries a failed read again at each pass, so the lock goes when the read works. A cleared file cannot be read when it is not whole YAML of the form that the scripts write, or when it names no lane. The pane has its own strict reader for it (`panel/src/model/lane-yaml.ts`), which refuses each file that `yq` refuses.

A `released` class that an older plugin version wrote names no lane. Its stream shows as locked until the next released push. That push writes the lane into the class when the stream is no older than the lane and all its records pass the check of the release; a running feeder does it with no step of yours. Else the push is refused as above. On a closed lane no push comes: the stream stays locked until its grace ends, and `r` reveals it.

While a reveal is on, the pane writes `${XDG_STATE_HOME}/herdr-graph/data-reveal/<pid>.json` (`{lane, stream, until}`) before it draws the stream, and removes it at the end and when the pane exits. A `panel:` probe is `refused` while any such file is in force (a file that does not parse counts as in force). So no agent reads a revealed screen.

### Cross-lane watchers

- `view.json` carries a marked lane's tags (`data.tags`), never where they came from.
- The session monitor never watches a marked lane (`session-monitor.sh targets`). Its `health` prints `protected lanes not watched: N`, with no lane names.
- The `plugin-panel-truth` preset of monitors-extended leaves marked lanes out of its row reads.

