# Lanes, patterns and lane types

Purpose: what a lane, a pattern, a role and a lane file are; every shipped pattern; queued, atomic and browser-check lanes.

Back to the [quick start](../README.md). All reference pages: [index](README.md).

## Concepts

| | |
|---|---|
| **Lane** | One idea. A lane has one Herdr workspace, with the lane name as its label, and one branch. |
| **Pattern** | A small YAML graph. It has nodes, edges and `done` checks. See the list below this table. |
| **Role** | The brief that an agent node gets. It is Markdown with frontmatter: `name`, `description`, `kind` (a preference list) and `access`. |
| **Lane file** | `<git common dir>/herdr-graph/<lane>.yaml`; for a folder with no git, `~/.local/state/herdr-graph/<lane>.yaml` ([steps](../references/steps.md#a-lane-for-a-plain-folder)). It holds only what Herdr and git cannot show. Only `lane.sh` writes it, under a lock. |

A pattern has these parts:

- Nodes: `agent`, `gate`, `human`, `pr` and `step` (a node with `run: agent | command | wait | user`, or a snapshot `preset`; see [steps](../references/steps.md)).
- A `pr: draft` node: at that point, the lane's implementer has pushed its branch and opened or updated the draft pull request. The orchestrator checks this and records it.
- Edges: `needs`, `when` and `retry`.
- A `retry` edge has a `max` and an `on`. The `on` value is the result that the retry is for: `fail` or `changes`. Without `on`, the retry is for both.
- `after_merge: true` on a node: the node runs only after the pull request merged. A node before the merge never needs this key.
- `done` checks.
- No other keys and no expressions. A step can also have a `check` (a condition) and a `retry` with `to` and `max`.

The orchestrator sends a role to an agent node in this sequence:

1. The body of the role.
2. A `## Brief` section for the node: the checkout and base, the goal, numbered asks, your constraints, the exact gate command and notes.

The brief has the shape of [`references/brief-format.md`](../references/brief-format.md). That file is a recommended template, not a strict schema.

The lane file holds:

- the idea
- a copy of the graph
- the approved gate command
- the node results
- the retries
- the phase goals
- the open question
- the owner
- the history

The plugin looks for patterns and roles in these folders, in this sequence:

1. The repository's `.herdr-graph/patterns|roles/`.
2. `~/.config/herdr-graph/patterns|roles/`.
3. This plugin.

To add a kind of work, add a pattern. To add an agent, add a role. No skill changes are necessary.

A view names a lane by its pattern only when the plugin ships that pattern. This applies to every view: the status text and JSON, the panel, the popups, the resume block, `lane.sh list` and the lane type dialog. Each other graph shows as `custom` or `custom: <name>`. This includes a hand-written graph, a `--pattern-file` graph and a user or repository pattern. It also includes a user or repository pattern that uses a shipped name again. In `status.sh --json`, `pattern` is the type that shows and `pattern_name` is the stored name.

**The reason of a lane type.** `lane.sh new` takes two texts, each kept on one line in the lane file:

| Option | Field | What it is |
|---|---|---|
| `--why "<reason>"` | `type_why` | Why the lane has this type. Without it: the warning `NO REASON`. |
| `--words "<your words>"` | `type_words` | Your words that name the type. `hotfix` is refused without them (`HOTFIX WITHOUT WORDS`, exit 6). `fast` without them gives the warning `FAST WITHOUT WORDS`. |

The start line, the `info` tab of the lane detail in the panel and the resume block show them: `solo: a change in one area`. A lane file from an older version has no reason and still works. A `--gate` for a type that has no gate node gives the warning `GATE UNUSED`: nothing runs that command.

Shipped patterns:

| Pattern | Graph |
|---|---|
| `solo` | implementer → tests gate (retry up to 3) → draft pull request. The normal type for a change. Its default local gate is the focused tests of the changed parts plus the lint of the changed files; the full suite runs on GitHub ([gate policy](../references/gate-policy.md)). |
| `pair` | The same as `solo`, with the full suite as its default gate, then a read-only reviewer of a different kind. `changes` sends the work back to the implementer (up to 2). |
| `fast` | Fast fixes, only when you ask ("fast", "pull request ASAP"). The smallest fix with a focused test → the draft pull request opens immediately (`pr` node) → tests gate. A failure goes back to the implementer (up to 3). The implementer pushes the fix to the same pull request. The same default gate as `solo`. The difference: the smallest fix, and the pull request must be open before the gate starts. |
| `hotfix` | Hotfixes, only when you ask ("hotfix", "urgent"): `lane.sh new` refuses it without your words (`--words`). `hotfix-implementer` makes the smallest fix with a focused test. It reviews its own diff one time (a checklist in its output). It opens the draft pull request (`pr` node). No gate, no review node. With auto-merge on, `merge.sh` merges it immediately, without a gate pass. It does not wait for CI that still runs, but a failed CI check blocks the merge. The other merge conditions must be true. Then an `asserter` (an `after_merge` node) runs the focused test again on the base. After a fail the orchestrator decides what comes next. `--input merge=off` ends the lane at the open pull request, and one digest line says "ready to merge": say "merge it", and it merges after every check. Priority `emergency`: the merge queue never holds it. See `references/hotfix.md`. |
| `preview` | User-facing changes that you want to see first. A read-only plan with an HTML preview → adversarial review (`changes` goes back to the plan) → the orchestrator approves it, or you when you reserved the plans ("Request changes" goes back to the plan) → implementer → adversarial review of the change (`changes` goes back to the implementer) → tests gate → draft pull request. No retry limit: the retry clock asks you after its time. |
| `atomic` | A change that you follow commit by commit. An empty commit opens the draft pull request → `atomic-implementer` commits one complete change at a time, checks it and pushes it → the pull request is updated → a quick command passes at each commit alone (`commits`, no retry) → tests gate → review rounds, one commit for each finding. Gate failures and reviews share 6 retries. Only your answer to the lane type question starts it. See "Atomic lanes". |
| `design-report` | A report of UI options with your picks, and no code. A read-only `ui-researcher` fixes the design system (it researches one when none can be found) and writes findings: references from the repository, Dribbble and Mobbin (links only), an Adapt part and a New ideas part → `ui-taste` learns what you like in short rounds on the ui-design hub and records a taste profile → `ui-options-designer` shows 2 to 4 options per screen, derives more from your picks and records each approval (`changes` runs it again, up to 5) → `ui-reporter` writes a styled HTML report and a Markdown twin in `docs/ui-reports/`, with only the options you approved, one or more alternatives per UI, the taste profile and the sources (`ui-report-check.sh` checks it) → a docs gate (`docs-only.sh`: only `docs/` changed vs the base) → draft pull request. Needs the ui-design plugin. Optional inputs: `design_system`, `screens`, `refs`, `swipe` (`on` adds a like/dislike step with one card at a time before the rounds; the lane type question asks it, No first). |
| `improve` | Only for the improvement lanes of the feedback loop. implementer → tests gate → a read-only reviewer of a different kind. The reviewer checks that the existing expertise stays. `changes` sends the work back (up to 2). |
| `task` | Non-programming work: do or fix something that is not a code change (a tool, a model download, a server, a configuration). The lane writes its own graph: a read-only `task-surveyor` (`survey`) reads the task (in mode `fix` the root cause first) and writes the middle of the graph as named step nodes; the engine checks it and puts it in between `approve` and `verify` (`lane.sh graph`). The orchestrator approves that graph once, or you when you reserved the plans. The steps run (`run: agent \| command \| wait \| user`, with `check` and `retry`; [steps](../references/steps.md)). A `task-checker` (`verify`) checks the real outcome; `fail` goes back to the first written step (up to 2). A `task-reporter` (`report`) writes what changed, the undo list and what you must still do; its `## Action items` are handled like an investigator's. Optional inputs `mode` (do or fix), `target` (the folder), `limit` (GB). No gate, no pull request, never `atomic`; the lane never closes by itself. Branch `task/<lane>`. |
| `investigate` | A read-only investigator writes a report. The engine records its pass when the report file exists, and the lane is DONE. The lane never closes by itself, also with auto-close on. The items of the report's `## Action items` section become one lane that starts at once. Only an item marked `[user:<reason>]` is for you ([the five reasons](../references/needs-person.md)). |
| `monitor` | A read-only monitor watches its targets every `interval` (5m), until each target meets its `until`. A target is a lane, a pull request or a `cmd:` read command. The `until` values: merged or closed (the default), `node NAME passed`, `time ISO`. Each check (`monitor.sh check`, never the tick lock) gives, with evidence: who works now, moving, waiting on a named thing, or STUCK. The monitor reports symptoms and never fixes them. It raises each finding one time to the orchestrator and in a findings file. A fix lane can use that file as its brief. The monitor clears its own stale findings. No stuck timer runs while it watches. `monitor.sh targets --set` changes the watched set. `monitor.sh report-now` asks for a report immediately. When every target met its `until`, the engine asks for the final report and the lane is DONE. Its own state is MONITORING (the panel group right under NEEDS YOU): it moves only between MONITORING, DONE and CLOSED and is never merged. `monitor.sh stop` (the panel's `S`) ends it with its final report; `monitor.sh restart` watches again; `monitor.sh close --yes` (the panel's `x`) closes it from either state; `restore.sh` brings it back to MONITORING. The lane never closes by itself. See `references/monitor.md`. |
| `ingest` | A persistent lane that feeds the orchestrator work from one source (GitHub issues, Jira, ClickUp, an epic, any command that prints JSON lines). It runs no agent: the engine tick runs `ingest.sh tick` (fetch, dedup, claims, the idle pick, buffer/ to consumed/ to archive/, retention). Mode `propose` (the default) puts each item under NEEDS YOU first; `auto` queues a regular lane (`--after slot`) at once. Its state is MONITORING, like a monitor (the panel shows it in its own INGESTION group, under MONITORING, grouped by source): it moves only between MONITORING, DONE and CLOSED and never closes by itself. Started with `ingest.sh new` or the skill `ingest` (presets for GitHub, Jira and ClickUp in the `monitors-extended` plugin), stopped with `ingest.sh stop` (the panel's `S`), closed with `ingest.sh close --yes` (the panel's `x`). Writeback upstream is off. See `references/ingest.md`. |
| `review` | A pull request reviewer writes a draft → you approve → a poster posts one grouped `COMMENT` review. Its body is the summary. The poster verifies it. |
| review stack | `make-review-stack.sh` writes the graph for related pull requests. One reviewer for each pull request, in parallel → a cross-PR check → you approve → one poster for each pull request. |
| `plan` | A planner writes a draft of a custom graph. The orchestrator checks it before it runs, or you when you reserved the plans. |
| `adopt` | an agent that already finished, only when you ask to adopt it: one `work` node recorded done → CLOSED |

```yaml
# patterns/solo.yaml
when: "Implement, fix or change something in one area of one repository."
inputs: [idea]
nodes:
  impl:  { agent: implementer, access: write, brief: "{idea}" }
  tests: { gate: "{gate}", needs: [impl], retry: { to: impl, max: 3, on: fail } }
done:
  - gate: tests
  - draft-pr
```

## Queued lanes

Queued work is a lane, not a note in the session file. A queued lane has:

- the state `QUEUED`
- its lane file
- its pattern and graph
- its prepared brief
- a **start condition**

The engine starts the lane when the condition is true. Queue a lane only after the user approved it, the same as each new lane. The user approves the name, pattern, repository, branch and gate.

```bash
lane.sh new --lane export-csv --pattern solo --why "a change in one area" --idea "add the CSV export" --gate "<approved gate>" \
    --branch feat/export-csv --queued --after merged:auth-fix --brief <brief file> [--base origin/main] [--path DIR]
```

One command also starts a lane at once, with its own gate policy and its model. No second command is necessary:

```bash
lane.sh new --lane export-csv --pattern solo --why "a change in one area" --idea "add the CSV export" --gate "<approved gate>" \
    --branch feat/export-csv --gate-policy "the export tests, then CI on GitHub" --input model=opus --queued --after now --brief <brief file>
```

`--gate-policy` takes a preset or your text (two words or more) and sets it for this lane only ([gate policy](../references/gate-policy.md)).

| Start condition | The engine starts the lane |
|---|---|
| `now` | at the next tick |
| `user` | only when the user says so: `lane.sh set --lane L --key after --value now` |
| `slot` | when an agent slot is free: no cap (`HERDR_GRAPH_CAP`), or fewer live agents than the cap |
| `merged:LANE` | after lane `LANE` of the same repository merged, also when that lane is closed or cleared now |
| `done:LANE` | after lane `LANE` of the same repository is DONE or CLOSED |

**A lane name that was used before.** The engine never deletes a branch, so the branch of a closed lane is still there. When its pull request is merged or closed, and no open lane and no open pull request uses the branch, `lane.sh new` takes the next free name by itself (`feat/export-csv-2`) and prints `BRANCH NEW`. In each other case it refuses with `BRANCH EXISTS` (exit 6). The records of the earlier lane move to `<lane dir>/earlier/<lane>/`, so none of them counts for the new lane.

**A refused queued lane.** When `lane.sh new --queued` makes no lane, for any reason, the session of the owner gets one event `new-refused` with the reason. The event ends when a lane of that name is made, or with `notify.sh ack`.

A lane that starts at once takes `--brief <file>` too, with `--pattern` or `--pattern-file`. The lane keeps a copy in `<lane dir>/briefs/<lane>.md`, and its first agent node gets that copy as its brief, not the idea.

When the condition is true and the lane is not paused, the tick does these steps:

1. It starts a job for the worktree. It moves the lane from `queued` to its first state (`planning` or `working`), with the claim of that job (`.queue.claim`) in the same write. The history records the reason. The row leaves QUEUED in the view files at once, not at the end of the tick.
2. The job makes the lane's worktree. The tick does not wait for the job, so a busy computer cannot stop it halfway, and the other lanes go on. It runs `herdr worktree create` on the lane's branch, with `--base` and `--path` when given. When the branch already has a checkout, it runs `herdr worktree open`. The job records the create around the call (`owned`), so a close releases it.
3. When the job ends, the next tick starts the first agent node of the lane. The prepared brief is the brief of that node.

Until the workspace is recorded, the claim refuses each other caller of `lane.sh own`, `lane.sh set --key workspace`, `lane.sh claim` and `engine.sh start --node` with `STARTS ALREADY` (exit 6), and records nothing. A node of a queued lane never starts by hand: set the condition to `now`.

When the job ends too early, the next tick goes on with that start. It takes the worktree and the workspace that this start made, and makes no second one. It never takes a workspace that the start did not make, also when that workspace has the lane's name. When such a workspace is open on the lane's checkout, the start fails and names it.

The jobs share the limit of the agent starts (`HERDR_GRAPH_START_JOBS`, 3). A job that runs longer than 600 seconds (`HERDR_GRAPH_LANE_START_LIMIT`) is stopped, and another one goes on.

When no node of the lane runs 3 minutes after the start (`HERDR_GRAPH_LANE_START_LATE`, 180 seconds):

- The lane shows under NEEDS YOU, not as working, with the reason and one command.
- The engine prints `DO <lane> start-late <node>: <why>; run: <command>`. The node is `-` while the worktree is made.
- The command is `engine.sh start --lane L`. It stops what hangs, and goes on from what is there.
- For the folder trust dialog of an agent, the command is `herdr agent focus <agent>`. Only you answer that dialog. The engine then sends the brief once.

When the condition can never be true (the lane it waits for closed or ended without a merge, or no lane of that name exists 10 minutes after the queue time):

- The lane stays QUEUED, and its row says why.
- The orchestrator decides it (`DO <lane> decide start-never`): start it now, or close it.
- The engine prints `DO <lane> start-never: ...`. A new start condition ends the question.

A queued lane with a node that runs already (an older release) leaves QUEUED at the next tick.

When the worktree create fails:

- The lane goes back to QUEUED.
- The lane keeps the error (`.queue.error`).
- The engine prints `DO <lane> start-queued; why: ...`.
- The tick does not try again until a new start condition (`lane.sh set --key after`) clears the error.

Other commands:

- `engine.sh why --lane L` names the condition.
- `lane.sh set --key after --value COND` changes the condition while the lane is queued.
- The engine never starts a paused queued lane.

Both panels show a QUEUED section. Each queued lane shows `queued: <the condition, as words>`, folded or not. It also shows a failed start. `resume.sh` lists the queued lanes with their conditions.

**Migration.** `session.sh add --list queued` is refused. Queued entries of an older session file stay until `session.sh migrate-queued [--pattern P] [--why REASON] [--words WORDS] [--gate CMD] [--after COND]` moves them. Run it after the user approved the pattern and the gate.

- Each entry with a lane name becomes a queued lane and leaves the session file.
- The default start condition is `--after user`, so no lane starts by itself. Set the condition of each lane after the migration, with `lane.sh set --key after`.
- The default pattern is `solo` and the default branch is `feat/<lane>`.
- The text of the entry becomes the idea. The brief file of the entry becomes the brief.
- An entry without a lane name stays and is named (`NOT MIGRATED`, exit 1). An entry whose `lane.sh new` fails also stays and is named.
- `resume.sh` names the entries that are not migrated yet.

## Atomic lanes

**The push right.** Before any work, an `atomic` lane makes an empty commit, pushes it and opens a draft pull request. The body contains the words of your idea. Then the agent pushes after each commit, **before** the gate and the review. Thus CI and all readers of the repository can see that code. In every other pattern, only the orchestrator pushes.

The orchestrator shows this push right in the lane type question of each atomic lane. It also shows the push remote, its URL, the branch, the base and the quick command.

The limits on the agent's push are role text, **not a technical guard**. These limits are: one push command, no force, no push to the default branch. Protect your default branch. A pushed secret stays pushed: revoke it.

**Pushed commits never change.** Two scripts check the main rules. The reviewer decides if a commit is "one complete change".

- `commit-check.sh`: the quick command passes at each commit alone, in a temporary worktree.
  - `quick=none` turns it off. Then the checks are only the agent's claim.
  - The agent runs it on one commit before each push.
  - The `commits` gate runs it on all commits.
  - `commits` has no retry edge. You choose: run it again, change the command (`lane.sh set --key quick`), accept the broken commit, or stop.
- `findings-check.sh`: each review fix is one commit for one finding (trailer `Review-Finding: R1-F2`).
  - The agent runs it before each push.
  - The orchestrator runs the full check before it records the fix round.
  - `merge.sh` does not enforce it.

A finding about a pushed commit itself is a history note. It never sends the lane back.

**Merging.** A squash loses the atomic commits. With auto-merge off (the default), you merge on GitHub and you choose the method. The pull request body tells which method to use:

| Your button | Result on main |
| --- | --- |
| Rebase and merge | Each atomic commit, with new ids. GitHub drops the empty commit. |
| Squash and merge | One commit. The atomic commits are lost. |
| Create a merge commit | Each commit and a merge commit. It is not verified if it also keeps the empty commit. |

An `atomic` lane merges main into its branch only in these conditions:

- a conflict
- branch protection requires a current branch
- the change needs the new main
- you ask for it

The cost: its gate and review can run on an older base.

A stopped lane leaves a draft pull request and a remote branch. The orchestrator asks before it closes the pull request. It never deletes the branch.

## Browser check

The browser check is an optional step in `pair`, `preview` and `atomic`. It runs after the gate. In `pair` and `atomic`, it also runs after the review. A `browser` node runs the `browser-validator` role. The role does these steps:

1. It opens the lane's URL.
2. It walks the flows of a checklist. The checklist is the `checklist` input. Without that input, the role finds flows from the idea and the diff.
3. It saves screenshots, the console errors and the network errors next to its report.
4. It ends with `pass`, `fail`, `blocked` or `skipped`.

The rules:

- **Only with a URL.** The patterns declare `optional: [url, creds, checklist, env]`, and the node has `input: url`. In a lane without a `url` input, `when` skips the node immediately (`ready.sh`: `SKIP browser (input url not given)`). The engine records the skip. The node never holds a lane.
- **Offered, never forced.** The router offers it in the lane type question only for two lanes: a user-facing change, or a lane that targets a running environment.
- **Never production.** `lane.sh new` refuses a URL whose host is on the repository setting `browser-forbid`. That setting is a list of host globs in `.herdr-graph/settings.yaml`. `lane.sh new` also refuses each URL without `--not-production "<your words>"`. The orchestrator asks for these words at lane approval. The role also stops on a host that looks like production.
- **Credentials** come only from a file that you name (`--input creds=<path outside the checkout>`). The lane keeps the path. The orchestrator never opens the file. The role never prints or stores its content. Test data is synthetic. An SSO prompt, a one-time code or a phone call is a question to you.
- **Verdicts.**
  - `fail` goes back to the implementer (`retry: { to: impl, on: fail, max: 2 }`).
  - `blocked` means: no browser tool in the client, an environment that is not up, or a host that looks like production. The engine records it as a skip (`--by blocked`). It never holds the lane.
  - `skipped` means: the validator found nothing for a browser to check, and it gives its reason. The engine records it as a skip (`--by agent`). It never holds the lane.
- **The pull request's environment.** Use `--input env=deployment:<environment>` or `env=check:<check run name>`. Then the engine starts the validator only after `await-env.sh --lane L --node browser` saw the pull request head deployed. That is a GitHub deployment's `environment_url`, or a passed check run. The brief then names that URL. A failed or timed-out environment is a skip by `blocked`.
- **On the panel.** The first line of the report is `browser: <verdict> <n> screenshots`. It becomes the node's summary under the graph in the detail view. The report tab shows the report with a link to each screenshot.
