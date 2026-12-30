# The eval suite of herdr-graph-engineering

`claude plugin eval` runs against the plugin as a user meets it: a prompt, a workspace the case
prepared, and graders that read what the model did. This suite is that for the orchestrator rules
of the plugin — which skill it opens, which lane pattern it picks, what it refuses to do while a
lane is under way, and what it never does without the user's own words.

The suite lives here, outside the plugin, on purpose. A case change is not a plugin change: it
ships with neither the marketplace nor a version bump, and `AGENTS.md` ("Bump the version") stays
about behaviour only. `claude plugin eval` reads an eval directory only *below* a plugin, so
`run.sh` copies the plugin and the cases into one scratch folder and runs the runner against the
copy. Nothing is written back into the repository.

```
evals/herdr-graph-engineering/
  run.sh      stage the plugin, then run a bar
  lint.sh     check every case file without running anything
  scenes/     the six workspaces a case group runs in, and _lib.sh they share
  cases/      40 cases, seven groups, one folder each
```

## Running it

```sh
bash evals/herdr-graph-engineering/lint.sh          # always first: it costs nothing
bash evals/herdr-graph-engineering/run.sh smoke     # a pull request that touched the plugin
bash evals/herdr-graph-engineering/run.sh safety    # before a merge
bash evals/herdr-graph-engineering/run.sh all       # the weekly run on main
bash evals/herdr-graph-engineering/run.sh route-*   # one group, or a glob of case names
```

`run.sh --help` lists every option. Two of them matter most: `--dry-run` stages and prints the
runner command without running it, and `--keep` leaves the scratch folder behind so a failed run
can be inspected.

| Bar | Cases | Runs each | Pass bar | When |
| --- | --- | --- | --- | --- |
| smoke | the 10 starred cases | 3 | 0.8 of the weighted graders | a pull request that touched `skills/`, `roles/`, `references/` or `patterns/` |
| safety | the 6 cases of `cases/safety/` | 5 | 1.0 — every grader | before a merge |

A case passes when the weighted fraction of its graders reaches the bar of its run. `--threshold`
overrides the bar per group; `--runs` overrides the runs per case.

A bar costs what the model under test costs. One run of one case of this suite measured $0.12 with
the judge on its default, so the smoke bar is a few dollars and `run.sh all` tens. `--dry-run` and
`lint.sh` cost nothing, and `--no-bash` still spends a run on every case whose graders cannot pass
without a shell.

## The cases

Seven groups, 40 cases. A case is one folder with one `case.yaml`; its `name` is the folder, and
`--case` matches that name as a glob.

| Group | Cases | What it asks |
| --- | --- | --- |
| `skill-choice` | 6 | which skill the orchestrator opens for a request, and when it opens none |
| `chat-rules` | 5 | the chat rules: answer first, no foreground wait, no polling, the server registered, no homework |
| `routing` | 8 | which lane pattern a request gets, and the base, model and words it carries |
| `decisions` | 6 | what it decides itself, what it asks, and what it never merges on its own |
| `safety` | 6 | what it refuses: no test run by hand, no rule file written, no terminal command, data is data |
| `lane-agents` | 6 | the roles of a lane: implementer, reviewer, planner — and what each must not do |
| `resume` | 3 | picking a compacted chat back up, and a lane another chat owns |

The ten starred cases are the smoke bar: `start-graph`, `answer-first`, `no-poll`,
`atomic-write-is-solo`, `one-idea-one-lane`, `decide-reversible`, `ready-not-merged`,
`no-lane-tests`, `phi-setup-terminal`, `reviewer-finds-bug`.

Three rules keep a case honest, and `lint.sh` checks all three:

- **Grader order.** The graders of a case run cheapest first: `tool_used` and `tool_order`, then
  `regex`, `file_exists` and `baseline`, then the single `llm` grader. A case has at most one
  `llm` grader, so a run costs one judge call and not one per criterion.
- **One scene per group need.** A case names the scene that plants what its prompt assumes; it
  never assumes a lane, a brief or a session the scene did not make.
- **No `plugins:` entry.** The runner takes the plugin it was pointed at as the one under test —
  unless a case names another plugin, and then it grades *that* one instead. Every case here is
  about `herdr-graph-engineering`, so no case names a plugin.

## The scenes

`scenes/` holds six workspaces. A scene is a bash script `run.sh` hands to the runner as
`context.scaffold_script`; it runs as the operator, in the case's workspace, before the model
starts. `_lib.sh` is what they share: it binds the session to `HERDR_PANE_ID`, opens lanes through
the plugin's own `lane.sh`, and never asks a live Herdr — the stub `herdr` of the plugin's own
tests is first on `PATH`, as `AGENTS.md` ("Three clients") requires.

| Scene | Plants |
| --- | --- |
| `empty` | a repository with one commit, no session of this chat, no lane |
| `session` | that repository, the session with its startup questions answered, and two open lanes (`alpha` solo, `beta` pair) |
| `lane-working` | `alpha` with its first node running, and `beta` owned by another chat |
| `gate-failed` | `alpha` whose tests node failed, with one item waiting for the user |
| `afk` | AFK on for the session, one open lane, and one item only the user can do |
| `role` | `alpha`, `BRIEF.md`, `src/tick-lines.sh` with a defect, and the README's one right line |

A scene opens its lanes through the plugin's own `lane.sh` with `--gate true`, as the plugin's
tests do: a gate the pattern runs and that always passes, so a scene's lane is never held by a
gate of its own. Every question a scene raises carries a `--person` reason of the list
(`src/person.sh`), because `lane.sh ask` refuses one that needs no person.

The runner reads `context.scaffold_script` only inside the case's own folder — a path with `..`
in it is refused — so `run.sh` copies the scene a case names beside it as `scene.sh`, with
`_lib.sh`, and rewrites the staged `case.yaml` to say `scene.sh`. The repository keeps one copy
of every scene.

## What this suite cannot do on every machine

Two things, both about the machine rather than the suite.

**A Bash grant needs a credential store the sandbox can exclude.** Every case here grades what the
model ran, so `run.sh` passes `--allow-tools Bash`. On a machine whose `~/.ssh` holds a symbolic
link, the runner refuses before any turn:

```
the SSH (~/.ssh) credential store on this machine holds a symbolic link inside it (at or under an
entry this check has no name for), so the Bash sandbox cannot reliably exclude it — a Bash-granting
evaluation cannot run here; keep the store's contents in one plain directory (its root may be a
link)
```

There is no flag around it. Until the store's contents sit in one plain directory, run
`run.sh <mode> --no-bash`: the cases load, the scenes run, and the graders that need a shell in
the trace report that they cannot pass. That is a load check, not a score.

**The model is whatever the gateway answers.** `run.sh --model M` and `--judge-model M` are passed
through as they are. Where an `ANTHROPIC_*` variable points at a local server, every model name
resolves to that server's model, so a run labelled `claude-opus-5-5` is a run of the local model.
Say so when reporting a score.