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

