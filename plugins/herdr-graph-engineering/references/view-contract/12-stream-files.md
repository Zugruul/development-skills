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

