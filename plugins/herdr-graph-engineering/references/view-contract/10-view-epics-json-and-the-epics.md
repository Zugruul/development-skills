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

