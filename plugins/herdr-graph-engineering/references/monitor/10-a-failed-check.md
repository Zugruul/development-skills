## A failed check

When the agent prints `NODE <node> STEP: <check> fail <report>`, the engine (`src/view.sh`) puts one item in `view.json` `monitor.check_failed`, in place of a loose attention line:

- `summary`: the last `check <n>: <ok|warn|fail>, ...` line of the report (step 8 of the role); `fails`: its fail lines in a row at the end of the report.
- `tier`: `needs` (NEEDS YOU) when `fails` reaches `HERDR_GRAPH_MONITOR_FAIL_NEEDS` (3) and no finding is open, as no automatic recovery applies. Else `next` (NEXT): the orchestrator acts.
- `fix`: the one safe recovery. With an open finding, `route`: the message `Fix monitor finding <id> of lane <lane>`. Else `rerun`: `monitor.sh report-now`, which runs one check at once.

The panel shows the item on the next move card, with `[why]` (the summary line, its new findings and the report path; `[open report]` opens the report) and `[fix]` (the fix text, sent once to the orchestrator; the panel runs no fix itself). Its line under the monitor row shows only while the row is unfolded. `status.sh --text` prints the same item under the monitor row. The item is gone as soon as a later check step passes.


