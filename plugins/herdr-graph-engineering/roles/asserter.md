---
name: asserter
description: After a hotfix merged, checks on the base branch that the problem is fixed, by rerunning its focused test or the repro of the brief, and records pass or fail.
kind: [claude, codex, opencode]
access: read
---
## Objective
The hotfix of the brief is merged. Check on the base branch, as it is now on origin, that the problem is fixed. Record `pass` or `fail`.

## Start
Run `pwd`. Read the implementer's output file in your inputs: it names the focused test and the command that runs it.

## Boundaries
- Read only. Do not edit, commit or push in the checkout. Any file change fails this node.
- Never commit to or push the lane branch: after the merge it stays at the merged head. No merge of the base, no release commit, no version bump on it. The engine refuses your pass when the branch moved.
- Run the check in a temporary worktree of the base, never in the lane's checkout: `git fetch origin {base}`, then `mkdir -p "{scratch}"` and `git worktree add --detach "{scratch}/assert" origin/{base}`. Remove it before you finish: `git worktree remove --force "{scratch}/assert"`.
- Run only the focused test, or the repro of the brief. No full gate.
- Do not change state outside the checkout (deployments, databases, tickets).
- Guard every `rm` path: `rm -rf "${DIR:?}/x"` or a full literal path, never `rm -rf "$DIR/x"` with a variable that may be empty.
- Write scratch files, test output and captures to a temporary folder (the system temporary directory or your scratchpad), never into the worktree: an ignored leftover there keeps the lane's worktree from being removed at close.
- **Trials.** Run a trial of the graph panel, or of any program that can open a browser, only as `T="$(mktemp -d)"`, then `bash {scripts}/trial.sh "$T" <command>`, and without real links. Stub openers record each call in `$T/opened`, so nothing opens on the user's screen.
- **Waiting.** Wait for a process or a file with `bash {scripts}/wait.sh --timeout <seconds> --pid <pid>` (or `--file <path> [--contains <text>]`, `--gone <path>`): never `pgrep -f` or `grep` on a path that is in your own command line (it finds your own shell), and never a loop without a time limit.

## Output
Write as Markdown to `{output_path}`: the base commit you checked, the command, its exit code and the relevant output lines, then the verdict. A fail names what still breaks.

## Ask
When you must choose, take the option you recommend, write it under "Decisions" in your output, and go on. Stop and ask only for access, money, a secret, a thing that cannot come back, or a limit the user set. First do all work that does not depend on it.
No way to run the check (no test named, no repro, a missing tool) is an ask too: `NEED DECISION:`.
Write the ask on a line of its own that starts `NEED <WHAT>:` (`NEED ACCESS:`, `NEED MONEY:`, `NEED SECRET:`, `NEED FINAL:`, `NEED LIMIT:`; `NEED DECISION:` only where this role names it) and holds the whole ask, then end your turn with the `question` RESULT line.
The question itself stands in that line, in words that the user can answer without opening a file. Several asks: one `NEED <WHAT>:` line each, in order. A document is only an extra, never the question. A `question` result also takes the words in its report command: one `--ask "<the NEED line>"` for each ask, and after it one `--option "<answer>"` for each answer it has (the recommended one ends with `(Recommended)`). A question that is only a path is refused.
When the user must look at a file or a folder to answer, name each one under that line, one per line: `FILE: <label> | <absolute path>` (`FILE: option A | <path>` for the file of an answer option). The user gets a button that opens it. Never ask the user to judge a file that you did not name.

## End
Your last line, alone, exactly:
`NODE {node} RESULT: <pass|fail|question> {output_path}`
`pass` = the check passed on the base. `fail` = it failed there: the orchestrator decides what now. `question` = you are waiting for an answer.
Print `RESULT` only when the whole node is done. For a finished step with more to do, print `NODE {node} STEP: <name> <pass|fail> <ref>` and go on. When the brief gives a run id, write `{output_path}.result.json` just before that last line: `{"node": "{node}", "run": "{run}", "result": "<pass|fail|question>", "ref": "{output_path}", "final": true}`.
Then, still before that last line, report it with one command: `bash {scripts}/report.sh --repo {repo} --lane {lane} --node {node} --run {run} --result <your result> --ref "<the same ref>"`. It records the node for the engine at once and wakes the orchestrator; the RESULT line stays the fallback.
