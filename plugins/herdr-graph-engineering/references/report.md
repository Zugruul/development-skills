# Report

Every time the orchestrator reports on the lanes (after a change, when the user asks, when it stops), it prints the output of `bash "<plugin>/scripts/status.sh" --text` unchanged inside one fenced code block, then at most a few lines of prose.

```text
NEEDS YOU (1)
  why-sync-slow  investigate  investigate ?
    ? Which environment, staging or production?
    last: 2026-11-26T10:42:07Z question from investigate: Which environment, staging or production?
WORKING (1)
  task-rate-limit  solo  impl ✓ → tests ⟳ retry 1/3
    goal: tests: Gate passes: npm test
    last: 2026-11-26T10:40:12Z tests failed, retry impl 1/3
```

- Sections in this order, each with its count; empty ones are left out:
  - `NEEDS YOU`: only while a decision waits that only the user can give (an open question other than the cleanup one, a question an agent asks, a dialog or block on a node). A finished step, a `changes` verdict, a stopped or gone agent, a merged pull request, cleanup readiness and reminders are never enough.
  - `PLANNING`: planning, and reviews and approval of the lane's own plan. `WORKING`: changing code. `REVIEWING`: review rounds, and review lanes. `MERGING`: a pr or merge step, a rebase, merge-back or conflict, a gate after review, and a finished lane whose agent is not disposed of. `WAITING TO MERGE`: an unfinished lane with nothing left but the merge, with `merge.sh`'s reason; it takes the place of its stage. `MERGED`: the lane's own pull request merged, whatever its node states, until the lane is `DONE`.
  - `DONE`: finished and its agent disposed of. `CLOSED` (names only): its worktree was removed.
- One entry per lane: name, pattern, the lane's goal (`goal: <node>: <text>`, or `last goal <node>: <text> · <result>` when none is open after a failure or a stop; none for a done lane), the node chain (`✓` done, `⟳` running, `✗` failed, `?` waiting on a person, `·` waiting), retries as `retry n/max`, the open question, file references, and the last history line.
- Below the block, in prose: what changed since the last report, and for each `NEEDS YOU` lane the exact question and what the user can answer.
- Facts come from the lane files and Herdr. A lane is finished only after its done checks passed, never because an agent said so. Say "claimed" for anything you did not check.
