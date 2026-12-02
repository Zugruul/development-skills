# Settings

Purpose: every skill and setting of the plugin, and the rules of AFK, auto-merge and auto-update.

Back to the [quick start](../README.md). All reference pages: [index](README.md).

## Skills

| Skill | Purpose |
|---|---|
| `orchestrate` | The one chat: route ideas into lanes, run each lane's graph, check evidence, retry within limits, relay questions, check and record the draft pull request the lane's implementer opens |
| `display` | Read-only picture of every lane: `NEEDS YOU`, `PLANNING`, `WORKING`, `REVIEWING`, `MERGING`, `WAITING TO MERGE`, `MERGED`, `DONE` and `CLOSED` (rules in `references/report.md`), each with its node chain, retries, open question and file references |
| `concurrency` | Judgement for many lanes at once: lanes that edit the same files, folding an ask into a running lane, merge order, merging `origin/main` in, version bumps at merge time, one writer per checkout, a cap only when you ask for one. Guidance only, no state |
| `afk` | `on`, `off` or `status`: while on, the orchestrator decides the safe things itself, records each, and shows the list when you return. Only this command sets it |
| `auto-merge` | `on` or `off`, for the session, one repository or one lane: while on, the orchestrator may merge a lane's pull request after its gate and reviews pass. Off by default |
| `auto-done` | `on` or `off`, for the session, one repository or one lane: while on, a finished, ready lane's agent is disposed of without asking (DONE). Off by default |
| `auto-close` | `on` or `off`, for the session, one repository or one lane: while on, a DONE lane's worktree is removed without asking when every removal check holds (CLOSED). Off by default |
| `force-close-lane` | Force-closes one lane from any state (also working, paused, with open questions or running agents), only on your explicit word, after one confirm question: its agents are disposed of (also working ones), its tabs closed, its open questions withdrawn, your words recorded, CLOSED (`engine.sh close --force --yes`). The branch and the pull request stay; a checkout with changes stays (`KEPT`). `references/closing.md`, "Force close" |
| `auto-update` | `on`, `off` or `status`, for the session or one repository: while on, a merge in the repository the installed plugins come from updates them at once. Off by default |
| `auto-compact` | `on [percentage]`, `off` or `status`: compacts the orchestrator's chat by itself at a share of its context, 40% recommended (the orchestrator asks once at its start). It writes only the local settings of the folder the orchestrator starts in, after a backup; lane agents keep the default. Off by default |
| `ignore-ci-gates` | `on`, `off` or `status`, for the repositories, the session or one lane: while on, a failed or running GitHub CI check does not stop auto-merge (`src/ci.sh`); the local gate stays the gate, and a check GitHub itself requires still makes GitHub refuse the merge. A committed `.herdr-graph/settings.yaml` may set `ignore-ci`, `gate` and `gate-policy` for a repository; any other key there is ignored |
| `gate-policy` | a preset (`hotfix`, `fast`, `strict`, `ci-only`), `custom --text "..."`, `status` or `clear`, for the session, one repository, one lane type (`--pattern`) or one lane (the narrowest wins): what must pass locally before a lane's agent pushes and reports done, and what must hold on GitHub before the lane is landable. Each lane type has a default; `status` and the SETTINGS block show one row per lane type with where its value comes from. A set policy maps onto `ignore-ci` and `ci-local`, whose explicit values win ([`references/gate-policy.md`](../references/gate-policy.md)) |
| `settings gates off` | `on` (default), `off`, `status` or `clear`, for the session, one repository or one lane (`session.sh setting gates`): while off, the engine records each ready gate node as skipped by the setting ("gates off") instead of starting it; `merge.sh` counts that skip as passed and says `(gates off)` in its MERGED line and its record; every other merge check stays |
| `feedback-loop` | Turns the feedback loop on or off for the session (off by default): before a lane is cleaned up, the orchestrator and the lane's agents note how the whole flow could have been better; and how the repository's documentation could have helped more; general lessons, never task details, become improvement pull requests to this plugin or to that documentation |

## AFK

`/herdr-graph-engineering:afk on|off|status`. Off until that command turns it on; the orchestrator never asks. Default scope: tiers 1 and 2, all lanes, queued ideas (still only under a standing worktree approval), no worktree removal, until you return. `on cleanup` ticks worktree removal.

| | |
|---|---|
| Tier 1, alone | start a ready node, retry within limits, record a checked result, answer an agent only from your quoted words, prompt a stopped agent once, close finished tabs, push the lane branch, check and record the implementer's draft pull request, start a queued idea (queue it as a lane, or start a queued `user` lane; the engine starts the others by their start condition) |
| Tier 2, only if a fresh read-only agent of another kind agrees | a choice a commit can undo, replacing a failed agent, rerunning or stopping a gate |
| Tier 3, always waits | approve, mark ready or merge (except auto-merge), force-push, posting, deleting or removing (except the checked removal), `human` nodes, secrets, installs, permission prompts, new repositories or gate commands, going past a limit, adopting |

Each decision is recorded **before** it is acted on (`decide.sh`, which refuses tier 3, a tier 2 without its second-opinion file and an answer without its source). While something waits no dialog is opened; the other lanes go on. While AFK is on, the orchestrator never opens a question dialog, also not "still away?": an open dialog would block every lane until you answer. Each question waits under NEEDS YOU, with a Herdr notification. When you send a message, it does what you ask, may first show "Decided while you were away" (with what can and cannot be undone), and names the command that ends AFK. AFK ends only with `/herdr-graph-engineering:afk off` (or its `until` time). AFK cannot answer the orchestrator's own permission prompts. These are written rules: no hook blocks a command.

**AFK worktree removal** (`cleanup.sh run --afk`) happens only when all nine hold: AFK on with `cleanup`, for this lane; the lane done with every extra criterion; a recorded pull request that `gh` says is merged from the lane's branch; no changed or untracked file and no commit beyond its head; no ignored file except build output (`target/`, `node_modules/`, `build/`, generated test output `dist-test/`, `coverage/`, `.nyc_output/`, `test-results/`, `playwright-report/`, plus the lines of `~/.config/herdr-graph/safe-to-lose`); no working or blocked agent and no other agent or lane in the folder; no other open question and feedback collected; a linked worktree, not a main checkout or an adopted one; `herdr worktree remove` without `--force`. It is never done for review or report lanes, or merged-early, blocked, kept or dismissed ones. It is recorded as partly reversible.

## Auto-merge

`/herdr-graph-engineering:auto-merge on|off`, for the session, a repository or a lane (the narrowest setting wins; plain `off` turns every one off). Off by default; it persists across sessions and compactions. Only `merge.sh` merges: the lane's recorded pull request, never a review lane's; no open question; every node passed, with at least one gate; the gate and each review passed on the pull request's head commit, or on an older one since which the lane's own diff is the same (only merges of the base, version lines and changelog files); the checkout clean and pushed; no requested changes or missing required review; no conflict; every CI check passed. It **marks a draft ready first** (GitHub merges no draft), merges only that commit (`--match-head-commit`), never uses `--admin` or `--auto`, never deletes a branch, and records the merge for you like an AFK decision. `merge.sh sweep` does this for every open lane with a pull request and auto-merge on, and says what each other one waits for (`WAIT <lane> <reason>; next: <action>`); a lane that waits only on its merge shows as "waiting to merge: <reason>". For an `atomic` lane it is `rebase`, and before anything changes `merge.sh` stops when the repository does not permit rebase, the branch has a merge commit or GitHub does not say it is rebaseable, and, with no `--method`, when you accepted a broken commit. It never changes the method by itself: it says what each method does, and you choose.

## Auto-update

`/herdr-graph-engineering:auto-update on|off|status`, for the session or one repository. Off by default; it persists across sessions and compactions. It is stored in the session file with the other toggles.

While it is on, a merged pull request of a lane runs `self-update.sh` once, when the repository is the source of an installed marketplace (the same git folder, or the same origin `owner/name`; the marketplace name alone is not enough). `merge.sh` runs it after its merge and prints the report. `cleanup.sh check` runs it for a merge done elsewhere; from the sweep, the report is also a Herdr notification and a `plugins/- self-updated` event (`self-update.sh report`). A merge with no lane is not seen: `self-update.sh run --repo DIR` updates by hand. A run with nothing to do changes nothing. A failed update is tried again by later checks, three times in all.

A local checkout that a client reads is fast-forwarded to `origin/main` only when it is on `main` with no uncommitted or untracked file. Else it is skipped, and nothing installs from it.

| Client | How it is updated | How it was checked |
| --- | --- | --- |
| Claude Code | `claude plugin marketplace update M`, then `claude plugin update P@M --scope S` for each plugin behind. It never passes `--yes` | Stub test. Claude Code with an isolated `CLAUDE_CONFIG_DIR` and a local marketplace: the commands and their output. A GitHub marketplace: not run |
| Codex | A Git marketplace: `codex plugin marketplace upgrade M`. Then `codex plugin add P@M` for each plugin behind | Stub test. Codex with an isolated `CODEX_HOME` and a local marketplace: `add` again installs the new version. A Git marketplace: not run |
| OpenCode | Its links follow the fast-forwarded checkout; `install-skills.sh opencode --global` runs again for new skills and plugins. A project install (without `--global`): run the installer again by hand | The real installer on a throwaway checkout and config folder. OpenCode itself: not run |
| Herdr | A GitHub install: `herdr plugin update ID --yes`, tried twice. A linked plugin follows its checkout. When the graph plugin's version changed, its panel is toggled twice | Stub test. Herdr 0.9.5 with isolated folders: `plugin list --json` for a linked plugin. A GitHub install: not run |

The report names each version change. After a change, restart the orchestrator chat to load new skills and hooks (Claude Code can use `/reload-plugins`; Codex asks you to trust changed hooks).
