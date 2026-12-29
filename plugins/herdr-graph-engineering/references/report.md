# Report

Every time the orchestrator reports on the lanes (after a change, when the user asks, when it stops), the report starts with a **TL;DR of 1 to 3 lines**. It gives the state of **every open lane**, and whether anything needs the user. NEEDS YOU lanes are always named, each with its short question (`Needs you: <lane> — <short question>`), or the line says `Nothing needs you`. The other lanes are grouped by section, and **every group names its lanes** (`working: a, b, c, d · reviewing: e, f · done: g, h, i`); a count alone is not enough. CLOSED lanes are left out. A lane that changed since the last report is marked (`b: tests passed`).

When the names do not fit in 3 lines, write each group as its count, its first lanes and "+N" (`working (12): a, b, c +9`). Then the `status.sh --text` block always follows in the same report: it lists every lane under its section, so the mapping stays one scroll away. The panel shows the same mapping.

Example: `Needs you: cancel-thanks-resched — link the config repo? · working: ui-split, rate-limit (tests passed) · merged: auth-fix · done: a, b, c`.

Under the TL;DR, write only what changes what the user would do; they can ask for more. The output of `bash "<plugin>/scripts/status.sh" --text` follows unchanged inside one fenced code block when a lane changed section, when the user asks for the picture, when the TL;DR uses "+N", or when you stop; otherwise leave it out and say "full picture: ask, or the panel".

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
- A running gate: its `status.sh` progress line; a finished one: its failed tests and checkout changes.
- The exact question and its detail stay in the dialog and the details file (running/04-when-an-event-arrives.md, "Question dialogs"), not in the report.
- Facts come from the lane files and Herdr. A lane is finished only after its done checks passed, never because an agent said so. Say "claimed" for anything you did not check.

## Measuring

When the user asks how the lanes went overall, run `bash "<plugin>/scripts/measure.sh" --repo <dir>` for each repository and print it in a code block: per lane the outcome, minutes, retries, questions and failures; totals per pattern. Point out what stands out (a pattern that always needs the user, retries that run out) and let the user decide what to change.

## A finished review

When a review node records (`pass`, `changes` or `fail`, the event `finished-<result>` of a `reviewer` or `pr-reviewer` node), the report shows its summary block. Write the TL;DR line first, then print the output of `bash "<plugin>/scripts/review-table.sh" --repo <dir> --lane <lane> --node <node>` as it is: do not rebuild, reorder or shorten it. It holds the repository, the lane, the node and round, what was reviewed (the pull request or the file, at its head commit), the verdict and the counts per severity, what the engine does next (for example `review asked for changes, retry plan 1/2`), and the findings table:

```text
Review finished: repository `development-skills` · lane `multi-server` · node `review`, round 1
Reviewed: file `<report path>` at `0a46eaee`
Verdict: changes · 2 critical, 6 major, 0 minor
Next: review asked for changes, retry plan 1/2

| # | Severity | Finding |
| --- | --- | --- |
| 1 | critical | Endpoint identity can select the wrong server |
```

The block comes from the reviewer's `<report>.summary.json` (`review-brief.md`, "Summary table"). Without that file it falls back to the report's `### ` headings and `Severity:` lines, and its last line says it fell back: keep that line. An event carries no text of an agent (`notify.sh`), so the script reads the block; the panel shows the same table under "Last review" in the lane's info tab.
