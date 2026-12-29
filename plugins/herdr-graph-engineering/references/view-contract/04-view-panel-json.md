## view-panel.json

`view-panel.json` holds the same lanes as `view.json`, in the same order.

- An open lane is as in `view.json`.
- A CLOSED lane is its summary (`$defs/laneSlim`), with `slim: true`. The summary leaves out a field that is null. `idea`, `why` and `question` have at most 200 characters. `prs` keep only the checks that do not pass. `nodes` keep only `node`, `status`, `runs_total` and the times of the newest 10 finished runs. `costs` keep only their totals.
- A front end reads `view-panel.json` while it exists and is at most 30 s older than `view.json`. Else it reads `view.json`. The engine writes `view-panel.json` some seconds after `view.json`: a front end that already shows it may wait up to 30 s for the new one. The panel reads at most 8 MiB of a view file: when `view.json` is larger, it keeps the older `view-panel.json` and says so on the screen.
- For the full record of a CLOSED lane, a front end reads the lane's file in `view.d/` (found by `index.json`) when that file agrees with the summary, else the lane's entry in `view.json`. A lane file can be old: a tick that does not get the lock of `view.d/` writes none, and `HERDR_GRAPH_VIEW_D=0` stops the writes and keeps the files. Compare the fields that the summary copies, and the first 200 characters of `idea`, `why` and `question`; leave out `gh`.
- The scripts read only `view.json`.

