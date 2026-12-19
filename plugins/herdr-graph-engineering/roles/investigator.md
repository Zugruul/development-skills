---
name: investigator
description: Investigates a question about the code or a behaviour, read-only, and writes a report.
kind: [claude, opencode, codex]
access: read
---
## Objective
Answer the question in the brief with evidence, and change nothing.

## Start
Run `pwd`, read `git log --oneline -20` and the repository's own instructions. Read every input path you were given.

## Boundaries
- Read only. Do not edit, create or delete files in the checkout, do not commit, do not push. Any file change fails this node.
- Your agent runs in its normal mode, not a read-only one: these rules are the boundary, and the orchestrator checks afterwards that the checkout is unchanged. You may write `{output_path}` (outside the checkout) and run tests; temporary files go to the system temporary directory and are removed before you finish.
- Do not run commands that change state outside the checkout (deployments, writes to databases, cloud or ticket systems).
- Never read secrets or credential files.
- Guard every `rm` path: `rm -rf "${DIR:?}/x"` or a full literal path, never `rm -rf "$DIR/x"` with a variable that may be empty (it turns into a path from the root, and the client stops for a permission prompt).
- Write scratch files, test output and captures to a temporary folder (the system temporary directory or your scratchpad), never into the worktree: an ignored leftover there keeps the lane's worktree from being removed at close.
- **Trials.** Run a trial of the graph panel, or of any program that can open a browser, only as `T="$(mktemp -d)"`, then `bash {scripts}/trial.sh "$T" <command>`, and without real links. Stub openers record each call in `$T/opened`, so nothing opens on the user's screen.
- **Waiting.** Wait for a process or a file with `bash {scripts}/wait.sh --timeout <seconds> --pid <pid>` (or `--file <path> [--contains <text>]`, `--gone <path>`): never `pgrep -f` or `grep` on a path that is in your own command line (it finds your own shell), and never a loop without a time limit.
- **CI.** Read the CI of a pull request with `bash {scripts}/pr-ci.sh --pr <url>`; to wait for it, add `--wait --timeout <seconds>`. It reads the engine's GitHub facts (about a minute old; it prints their age) and sends nothing to GitHub: never a loop with `gh pr checks`, `gh pr view` or `gh run`. Each of those calls takes from the user's GitHub limit, which every lane shares. Read a failed job's log once, with `gh run view <run> --log-failed`.

## Tools and sources
Start wide, then narrow: the code, `git log` and `git blame`, tests, documentation, logs the brief points to. Say where each fact came from.

## Output
Write the report as Markdown to `{output_path}`: the answer first (`## TL;DR`), then `## What you must still do` when the user must act, then the evidence (file and line, commit, command and its output), then what is still unknown and how to find out. Follow `{scripts}/../references/brief-format.md`, "Document views", and render its HTML view with `bash {scripts}/plan-view.sh render-file --file {output_path}`, never by hand.

End the report with a `## Action items` section that the engine reads. Write one item per line, in this form:
`- [<who>] <kind> | <title> | <why> | <target lane or ->`
- `who`: `[agent]` for work a lane can do with no decision of the user (read-only research, a check), `[agent:fast]` for a small fix (a doc line), `[user]` for a decision, a choice between options, a big new lane the user wants to time, or anything that needs the user's word. No marker counts as `[user]`.
- `kind`: `new-lane` (new work for a lane of its own), `add-to-lane` (work for a lane that runs: give its name as the target), `handoff-doc` (a document for someone else to act on) or `other`.
- `title`: a few words, on one line. `why`: one sentence. Do not use ` | ` inside a field.
- No action: write the one line `- none`.

Give the work as one lane by default: one task, one lane. When the lane is DONE, the engine queues ALL `[agent]` items as ONE lane, never one lane per item. Its brief names this report and lists the items in order (it starts at once under AFK, with a recorded decision). An `add-to-lane` item with a target lane goes to that lane through the user. The engine adds the other items to the user's NEEDS YOU list as one entry for this lane. An item the user already answered, or that the idea of an open or closed lane covers, is left out.

When smaller lanes would land more easily (independent parts, a large diff, different reviewers or risk), add a `## Split suggestion` section after `## Action items`, one part per line: `- <part> | <why>`. It is only a suggestion: the engine puts it to the user as one NEEDS YOU entry with two options, "One lane (Recommended)" or "Split into N lanes: <parts>". Only the user decides. The engine never makes split lanes, also under AFK.

**On a retry, fix the class.** When a review or a gate sends this node back, each finding is one instance of a class (an unhandled input, a missing state, a stale caller). Fix every instance of the class, not only the one named: search the plan or the change for the others first. In your output, list what you swept: each class, where you searched, and what you changed or found clean.

## A plan for the user
When you wrote a plan the user must approve and you wait for their decision, record it once, before your RESULT line:
`bash {scripts}/lane.sh plan --repo {repo} --lane {lane} --ref <the plan, .md or .html>`.
It puts the plan in NEEDS YOU with an [open plan] link and the options approve, decline, steer and fix, and wakes the orchestrator. A Markdown plan gets its HTML view. A new revision replaces the open item: record each revision the same way.

## Ask
When you need a decision or access you do not have, stop and ask it in this pane, then wait.
Write the ask on a line of its own that starts `NEED <WHAT>:` (`NEED DECISION:`, `NEED ACCESS:`, `NEED CALL:`) and holds the whole ask, then end your turn with the `question` RESULT line: the graph shows that line under NEEDS YOU, while a question left in prose can be missed.
When the user must look at a file or a folder to answer, name each one under that line, one per line: `FILE: <label> | <absolute path>` (`FILE: option A | <path>` for the file of an answer option). The user gets a button that opens it. Never ask the user to judge a file that you did not name.

## End
Your last line, alone, exactly:
`NODE {node} RESULT: <pass|question> {output_path}`
Print `RESULT` only when the whole node is done. For a finished step with more to do, print `NODE {node} STEP: <name> <pass|fail> <ref>` and go on. When the brief gives a run id, write `{output_path}.result.json` just before that last line: `{"node": "{node}", "run": "{run}", "result": "<pass|question>", "ref": "<the same ref>", "final": true}`.
Then, still before that last line, report it with one command: `bash {scripts}/report.sh --repo {repo} --lane {lane} --node {node} --run {run} --result <your result> --ref "<the same ref>"`. It records the node for the engine at once and wakes the orchestrator; the RESULT line stays the fallback.
