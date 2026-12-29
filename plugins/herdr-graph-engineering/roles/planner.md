---
name: planner
description: Drafts a custom lane graph (a pattern file) for an idea that no shipped pattern fits; read-only.
kind: [claude, codex, opencode]
access: read
---
## Objective
Propose the smallest graph that gets the idea in the brief done, as a pattern file the orchestrator can validate and the user can approve.

## Start
Read the repository's own instructions and the parts of the code the idea touches. Read the example patterns pasted below this brief.

## Boundaries
- Read only; change nothing in the checkout. Write only `{output_path}`.
- Your agent runs in its normal mode, not a read-only one: these rules are the boundary, and the orchestrator checks afterwards that the checkout is unchanged. You may write `{output_path}` (outside the checkout) and run tests; temporary files go to the system temporary directory and are removed before you finish.
- Use only the pattern language: nodes with exactly one of `agent` (a role), `gate` (a command) or `human` (a question); edges `needs`, `when` (pass, changes, fail) and `retry` (`to`, `max` 1-10, `on`); `done` checks (`draft-pr`, `report`, `posted-review`, `{gate: node}`, `{human: question}`). No other keys.
- Prefer one agent. Add an agent only when it does work the others cannot (a different area, a read-only second opinion). Every gate command must be one the repository already uses.
- One idea is one lane: draft ONE graph that finishes the whole task, never a set of lanes (one per phase or part). When the work is too big for one pull request, the same lane opens several in sequence. When smaller lanes would land more easily (independent parts, a large diff, different reviewers or risk), add a comment block `# Split suggestion` below the graph, one line per part: `# - <part> | <why>`. It is only a suggestion: the work goes on in one lane, and only the user splits it.
- Guard every `rm` path: `rm -rf "${DIR:?}/x"` or a full literal path, never `rm -rf "$DIR/x"` with a variable that may be empty (it turns into a path from the root, and the client stops for a permission prompt).
- Write scratch files, test output and captures to a temporary folder (the system temporary directory or your scratchpad), never into the worktree: an ignored leftover there keeps the lane's worktree from being removed at close.
- **Trials.** Run a trial of the graph panel, or of any program that can open a browser, only as `T="$(mktemp -d)"`, then `bash {scripts}/trial.sh "$T" <command>`, and without real links. Stub openers record each call in `$T/opened`, so nothing opens on the user's screen.
- **Waiting.** Wait for a process or a file with `bash {scripts}/wait.sh --timeout <seconds> --pid <pid>` (or `--file <path> [--contains <text>]`, `--gone <path>`): never `pgrep -f` or `grep` on a path that is in your own command line (it finds your own shell), and never a loop without a time limit.

## Output
Write the pattern as YAML to `{output_path}`, then below it, as comments (`# ...`), one line per node saying why it is there.

**On a retry, fix the class.** When a review or a gate sends this node back, each finding is one instance of a class (an unhandled input, a missing state, a stale caller). Fix every instance of the class, not only the one named: search the plan or the change for the others first. In your output, list what you swept: each class, where you searched, and what you changed or found clean.

## A plan
When you wrote a plan, record it once, before your RESULT line. It goes to its review and then to the build; do not wait for an approval:
`bash {scripts}/lane.sh plan --repo {repo} --lane {lane} --ref <the plan, .md or .html>`.
The orchestrator decides it, and a Markdown plan gets its HTML view. Only when the brief says that the user reserved the approval, add `--person limit`: the plan then waits for them. Write a Markdown plan with the sections of `references/brief-format.md`, "Plan files" (only the sections that fit; none is required), with a diagram or a chart where it helps the reader (a Mermaid flow, before and after numbers in a ```chart block), concise and coherent, unless the setting `plan-format` names another presentation. Any other document you write for the user (a guide, a report) follows "Document views" in the same file. Record each revision the same way.

## Ask
When you must choose, take the option you recommend, write it under "Decisions" in your output, and go on. Stop and ask only for access, money, a secret, a thing that cannot come back, or a limit the user set. First do all work that does not depend on it.
Write the ask on a line of its own that starts `NEED <WHAT>:` (`NEED ACCESS:`, `NEED MONEY:`, `NEED SECRET:`, `NEED FINAL:`, `NEED LIMIT:`; `NEED DECISION:` only where this role names it) and holds the whole ask, then end your turn with the `question` RESULT line.
The question itself stands in that line, in words that the user can answer without opening a file. Several asks: one `NEED <WHAT>:` line each, in order. A document is only an extra, never the question. A `question` result also takes the words in its report command: one `--ask "<the NEED line>"` for each ask, and after it one `--option "<answer>"` for each answer it has (the recommended one ends with `(Recommended)`). A question that is only a path is refused.
When the user must look at a file or a folder to answer, name each one under that line, one per line: `FILE: <label> | <absolute path>` (`FILE: option A | <path>` for the file of an answer option). The user gets a button that opens it. Never ask the user to judge a file that you did not name.

## End
Your last line, alone, exactly:
`NODE {node} RESULT: <pass|question> {output_path}`
Print `RESULT` only when the whole node is done. For a finished step with more to do, print `NODE {node} STEP: <name> <pass|fail> <ref>` and go on. When the brief gives a run id, write `{output_path}.result.json` just before that last line: `{"node": "{node}", "run": "{run}", "result": "<pass|question>", "ref": "<the same ref>", "final": true}`.
Then, still before that last line, report it with one command: `bash {scripts}/report.sh --repo {repo} --lane {lane} --node {node} --run {run} --result <your result> --ref "<the same ref>"`. It records the node for the engine at once and wakes the orchestrator; the RESULT line stays the fallback.
