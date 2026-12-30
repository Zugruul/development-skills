# Brief format

How the graph orchestrator writes the first prompt of every agent node. It is a recommended template, not a strict schema: keep its order and its plain headings, add a section when the work needs one, and leave out a section that would be empty. Nothing in it belongs to one repository or one task.

## Shape

1. **The role file's body**, with its placeholders filled (`{node}`, `{output_path}`, and `{run}`, the run id `lane.sh node --status running` printed): Objective, Start, Boundaries, Tools and sources, Output, Ask, End. Paste it as it is; do not shorten or reword the role's rules.
2. **`## Brief`**, written for this node:
   - **Where**: the checkout path, the branch and the base commit it starts from (`from origin/main <short sha>`), and where the relevant code lives (the plugin or package, the files or folders, the tests).
   - **Goal**: one short paragraph saying what should be true when the node is done, in the user's terms. Its first line is the sentence passed as `lane.sh node ... --goal`; then add what the node's `brief` in the lane file says.
   - **Asks**: a numbered list of the concrete things to do, one per item, each checkable.
   - **Constraints from the user**: what they ruled in or out, in their words where possible. When the work rests on a premise (a tool supports something, a file exists, a behaviour is a bug), say what to do if it turns out false: stop and ask, with what was found.
   - **Gate**: the exact gate command the lane will run; the agent runs it once, after its last commit, and only the affected tests before that (the test rule in `../roles/implementer.md`, "Tests while you work").
   - **Pull request**: for an `implementer` or `fast-implementer`, the section below.
   - **Notes**: small practical points that save a round trip (for example `GIT_PAGER=cat`, a slow test suite, that versions are set at merge time, where earlier similar changes are in `git log`).

Every brief carries the role's rule on deletions: guard every `rm` path, `rm -rf "${DIR:?}/x"` or a full literal path, never a bare variable that may be empty. A path built from an empty variable starts at the root, and the agent's client stops on a permission prompt for it.

Every brief carries the role's rule on file references: a question that asks the user to judge a file names it, one `FILE: <label> | <absolute path>` line each (`file-refs.md`, the one wording and format). When the node makes files the user will choose between (images, mocks, drafts), say so in the Asks, with the label of each option.

Every brief also carries the role's rule on the words of a question: the question stands in words, one `NEED <WHAT>:` line and one `--ask` of `report.sh` for each ask, and a document is only an extra ([orchestrator-needs](orchestrator-needs.md), "A question stands in words").

Every brief also carries the role's rule on temporary files: scratch files, test output and captures go to a temporary folder (the system temporary directory or the agent's scratchpad), never into the worktree. An ignored leftover in the worktree is not build output, so the lane's close keeps the worktree.

Every brief also carries the role's rule on trials: a trial of the graph panel, or of any program that can open a browser, runs with stub openers and without real links. A program outside Herdr that inherits the user's `PATH` opens real tabs. These two lines do it (`trial.sh`; a brief whose role body lacks the rule gets them, with `<scripts>` filled):

```bash
T="$(mktemp -d)"
bash <scripts>/trial.sh "$T" <command>
```

Optional sections, added only when they have content, under `## Brief` or as their own `##` heading after it:

- **Inputs**: what earlier nodes produced (report or draft paths, commit ids), never pasted transcripts.
- **Out of scope**: what looks related but must not change.
- **Definition of done**: when the lane's done checks go beyond "the gate passes".
- **Role-specific parts**: for a `pr-reviewer`, the filled-in template and formats of `review-brief.md`; for a `reviewer`, the base ref to diff against; for a `planner`, the example patterns. These keep their own references and come after `## Brief`.

## Example

A generic example; the angle-bracket parts are filled per node.

```markdown
<the role file's body, placeholders filled>

## Brief
Checkout: <worktree path>, branch <lane branch> (from origin/main <short sha>). Code: <package or plugin path> (<main files>; tests: <test files>).

<One short paragraph: what is wrong or missing today, and what should be true afterwards.>

1. <First concrete change.>
2. <Second concrete change.>
3. <A doc or changelog update, if the repository expects one.>

Constraints from the user: <what they ruled in or out>. If <the premise the work rests on> turns out false, stop and ask with what you found.

Gate to pass before finishing:
<exact gate command>

Notes: use GIT_PAGER=cat. Do not bump versions: they are set at merge time.
```

## Plan files

Put this in every brief of a node that writes `<lane>-plan-r<N>.md`. `plan-view.sh question` reads these sections for the approval question (running/04-when-an-event-arrives.md, "The approval question"); a plan without them still works, through its fallbacks. No section is required: use the ones that fit the plan, and leave the rest out. Other headings (`## Answer`, `## Evidence`, `## Unknowns`, `## Action items`) are fine too.

```markdown
# <the plan's title>
## TL;DR
<1-3 lines: what the plan does>
## Goal
<plain words: why, and what is better after it>
## What changes for you
- <what the user sees or does differently>
## Decisions
- S<n> <topic>: a (recommended) … | b …
## Steps
1. <one step, plain words>
## Risks
- <secrets, pushes, deletions, migrations, anything that cannot be undone; or "none">
## Architecture
<a ```mermaid flowchart (graph TD or graph LR, up to 30 nodes)>
## Breakdown
| Step | Work | Depends on |
## Data model
## Tests
## Open questions
## Changes since revision <n>   (from revision 2 on)
- <what changed>
```

Write it concise and coherent: say each thing once, short sentences, active voice. Part 1 (Goal to Risks) is for a reader who does not code: simple words. Part 2 (Architecture to Open questions) is simple technical English. Use the same names, numbers and decision ids (`S<n>`) in both parts. Put numbers (sizes, effort, counts per step) in a ```chart block of `label: number unit` lines, with an optional `title:` line first; the view draws a bar chart.

Add a visual where it helps the reader, never as a duty: a Mermaid flowchart for a flow or the parts that change, a ```chart block or a two-column table (label, number) for before and after numbers, a numbered list under `## Steps` or `## Next steps` for an order, `- [ ] [USER] ...` checklist items for action items with their owner, and an image (`![what it shows](relative/path.png)`, or a `data:image/` URI) for a screen or a capture. The view draws them all offline.

`plan-view.sh render` builds the HTML view from this Markdown with one template (`scripts/src/plan-html.awk`, on the Markdown blocks of `scripts/src/md-html.awk`): a header with the TL;DR box (the `## TL;DR` section, else the first paragraph, else no box), then every section the plan has, in its own order, with its own heading. Known sections get their own look (decision cards, the steps timeline, risks, the breakdown diagram, the changes callout). A missing section is left out: no placeholder. It draws the Mermaid flowcharts, the `Depends on` column, the charts and two-column number tables as SVG, checklists with owner chips, and images by relative path or data URI, at build time, so the page works offline. A decision id or a dependency that the plan does not define shows under "Check before you approve". The colour follows the lane; the layout is the same for every plan.

**A preferred presentation.** The setting `plan-format` names it: `default`; `skill:<name>`, a skill for documents or plans that the user prefers; or `command:<command>`, which gets the Markdown path and prints the HTML. Set it in the environment as `HERDR_GRAPH_PLAN_FORMAT` (the user's own; it wins), or in the repository file `.herdr-graph/settings.yaml` as `plan-format` (there no `command:`: a command runs only from the user's environment). With `skill:<name>`, write the HTML view yourself with that skill, beside the Markdown, as `<lane>-plan-r<N>.html`, after the Markdown: `plan-view.sh` keeps it while it is not older than the Markdown, and else renders the default.

## Document views

A report, guide or investigation that a person reads gets the same kind of HTML view as a plan, made the same way every time. Never write that HTML by hand.

1. Write the document as Markdown, in this order:
   - `# <title>`.
   - `## TL;DR` (or `## Summary`, `## Outcome`): the result in 1 to 3 plain sentences.
   - `## What you must still do`: each step only a person can do or decide, with its role tag first (`[USER]`, `[ADMIN]`, one word in capitals), and why only they can. A report with none says so.
   - Then the technical parts, one `##` section each: what changed, evidence, undo list, guides.
   - Keep the machine sections last (`## Action items`, `## Split suggestion`).
2. Use plain Markdown blocks: headings, tables with a header row, `-` and `1.` lists (indent a nested list or a wrapped line under its item), fenced code with its language, inline code, `**bold**`, `[links](url)`, `>` quotes. Simple words in the summary and the to-do; simple technical English in the rest. Put numbers in tables, or in a ```chart block. Add a visual where it helps, as for a plan (Plan files, above): a flowchart, a chart, a checklist of action items with owner tags, an image.
3. Render the view: `bash <scripts>/plan-view.sh render-file --file <doc>.md`. It writes `<doc>.html` beside it and prints its path. A plan file (`<lane>-plan-r<N>.md`, `<lane>-plan.md`) gets the plan template; `--kind doc` or `--kind plan` chooses.
4. Open it for the user: `bash <scripts>/plan-view.sh open-file --file <doc>.md`. It renders again and opens the page in the user's preferred browser (`HERDR_GRAPH_BROWSER`, else the system's default browser), never in an editor. `NOT OPENED: <why>` means it could not: give the user the HTML path.

The document view (`scripts/src/doc-html.awk`) has one layout: a header, a pill navigation, Part 1 in plain words (the summary card, then the "What you must still do" card), then Part 2 technical (one card per other section, in the document's order). A card the document has no text for is left out. Tables scroll on their own, role tags are coloured, a code block of more than 12 lines folds (a paste file), and the page has light and dark themes, 920 px wide, 16 px text, no script. The preferred presentation (`plan-format`, above) applies to every document view too.

## The pull request section

The lane's implementer opens the lane's pull request, because it has the context for a proper title and body. The orchestrator never does; it checks and records. An `atomic` lane is the exception: the orchestrator does its pr nodes (the `orchestrate` skill, section 3), and its briefs have no `## Pull request` section. When the lane's pattern has a `pr` node or the `draft-pr` done check, paste the `## Pull request` section below into the brief of its `implementer` or `fast-implementer` node, with `<scripts>` (this plugin's scripts folder, an absolute path), `<lane branch>`, `<base branch>` and `<open pull request>` filled (the lane's recorded pull request from its facts, which the facts cache fills; `none yet` before one exists). This is the only place the rule is written. An improvement lane gets it later (the `orchestrate` skill, "Feedback loop").

```markdown
## Pull request
You open this lane's draft pull request yourself. Do it after your commit, with a clean checkout, before your `RESULT` line.
The pull request already open for this lane: <open pull request>.

1. Push only your own branch: `git push -u origin HEAD:refs/heads/<lane branch>`. Never push another branch or the default branch, never force (no `--force`, `--force-with-lease` or `+`), never delete a branch. A rejected push: do not force it; ask.
2. Follow the repository's conventions: `AGENTS.md`, `CLAUDE.md`, `CONTRIBUTING.md`, the pull request template, the rules for commit and pull request titles, and whatever they ask a pull request to state.
3. Write the title and body from the branch, never from this brief: read `git log <base branch>..HEAD`, `git diff --stat <base branch>...HEAD` and the diff. Name only what they contain. Under "Asked but not in this diff", list each ask the diff does not contain, a part-built one with its missing part, or write "none". Name the checks you ran and their results; while the lane's gate has not run, write "checks still running".
4. When the line above names a URL, the pull request is open and your push updated it: do not look it up. Only with `none yet`, look first, once: `gh pr list --head <lane branch> --state open`. With none, `gh pr create --draft --base <base branch> --head <lane branch> --title "<title>" --body-file <file>`. With one, your push updated it: never open a second one.
5. After every later push (a retry, a follow-up, a review fix), read the commits and the diff again, and update the title and body with `gh pr edit <url>` where they no longer match.
6. Never mark it ready, merge it, approve it or comment on it.
7. Read CI, or wait for it, only with `bash <scripts>/pr-ci.sh --pr <url>` (`--wait --timeout <seconds>` to wait): it reads the engine's GitHub facts. Never a loop with `gh pr checks`, `gh pr view` or `gh run`.
8. A `gh` answer about a rate limit (`rate limit`, `secondary rate limit`, HTTP 403 or 429) is never retried in a loop: GitHub's limits are per user and shared by every lane. Wait once for the time it names (else 60 s), try once more, and then ask as below.
9. When the push or `gh` fails (`gh` missing or not logged in, no network, a sandbox that refuses): do not work around it, and never ask for, print or store a token. Say in this pane the command, its exact error and what the user must do, write the same to your output file, end with `RESULT: question <your output file>`, and wait. A dialog of your client that asks to allow the command is normal: wait for the answer.

End with `NODE <node> RESULT: pass <last commit id> <pull request url>`, with `<last commit id> <pull request url>` as the `ref` of the result file.
```

**Access to `gh`, in Claude Code, Codex and OpenCode.** The graph gives an agent no credential. Each of the three runs `git` and `gh` as shell commands in its Herdr pane, with the user's own git credentials and `gh` login (`gh auth login`, or a `GH_TOKEN` the pane's environment already has). The client's permission rules still apply: Claude Code and OpenCode may ask before the command runs, and Codex's `workspace-write` sandbox blocks the network until the user approves the command or allows network access in their Codex configuration. The dialog is relayed like any other (the `orchestrate` skill, section 4). Where access still fails, step 9 applies: the agent says why, and the lane waits on that question.

## Sending

**The file is the record; the agent gets the text.** This is the one rule for every brief and every follow-up or retry: write it to a file in your scratch directory, then send that file's raw text with the helper (path relative to a skill's `SKILL.md`):

```bash
bash "../../scripts/brief.sh" send --agent <agent name> [--pane <its pane>] --file <the file>
```

Never prompt an agent to read its brief from a file, also not when the text is long or a send failed: the helper sends any length byte for byte, plus the gate policy section when a policy is set (one `herdr agent prompt`; above 100000 bytes, chunks as one bracketed paste) and submits it once. Paths *inside* the text (inputs, the output path) are fine. Only an answer to a dialog that blocks an agent goes through `herdr:prompt`.

| It prints (exit) | Do |
| --- | --- |
| `SENT` (0) | Go on |
| `NOT SENT` (1, 3 blocked, 4 working, 6 another pane) | Nothing reached the agent. Fix the cause, then send. A working agent: wait, or add `--steer` when the user wants to steer it now |
| `UNCONFIRMED` or `PARTIAL` (5) | **Never send it again yet.** Read the screen: text unsent in the input box takes `herdr agent send-keys <agent> enter`; an agent working on it has it; a part of the text is cleared first; send again only when the screen shows no trace of it |

## Follow-ups and retries

A follow-up prompt to a running agent (a retry after a failed gate, a reviewer's findings, the user's answer to a question, scope the user added) is short and uses the same parts it needs: what changed or failed (the gate's last lines, the exact error, the findings file path), the numbered asks, and the gate command again when it matters. Do not resend the role body: the agent keeps its context. A follow-up that is a new piece of work (a retry, a finding, added scope, a run after `done`) starts with its new goal sentence and gives the agent that goal's new report path and the run id.

**The gate policy.** With a set gate policy, `brief.sh send` adds the section `## Tests here and on GitHub` at the end of a follow-up to a lane's agent that can run tests, and the engine puts it into each brief. Do not write it yourself, and do not repeat the policy in other words (gate-policy.md, "The policy in the briefs").
