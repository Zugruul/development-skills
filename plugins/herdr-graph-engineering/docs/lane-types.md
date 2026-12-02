# Lanes, patterns and lane types

Purpose: what a lane, a pattern, a role and a lane file are; every shipped pattern; queued, atomic and browser-check lanes.

Back to the [quick start](../README.md). All reference pages: [index](README.md).

## Concepts

| | |
|---|---|
| **Lane** | One idea. One Herdr workspace (labelled with the lane name), one branch. |
| **Pattern** | A small YAML graph: `agent`, `gate`, `human` and `pr` (`pr: draft`: by that point the lane's implementer has pushed its branch and opened or updated the draft pull request; the orchestrator checks and records it) nodes; `needs`, `when` and `retry` (with a `max`, and an `on`: the result it is taken for, `fail` or `changes`; without `on`, both) edges; `after_merge: true` on a node that runs only once the pull request merged (a node before the merge never needs one); `done` checks. Frozen: no other keys, no expressions. |
| **Role** | The brief an agent node gets: Markdown with frontmatter (`name`, `description`, `kind` preference list, `access`). The orchestrator sends its body, then a `## Brief` section for the node (checkout and base, goal, numbered asks, your constraints, the exact gate command, notes), in the shape of [`references/brief-format.md`](../references/brief-format.md): a recommended template, not a strict schema. |
| **Lane file** | `<git common dir>/herdr-graph/<lane>.yaml`: only what Herdr and git cannot show (idea, graph copy, approved gate command, node results, retries, phase goals, open question, owner, history). Written only by `lane.sh`, under a lock. |

Patterns and roles are looked up in the repository's `.herdr-graph/patterns|roles/`, then `~/.config/herdr-graph/patterns|roles/`, then this plugin. To add a kind of work, add a pattern; to add an agent, add a role. No skill changes.

Every view (status text and JSON, the panel, the popups, the resume block, `lane.sh list`, the lane type dialog) names a lane by its pattern only when the plugin ships that pattern. Any other graph (hand-written, `--pattern-file`, or a user or repository pattern, also one that reuses a shipped name) shows as `custom` or `custom: <name>`. In `status.sh --json`, `pattern` is that shown type and `pattern_name` is the stored name.

Shipped patterns:

| Pattern | Graph |
|---|---|
| `solo` | implementer → tests gate (retry up to 3) → draft pull request |
| `pair` | the same, then a read-only reviewer of another kind; `changes` sends the work back to the implementer (up to 2) |
| `fast` | fast fixes, only when you ask (fast, pull request ASAP): the smallest fix with a focused test → the draft pull request opens at once (`pr` node) → tests gate; a failure goes back to the implementer (up to 3) and the fix is pushed to the same pull request |
| `hotfix` | hotfixes, only when you ask (hotfix, urgent): `hotfix-implementer` makes the smallest fix with a focused test, reviews its own diff once (a checklist in its output) and opens the draft pull request (`pr` node). No gate, no review node. With auto-merge on, `merge.sh` merges it at once, without a gate pass or CI (the other merge conditions hold); then an `asserter` (an `after_merge` node) reruns the focused test on the base, and a fail asks you. `--input merge=off` ends the lane at the open pull request. Priority `emergency`: never held in the merge queue. See `references/hotfix.md` |
| `preview` | user-facing changes you want to see first: a read-only plan with an HTML preview → adversarial review (`changes` goes back to the plan) → you approve (the approval question; "Request changes" goes back to the plan) → implementer → adversarial review of the change (`changes` goes back to the implementer) → tests gate → draft pull request. No retry limit: the retry clock asks you after its time |
| `atomic` | a change you follow commit by commit: an empty commit opens the draft pull request → `atomic-implementer` commits one complete change at a time, checks it and pushes it → the pull request is updated → a quick command passes at each commit alone (`commits`, no retry) → tests gate → review rounds, one commit per finding (gate failures and reviews share 6 retries). Only your answer to the lane type question starts it. See "Atomic lanes" |
| `improve` | the feedback loop's improvement lanes only: implementer → tests gate → a read-only reviewer of another kind that checks existing expertise is preserved; `changes` sends the work back (up to 2) |
| `investigate` | a read-only investigator writes a report; the engine records its finished pass when the report file exists, and the lane is DONE (never closed by itself, even with auto-close on). Each line of the report's `## Action items` section becomes one item under NEEDS YOU, with the lane and the report, to start, hand off or dismiss; the DONE lane shows `N action items open` until none is left |
| `monitor` | a read-only monitor watches its targets (lanes, pull requests, or a `cmd:` read command) every `interval` (5m) until each meets its `until` (merged or closed by default; `node NAME passed`; `time ISO`). Each check: who works now, moving, waiting on a named thing, or STUCK, with evidence (`monitor.sh check`, never the tick lock). It reports symptoms, never fixes: each finding is raised once under NEEDS YOU and in a findings file a fix lane can take as its brief, and the monitor clears its own stale ones. No stuck timer while it watches. `monitor.sh targets --set` changes the watched set; `monitor.sh report-now` asks for a report at once. When every target met its until, the engine asks for the final report and the lane is DONE (never closed by itself). See `references/monitor.md` |
| `review` | a pull request reviewer drafts → you approve → a poster posts one grouped `COMMENT` review whose body is the summary, verified |
| review stack | `make-review-stack.sh` writes the graph for related pull requests: one reviewer each in parallel → a cross-PR check → you approve → one poster each |
| `plan` | a planner drafts a custom graph; you approve it before it runs |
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

Queued work is a lane, not a note in the session file. A queued lane has the state `QUEUED`, its lane file, its pattern and graph, its prepared brief and a **start condition**. The engine starts it when the condition holds. Queue a lane only after the user approved it (name, pattern, repository, branch, gate), as for any new lane:

```bash
lane.sh new --lane export-csv --pattern solo --idea "add the CSV export" --gate "<approved gate>" \
    --branch feat/export-csv --queued --after merged:auth-fix --brief <brief file> [--base origin/main] [--path DIR]
```

| Start condition | The engine starts the lane |
|---|---|
| `now` | at the next tick |
| `user` | only when the user says so: `lane.sh set --lane L --key after --value now` |
| `slot` | when an agent slot is free: no cap (`HERDR_GRAPH_CAP`), or fewer live agents than the cap |
| `merged:LANE` | after lane `LANE` of the same repository merged |
| `done:LANE` | after lane `LANE` of the same repository is DONE or CLOSED |

When the condition holds and the lane is not paused, the tick:

1. Makes the lane's worktree: `herdr worktree create` on its branch (with `--base` and `--path` when given), or `herdr worktree open` when the branch already has a checkout. The create is recorded around the call (`owned`), so a close releases it.
2. Moves the lane from `queued` to its first state (`planning` or `working`), with the reason in its history.
3. Starts its first agent node. The prepared brief is that node's brief.

A failed worktree create keeps the lane QUEUED, keeps the error (`.queue.error`) and prints `DO <lane> start-queued; why: ...`. The tick does not try again until a new start condition (`lane.sh set --key after`) clears it. `engine.sh why --lane L` names the condition. `lane.sh set --key after --value COND` changes it while the lane is queued; a paused queued lane is never started.

Both panels show a QUEUED section, and each queued lane shows `queued: <the condition, as words>` (and a failed start), folded or not. `resume.sh` lists the queued lanes with their conditions.

**Migration.** `session.sh add --list queued` is refused. Queued entries of an older session file stay until `session.sh migrate-queued [--pattern P] [--gate CMD] [--after COND]` moves them: each entry with a lane name becomes a queued lane (`--after user` by default, so none starts by itself; set each lane's condition after, with `lane.sh set --key after`; pattern `solo` by default, branch `feat/<lane>`, the entry's text as idea and its brief file as brief) and leaves the session file. An entry without a lane name, or one whose `lane.sh new` fails, stays and is named (`NOT MIGRATED`, exit 1). `resume.sh` names the entries still to migrate. Run it after the user approved the pattern and the gate.

## Atomic lanes

**The push right.** An `atomic` lane makes an empty commit, pushes it and opens a draft pull request before any work. The body contains your idea words. Then the agent pushes after each commit, **before** the gate and the review, so CI and all readers of the repository can see that code. In every other pattern only the orchestrator pushes. The orchestrator shows this, with the push remote, its URL, the branch, the base and the quick command, in the lane type question of each such lane. The limits on the agent's push (its one push command, no force, no push to the default branch) are role text, **not a technical guard**: protect your default branch. A pushed secret stays pushed: revoke it.

**Pushed commits never change.** Two scripts check the main rules; "one complete change" stays the reviewer's judgement.

- `commit-check.sh`: the quick command passes at each commit alone, in a temporary worktree (`quick=none` turns it off, and the checks are then only the agent's claim). The agent runs it on one commit before each push; the `commits` gate runs it on all of them. `commits` has no retry edge: you choose to run it again, change the command (`lane.sh set --key quick`), accept the broken commit, or stop.
- `findings-check.sh`: each review fix is one commit for one finding (trailer `Review-Finding: R1-F2`). The agent runs it before each push; the orchestrator runs the full check before it records the fix round. `merge.sh` does not enforce it.

A finding about a pushed commit itself is a history note: it never sends the lane back.

**Merging.** A squash loses the atomic commits. With auto-merge off (the default) you merge on GitHub and choose the method; the pull request body says which:

| Your button | Result on main |
| --- | --- |
| Rebase and merge | each atomic commit, with new ids; GitHub drops the empty commit |
| Squash and merge | one commit; the atomic commits are lost |
| Create a merge commit | each commit and a merge commit (that it keeps the empty commit too is not verified) |

So an `atomic` lane merges main into its branch only on a conflict, when branch protection requires a current branch, when the change needs the new main, or when you ask. The cost: its gate and review can run on an older base. A stopped lane leaves a draft pull request and a remote branch; the orchestrator asks before it closes the pull request and never deletes the branch.

## Browser check

An opt-in step in `pair`, `preview` and `atomic`: after the gate (and in `pair` and `atomic` after the review), a `browser` node runs the `browser-validator` role. It opens the lane's URL, walks the flows of a checklist (the `checklist` input, else flows it derives from the idea and the diff), saves screenshots and the console and network errors next to its report, and ends `pass`, `fail`, `blocked` or `skipped`.

- **Only with a URL.** The patterns declare `optional: [url, creds, checklist, env]`, and the node has `input: url`. A lane without a `url` input skips the node by `when` at once (`ready.sh`: `SKIP browser (input url not given)`, recorded by the engine): it never holds a lane.
- **Offered, never forced.** The router proposes it in the lane type question only for a user-facing change or a lane that targets a running environment.
- **Never production.** `lane.sh new` refuses a URL whose host is on the repository setting `browser-forbid` (in `.herdr-graph/settings.yaml`, a list of host globs), and any URL without `--not-production "<your words>"`, asked at lane approval. The role also stops on a host that looks like production.
- **Credentials** only from a file you name (`--input creds=<path outside the checkout>`): the lane keeps the path, the orchestrator never opens it, and the role never prints or stores its content. Test data is synthetic. An SSO prompt, a one-time code or a phone call is a question to you.
- **Verdicts.** `fail` goes back to the implementer (`retry: { to: impl, on: fail, max: 2 }`). `blocked` (no browser tool in the client, an environment that is not up, a host that looks like production) and `skipped` (the validator found nothing for a browser to check, with its reason) are recorded as skips (`--by blocked`, `--by agent`) and never hold the lane.
- **The pull request's environment.** With `--input env=deployment:<environment>` or `env=check:<check run name>`, the engine does not start the validator until `await-env.sh --lane L --node browser` saw the pull request head deployed (a GitHub deployment's `environment_url`, or a passed check run); the brief then names that URL. A failed or timed-out environment is a skip by `blocked`.
- **On the panel.** The report's first line, `browser: <verdict> <n> screenshots`, becomes the node's summary under the detail view's graph; the report tab shows the report with a link to each screenshot.
