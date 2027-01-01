# Gate policy

A gate policy says what must pass before a lane is finished. It has two parts:

- **local**: what must pass in the lane's checkout before its agent pushes and reports done (no gate, focused test sections, the full suite, shellcheck).
- **remote**: what must hold on GitHub before `merge.sh` calls the lane landable (CI checks or none, a passed code review, no conflict).

The lane's agent and its gate node run the local part, never the orchestrator. The orchestrator never runs tests, gates, builds or package managers in a lane checkout. A gate failure goes back through `lane.sh retry`. A gate that misses a test section gets it with `lane.sh set --key gate`, and the gate node runs it. A failure that looks flaky is a retry of the gate node, never a manual run (`running/04-when-an-event-arrives.md`).

Set it with `/herdr-graph-engineering:gate-policy` or the `settings` skill: `bash "../scripts/session.sh" setting gate-policy <value> [scope] --session <session>`. The script is `src/gatepolicy.sh`.

## Values

A value is a preset or free text. `none` is the user's "no gates": an engine setting, not a note to the orchestrator (item 21).

| Preset | local | remote |
| --- | --- | --- |
| `hotfix` | no local gate; one self-review of the diff | no CI wait |
| `fast` | focused test sections and shellcheck | CI ignored |
| `strict` | the full suite and shellcheck | CI passed, and a code review passed |
| `ci-browser` | the lint, the types and the unit tests of the changed parts; no browser tests on this computer | CI passed, browser tests included |
| `ci-only` | no local gate | CI on GitHub is the gate |
| `none` | no gate, no review: the engine skips the lane's gate nodes, review nodes and review post steps when they would start (`skipped by setting`, "gate-policy none"), and `merge.sh` counts those skips as passed | no CI wait |
| `custom` | the text of `--text "..."` | the text of `--text "..."` |

Free text (`custom --text "<what must pass locally and on GitHub>"`) is stored as it is, one line, never a secret. Follow it as the user wrote it. The status table shortens it to one row: read the whole text with `session.sh show --json --session <session> | jq .gatepolicy`.

## The default per lane type

When nothing is set, each lane type has a default. The engine never enforces a default: it is the gate that the orchestrator proposes in the lane question and writes into the brief.

| Lane type | local | remote |
| --- | --- | --- |
| `hotfix` | none + self-review | no CI wait (`merge.sh` already lands a hotfix lane without CI) |
| `fast` | focused sections + shellcheck | CI, unless `ignore-ci` is on |
| `solo` | focused: the tests of the changed parts + the lint of the changed files | CI, unless `ignore-ci` is on |
| `pair`, `preview`, `atomic`, `improve` | full suite + shellcheck | CI (unless `ignore-ci` is on) and the code review passed |
| `investigate`, `plan`, `review`, `adopt`, `task` | no gate | no pull request |

A lane type with no pull request keeps its default under a session or repository policy. Only its lane type scope or a lane scope changes it.

A policy that a repository or a user set wins over the default, for `solo` too: with `strict`, `solo` runs the full suite. A repository's own `gate` (`.herdr-graph/settings.yaml`) stays the gate that the lane question proposes.

**Where the full suite runs for `solo`.** The lane's own checkout runs only the focused tests, so another check must find a fault in a part that the lane did not touch:

- **On GitHub.** CI runs the full suite on the pull request. The lane is landable only when CI passed, unless `ignore-ci` is on.
- **One time for a group.** With no CI, or with `ignore-ci` on, run the full suite once on the fresh base after a group of lanes merged (a `task` lane), not once for each lane.

To get the full suite in each `solo` lane again: `session.sh setting gate-policy strict --pattern solo`. `strict` also asks for CI and a code review. For the full suite alone, use your own text: `custom --text "the full suite locally, then CI"`.

## `solo` or `fast`

Both run the same local tests by default. The rest is different:

| | `solo` | `fast` |
| --- | --- | --- |
| When | the normal type for a change in one area | only when the user asks for speed or names `fast` |
| Work | the whole change, test first | the smallest fix with one focused test |
| Draft pull request | the implementer opens it when the whole change is ready; it is a check at the end | a step of the graph: it must be open before the gate starts |
| User's words | not needed | `--words`, else a warning |

## Scopes

The narrowest scope wins: **lane > lane type > repository > session > default**.

| Scope | Command |
| --- | --- |
| lane | `session.sh setting gate-policy <value> --repo R --lane L`; for a new lane, `lane.sh new ... --gate-policy <value>` |
| lane type | `session.sh setting gate-policy <value> --pattern <type>` |
| repository | `session.sh setting gate-policy <value> --repo R`; below it, a committed `<checkout>/.herdr-graph/settings.yaml` may hold `gate-policy: <preset or text>` (shown as `repo file`) |
| session | `session.sh setting gate-policy <value>` |

**One command starts a lane** with its policy, its model and its start time, for each type that changes code:

```bash
lane.sh new --lane <lane> --pattern <type> --why "<reason>" --idea "<idea>" --gate "<approved gate>" --branch <branch> \
    --gate-policy <value> --input model=<model> --queued --after now --brief <brief file>
```

- `<value>` is one preset, or the user's text (two words or more, stored as `custom`). Pass it only from the user's own words or their standing answer. Without the option, the scopes below the lane decide. `solo` needs no value for focused tests: that is its default. The preset `fast` also ignores CI, so a `solo` lane with it runs the full suite nowhere.
- The policy is stored before the lane, so the engine never sees the lane without it. When it cannot be stored, no lane is made (`NO LANE MADE`).
- The gate command stays necessary for a type with a gate node, also with `none`, `hotfix` or `ci-only`. With `strict` and no `--gate`, the lane takes the repository's `gate`.
- The engine makes the worktree and starts the first agent at its next tick, which the command asks for.
- A new lane with the name of a closed lane gets the policy of that name when the command gives none. The line `GATE POLICY <lane> <preset> (set before for this name ...)` says so.

`clear` with a scope removes that scope's value. A plain `clear` removes every gate-policy value of the session. The values live in the session file (`.gatepolicy`), so they survive every compaction and a new session.

## The status table

`session.sh setting gate-policy status [--repo R]` prints one row per lane type, then one row per lane with its own policy (a closed lane has no row), then each free text. Each row ends with the scope its value comes from: `default`, `session`, `repo file`, `repository`, `lane type` or `lane`. The same block is part of the SETTINGS block at startup and after a compaction (`resume.sh --settings`). Each row fits 80 columns inside that block:

```
  GATE-POLICY (lane > lane type > repository > session > default)
    hotfix      local: none + self-review  remote: no CI wait       (default)
    fast        local: focused+shellcheck  remote: CI per ignore-ci (default)
    solo        local: focused+shellcheck  remote: CI per ignore-ci (default)
    pair        local: full + shellcheck   remote: CI + code review (repository)
```

## What the engine does with it

The engine reads only a policy that was set, never a default. The existing settings keep their meaning, and an explicit value of theirs wins:

| Policy | Engine effect | Existing setting that wins |
| --- | --- | --- |
| remote does not wait for CI (`hotfix`, `fast`) | `src/ci.sh` counts a failed or running check as skipped, named `(gate-policy)` | `ignore-ci` with any explicit value for the lane (`off` for a lane or repository waits for CI again) |
| local is the full suite (`strict`) | `lane.sh new` takes the repository's `gate` without the question, as `ci-local` does; with no repository gate it asks as before | `ci-local` with any explicit value |
| any policy | a finished lane is landable only when CI on its pull request's head counts as passed (`engine.sh` `ci_hold`, the same `src/ci.sh` verdict as `merge.sh`): a failed check keeps it working with `DO <lane> ci-failed`; a check that still runs, or a fresh head with workflows and no CI run yet, keeps it working with a `WAIT` line. A hotfix lane waits for no running CI, but a failed check holds it. A gate of `true` checks nothing locally, so CI is then the lane's only check (items 7, 17, 31) | `ignore-ci` on, or a remote part that does not wait for CI: the check counts as skipped |
| CI must have passed (`ci-browser`) | `src/ci.sh`: no check at all, only skipped checks, checks that were not read, or a job that GitHub never started over billing also hold the lane; a hotfix lane waits for a running CI too. `lane.sh new` prints one `WARNING: CI IGNORED` line when `ignore-ci` is on for the lane: then nothing checks the browser tests before the merge | `ignore-ci` with any explicit value: `on` ignores CI; `off` waits for CI, as the policy does |
| everything else (no local gate, self-review, a code review, free text) | the section in each brief (below); the orchestrator follows it | none |

`merge.sh` keeps all its other checks: required reviews, no conflict, every gate and code review passed on the head, versions. GitHub's own required checks still apply.

## The policy in the briefs

A set policy reaches each agent by itself, at any scope. Nothing depends on the memory of the orchestrator.

- **Each brief.** The engine adds the section `## Tests here and on GitHub` to the brief of each agent that can run tests: an implementer, a reviewer, a browser check, a role of your own, and each retry. The section has the local part ("Here") and the remote part ("On GitHub"), and it wins over other texts of the brief about tests. Free text goes in word for word. With `ignore-ci` on for the lane, the section is there also with no policy set, and its last line says not to wait for CI on GitHub: that wins over the policy. Roles that run no tests get nothing: `monitor`, `poster`, `fetcher`, `task-reporter` and the `ui-` roles.
- **Each follow-up.** `brief.sh send` puts the same section at the end of a text to such an agent, when the text has none. Your file stays as it is. An answer that you type into a dialog gets no section.
- **No set policy**: no brief gets one word more.
- **A change** counts for the next brief or follow-up. It is not sent to agents that work now. The command prints one `NOTE` line with the open lanes that have an agent at work without the new policy. To tell such an agent now, send it a follow-up with `brief.sh send --steer`.
- **The browser check of the graph** (an agent looks at a running app) is not a test suite. It stays as it is, also with `ci-browser`.

**A gate command against the policy.** `lane.sh new` and `lane.sh set --key gate` print one line `WARNING: GATE AGAINST POLICY` when the policy says that browser tests do not run on this computer, and the command names a browser test runner or an e2e run. The policy says it with the preset `ci-browser`, or with a free text such as "browser tests only on GitHub". This is a guess from the words: it never refuses and never changes the command. A command that hides the runner (`npm test`) gives no warning.

## What the orchestrator does with it

1. At lane start, read the lane's row (`session.sh setting gate-policy status --repo R`, and the lane's own row once it exists).
2. **local**: take the gate command of the lane from it (the focused sections, or the full suite; shellcheck, when named, is part of that command). Write the command into the implementer's brief as the rule for tests before it pushes and reports done. For `solo` and `fast` with no set policy, propose the focused tests of the changed parts and the lint of the changed files. With no local gate (`hotfix`, `ci-only`), prefer a pattern without a gate node (`hotfix`), or propose the smallest command the user approves.
3. **remote**: for `strict` and the default of `pair`, `preview`, `atomic` and `improve`, pick a pattern with a code review node. For `ci-only`, the lane is landable only when CI on GitHub passed: keep `ignore-ci` off for it.
4. `ci-browser`: propose the lint, the types and the unit tests of the changed parts, never a browser test runner. Look in the package scripts for a hidden one.
5. Free text: follow it as written; when it is not clear for this lane, take the reading that checks more, and record it.

## One skill, not two

Local and remote are two parts of one policy: a preset sets both, and the scopes and the status table are the same for both. One skill keeps them in step. Split it into two skills only if one part grows its own commands.
