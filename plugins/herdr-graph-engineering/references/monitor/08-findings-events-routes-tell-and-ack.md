## Findings: events, routes, tell and ack

The monitor never writes to NEEDS YOU. **The orchestrator alone decides whether a finding reaches the user.**

1. The monitor raises a finding: `monitor.sh finding raise --monitor M --id F3 --symptom "..." --evidence "..." --action "..." --tier safe|user --confidence low|medium|high --undo "..."`. It is an event `monitor-finding F3` (`notify.sh monitor-finding`) that wakes the orchestrator; its message carries the lane, the reason and the id, never the monitor's text. A second raise prints `ALREADY` until the finding is routed.
2. The orchestrator reads it (`monitor.sh status --monitor M`), checks the evidence and routes it, which also ends the event: `monitor.sh finding route --monitor M --id F3 --to act|user|dismiss --note "..."`.
   - `act`: recorded with `decide.sh`, with AFK on and off (`--class` names the class of the action; a finding of tier `user` needs it).
   - `user`: only with a reason of `needs-person.md` (`--person REASON`): one NEEDS YOU question (`lane.sh ask --kind finding`; a later round gets its own question). Its text is plain, in this order: what is wrong (the symptom), why it matters, 2 or 3 numbered options with the recommended one first (also offered as answer choices), then short details (at most 2 evidence lines, the confidence and the orchestrator's note) and a pointer to the findings file for the full evidence. With no proposed action, the options are "start a fix lane" and "dismiss".
   - `dismiss`: the note, which the monitor reads.
3. The orchestrator tells the monitor what it did, `monitor.sh finding ack --monitor M --id F3 --did "..."`, or tells it anything, `monitor.sh tell --monitor M --text "..." [--now]`. The monitor reads both at its next check (`monitor.sh inbox`), or at once with `--now` (report-now).
4. At its next check the monitor tests whether the action worked. It clears the finding (`monitor.sh finding clear`, which withdraws an open question of it) or raises it again with the new evidence: a new round, a new event.
5. With AFK on the routing is the same; `--to user` is a question that waits under NEEDS YOU.

Which route, when:

| Route | When |
| --- | --- |
| `act` | the evidence holds, and you may take the action: a retry, a rerun of a gate, a prompt to the lane's own agent, a follow-up brief, a fix lane. Pass `--class` |
| `user` | the action has a reason of `needs-person.md` (it costs, it does not come back, the user reserved it), or a refused or `NEEDS APPROVAL` probe (the user approves that exact command once: `monitor.sh allow --cmd "..." --words "<their words>"`). Write the note in your own words, TL;DR first, with your recommendation |
| `dismiss` | the evidence does not hold, or the symptom is normal (an idle agent while its gate runs); the note says why |

Every step is appended to `<git common dir>/herdr-graph/reports/M-findings.md`. A fix lane can take that file as its brief.

No finding holds the lane out of DONE. When every target met its until and the final report passed, the lane moves to DONE, as after a STOP (below). A finding question the orchestrator routed to the user stays open and shows the lane under NEEDS YOU until the user resolves it. The row count of the panel (`find`) is the number of findings the file raised and did not clear: `monitor.sh findings --monitor M --count`.

