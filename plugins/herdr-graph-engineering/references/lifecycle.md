# Lifecycles

A lifecycle is **your own** way a task goes from its start to production: the stages, in order, what moves a lane into each one, the tracker status each one sets, and when the lane is done and closed. Every person works differently, so a lifecycle is a file of yours, never part of a repository or of the plugin:

```
${XDG_CONFIG_HOME:-~/.config}/herdr-graph/lifecycles/NAME.yaml
```

A repository, or a group of repositories, uses one lifecycle (its `repos` list). Make, check, share and apply one with `scripts/lifecycle.sh` or the `lifecycle` skill (`/herdr-graph-engineering:lifecycle`).

## The file

```yaml
name: work
repos: [~/src/app]            # the repositories that use it (lifecycle.sh use sets this)
tracker: tasks                # the ingest source of your tasks; its statuses are set by the stages
stages:
  - id: started
    on: lane-started          # what moves a lane into this stage
    status: Doing             # the tracker status it sets on the lane's task
    by: plugin                # plugin: automatic; me: your mark
    problem: Blocked          # the status your [problem] mark sets at this stage (or a later one without its own)
  - id: review
    on: review-started
    status: Review
  - id: pr-open
    on: pr-opened
    status: Ready for QA
    pr-labels:
      always: [build preview]                       # added to the pull request by itself
      ask:                                          # asked first, only when the PR changes these paths
        - {label: build everything, paths: [libs/core/**]}
  - id: preview
    on: check
    check: ~/.config/herdr-graph/checks/preview-ready.sh   # read-only; exit 0 = the stage holds
    ask: "Point the preview at this pull request, then answer done."
    status: In QA
  - id: qa-ok
    on: validated             # your mark: [validated] in the panel, or lifecycle.sh mark
    status: Ready to merge
    by: me
  - id: merged
    on: pr-merged
    manual: true              # you merge; the plugin only follows
    status: Staged
    lane: done                # the lane's agents go; the lane stays open for the stages after
  - id: shipped
    on: deployed
    manual: true
    status: Shipped
    by: me
  - id: live-ok
    on: validated
    status: Finished
    by: me
    lane: closed              # the end: the lane closes
deploy-window: 21:00 America/New_York   # a reminder only; it never triggers anything
settings:                     # repository settings it needs, set by lifecycle.sh use
  auto-merge: off
  close-on-merge: off
  auto-close: off
```

| `on` | The stage holds when |
| --- | --- |
| `lane-started` | the lane has started (not queued) |
| `review-started` | the lane is reviewing (or past it), or a node named `review…` ran |
| `pr-opened` | the lane has a pull request |
| `pr-merged` | the pull request merged (your merge, or auto-merge where you allow it) |
| `check` | the stage's `check` command exits 0. It runs in the repository with `HERDR_GRAPH_LANE`, `HERDR_GRAPH_REPO`, `HERDR_GRAPH_BRANCH`, `HERDR_GRAPH_PR_URL`, `HERDR_GRAPH_PR_NUMBER` and `HERDR_GRAPH_WORKTREE`, at most every `HERDR_GRAPH_LIFECYCLE_CHECK_EVERY` seconds (120) in the engine's tick, stopped after `HERDR_GRAPH_LIFECYCLE_CHECK_TIMEOUT` (120). It must only read. Its first line is what the lane shows. With `ask:`, the question is put first, under NEEDS YOU, and the check runs only after your answer. |
| any other word | your mark: `lifecycle.sh mark --lane L --event WORD`, or the panel's `[WORD]` button |

`by` defaults to `plugin` for the lane events and `check`, and to `me` for a word. `manual: true` says the step itself is yours (a merge, a deployment): the plugin never does it, it only follows. `problem` is reserved for your problem mark.

## What happens

The engine's tick moves each lane through every stage whose condition holds, in order (`lifecycle.sh step`). A stage that is entered:

- **sets its status** on each tracker task the lane works on (the item an ingest lane fed it, and the links of `ingest.sh link`; never a task of an ingest lane with `writeback: none`), through the protected write path. Under data rules `none`, or a tracker with no mark, the write is a DO line for the orchestrator. Under protected rules it is a protected request: allowed at once when you allowed this lifecycle's writes in a terminal (below), else one question under NEEDS YOU, as every protected write;
- **adds its `pr-labels`**: `always` at once; each `ask` label as one question when the pull request changes a matching path, added on your yes;
- **records** the stage, the time and who moved it (`<lane folder>/lifecycle/<lane>.json`, its `history`, `writes` and `view`).

A lane joins its repository's lifecycle while it is planning, working, reviewing or landable. A lane already reviewing or landable when it joins catches up without writes or labels. A merged or done lane never joins, and a monitor, ingest, protected, review, investigate or plan lane neither.

**The lane after the merge.** A lifecycle lane never closes on the merge (close-on-merge does not act on it). When it reaches a stage with `lane: done` its agents are released and it goes DONE, and it stays open: each tick says what it waits for (`WAIT <lane> lifecycle work: merged (Staged); next: shipped, on deployed (the user …)`) and raises no close question. At the stage with `lane: closed` the engine closes it.

**Your marks.** The next stage's `on` word moves it on: `lifecycle.sh mark --repo R --lane L --event validated`, or the panel's button. A word the next stage does not wait for is `NOT EXPECTED` (exit 6). `--event problem` sets the problem status of the current stage (or the nearest earlier one that has one), records the problem and gives the orchestrator a DO line to send the work back ([rework.md](rework.md)); the next stage's mark ends it.

## Writes without a question each time

Protected writes ask for each one ([data-rules.md](data-rules.md), "Protected writes"). For a lifecycle you may allow its statuses once, in a terminal:

```
bash scripts/data-rules.sh allow-lifecycle --source <tracker> --lifecycle <name>
```

It shows the statuses the lifecycle writes and asks for a typed confirmation line (weakening: never from a chat). The allow keeps a hash of the lifecycle's writes (its name, tracker and every `status` and `problem`): change the file and the allow no longer holds, so each write asks again until you allow it again. Only a status of the lifecycle, on a task the lane works on (`NOT LINKED` otherwise), goes without a question. `--remove` takes it back.

## Commands

| Command | What it does |
| --- | --- |
| `lifecycle.sh new NAME` | a starting file to edit |
| `lifecycle.sh list` / `show NAME` | the lifecycles; one's stages |
| `lifecycle.sh check NAME [--repo R]` | the file is well formed; with `--repo`, every status is on the board an ingest lane of the tracker read in R (`UNKNOWN STATUS`) |
| `lifecycle.sh use NAME --repo R` / `unuse --repo R` / `for --repo R` | R uses NAME (and no other lifecycle any more), and its `settings` are set for R |
| `lifecycle.sh export NAME [--out FILE]` / `import FILE [--name N] [--force]` | share one without its repositories; take one in |
| `lifecycle.sh stage --lane L [--json]` | where the lane is and what it waits for |
| `lifecycle.sh mark --lane L --event E` | your step |
| `lifecycle.sh writes NAME [--source S] [--sha]` | what it may write, and the hash an allow keeps |
| `lifecycle.sh items --lane L` | the tracker tasks the lane works on |

## The view

A lane that joined a lifecycle has `.lifecycle` in the view ([view-contract.md](view-contract.md)): `{name, file, items, index, count, since, stages: [{id, on, by, status, manual, lane, done, at, who}], stage, status, lane, next: {id, on, by, status, manual}, problem, deploy_window}`. The panel shows the stage, and your next step as a button when `next.by` is `me`.
