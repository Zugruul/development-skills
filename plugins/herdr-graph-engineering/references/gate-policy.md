# Gate policy

A gate policy says what must pass before a lane is finished. It has two parts:

- **local**: what must pass in the lane's checkout before its agent pushes and reports done (no gate, focused test sections, the full suite, shellcheck).
- **remote**: what must hold on GitHub before `merge.sh` calls the lane landable (CI checks or none, a passed code review, no conflict).

The lane's agent and its gate node run the local part, never the orchestrator. The orchestrator never runs tests, gates, builds or package managers in a lane checkout. A gate failure goes back through `lane.sh retry`. A gate that misses a test section gets it with `lane.sh set --key gate`, and the gate node runs it. A failure that looks flaky is a retry of the gate node, never a manual run (`running.md`, "A node failed").

Set it with `/herdr-graph-engineering:gate-policy` or the `settings` skill: `bash "../scripts/session.sh" setting gate-policy <value> [scope] --session <session>`. The script is `src/gatepolicy.sh`.

## Values

A value is a preset or free text. `none` is the user's "no gates": an engine setting, not a note to the orchestrator (item 21).

| Preset | local | remote |
| --- | --- | --- |
| `hotfix` | no local gate; one self-review of the diff | no CI wait |
| `fast` | focused test sections and shellcheck | CI ignored |
| `strict` | the full suite and shellcheck | CI passed, and a code review passed |
| `ci-only` | no local gate | CI on GitHub is the gate |
| `none` | no gate, no review: the engine skips the lane's gate nodes, review nodes and review post steps when they would start (`skipped by setting`, "gate-policy none"), and `merge.sh` counts those skips as passed | no CI wait |
| `custom` | the text of `--text "..."` | the text of `--text "..."` |

Free text (`custom --text "<what must pass locally and on GitHub>"`) is stored as it is, one line, never a secret. Follow it as the user wrote it. The status table shortens it to one row: read the whole text with `session.sh show --json --session <session> | jq .gatepolicy`.

## The default per lane type

When nothing is set, each lane type has a default. The defaults describe what the patterns and `merge.sh` already do, so they change nothing.

| Lane type | local | remote |
| --- | --- | --- |
| `hotfix` | none + self-review | no CI wait (`merge.sh` already lands a hotfix lane without CI) |
| `fast` | focused sections + shellcheck | CI, unless `ignore-ci` is on |
| `solo` | full suite + shellcheck | CI, unless `ignore-ci` is on |
| `pair`, `preview`, `atomic`, `improve` | full suite + shellcheck | CI (unless `ignore-ci` is on) and the code review passed |
| `investigate`, `plan`, `review`, `adopt`, `task` | no gate | no pull request |

A lane type with no pull request keeps its default under a session or repository policy. Only its lane type scope or a lane scope changes it.

## Scopes

The narrowest scope wins: **lane > lane type > repository > session > default**.

| Scope | Command |
| --- | --- |
| lane | `session.sh setting gate-policy <value> --repo R --lane L` |
| lane type | `session.sh setting gate-policy <value> --pattern <type>` |
| repository | `session.sh setting gate-policy <value> --repo R`; below it, a committed `<checkout>/.herdr-graph/settings.yaml` may hold `gate-policy: <preset or text>` (shown as `repo file`) |
| session | `session.sh setting gate-policy <value>` |

`clear` with a scope removes that scope's value. A plain `clear` removes every gate-policy value of the session. The values live in the session file (`.gatepolicy`), so they survive every compaction and a new session.

## The status table

`session.sh setting gate-policy status [--repo R]` prints one row per lane type, then one row per lane with its own policy, then each free text. Each row ends with the scope its value comes from: `default`, `session`, `repo file`, `repository`, `lane type` or `lane`. The same block is part of the SETTINGS block at startup and after a compaction (`resume.sh --settings`). Each row fits 80 columns inside that block:

```
  GATE-POLICY (lane > lane type > repository > session > default)
    hotfix      local: none + self-review  remote: no CI wait       (default)
    fast        local: focused+shellcheck  remote: CI per ignore-ci (default)
    pair        local: full + shellcheck   remote: CI + code review (repository)
```

## What the engine does with it

The engine reads only a policy that was set, never a default. The existing settings keep their meaning, and an explicit value of theirs wins:

| Policy | Engine effect | Existing setting that wins |
| --- | --- | --- |
| remote does not wait for CI (`hotfix`, `fast`) | `src/ci.sh` counts a failed or running check as skipped, named `(gate-policy)` | `ignore-ci` with any explicit value for the lane (`off` for a lane or repository waits for CI again) |
| local is the full suite (`strict`) | `lane.sh new` takes the repository's `gate` without the question, as `ci-local` does; with no repository gate it asks as before | `ci-local` with any explicit value |
| any policy | a finished lane is landable only when CI on its pull request's head counts as passed (`engine.sh` `ci_hold`, the same `src/ci.sh` verdict as `merge.sh`): a failed check keeps it working with `DO <lane> ci-failed`; a check that still runs, or a fresh head with workflows and no CI run yet, keeps it working with a `WAIT` line. A hotfix lane waits for no running CI, but a failed check holds it. A gate of `true` checks nothing locally, so CI is then the lane's only check (items 7, 17, 31) | `ignore-ci` on, or a remote part that does not wait for CI: the check counts as skipped |
| everything else (no local gate, self-review, a code review, free text) | none: the orchestrator follows it | none |

`merge.sh` keeps all its other checks: required reviews, no conflict, every gate and code review passed on the head, versions. GitHub's own required checks still apply.

## What the orchestrator does with it

1. At lane start, read the lane's row (`session.sh setting gate-policy status --repo R`, and the lane's own row once it exists).
2. **local**: propose the gate command from it in the lane question (the focused sections, or the full suite; shellcheck, when named, is part of that command), and write it into the implementer's brief as the rule for tests before it pushes and reports done. With no local gate (`hotfix`, `ci-only`), prefer a pattern without a gate node (`hotfix`), or propose the smallest command the user approves.
3. **remote**: for `strict` and the default of `pair`, `preview`, `atomic` and `improve`, pick a pattern with a code review node. For `ci-only`, the lane is landable only when CI on GitHub passed: keep `ignore-ci` off for it.
4. Free text: follow it as written; when it is not clear for this lane, ask the user once.

## One skill, not two

Local and remote are two parts of one policy: a preset sets both, and the scopes and the status table are the same for both. One skill keeps them in step. Split it into two skills only if one part grows its own commands.
