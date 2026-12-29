## The files

`<lane dir>` is `<git common dir>/herdr-graph` of a repository (`scripts/panel-sources.sh` lists them).

| File | Holds | Writer | Schema |
| --- | --- | --- | --- |
| `<lane dir>/view.json` | One entry per lane, open and closed, in full | `engine.sh write_view` (`src/view.sh` `view_build`, `view_cache_assemble`), each tick | `view` |
| `<lane dir>/view-panel.json` | The same lanes; a CLOSED lane only as its summary | `engine.sh write_view` (`src/view.sh` `view_slim`), right after `view.json` | `viewPanel` |
| `<lane dir>/view-repos.json` | The live orchestrators, the closed-keep of each repository and the state of the GitHub facts | `engine.sh write_view`, right before `view.json` | `viewRepos` |
| `<lane dir>/view.d/<file>.json` | One lane's `view.json` entry, one line | `engine.sh write_view` (`src/view.sh` `view_d_write`), right after `view.json`, only when the entry changed | `view` (an item) |
| `<lane dir>/view.d/index.json` | The file, hash, section and size of each lane, in `view.json` order | `engine.sh write_view`, after the lane files, only when it changed | `viewIndex` |
| `<lane dir>/view.seq` | One number, raised after each write of `index.json` | `engine.sh write_view`, after `index.json` | none |
| `<lane dir>/view-epics.json` | The counts per epic ([The epics](#view-epicsjson-and-the-epics)) | `engine.sh write_view` (`src/epics.sh` `epics_view_write`), after `view-panel.json`, only when it changed | `viewEpics` |
| `<lane dir>/streams/lanes/<lane>/s/<stream>/class.json` | The data rules class of a stream of a marked lane | `monitor.sh push` (`src/stream.sh`) | none |
| `<lane dir>/streams/lanes/<lane>/s/<stream>/meta.json` | The meta record of a data stream | `monitor.sh push` (`src/stream.sh`) | `streamMeta` |
| `<lane dir>/streams/lanes/<lane>/s/<stream>/state.json` | The latest state record of a data stream | `monitor.sh push` | `streamState` |
| `<lane dir>/streams/lanes/<lane>/s/<stream>/active.jsonl`, `old.jsonl` | The appended records, one per line | `monitor.sh push` | `streamRecord`, each line |

The engine also writes `view-closed.json`, `view-closed-slim.json` and `view-closed.idx` (the cache of the closed lanes, `docs/engine.md`). These files are for the engine only. A front end does not read them.

A front end also reads files that are not in this contract: the session files (`$XDG_STATE_HOME/herdr-graph/sessions/*.yaml`, NEEDS YOU and NOTES; each writer of a session file (`session.sh`, `decide.sh`, through `write_session` in `src/common.sh`) writes `<session>.json` beside it after each write, with the same data, for a reader with no YAML parser), the facts fetcher's `gh/status.json`, `panel-ui.json`, the data mark in a cleared lane's file (`closed/cleared/<lane>.yaml`, `<lane>.2.yaml`, ...: the lines of the top-level keys `created` and `data`), and a report file that a node names. `panel/README.md` names them.

