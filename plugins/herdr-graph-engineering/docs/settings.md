# Settings

Purpose: every skill and setting of the plugin, and the rules of AFK, auto-merge and auto-update.

Back to the [quick start](../README.md). All reference pages: [index](README.md).

## Skills

| Skill | Purpose |
|---|---|
| `orchestrate` | The one chat. It routes ideas into lanes and runs the graph of each lane. It checks evidence and retries within limits. It relays questions. It checks and records the draft pull request that the lane's implementer opens |
| `display` | A read-only picture of every lane. The lists are `NEEDS YOU`, `PLANNING`, `WORKING`, `REVIEWING`, `MERGING`, `WAITING TO MERGE`, `MERGED`, `DONE` and `CLOSED` (rules in `references/report.md`). Each lane shows its node chain, retries, open question and file references |
| `concurrency` | Judgement for many lanes at once: lanes that edit the same files, folding an ask into a running lane, merge order, merging `origin/main` in, version bumps at merge time, one writer per checkout. It sets a cap only when you ask for one. Guidance only, no state |
| `afk` | `on`, `off` or `status`. While AFK is on, nobody is here: no dialog opens, and what only you can do waits under NEEDS YOU. It shows the digest when you return. Only this command sets AFK |
| `auto-merge` | `on` or `off`, for the session, one repository or one lane. While it is on, the orchestrator may merge a lane's pull request after its gate and reviews pass. Off by default |
| `auto-done` | `on` or `off`, for the session, one repository or one lane. While it is on, the orchestrator disposes of the agent of a finished, ready lane without asking (DONE). Off by default |
| `auto-close` | `on` or `off`, for the session, one repository or one lane. While it is on, the orchestrator removes the worktree of a DONE lane without asking, when every removal check holds (CLOSED). Off by default |
| `auto-open-plans` | `on` or `off`, for the session, one repository or one lane. While it is on, a lane's finished plan opens in the browser once per revision when its NEEDS YOU item is recorded. Never while AFK is on. Off by default |
| `auto-open-files` | `on` or `off`, for the session, one repository or one lane. While it is on, the files a question is about open right before the orchestrator asks it, at most 4. Never while AFK is on. On by default |
| `settings wait-guard off` | `on` (default), `off` or `status`, for the session (`session.sh setting wait-guard`). While it is on, a hook stops a shell command of the orchestrator's chat that waits 5 s or more in the foreground. See [Chat rules and the wait hook](engine.md#chat-rules-and-the-wait-hook) |
| `force-close-lane` | Force-closes one lane from any state, also working, paused, with open questions or with running agents. It runs only on your explicit word, after one confirm question. It disposes of the lane's agents (also working ones), closes its tabs, withdraws its open questions, records your words and moves the lane to CLOSED (`engine.sh close --force --yes`). The branch and the pull request stay. A checkout with changes stays (`KEPT`). See `references/closing.md`, "Force close" |
| `auto-update` | `on`, `off` or `status`, for the session or one repository. While it is on, a merge in the repository that the installed plugins come from updates them at once and types `/reload-plugins` into each idle Claude Code orchestrator, then wakes it. Off by default |
| `auto-compact` | `on [percentage]`, `off` or `status`. It compacts the orchestrator's chat by itself at a share of its context. 40% is recommended; the orchestrator asks once at its start. It writes only the local settings of the folder that the orchestrator starts in, after a backup. Lane agents keep the default. Off by default |
| `ignore-ci-gates` | `on`, `off` or `status`, for the repositories, the session or one lane. While it is on, a failed or running GitHub CI check does not stop auto-merge (`src/ci.sh`). The local gate stays the gate. A check that GitHub itself requires still makes GitHub refuse the merge. A committed `.herdr-graph/settings.yaml` may set `ignore-ci`, `gate` and `gate-policy` for a repository. The plugin ignores any other key in that file |
| `preferred-agents` | Directives, `status` or `clear`, for the session, one repository or one lane; the narrowest scope that holds one wins. It limits which agent kinds run which scenario: a default list and overrides per role group (`impl`, `review`, `plan`, `investigate`, `monitor`), `second-opinion`, a role or `<lane type> lanes`. Examples: `claude only`, `claude except review`, `claude; review: codex`, `claude; second-opinion: any other`, `claude; impl: agy`. Default: every installed kind. A kind is `claude`, `codex`, `opencode`, `agy` or another one that Herdr supports; `agy` runs only when you name it here, in a role file of your own or with `--kind`; `any` and `any other` do not mean it, and a review takes it only when no other kind is allowed ([agy](agy.md)). Every pick obeys it (`kind.sh`); when it leaves a review only the implementer's kind, a fresh agent of that kind runs it and the lane notes `kind diversity off` ([Agents](agents.md#preferred-agents)) |
| `gate-policy` | A preset (`hotfix`, `fast`, `strict`, `ci-browser`, `ci-only`, `none`), `custom --text "..."`, `status` or `clear`. The scope is the session, one repository, one lane type (`--pattern`) or one lane; the narrowest scope wins. The policy sets what must pass locally before a lane's agent pushes and reports done. It also sets what must hold on GitHub before the lane is landable. Each lane type has a default: focused tests for `solo` and `fast`, the full suite for `pair`, `preview`, `atomic` and `improve`. `lane.sh new --gate-policy <value>` sets it for a new lane. `status` and the SETTINGS block show one row per lane type, with the source of its value. `ci-browser` runs no browser tests on this computer, and the lane lands only when CI passed. Each brief and follow-up of a lane with a set policy has a section "Tests here and on GitHub". A set policy maps onto `ignore-ci` and `ci-local`; their explicit values win ([`references/gate-policy.md`](../references/gate-policy.md)) |
| `artifact-proofs` | `on [--text "..."]`, `off`, `status` or `clear`, for the session, one repository, one lane type (`--pattern`) or one lane; the narrowest scope wins. Off by default. See [Artifact proofs](#artifact-proofs) |
| `auto-resolve-conflicts` | `on [--method merge|rebase] [--text "..."]`, `off`, `status` or `clear`, for the session, one repository, one lane type (`--pattern`) or one lane; the narrowest scope wins. Off by default; the method defaults to `merge`. See [Auto-resolve conflicts](#auto-resolve-conflicts) |
| `settings gates off` | `on` (default), `off`, `status` or `clear`, for the session, one repository or one lane (`session.sh setting gates`). While it is off, the engine does not start a ready gate node. It records the node as skipped by the setting ("gates off"). `merge.sh` counts that skip as passed and writes `(gates off)` in its MERGED line and its record. Every other merge check stays |
| `settings agents-list`, `settings tab-bar` | `on`, `off` or `status`, for this computer. They show whether Herdr's agents list and tab bar have the rows of this plugin. `on` and `off` print the text to add to your Herdr configuration or to remove; they never write that file. The report also names the layout of the agents list, which `agents-sidebar-layout` changes. See [Herdr's own lists](herdr-lists.md) |
| `settings spaces-list default` | Gives Herdr's spaces list Herdr's own default back: it takes the epic rows of an older release out of your Herdr configuration, with a backup (`spaces-default.sh`). See [The spaces list](herdr-lists.md#the-spaces-list) |
| `feedback-loop` | Turns the feedback loop on or off for the session (off by default). Before a lane is cleaned up, the orchestrator and the lane's agents write notes. The notes say how the whole flow could be better and how the repository's documentation could help more. General lessons, never task details, become improvement pull requests to this plugin or to that documentation |
| `epic` | Makes, changes, shows and closes epics and initiatives, and puts a lane in an epic ([Epics](../README.md#epics)). One change can be taken back with `undo`. |
| `regenerate-standup` | `[start\|YYYY-MM-DD]`. Prints the standup since the start of the work (the day the oldest closed lane was made) or since a day, from every lane file, the closed lanes and the archive (`lane.sh standup summary --since`). It leaves out bookkeeping lanes and the projects in `standup-settings.json` `exclude_projects`. With your consent it sets `since: start` there, so the panel's standup screen shows the whole history too (`lane.sh standup settings`). It never deletes a lane file or an archive line |
| `agents-sidebar-layout` | `default`, `type`, `type-cli`, `status`, or nothing for a question with previews. How Herdr's agents list shows each agent. See [Herdr's own lists](herdr-lists.md#choose-the-rows-of-the-agents-list). |
| `kind-register`, `kind-unregister` | `<name> <claude\|codex\|opencode> [command]`, or nothing for the list; `<name>`. Registers your own agent command as an agent kind of this computer, or removes it. See [Agents](agents.md#your-own-agent-commands). |
| `session-monitor` | Turns the session monitor on or off for the session (off by default). One monitor lane per orchestrator session, `monitor-session-<session>` (an old `session-monitor-<session>` is found too), watches every open lane and the host health: engine loop count (exactly 1), tick lock age, load, engine memory and main's CI. Its watched set follows the lanes as they open and close. While it is on, `start.sh` and `resume.sh` start it when it is missing, never a second one. Off moves it to DONE |

## AFK

Command: `/herdr-graph-engineering:afk on|off|status`.

AFK on means: work on your own, nobody is here. AFK off means: a person is here for the few things that need one. The way of work is the same in both. The orchestrator decides each question, records the decision with its undo, and moves each lane to its end. It never queues a decision for you.

Only five things need a person ([the one list](../references/needs-person.md)):

| Reason | What it is |
|---|---|
| `access` | A password, a login, a code, an accept in a client or on GitHub, a hand on a device |
| `money` | To spend, or to start something that costs |
| `secret` | To give out a key, a token or protected data |
| `final` | To delete work with no copy, to force-push, or to send a message in your name to a person outside |
| `limit` | To break a limit that you set in your own words |

| | AFK off | AFK on |
|---|---|---|
| One of the five | One item under NEEDS YOU, asked at once | The same item under NEEDS YOU. It waits, and nobody asks you. The other lanes go on |
| Everything else | Decided and recorded | Decided and recorded |

- AFK is off until that command turns it on. The orchestrator never asks to turn it on. `until=<UTC time>` ends it by itself.
- After `on`, one line names the repositories where auto-merge is off. Their finished lanes stop at "ready to merge".
- While AFK is on, no question dialog opens, also not "still away?". The one exception is a click in the graph panel: you are there for that item.
- You can answer an item in the panel at any time, also while AFK is on. One exception: a request for protected data is allowed or denied only while AFK is off.
- After `off`, each item that is still open is asked once.
- The AFK card of the panel shows the number of notes for you in the digest, for example `AFK ON · 3`. A note is a folder that stays, or a split that a report suggests.
- When you are back, the digest shows two parts: "Decided", with the undo of each one, and "Needs you", with these notes. A line of an older version stays there until you have seen it.
- A decision that is hard to undo gets a second agent first. When that agent disagrees, the orchestrator takes the safer option.
- `session.sh add --list standing --text "<your words>" --limit <class>` reserves a kind of decision for you. `plan-approval` reserves the approval of plans.
- A merge follows [auto-merge](#auto-merge). Your own words to merge a lane count with AFK on too.
- The checks of a merge, the data rules and the permission prompts of your client stay as they are. AFK answers no permission prompt.
- `--tiers`, `--lanes`, `--no-queued` and `--cleanup` of older versions do nothing. They print a note.

**Worktree removal without a question.** The setting `auto-close` turns it on. AFK has no switch of its own for it. `cleanup.sh run --afk --lane L` checks nine conditions in this order. When all hold, it runs `engine.sh close` and records it. When one does not hold, it prints `AFK WAIT <lane>: <n>. <condition>` and exits 6. Then the folder stays.

The nine conditions:

1. Auto-close is on for this lane.
2. The lane is done, with every extra criterion.
3. The lane has a recorded pull request, and `gh` says it is merged from the lane's branch.
4. The checkout has no changed or untracked file and no commit beyond its head.
5. The checkout has no ignored file except build output: `target/`, `node_modules/`, `build/`, generated test output `dist-test/`, `coverage/`, `.nyc_output/`, `test-results/`, `playwright-report/`, plus the lines of `~/.config/herdr-graph/safe-to-lose`.
6. No agent is working or blocked, and no other agent or lane uses the folder.
7. No other question is open, and the feedback is collected.
8. The folder is a linked worktree, not a main checkout or an adopted one.
9. `herdr worktree remove` runs without `--force`.

It never removes the worktree of a review or report lane, or of a merged-early, blocked, kept or dismissed lane. The orchestrator records each removal as partly reversible.

## Auto-open plans

Command: `/herdr-graph-engineering:auto-open-plans on|off|status|clear`, for the session, a repository or a lane.

- The narrowest setting wins: lane, then repository, then session.
- Off by default.
- While it is on, a lane's finished plan opens in the browser once per revision, as soon as its NEEDS YOU item is recorded.
- Never while AFK is on: nobody is there to read it.
- The NEEDS YOU item and its `[open plan]` button show either way.

## Auto-open files

Command: `/herdr-graph-engineering:auto-open-files on|off|status|clear`, for the session, a repository or a lane.

- The narrowest setting wins: lane, then repository, then session.
- On by default. `HERDR_GRAPH_AUTO_OPEN_FILES=off` turns the default off.
- While it is on, the files a question is about open right before the orchestrator asks it. It opens at most 4; more are offered.
- Never while AFK is on.
- The `[open]` buttons of the NEEDS YOU item show either way.
- `HERDR_GRAPH_EDITOR` names the program that opens text and code: one program, no arguments. Without it, the default text editor of the system opens them.
- `HERDR_GRAPH_BROWSER` names the web browser that opens a plan's HTML (`[open HTML]`, `plan-view.sh open html`) and the links of the scripts: a command, its words split. It wins when set. Without it, the browser of the system opens them: on Linux the default web browser (`xdg-settings get default-web-browser`), else `x-www-browser`, else `xdg-open`; on macOS `open`; on WSL and Windows the program of the Windows https URL association, else `wslview` or `explorer.exe`. A local file goes as a file URL, so the editor of its file type never opens it. `[open plan]` on a Markdown plan keeps its program.

The format, the buttons and what never opens are in [file-refs.md](../references/file-refs.md).

## Auto-merge

Command: `/herdr-graph-engineering:auto-merge on|off`, for the session, a repository or a lane.

- The narrowest setting wins. Plain `off` turns every one off.
- Off by default. The setting persists across sessions and compactions.

Only `merge.sh` merges. It merges the lane's recorded pull request, never a review lane's pull request. It merges only when all of these hold:

- No question is open.
- Every node passed, with at least one gate.
- The gate and each review passed on the pull request's head commit. An older commit is also accepted, when the lane's own diff is the same since then (only merges of the base, version lines and changelog files).
- The checkout is clean and pushed.
- No review requests changes, and no required review is missing.
- There is no conflict.
- Every CI check passed. `ignore-ci`, a gate policy that does not wait for CI, a hotfix lane and a job not started for billing are the exceptions. The merge record names each check that did not pass.

How `merge.sh` merges:

- It **marks a draft ready first**, because GitHub merges no draft.
- It merges only that commit (`--match-head-commit`).
- It never uses `--admin` or `--auto`. It never deletes a branch.
- It records the merge for you, like any decision.

`merge.sh sweep` does this for every open lane with a pull request and auto-merge on. For each other lane, it says what the lane waits for (`WAIT <lane> <reason>; next: <action>`). A lane that waits only on its merge shows as "waiting to merge: <reason>".

For an `atomic` lane the method is `rebase`. Before anything changes, `merge.sh` stops in these cases:

- The repository does not permit rebase.
- The branch has a merge commit.
- GitHub does not say that the branch is rebaseable.
- With no `--method`: you accepted a broken commit.

`merge.sh` never changes the method by itself. It says what each method does, and you choose.

## Artifact proofs

`/herdr-graph-engineering:artifact-proofs on` lets lane agents attach the proof of their change to the pull request as GitHub pull request artifacts: a screenshot of a UI change, a browser-check capture, a benchmark output, a test log or a coverage report. Only the implementer, browser-check and review agents get the short instructions, and only proof that the change produced: never secrets, `.env*` files, tokens, private data or full logs with credentials. `on --text "..."` adds one line of your own instructions, for example "only UI changes: one screenshot per changed screen, light and dark". Agents upload with the gh extension [gh-pr-artifact](https://github.com/github/gh-pr-artifact); they never install it. Without it, or when an upload fails, the agent writes `ARTIFACTS SKIPPED: <reason>` and the lane goes on. Pull Request Artifacts is a GitHub feature preview: run `bash scripts/artifact-proofs.sh setup [--pr URL]` to check the extension and an upload, read-only. Off, nothing changes: no brief gets a word more.

## Auto-resolve conflicts

`/herdr-graph-engineering:auto-resolve-conflicts on` hands a pull request conflict to the agent that owns the pull request. When the GitHub facts show that a lane's open pull request conflicts with its base (mergeable `CONFLICTING`) and every node of the lane is done, the engine sends the lane's implementer one brief: fetch, merge `origin/<base>` into the lane branch, resolve each conflict so that both sides keep their intent, run the lane's gate, push, and end with a RESULT line. An implementer that is gone is reopened first, as `reopen.sh` does. The brief goes once per head and base commit: a new commit on the base, or a new head, can bring one more, never a loop. The lane history records each brief, and the `pr-conflicts` event is acked. An agent that cannot resolve a conflict aborts, pushes nothing and ends with `RESULT: question`; its follow-up event brings the question to you, as before.

The method is `merge` by default: one merge commit and a plain `git push`. `--method rebase` rewrites the lane branch, and the agent pushes with `git push --force-with-lease`. Only use rebase when you set `--method rebase` for that scope. `on --text "..."` adds one line of your own instructions to the brief, for example "keep the lockfile of main". Off, nothing changes: the engine prints the `merge-base` DO line and the orchestrator handles the `pr-conflicts` event.

## Auto-update

Command: `/herdr-graph-engineering:auto-update on|off|status`, for the session or one repository.

- Off by default. The setting persists across sessions and compactions.
- It is stored in the session file with the other toggles.

While it is on, a merged pull request of a lane runs `self-update.sh` once. This occurs only when the repository is the source of an installed marketplace: the same git folder, or the same origin `owner/name`. The marketplace name alone is not sufficient.

- `merge.sh` runs it after its merge and prints the report.
- The engine tick (`engine.sh tick`) runs it for a merge done elsewhere, when it settles the merged lane. From the sweep, the report is also a Herdr notification and a `plugins/- self-updated` event (`self-update.sh report`).
- The plugin does not see a merge with no lane. Use `self-update.sh run --repo DIR` to update by hand.
- A run with nothing to do changes nothing.
- Later checks try a failed update again, three times in all.

A local checkout that a client reads is fast-forwarded to `origin/main` only when it is on `main` and `git merge --ff-only` accepts the update. An uncommitted change to a file the update does not touch stays as it is. Else the update skips it, and nothing installs from it. The `SKIP checkout` line says why, with git's own reason, and gives the `git` command to update it by hand. It never stashes, resets or merges.

| Client | How it is updated | How it was checked |
| --- | --- | --- |
| Claude Code | `claude plugin marketplace update M`, then `claude plugin update P@M --scope S` for each plugin that is behind. It never passes `--yes` | Stub test. Claude Code with an isolated `CLAUDE_CONFIG_DIR` and a local marketplace: the commands and their output. A GitHub marketplace: not run |
| Codex | A Git marketplace: `codex plugin marketplace upgrade M`. Then `codex plugin add P@M` for each plugin that is behind | Stub test. Codex with an isolated `CODEX_HOME` and a local marketplace: `add` again installs the new version. A Git marketplace: not run |
| OpenCode | Its links follow the fast-forwarded checkout. `install-skills.sh opencode --global` runs again for new skills and plugins. A project install (without `--global`): run the installer again by hand | The real installer on a throwaway checkout and config folder. OpenCode itself: not run |
| Herdr | A GitHub install: `herdr plugin update ID --yes`, tried two times. A linked plugin follows its checkout. When the version of the graph plugin changed, the update toggles its panel two times | Stub test. Herdr 0.9.5 with isolated folders: `plugin list --json` for a linked plugin. A GitHub install: not run |

The report names each version change. After a change, `self-update.sh` writes `reload.want` (the update) to the session folder. On each pass, `notify.sh` types `/reload-plugins` into every Claude Code orchestrator:

- only when the orchestrator is idle or done and its input box is empty; a busy one gets it at a later pass;
- once per update: the session's events file records it before the send, so two passes never send it twice.

`/reload-plugins` is a client command: it starts no turn. So a detached wait follows it, 60 s at most (`HERDR_GRAPH_RELOAD_WAIT`). When the pane shows `Reloaded:` and the orchestrator is idle with an empty input box, `notify.sh` sends one wake prompt: `graph: plugins reloaded after an update. Resume: ...`. When the wait ends first, `notify.sh` checks the screen once more 5 s later (`HERDR_GRAPH_RELOAD_RECHECK`). Only then does the wake say that the reload was not confirmed, and that the user should type `/reload-plugins`. The match ignores terminal styles. A reload that you type yourself gets one wake too: `graph: plugins reloaded. Resume: ...`. The signal is the screen: the last prompt above the empty input box is `/reload-plugins`, with its `Reloaded:` line. Claude Code runs no `SessionStart` hook for a plugin reload. Two reloads within 60 s get one wake. The wake follows the same rules as the reload: idle with an empty input box, once per update. A wake the wait could not send goes at a later pass.

Codex and OpenCode chats are not reloaded automatically. For them the `RESTART:` line says to start a new chat. Codex asks you to trust changed hooks.
