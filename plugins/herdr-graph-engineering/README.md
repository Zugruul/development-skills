# herdr-graph-engineering

Graph engineering on [Herdr](https://herdr.dev), kept thin. You talk to **one orchestrator chat**. Every idea you give it becomes a **lane**: its own Herdr worktree running a small graph of steps copied from a **pattern**. The orchestrator starts what is ready, checks what comes back, retries within limits, and comes to you only when a lane needs you.

```text
you ›  start task: add rate limiting to the public API
you ›  investigate why the nightly sync got slow

graph › /herdr-graph-engineering:display
NEEDS YOU (1)
  why-sync-slow  investigate  investigate ?
    ? Which environment, staging or production?
WORKING (1)
  task-rate-limit  solo  impl ✓ → tests ⟳ retry 1/3
```

## Clients

The orchestrator and every lane agent can each be Claude Code, Codex or OpenCode.

| Client | Install |
| --- | --- |
| Claude Code | `claude plugin marketplace add Zugruul/development-skills`, then `claude plugin install herdr-graph-engineering@development-skills` (installs `herdr` too) |
| Codex | `codex plugin marketplace add Zugruul/development-skills`, `codex plugin add herdr@development-skills` and `codex plugin add herdr-graph-engineering@development-skills` (Codex installs no dependency by itself). Then open `/hooks` and trust this plugin's hooks, and again after an update: until then none of them runs |
| OpenCode | a clone, then `./install-skills.sh opencode --global`: the skills, and `opencode/herdr-graph.js` linked into OpenCode's plugin folder. Use `--global`: a lane agent works in a new worktree, which a project install does not reach |

The graph side panel is a Herdr pane, the same for the three clients. The bash panel (`scripts/panel.sh`) is the default. The new Ink panel (`panel/`, mocked data for now) needs Node 20 or later and starts only with `GRAPH_PANEL=ink` or a `panel=ink` line in the plugin config file; without Node 20 the bash panel starts and names the reason in its footer. See `panel/README.md`.

Claude Code and Codex run `hooks/hooks.json`. OpenCode runs no command hooks, so the OpenCode plugin turns its events into the same script calls:

| What | Claude Code | Codex | OpenCode |
| --- | --- | --- | --- |
| A lane agent's result at turn end | `Stop` hook | `Stop` hook | `session.idle` |
| Its question | `AskUserQuestion` hooks | `request_user_input` hooks, where Codex offers that tool; by default it asks in text, which its result line and screen report | `question.*` events |
| Its permission request | `PermissionRequest` hook | `PermissionRequest` hook | `permission.asked` |
| Its client's own error | `StopFailure` hook | **Codex has no such hook**: the lane shows as `stopped` or from its screen, and the orchestrator reads the screen | `session.error` |
| The orchestrator may not leave a question unasked; the AFK reminder | `Stop`, `UserPromptSubmit` hooks | the same hooks | `session.idle`, `chat.message` |
| Waking the orchestrator | the waiter (`asyncRewake`) | **no waiter** (Codex ignores `asyncRewake`): the Herdr plugin's push | the waiter, run by the OpenCode plugin, which sends the message through OpenCode's API |
| The resume block after a compaction | `PreCompact`, `SessionStart` hooks | the same hooks | the compaction events |
| Asking you (TL;DR first: a short question, the detail one step away) | `AskUserQuestion`, the detail in each option's preview | a numbered block that ends the turn, the detail in a details file it names | `question`, the detail in a details file it names |

Without the OpenCode plugin, an OpenCode agent still works: its result file and its screen report (as for any client without hooks), the Herdr plugin wakes an orchestrator when it can read its input box and otherwise notifies you, and `resume.sh` is run by hand. The push types only into an input box it can recognise by its `❯` or `›` prompt; it was not checked against OpenCode's screen, so count on the plugin to wake an OpenCode orchestrator.

**`atomic` lanes** are YAML, bash and skill text, the same for all three clients. The implementer's `git push` runs under each client's own permission mode, which can stop it: the lane then waits on that question. Tested with local repositories, a stub `herdr` and a stub `gh` only: **not run** with a real Claude Code, Codex or OpenCode agent (it needs a test repository on GitHub that its owner approves), and not against GitHub itself, a fork included.

The Herdr panel, its [detail view](#the-detail-view) included, is a Herdr pane run by the same bash for all three clients: it reads lane files and never talks to a client. The hermetic tests cover it; no run with a real client was made, because no client takes part.

For Herdr to read an agent's state natively, also run `herdr integration install <kind>` once for each client.

**Tested** (2026-11, isolated config folders, a local mock model, a stub `herdr`): Claude Code 2.1.332: lane claim from `Stop`. Codex 0.165.0: the hooks loaded, lane claim, the unasked-question block. OpenCode 1.19.4: lane, question and permission claims, the unasked-question block, the waiter, the AFK reminder and the resume block. Not run with a real client: Codex's question, permission and compaction hooks (loaded, documented), and OpenCode's `session.error` (tested with a fake client). The plugin targets OpenCode 1.x; the plugin API that OpenCode's newer documentation describes is not tested.

## Requirements

The `herdr` plugin, the `herdr` binary (the agent runs inside a Herdr pane), `bash` 3.2 or later (macOS default; WSL on Windows), `jq`, `yq` ([mikefarah/yq](https://github.com/mikefarah/yq) v4) and `git`; `gh` for pull requests; optionally `termaid` 0.14.1 for the boxes of the [detail view](#the-detail-view). No Python in the plugin's scripts. (The OpenCode plugin is JavaScript that only calls the bash scripts; its tests need `node`.)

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
| `auto-update` | `on`, `off` or `status`, for the session or one repository: while on, a merge in the repository the installed plugins come from updates them at once. Off by default |
| `auto-compact` | `on [percentage]`, `off` or `status`: compacts the orchestrator's chat by itself at a share of its context, 40% recommended (the orchestrator asks once at its start). It writes only the local settings of the folder the orchestrator starts in, after a backup; lane agents keep the default. Off by default |
| `ignore-ci-gates` | `on`, `off` or `status`, for the repositories, the session or one lane: while on, a failed or running GitHub CI check does not stop auto-merge (`src/ci.sh`); the local gate stays the gate, and a check GitHub itself requires still makes GitHub refuse the merge. A committed `.herdr-graph/settings.yaml` may set `ignore-ci` and `gate` for a repository; any other key there is ignored |
| `feedback-loop` | Turns the feedback loop on or off for the session (off by default): before a lane is cleaned up, the orchestrator and the lane's agents note how the whole flow could have been better; and how the repository's documentation could have helped more; general lessons, never task details, become improvement pull requests to this plugin or to that documentation |

## The engine

`scripts/engine.sh` moves every lane: one stored state per lane (queued, planning, working, reviewing, landable, merged, done, closed; a queued lane starts when its start condition holds, see "Queued lanes"), one writer, one tick that reads the facts (the lane's own pull request, Herdr, the gates), applies the moves they prove, starts ready agents and gates, prunes the finished agents a lane no longer needs (`prune.sh`, setting `prune`, on by default; `reopen.sh` brings one back), lands what auto-merge may merge, settles merged lanes and closes them when auto-close is on (and, with close-on-merge, on by default, a merged lane with no work planned after the merge: its unmet done criteria are superseded by the merge, never met; `references/closing.md`), and prints one line per lane that names who acts. It runs after every event and on a one-minute timer (`engine.sh loop`, started by Herdr and by every client's session start). After a self-update that changed a plugin, the timer hands over to the newest installed copy within 5 s, so it never keeps running old code. The readers (`status.sh`, the panel, `resume.sh`) read the `view.json` it writes. `engine.sh replaces` the scripts an orchestrator kept outside the repository to land, bump, merge or loop over lanes: none is needed.

### GitHub calls

GitHub's limits are per user, so the GitHub cost grows with repositories, not with lanes. One fetcher per user (`ghfacts.sh fetch`, from the timer) sends one batched GraphQL query per repository at most every `HERDR_GRAPH_GH_EVERY` seconds (60) while a wanted pull request is OPEN. A repository whose lanes only wait for a pull request on their branch is read every `HERDR_GRAPH_GH_IDLE_EVERY` seconds (150, 24 queries per hour); `engine.sh facts --refresh` still fetches at once (15 s gap). Only a lane that can open a pull request (a node with `access: write`, a `pr` node, or a done criterion `draft-pr` or `pr`) is read by its branch; a read-only lane (investigate, plan) is read only for the pull requests it names. It reads every pull request a lane names: state, head, draft, review decision, reviews, mergeable, the CI checks, who merged, and whether the repository permits rebase. It writes `<git-common-dir>/herdr-graph/gh-facts.json`. Ticks, events, the panel, `merge.sh check` and the merge sweep read only that cache. The only direct calls left are the writes (`gh pr ready`, `gh pr merge`), one fresh `gh pr view` of the one pull request right before `merge.sh run` merges it, and reads that never change and are kept in the cache (a failed check run's billing annotations; for an atomic lane, `rebaseable` once per head). The ETag request on the pull request list is off (`HERDR_GRAPH_GH_ETAG=1` turns it on): a finished CI check does not change that list, so a `304` would hide it.

Every `gh` call goes through `scripts/src/gh.sh`: one rate budget per user (a lock and `~/.local/state/herdr-graph/gh/budget`), at most `HERDR_GRAPH_GH_BURST` calls at once (5) and `HERDR_GRAPH_GH_PER_MIN` a minute (20; `0` turns the rate off). A call with no token waits up to `HERDR_GRAPH_GH_WAIT` seconds (20) for the next one, else it does not run (exit 76, `GitHub calls wait: ...`). A rate-limit answer (HTTP 429, a primary or secondary limit, abuse detection) stops every call of the user until `Retry-After`, else `x-ratelimit-reset`, else 60 s doubled per limited answer, at most 15 min. Nothing retries in a loop. The panel shows `GitHub facts stale ...` meanwhile. Each stored error keeps gh's own message.

Old plugin versions are sunset: update every client (auto-update does all four: Claude Code, Herdr, Codex and OpenCode); `engine.sh migrate` converts each old lane file once.

## Concepts

| | |
|---|---|
| **Lane** | One idea. One Herdr workspace (labelled with the lane name), one branch. |
| **Pattern** | A small YAML graph: `agent`, `gate`, `human` and `pr` (`pr: draft`: by that point the lane's implementer has pushed its branch and opened or updated the draft pull request; the orchestrator checks and records it) nodes; `needs`, `when` and `retry` (with a `max`) edges; `done` checks. Frozen: no other keys, no expressions. |
| **Role** | The brief an agent node gets: Markdown with frontmatter (`name`, `description`, `kind` preference list, `access`). The orchestrator sends its body, then a `## Brief` section for the node (checkout and base, goal, numbered asks, your constraints, the exact gate command, notes), in the shape of [`references/brief-format.md`](references/brief-format.md): a recommended template, not a strict schema. |
| **Lane file** | `<git common dir>/herdr-graph/<lane>.yaml`: only what Herdr and git cannot show (idea, graph copy, approved gate command, node results, retries, phase goals, open question, owner, history). Written only by `lane.sh`, under a lock. |

Patterns and roles are looked up in the repository's `.herdr-graph/patterns|roles/`, then `~/.config/herdr-graph/patterns|roles/`, then this plugin. To add a kind of work, add a pattern; to add an agent, add a role. No skill changes.

Every view (status text and JSON, the panel, the popups, the resume block, `lane.sh list`, the lane type dialog) names a lane by its pattern only when the plugin ships that pattern. Any other graph (hand-written, `--pattern-file`, or a user or repository pattern, also one that reuses a shipped name) shows as `custom` or `custom: <name>`. In `status.sh --json`, `pattern` is that shown type and `pattern_name` is the stored name.

Shipped patterns:

| Pattern | Graph |
|---|---|
| `solo` | implementer → tests gate (retry up to 3) → draft pull request |
| `pair` | the same, then a read-only reviewer of another kind; `changes` sends the work back to the implementer (up to 2) |
| `fast` | urgent fixes, only when you ask (fast, urgent, hotfix, pull request ASAP): the smallest fix with a focused test → the draft pull request opens at once (`pr` node) → tests gate; a failure goes back to the implementer (up to 3) and the fix is pushed to the same pull request |
| `preview` | user-facing changes you want to see first: a read-only plan with an HTML preview → adversarial review (`changes` goes back to the plan) → you approve (the approval question; "Request changes" goes back to the plan) → implementer → adversarial review of the change (`changes` goes back to the implementer) → tests gate → draft pull request. No retry limit: the retry clock asks you after its time |
| `atomic` | a change you follow commit by commit: an empty commit opens the draft pull request → `atomic-implementer` commits one complete change at a time, checks it and pushes it → the pull request is updated → a quick command passes at each commit alone (`commits`, no retry) → tests gate → review rounds, one commit per finding (gate failures and reviews share 6 retries). Only your answer to the lane type question starts it. See "Atomic lanes" |
| `improve` | the feedback loop's improvement lanes only: implementer → tests gate → a read-only reviewer of another kind that checks existing expertise is preserved; `changes` sends the work back (up to 2) |
| `investigate` | a read-only investigator writes a report |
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

## Agent kinds

A role lists kinds in order of preference (`kind: [claude, codex, opencode]`). The orchestrator never picks a kind silently: before each agent node it runs `kind.sh --role R --list` and asks you, offering every kind that is actually installed (the kinds `herdr agent start --help` supports whose executable is on PATH), the recommended one first with why. For a reviewing role the recommendation is a different kind from the implementer's (`--not`); the implementer's kind is still offered, marked same-model. You can make a choice **standing** for the session ("use opencode for reviews from now on"): `kind.sh --remember` records it and later lanes use it without asking, unless that kind is gone. When an agent fails to start or work (an expired provider login, a dialog it cannot pass), you are offered every other installed kind (`--without` the failed one).

Read roles (`investigator`, `reviewer`, `pr-reviewer`, `planner`) run in each kind's normal mode. The CLI read-only modes stop what these roles must do: write the report or draft to a file outside the checkout, and run the tests.

The `browser-checker` role is a read role too. It checks a front-end change in a real browser with a throwaway harness: the page's real server template rendered with fixture data, its real client script and libraries, only the AJAX or `fetch` layer stubbed, served on 127.0.0.1 and driven with Playwright. The harness stays outside the checkout. A lane gets it as a `browser-check` node after the gate; no shipped pattern has one, because a pattern cannot test which files a change touches. The orchestrator adds the node to the lane's graph and offers it as `custom` (`references/browser-check.md`). It complements an end-to-end test, and it holds only while the stub answers like the real endpoint. Three lane inputs, all off by default, add a video: `record_video=on` records the Playwright run beside the report; `video_post` (`description`, `comment`, `both`) adds it to the lane's pull request; `video_host` (`branch`: the orphan branch `herdr-graph-media`; `release`: a draft release asset; `local`: no upload) says where it is put, default `release`. Nothing is posted unless `record_video=on` and `video_post` names a place, and no recorder outlives the node.

| Kind | CLI read-only mode | Why it is not used |
|---|---|---|
| claude | `--disallowedTools Edit Write NotebookEdit` | blocks the Write tool, so the report could only be written through the shell. A path-scoped deny (`Edit(./**)`) needs shell quoting that the start path does not guarantee. |
| opencode | `--agent plan` | the plan agent cannot write the draft file or run tests (a pr-reviewer ended with `RESULT: question` and no draft) |
| codex | `--sandbox read-only` | cannot write the report or the temporary files tests create |
| any other | none known | |

The guard is the role's read-only rules in its brief and the orchestrator's check that the checkout is unchanged (`HEAD` and `git status --porcelain`, noted before the node and compared after); any change fails the node. `kind.sh` prints `GUARD brief` for a read role to say so.

### Startup dialogs

A new agent often stops before its brief: folder trust, imports of instruction files from outside the checkout, opencode asking to read `~/.claude` or `~`, a login. The orchestrator relays each one exactly, with lane and node, answers only as you say, and offers a **standing answer** for the session ("allow external CLAUDE.md imports for lanes in this repository") so the same dialog in later lanes does not come back to you.

## Scripts

```text
lane.sh new|show|list|node|step|reject|retry|ask|asked|answer|withdraw|offer|dismiss|note|done-extra|set|close|clear|restore   the only writer of lane files
session.sh set|add|del|show|find|afk|automerge|autoupdate  the only writer of the orchestrator's session file (decide.sh writes its decisions)
start.sh [--scratch DIR]                                the orchestrator's first command: its session file
notify.sh reconcile|take|push|signal|tick|sweep|list|gate|promptwhat wakes the orchestrator, once, and the push fallback
events.sh log|watch|hook add|list|remove|log [filters]   follow the events from outside: print, watch, or run a command for each match
await.sh [--session S] [--hook [--client claude|opencode]]
                                                        the waiter: ends with the next event, which wakes the chat
hook.sh stop|prompt|ask|ask-done|permission|stop-failure    the client hooks (and the OpenCode plugin's calls): observe lane agents, guard unasked questions
signal.sh herdr                                         the Herdr plugin's event hook
adopt.sh --agent A --idea T --access read|write         watch an agent started outside the graph
decide.sh add|list|digest|seen                          decisions made without you, and the list you see
merge.sh check|run --lane L | sweep                     the only way the orchestrator merges (auto-merge on)
bump-at-merge.sh [--repo CHECKOUT] [--base REF]          set plugin versions from the base, right before a merge
commit-check.sh [--lane L --repo R] [--commit SHA]      atomic: the quick command passes at each commit alone (no --commit: the commits gate)
findings-check.sh --commit SHA --open IDS | --lane L --repo R --require IDS   atomic: one review finding, one commit
self-update.sh run|merged --pr URL|report               update the installed plugins from their marketplace repository (auto-update)
resume.sh [--fetch] [--out FILE]                        everything the orchestrator needs after a compaction, one block
autocompact.sh [print|check|on|off|status] [--pct N] [--write]          compact the orchestrator at 40% of its context: how, per client; is it on
ready.sh --lane L                                       which nodes can start now
kind.sh --role R [--not K] [--without K] --list|--kind K|--remember K   the installed kinds (recommended first), the chosen one's arguments, standing choices
gate.sh --lane L --node N --pane P [--detach]           run a gate in a visible tab; the tab records its own result
gate.sh --wait | --collect --lane L --node N            block until a gate finishes; record a finished one after the fact
brief.sh send --agent A [--pane P] --file F [--steer]    send a brief or follow-up as the file's raw text, submitted once (never as a path to read)
close-done.sh --lane L [--dry-run]                      close the tabs of finished agent and gate nodes (CLOSE/KEEP per node)
restore.sh --lane L                                    a closed lane back: record, worktree from the kept branch, agent from its session id
dispose.sh --lane L [--yes]                            dispose of a finished lane's agents (your yes, or auto-done): the lane shows DONE
prune.sh --lane L [--dry-run]                           keep only the agents a running lane needs (the tick runs it; setting prune, on)
reopen.sh --lane L --agent NAME [--pane P]             bring back a pruned or disposed agent, resuming its chat, to ask it
cleanup.sh check | run [--afk|--auto] | facts | reopen --lane L  find lanes ready for cleanup and ask (check without --repo: every repository); clean one up after your yes (--afk: nine checks)
feedback.sh state|add|due|lesson|lessons|proposed|used|reopen|show|sanitize   the feedback loop: raw notes outside every repository; the sanitiser that refuses task details (--target plugin|repo keeps the plugin's lessons and a repository's documentation lessons apart; --strict for the latter)
guard.sh check --repo DIR --base REF [--allow FILE]     the preservation check: every instruction sentence removed, changed or moved since the base, unless allowed with a reason
status.sh [--text|--line|--json] [--fetch]              the picture of every lane (display, tab bar), lane files plus live agents; gh only with --fetch
drift.sh [--repo R] [--quiet] [--gate-stall M]          where lane files, live agents and gates disagree, with the command to fix it
check-pattern.sh (FILE | --name P)                      validate a pattern
lane-types.sh --recommend P [--stack] [--custom N]      every lane type for the lane type question, ranked, recommended first
make-review-stack.sh --pr URL --pr URL ... --out FILE    the graph for reviewing related pull requests
review-owner.sh --pr URL                                the open lane (any repository) and live agent that own a reviewed pull request
check.sh                                                inside Herdr?
panel.sh / panel-action.sh / popup.sh                   the Herdr panel, its actions and popups
install-keys.sh [--check | --write]                     the Herdr shortcut for the panel: PREFIX then Alt+G
measure.sh [--json]                                     how the lanes went: outcome, minutes, retries, questions
```

## Phase goals

A phase is a node of a lane's graph. A goal is one sentence for one piece of work on that node: what is true when the work ends. `lane.sh` keeps the goals in the lane file's `.goals` list. It adds and closes them, and never removes one (`scripts/src/goals.sh` has the rules).

- **Open.** `lane.sh node ... --status running` opens the node's goal, or keeps the open one. A new `--goal` text closes the old one as `replaced`. `--why follow-up|finding|user|rerun`, `--from PATH|URL` (the evidence it answers) and `--brief PATH` describe it. Without `--goal`, the goal is a default: the gate command, the pull request, the human question or the pattern's brief. An agent's default prints `NO GOAL <node>: pass --goal`. A default never fails a call, and a source that looks like a secret is not shown.
- **Close.** `done`, `failed` and `skipped` close it with that call's result, ref and exit code. `waiting` closes it as `stopped`. A human node keeps its goal from the question until its result. `retry` closes the open goals of the nodes it resets as `reset`, and gives the target the failed node's last evidence. `close` and `restore` close and reopen them.
- **Evidence.** Each goal keeps its own report (`--output`, one file for each goal) and gate log. When it closes, `lane.sh` stores the `cksum` of each file, so a later change shows.
- **Where it shows.** `status.sh --json` gives each lane only a small `goal` summary; the history stays in the lane file. `status.sh --text` prints a `goal:` line and `resume.sh` the open goals. In the panel, an unfolded lane starts with `◎ <node>: <goal> (retry 1/3) · 12m`, at most two rows, with `+N more` for other open goals. With none open after a failure, a request for changes or a stop, a grey `◎ last <node>: <goal> · <result>` shows. A folded lane shows its goal, on one row, only while it is selected.
- **History.** The detail view's [`goals` tab](#the-goals-tab) shows the current and past goals of a lane. A click on the goal line opens it, and so does `Shift+G` on a selected lane. Without the panel (the same for all three clients), read it with `lane.sh show --lane <lane> --json | jq .goals`.
- **Old lanes** have no recorded goals; recording starts at their next `lane.sh node` call.

The scripts, the lane file and the skill text are the same for Claude Code, Codex and OpenCode; no hook or OpenCode plugin changes.

## When a node's tab closes

Every agent and gate node runs in its own tab, recorded in the lane file (`lane.sh node --tab`). After each node record and at lane done the orchestrator runs `close-done.sh`, which decides from the lane's graph:

- an agent tab closes once its node is `done` and passed, no `retry` edge that has not passed can still send work back to it (an implementer stays until its gate and reviewer pass), and no `human` node after it is still undecided (a reviewer stays until `approve`, so it can be asked about its draft);
- a gate tab closes once its result is recorded as passed; a failed gate stays visible until the retry runs;
- at lane done or close, every agent and gate tab of the lane closes.

Never closed: a tab not recorded for a node, a running or blocked node, an agent Herdr shows working or blocked, the first tab of the lane's workspace, a tab outside it. The worktree stays until you agree to cleanup.

## Gates

A gate node's command runs in its own tab through `gate.sh --exec`, not typed bare into the shell:

- **It records itself.** The tab's process records `pass` or `fail` with `lane.sh` when the command ends, so an orchestrator that is interrupted, or whose background call ended, loses nothing. `gate.sh --wait` blocks until it finishes (exit 5 on its timeout: still running, wait again); `gate.sh --collect` records a run after the fact, from its heartbeat or else the `GATE <node> <run> EXIT=<n>` line in the tab.
- **Each run keeps its log**, `gates/<lane>/<node>.<run>.log`, so the evidence of an earlier run is not overwritten. A start keeps the newest 20 logs of a node.
- **It shows that it is alive.** A heartbeat, `<git common dir>/herdr-graph/gates/<lane>/<node>.json`, and the output log of the run hold the start time, the process id, the exit code and the counts. The panel and `status.sh` show a running gate as `tests: running 12m 04s · 340 ok · 2 FAIL · last: <its last output line>`. A gate whose process is gone without an `EXIT` line, whose output stopped for `HERDR_GRAPH_GATE_STALL` minutes (default 10), or that finished without a record goes under NEEDS YOU, and `drift.sh` prints the command that fixes it.
- **Nothing interactive.** The command runs with `PAGER=cat`, `GIT_PAGER=cat`, `MANPAGER=cat`, `GIT_TERMINAL_PROMPT=0` and stdin from `/dev/null`, so a `git grep` cannot stop in `less`. It runs in `bash -c` in the tab's directory, not in your interactive shell.
- **It knows its lane.** The command sees `GRAPH_SCRIPTS` (this plugin's `scripts/`), `GRAPH_LANE`, `GRAPH_REPO` and `GRAPH_NODE`; `atomic`'s `commits` gate uses them.
- **It reports what it changed.** `git status` before and after: a gate that changes the checkout (a fixture's file mode, a generated file) says so in its result (`GATE CHECKOUT CHANGED tests: M path | restore: git -C DIR checkout -- path`) and in the lane record, and `cleanup.sh` names it when a dirty checkout blocks a cleanup.
- **It names its failures.** Lines starting `FAIL` or `not ok` are counted and kept in the heartbeat (`failed`), so a gate on a repository whose base already fails can be compared with the base's failures.

## Which repositories are shown

Lane files live inside each repository, so the panel, `status.sh`, `drift.sh`, `resume.sh`, `prs.sh`, `review-owner.sh`, the worktree-removed hook and `cleanup.sh check` without `--repo` first find the repositories. They share one function (`lane_repos` in `scripts/src/common.sh`), which adds up:

1. the repository Herdr records for each worktree workspace;
2. the git toplevel of every Herdr pane's folder. A workspace made with `herdr workspace create` (for example on a standalone clone) records no repository, so this is how it is found while a pane is in it;
3. the registry `${XDG_STATE_HOME:-~/.local/state}/herdr-graph/repos`, one primary checkout per line, which `lane.sh new` and `lane.sh restore` write. It keeps a repository visible after its workspaces close;
4. the current folder.

Each repository is listed once, as its primary checkout. A path that is gone or no longer a repository is skipped without an error; its registry line is kept, because a drive may only be away for a while (delete the line to forget it). A lane made before the registry existed is found only through 1, 2 and 4 until a new or restored lane registers its repository. The panel and the orchestrator must see the same `XDG_STATE_HOME`.

Make a lane's checkout with the `herdr:worktree` skill (`herdr worktree create`): it is what Herdr links to the repository, and what cleanup removes with `herdr worktree remove`. A standalone clone is for when you ask for one.

## When a lane file is behind

A lane file changes only when the orchestrator records a node. So the picture does not trust the file alone. For every node recorded `running`, `status.sh` (and the panel through it) looks at its agent in Herdr: blocked, gone, finished, asking, failed or stopped all get an attention line (`!`). Only a question or a blocked agent moves its lane to NEEDS YOU: the rest is the orchestrator's to handle.

What a finished agent claims is read in this order (`src/result.sh`):

1. **Its client's hooks** (`hook.sh`, from the Claude Code and Codex hooks and the OpenCode plugin): the last non-empty line of the final message at turn end; the exact question and options of a question dialog; the tool of a permission request; the client's own error. With a hook claim the screen is not read. Background tasks or crons with no result mean "not finished". A new turn drops the old claim.
2. **Its result file**, `<output file>.result.json`: `{node, run, result, ref, final}`. Each start of a node has a run id (`lane.sh node` prints `RUN <id>`); a file of another run or node is ignored.
3. **Its screen**, strictly: only a line that *is* `NODE <node> RESULT: pass|fail|question <ref>` (after spaces or a known bullet) counts (a question only while no newer prompt follows it). Quotes, examples, the brief's template and text after two spaces do not.

`NODE <node> STEP: <name> <pass|fail> <ref>` (or `"final": false`) is a step: it never finishes a node. Every claim shows its source (`# source: stop-hook`); a claim is never proof, and one that does not hold is rejected with `lane.sh reject`, after which that ref is not reported again.

`drift.sh` prints each mismatch with the command that fixes it. It never writes a lane file.

Only a lane's **own** merged pull request counts: the recorded one (`lane.sh set --key pr`, or a pr node's). With none recorded, its branch's, only while no pull request on the branch is open and only if the pull request is newer than the lane. The panel says what is true: "checking cleanup", "waiting for cleanup confirmation" (only once the question is asked), "cleanup blocked: ...", or "merged but the lane is unfinished". A wrong entry can be hidden for that pull request alone (`lane.sh dismiss`).

## Waking the orchestrator

The orchestrator does not poll. It ends its turn and is woken.

```text
fast:   lane agents' hooks · Herdr plugin events · a gate that ends in its tab
slow:   a full sweep every 300 s (the waiter; the panel while it is open; Herdr startup)
            -> notify.sh reconcile: read the facts again, one event per real change
            -> delivery: the waiter (types nothing), else the push onto an empty input box
```

- **An event only means "look".** Hooks, Herdr events and the sweep call one function, so they agree. Only lanes the session owns count.
- **Once.** The key is repository, lane, node, reason, run, record count and ref. A flapping agent does not resend: a state that clears and returns within 60 s is the same event. Recording the node arms it again. "Stopped" must hold for 30 s. Changes within 5 s make one message.
- **The waiter** (`await.sh`) is armed after every turn of the orchestrator, by a Claude Code `Stop` hook with `asyncRewake` or by the OpenCode plugin: it waits in the background, costs no tokens, and when an event is pending it exits 2, which wakes the idle chat. One per session: a newer one takes over. It never touches what you are typing. It survives `/compact`. It ends quietly after 23 h 50 min (Claude kills a hook silently at its 24 h timeout); the push then covers. In Codex the hook returns at once. In OpenCode the plugin sends the message with `promptAsync`.
- **The push** (the Herdr plugin; the only wake for Codex) types the message with `herdr agent prompt` only when no waiter is alive, the orchestrator's pane **and** name still match, it is idle or done, and its input box is recognisably empty (dim placeholder text counts as empty). On a draft, a dialog or an unknown screen it sends you a notification instead. At most one push a minute.
- **The message is short and safe**: `graph: lane/node reason, lane/- reason (reminder 1)`. It carries the fixed prefix, lane and node names and reason codes, never any text of an agent. What to do with it is in the orchestrate skill, "When an event arrives". `hook.sh` knows the watcher's message by this whole shape (`EVENT_MESSAGE_RE`, `src/common.sh`), so your own words starting with `graph:` stay yours.
- **Acknowledge**: `notify.sh ack --session S --lane L [--node N] [--reason R] [--note T]` marks an event handled: no reminder, no second message and no "manual intervention" mark until the lane's facts change (a new RESULT line, a new question, a new gate run, a status change). Writing the lane (a note, `node --status running`) is no change. `lane.sh answer` acknowledges the question it answers. An acknowledgement of evidence that carries no write time (a screen, Herdr's state) also ends when the agent is seen working again; a result file or hook claim written again is new by its time. So an agent that works and stops again between two looks, with the very same screen line, is not reported again.
- **Finished waits for background work**: a `pass`, `fail` or `changes` claim of an agent whose screen shows background work is not said anywhere (no event; `drift.sh`, `status.sh`, the panel and `resume.sh` agree: `drift.sh` is the one judge, `<lane folder>/busy.json`). Single reads of an unchanged agent can differ, so after a busy read the same agent turn stays busy until its screen read clear for `HERDR_GRAPH_BUSY_HOLD` seconds (600); a new turn is judged at once. A failed screen read holds for that long at most. The first read that differs is kept in `<lane folder>/busy-miss-<agent>.txt`.
- **Stopped means nothing runs**: an idle agent whose status line shows background work is not stopped. Claude Code: "N shell(s) still running", a shell, monitor or background task in the footer, "Waiting for N background agent". Codex: "N background terminal(s) running · /ps to view · /stop to close" ([`unified_exec_footer.rs`](https://github.com/openai/codex/blob/main/codex-rs/tui/src/bottom_pane/unified_exec_footer.rs)). The Claude Code footer texts are from what its screen showed, not from its documentation. For OpenCode no status text for background work is known, so none is detected.
- **An answered question is no question**: a screen's `RESULT: question` line followed by a newer prompt (a line starting `❯` or `›`, above the input box) counts no more. Other prompt styles (OpenCode) are not recognised; there `lane.sh answer` keeps it quiet.
- **A quiet gate is stalled only when idle.** Past `--gate-stall` minutes without output, `status.sh` measures the CPU time of the gate's process tree for `HERDR_GRAPH_CPU_SAMPLE` seconds (1). At a tenth of a core or more it is still working, and its progress line says "using the CPU". It reads `/proc` (ended children count, so many short compiler runs do); without it (macOS) `ps`, which sees only live processes. Work outside the tree (a build daemon, a container, a remote runner) does not count.
- **The sweep interval is 300 s** (`HERDR_GRAPH_SWEEP`). Events carry everything that has an event; the sweep only covers what has none: pull request merges, stalled or lost gates, events lost while the plugin was off or Herdr restarted, and what auto-merge can merge. 300 s keeps `gh` calls low and bounds a missed change to five minutes. Reminder times are checked against stored timestamps, not by the sweep.
- **Reminders**: after 5 and 15 minutes unhandled, to the orchestrator and as a Herdr notification; with the second one, at 15 minutes, the lane is marked **‼ needs manual intervention** in the panel. A question waiting for you reminds only you. Herdr shows no notification with its default config (`shown: false`); `notify.sh list` says so.
- **Questions** are put to you at once, in a dialog, one decision per question. A lane keeps every open question. Answering one never sends a node with a live agent back to `waiting`. The `Stop` hook (or the OpenCode plugin) refuses (once) to end a turn that leaves a question unasked.

**The lane hooks only observe.** The plugin's hooks load in every chat where the plugin is enabled. In a pane that is neither a lane agent's nor the orchestrator's they exit after one file test. In a lane pane they print nothing, decide nothing and always exit 0. No hook guards or blocks a command.

Both parts must be installed and current: the client's plugin (hooks or OpenCode plugin, waiter) and the Herdr plugin (events, push, panel), which is installed and updated separately. Codex asks you to review and trust plugin hooks; until then only the sweep, result files and screens report for Codex agents.

## Watching events from outside

Any tool can follow the events of graph engineering with `events.sh`. It reads the event log; it starts no process that stays, and the engine does not know who watches.

- **The event log**: every change of a session's events is one JSON line in `${XDG_STATE_HOME:-~/.local/state}/herdr-graph/events.jsonl`: `{at, time, session, kind, repo, lane, node, reason, run, ref, reminders, manual}`. The kinds are `opened`, `delivered`, `reminder`, `acked` and `closed`; the reasons are the codes of "Waking the orchestrator". `notify.sh` writes it under the session's state lock, one append per change. A line holds names, reason codes, the run and the ref, never an acknowledgement note or any text of an agent. Past 1 MB (`HERDR_GRAPH_EVENT_LOG_MAX`) the log moves to `events.jsonl.1` and starts again.
- **Filters**, the same for every command, each a comma list (any of them), all together: `--session`, `--repo`, `--lane`, `--node` (`-`: a lane's own events), `--reason`, `--kind`.
- **`events.sh log [filters] [--last N] [--json]`** prints the logged events that match, the oldest first. Exit 1: none matches.
- **`events.sh watch [filters] [--from-start] [--count N] [--timeout S] [--json]`** prints each new event that matches, until Ctrl-C. `--count N` stops after N; `--timeout S` stops after S seconds, with exit 1 when fewer matched. It reads the log every second (`HERDR_GRAPH_WATCH_POLL`). Example: `events.sh watch --reason question,blocked` shows each lane that needs someone; `events.sh watch --lane L --kind opened --reason finished-pass --count 1 --timeout 3600` waits in a script for one lane to finish.
- **`events.sh hook add --name NAME --command CMD [filters] [--timeout S]`** runs `CMD` for each new event that matches. `hook-run.sh` runs it detached (`nohup`, in the background), in its own process group, with `bash -c`. It gets the event's JSON line on stdin and in `HERDR_GRAPH_EVENT_JSON`, and its fields in `HERDR_GRAPH_EVENT_KIND`, `_SESSION`, `_REPO`, `_LANE`, `_NODE`, `_REASON`, `_RUN` and `_REF`. Its output goes nowhere. After `S` seconds (30) the group gets TERM, and KILL 2 s later. A hook that fails or hangs never holds the engine, a tick or the panel: nothing waits for it. Each failure (an exit code other than 0, or the timeout) is one line in `herdr-graph/hooks.log` (`events.sh hook log`, the last 500 kept). `hook list` and `hook remove --name NAME` manage the hooks (`herdr-graph/hooks/NAME.json`). The same name again replaces a hook. A command that looks like a token, key or password is refused. Example: `events.sh hook add --name desk --reason question --command 'notify-send "lane $HERDR_GRAPH_EVENT_LANE asks"'`.
- **Clients**: the same for Claude Code, Codex and OpenCode. The log is written by `notify.sh`, whichever client runs the orchestrator; `events.sh` is plain bash and `jq`.

## AFK

`/herdr-graph-engineering:afk on|off|status`. Off until that command turns it on; the orchestrator never asks. Default scope: tiers 1 and 2, all lanes, queued ideas (still only under a standing worktree approval), no worktree removal, until you return. `on cleanup` ticks worktree removal.

| | |
|---|---|
| Tier 1, alone | start a ready node, retry within limits, record a checked result, answer an agent only from your quoted words, prompt a stopped agent once, close finished tabs, push the lane branch, check and record the implementer's draft pull request, start a queued idea (queue it as a lane, or start a queued `user` lane; the engine starts the others by their start condition) |
| Tier 2, only if a fresh read-only agent of another kind agrees | a choice a commit can undo, replacing a failed agent, rerunning or stopping a gate |
| Tier 3, always waits | approve, mark ready or merge (except auto-merge), force-push, posting, deleting or removing (except the checked removal), `human` nodes, secrets, installs, permission prompts, new repositories or gate commands, going past a limit, adopting |

Each decision is recorded **before** it is acted on (`decide.sh`, which refuses tier 3, a tier 2 without its second-opinion file and an answer without its source). While something waits no dialog is opened; the other lanes go on. When you send a message, you first see "Decided while you were away" (with what can and cannot be undone), then you are asked "still away?". AFK cannot answer the orchestrator's own permission prompts. These are written rules: no hook blocks a command.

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

## Adopting an agent

`adopt.sh --agent A --idea T --access read|write` makes a one-node lane around an agent you started yourself. It refuses an agent a lane already records and a second writer in a checkout, records no tab (so nothing closes it), keeps a read adoption's `HEAD` and status as its baseline, and sends the agent the result protocol once, when it is not blocked. Cleanup of an adopted lane closes the record only.

Agents are adopted only when you ask: the ones you name, and for "all" the orchestrator shows the list and gets your yes first. `adopt.sh` is for an agent still at work. For one that already finished, the orchestrator checks its evidence, sends it nothing and records it with the `adopt` pattern, without a branch, workspace or tab; it is done at once and closed with your yes (engine.sh close). An agent in a folder outside git cannot be adopted.

## Cleanup after a lane

**A merged, finished lane stays in DONE**, with its worktree and its agent. Nothing closes it by itself. It moves to CLOSED only on your yes to the cleanup question, which stays on the lane in DONE. An unmet extra done criterion holds the lane open, under WORKING (`cleanup.sh check` prints `HELD`). `lane.sh set --key status --value done` refuses while such a criterion is unmet or a question of yours is open. Before a lane is done, the orchestrator checks each numbered ask of its brief, and it writes pull request titles and bodies from the commits and the diff. A merged pull request on the lane's branch that is not its recorded one is only a lane note (`SIDE-MERGE`).

The sweep runs `cleanup.sh check`, as does the orchestrator before every report. A done lane is ready when its own pull request is merged, its checkout is clean and nothing in it is unpushed; a report lane once nothing is unpushed; a review lane (pattern `review`, a review stack, or branch `look/pr-<n>`) once it posted, you decided not to post, or its findings were forwarded. When the reviewed pull request belongs to another open lane, the orchestrator first asks whether to send it the findings.

- **Asked per lane.** One lane at a time, one short question per topic (TL;DR first: what is released and that the branch stays), the detail in a preview or details file (`cleanup.sh facts`): the pull request, the worktree, the kept branch, ignored files that would be lost, tabs. Remove, not now, keep, or "this entry is wrong".
- **Ignored files count.** Git calls a checkout clean while it holds a `.env`, and `herdr worktree remove` deletes it. Ignored files outside build folders are named in the question.
- **A yes covers what was shown.** If the pull request, head or checkout changed, `run` refuses and the question is asked again. A question that no longer holds is withdrawn.
- **Merged early** (the pull request merged, the lane unfinished) is its own question: keep working, finish, or dismiss. Never "cleanup".
- Nothing is removed until you say yes and it is recorded (`cleanup: confirmed`), except the AFK removal above. `cleanup.sh run` closes the tabs, removes the worktree with `herdr worktree remove` (never `--force`) and closes the lane. The branch is kept. A dirty or unpushed lane is never removed. A no is remembered (`cleanup.sh reopen` takes it back).
- **A leftover record folder is not a failure.** Another tool (for example a Herdr plugin) may keep files in git's record folder, `<git common dir>/worktrees/<name>/`. A normal `git worktree remove` deletes that folder with those files in it. The removal reports an error only when git cannot delete the folder: a process writes into it during the removal, or a file in it cannot be deleted. Git may already have deleted a part of it. If the checkout is gone and git no longer lists the worktree, cleanup counts it as removed, in any repository and for any folder name. It closes the workspace and the lane, and prints one `LEFTOVER` line: the folder, what it holds and the `rm -r` command to tidy it. Cleanup never runs that command, and never runs `git worktree prune`. A later prune by you, `git gc` or another command may delete that folder with its contents. If the checkout still exists or git still lists it, the removal fails as before.

## What the orchestrator may do alone

Start agents and gates, retry within a pattern's limit, commit, push the lane branch. Except in an `atomic` lane (its empty commit and draft pull request, and the agent's pushes, only after your answer to its lane type question), it never opens or edits a pull request: the lane's implementer pushes its own branch (never the default branch, never forced) and opens or updates the **draft** one, by the repository's conventions. In Claude Code, Codex and OpenCode alike, the agent uses your own git credentials and `gh` login in its pane, under that client's permission rules (Codex's `workspace-write` sandbox blocks the network until you approve the command or allow it in your configuration). Where the push or `gh` fails, the agent says why and the lane waits on that question ([references/brief-format.md](references/brief-format.md)). It asks before marking a pull request ready, posting anywhere, or touching anything outside the lane. It never merges unless auto-merge is on for the lane (then only through `merge.sh`), and never approves, force-pushes or deletes a branch.

## The Herdr panel

The folder is also a Herdr plugin (`herdr-plugin.toml`): a graph panel next to the orchestrator, installed into Herdr separately:

```bash
herdr plugin install Zugruul/development-skills/plugins/herdr-graph-engineering   # or: herdr plugin link <this folder>
```

Shortcut: PREFIX then Alt+G opens or closes the panel. Herdr plugins cannot declare keys, so the binding goes in your Herdr `config.toml` (`$HERDR_CONFIG_PATH`, else `~/.config/herdr/config.toml`):

```bash
bash scripts/install-keys.sh           # prints the binding and where it goes; changes nothing
bash scripts/install-keys.sh --check   # changes nothing; exit 1 on KEYS MISSING or KEYS UNLABELED
bash scripts/install-keys.sh --write   # appends it, or adds the missing description (backup first), checks it with herdr config check, rolls back if the check fails
herdr server reload-config             # load it without restarting
```

It binds `prefix+alt+g` to the `plugin_action` `herdr-graph-engineering.graph.toggle`, with the `description` `Graph: toggle panel`. Herdr's key help (PREFIX then `?`) lists the shortcut under that text only once the binding is in your config: installing the plugin does not add it. A binding with no `description` shows as `custom command`. While a key is bound, the panel footer names it (`PREFIX Alt+G: toggle panel`; read when the panel starts). The orchestrate skill runs `--check` at its start and offers `--write`, in Claude Code, Codex and OpenCode alike. Running `--write` again changes nothing when the toggle is already bound (to any key) with a description; it refuses when `prefix+alt+g` is taken by something else. Alt chords depend on your terminal (it must send Alt as Meta). The panel is driven by clicks. In the list its only keys are the arrows, which move a selection a click made, `Shift+G`, which opens the goals of the selected lane, and `Shift+F`, which opens the [filters](#filters) (while they are open, they also take two-key chords). The [detail view](#the-detail-view) takes a few keys of its own.

```text
 NEEDS YOU (1)
 ▾ review-pr-812  review ◂  [detail] [go to] [answer]  (selected: row background)
   ├ review ✓ → post ?
   ├ ? post 4 findings                        (red)
   └ ● #812 open · approved  https://github.com/o/r/pull/812

 WORKING (1)
 ▾ task-rate-limit  solo
   ├ impl ✓ → tests ⟳ 2/3
   ├ last: 3 failing                          (grey)
   ├ ● #820 draft            https://github.com/o/r/pull/820
   └ ● #818 merged           https://github.com/o/r/pull/818

 DONE (1)
 ▸ investigate-sync  investigate              [x]
   ├ investigate: .../reports/sync.md         (click: opens it)

 CLOSED (6)       [clear all reviews] [clear all]
 ▸ fix-login  fast                           [x]  (folded)
 ▸ spike-cache  investigate                  [x]
   … 4 more

 Since last look: investigate-sync → done
 ──────────────────────────────────────────────────────────
  updated 10:42:07 · every 5s     [filters] [◷ 5s] [↻]
```

- The orchestrator's own entry: what only you can do for it (a slash command such as `/reload-plugins` or `/compact`, a restart, a decision about the session) is recorded with `session.sh add --list needs --title ... --text ... [--prompt ...]` and shown at the top of NEEDS YOU:

  ```text
   NEEDS YOU (1)
   ● Reload the plugins                                [x]
     PR 671 merged: reload so the new version runs
     ▶ /reload-plugins
  ```

  Every NEEDS YOU entry starts with a title line of a few words and `[x]` at its right end; the detail stays below it. The title is the entry's `--title` (`session.sh add --list needs`, `lane.sh ask`); an entry written without one shows the first 5 words of its text. A click on `[x]` dismisses the entry at once: an orchestrator entry is removed (`session.sh del`); a lane question is withdrawn with the reason "dismissed by the user in the panel" (`lane.sh withdraw --id N --reason`), never answered as yes, and the node it blocked goes on as after an answer. A lane in NEEDS YOU with no recorded question (an agent that asks on its screen, a stuck lane) has no `[x]`: nothing is recorded to withdraw. The Ink panel draws the same (`panel/README.md`).

  A click on a `▶` line clears the orchestrator's input box and types that prompt there, **without Enter**: you press it. It types only into the session's recorded orchestrator pane, while the agent there is idle or done; While the orchestrator is working, the click is remembered instead: under the line the panel says `waiting: the orchestrator is busy`, and it types the prompt as soon as the orchestrator is idle (the live panel looks every 2 seconds, and on a refresh; a blocked orchestrator keeps it waiting). Click the line again to cancel. One prompt waits per session: a click on another replaces it. The wait is kept in `<session>.prompt.json`, so it is typed only while a panel runs, also one opened later; a draft you start while it waits is cleared with the box. After the text is typed, the line says `inserted: press Enter in the orchestrator` until the panel sees the orchestrator working again. In every other case the footer says `not typed:` and why. The entry leaves when the orchestrator removes it (`session.sh del --list needs --id N`), or at once with its `[x]`. The box is cleared with Ctrl+E and Ctrl+U only, repeated for further lines; never Ctrl+C or Esc, which can exit a client or interrupt a turn.

  | Client | Clearing | Check before typing |
  | --- | --- | --- |
  | Claude Code | Ctrl+E, Ctrl+U ([documented](https://code.claude.com/docs/en/interactive-mode): repeat to clear across lines) | the box must show as empty, else nothing is typed |
  | Codex | Ctrl+E, Ctrl+U (its default keymap) | the same |
  | OpenCode | Ctrl+E, Ctrl+U ([documented](https://opencode.ai/docs/keybinds/)), 20 pairs | none: its box cannot be recognised, so the footer says to check it before Enter |

  Not run against the real clients: the tests use the stub herdr. Text below the cursor's line in a multi-line draft is not cleared: Claude Code and Codex then get nothing typed.
- `/herdr-graph-engineering:display` opens or closes it. Without the Herdr plugin, `display` prints the same picture as text.
- Refresh: automatic, every 5s by default (`refresh=10s` in `$(herdr plugin config-dir herdr-graph-engineering.graph)/config` changes the start); `[◷ 5s]` cycles 5s, 10s, 15s, 30s, 1m, 5m; `[↻]` refreshes now. No title of its own (Herdr's pane border shows "Graph"), one column of padding each side; a thin divider and the grey footer sit on the pane's bottom rows, the footer saying when it last read and ending with `[filters]`, `[◷ 5s]` and `[↻]`. The size is read from the terminal on every draw and a resize redraws at once.
- Layout: each lane starts with its fold chevron (▾ unfolded, ▸ folded); its chain, question, references, last line and pull requests hang under it on ├ and └, and long lines wrap inside that.
- Pull requests: each lane lists the pull requests of its branch, in every state, and every GitHub pull request it mentions (idea, question, references, history), so a review lane lists the pull request it reviews. Coloured by state: draft grey, open blue, approved green, changes requested amber, merged purple, closed red. Click one to open it in the browser. `scripts/prs.sh fetch` asks `gh` and caches the answer next to the lane files; the panel starts it in the background at most once a minute and draws from the cache, so a render never waits on the network. Without `gh` the list stays empty.
- Colour: plain ANSI 24-bit, the same in the panel and its popups: section headers bold red / amber / green / grey (CLOSED), `[confirm]` red (green for `[restore]`), lane names bold, patterns, references, `last:` lines and the footer grey, node marks coloured by state, the selected lane's first line on a subtle background. `NO_COLOR` turns it off (the selected lane is then marked `◂`).
- Click first: the panel acts on mouse clicks and the mouse wheel. Herdr passes mouse reports (the wheel too) to the panel because the panel asks for them, so it needs Herdr's `ui.mouse_capture`. Toggling the panel itself is a Herdr action (below), outside the pane.
- Arrows, after a click: once a click selected an element (a lane's first line, one of its lines, a pull request, a file reference, the CLOSED header, `… n more`), Up and Down move the selection one element at a time and scroll so it stays in sight; Left folds the selected element's lane (the selection goes to its first line) and Right unfolds it; on `… n more`, Right shows every closed lane. A selected lane's first line shows `◂` and the selection background; any other selected element starts with `›`, except a prompt line, which starts with `┃` so that it never shows two arrows beside its `▶`. In the list, with the filter sheet closed, no other key than `Shift+F` and `Shift+G` does anything (none quits, presses or disarms a button). `Shift+G` opens the [goals tab](#the-goals-tab) of the lane the selection is in. Before a click the arrows do nothing, and `Shift+G` only says `click a lane first`. The selection stays on its lane (its repository and name) through a refresh or a filter change; when the lane is no longer shown, nothing is selected.
- Scrolling: the mouse wheel scrolls the lanes three lines a notch, the footer stays put. Below the last line there is blank room of 30% of the visible height, so the last lane need not sit on the bottom edge.
- A click on a goal line opens its lane's [goals tab](#the-goals-tab).
- A click on a lane selects it; a click on its chevron also folds or unfolds it; `[go to]` on the selected lane focuses its agent, the blocked one first. A click on a pull request opens it in the browser; a click on any row of a file reference opens the file: a URL or an `.html` file in the browser, any other file in your editor (`$VISUAL`, else `$EDITOR`, else `open` on macOS or `xdg-open` on Linux). A terminal editor (vim, nvim, nano, micro, helix, `emacs -nw`, ...) cannot run inside the panel, so it opens in a new Herdr tab in the panel's workspace, which closes when the editor exits; set `GRAPH_EDITOR_TERMINAL=yes` or `no` when the guess is wrong. A GUI editor just starts.
- Buttons on a lane's first line, right-aligned: `[detail]` (the selected lane: its [detail view](#the-detail-view), in the panel), `[go to]` (the selected lane, only while it has a live agent: focuses that agent), `[answer]` (a lane that asks something: the answer popup; the answer goes to the orchestrator chat, which relays it), `[restore]` (the selected closed lane), `[x]` (a DONE or CLOSED lane). When they do not all fit the pane, they drop from the left (none in a pane too narrow for one).
- "Since last look" lists the lanes that moved section since your last click in the list. Clicks in the detail view do not count.
- CLOSED: the closed lanes of every repository the panel shows, newest first, folded (unfold one to see its pull requests in their final state); five, then `… n more` (click it to show all). A DONE or CLOSED lane ends with `[x]`, the CLOSED header with `[clear all]`, and left of it `[clear all reviews]` while a closed review lane exists. A review lane is one whose recorded pattern is `review` or `review-stack`; with no pattern or a custom one (a review stack started from `--pattern-file`), one on a `look/pr-<n>` branch. When the two buttons do not fit the pane's width, only `[clear all]` shows. `[x]`, `[restore]`, `[clear all reviews]` and `[clear all]` ask first: the first click turns the button into `[confirm]`, a second click on it acts, a click anywhere else puts it back. `[x]` on a DONE lane asks the lane's orchestrator to clean it up, which confirms with you before it removes the worktree; the panel removes nothing itself. On a CLOSED lane, `[clear all reviews]` (closed review lanes only) and `[clear all]` (every closed lane), it runs `lane.sh clear`, which moves the lane file from `closed/` to `closed/cleared/` (kept, no longer shown). `[restore]` (on the selected closed lane; its `[confirm]` is green) runs `lane.sh restore`, which moves the lane file back to the open lanes with its last status (a done lane comes back DONE) and records it in the lane's history; it refuses when an open lane has that name. Restoring brings back the record only: no worktree, branch or agent is recreated. A closed lane's pull requests are fetched until they are merged or closed.
- Actions to bind in your Herdr config (`[[keys.command]] type = "plugin_action"`): `herdr-graph-engineering.graph.toggle` (`install-keys.sh` binds it to PREFIX then Alt+G), `.refresh`, `.next-needs-me`.
- Toggle finds the panel by the pane it opened (kept in the plugin state folder, `$HERDR_PLUGIN_STATE_DIR`), as well as by its terminal title, so a panel that is still starting or lost its title is closed rather than doubled; a panel closed by hand is forgotten and the next toggle opens a new one. Toggles run one at a time, so two quick presses never open two panels in a tab. When the panel does not open, Herdr shows a notification.
- Ctrl-click a `.md` report path or a GitHub pull request URL to open it in a popup.
- After a Herdr restart it reopens next to the orchestrator and rewrites the sidebar tokens; a lane whose worktree you remove by hand is closed.
- It only reads, except a click on an orchestrator prompt line (types in the orchestrator's input box), the `[x]` of a NEEDS YOU title (`session.sh del` for an orchestrator entry, `lane.sh withdraw` in the background for a lane question), `[x]`, `[clear all reviews]` and `[clear all]` on closed lanes, which go through `lane.sh clear`, and `[restore]`, which goes through `lane.sh restore`. Lane files are still written only by `lane.sh`, answers still go through the orchestrator, and it stores only the pane id of the panel it opened and your filters.
- It never filters Herdr's sidebar (older versions did, with `f`, `n` and `F`); at start it clears a filter such a version may have left, through `nc -U` when `nc` is there. `.refresh` reaches open panels as the private sequence `ESC [ 99 ~`, which no key sends.

### The detail view

`[detail]` on the selected lane replaces the list with that lane, in the same pane. `[close]` or Esc brings the list back with the same selection, folds and scroll. It has four tabs (below 32 columns, their names are `grf`, `gls`, `rpt` and `inf`):

| Tab | What it shows |
| --- | --- |
| `graph` | The lane's graph. Under it: each `when` condition (`if pass: review, post`) and each retry edge (`↺ review→impl changes, max 2`). A node shows how often it was retried (`↺2`). A grey `goal:` or `last goal:` line shows the lane's [phase goal](#phase-goals) |
| `goals` | The lane's current and past [phase goals](#phase-goals): see [the goals tab](#the-goals-tab) |
| `report` | A summary of the lane's report or plan: the `.md`, `.markdown` and `.txt` files its nodes name as reference or output, newest first, missing ones last. `[next 2/3]` shows the next one, `[open]` opens it in your editor |
| `info` | Type, status, idea, branch, gate, each node with result, retries and reference, the open question (`[answer]`), the lane's pull requests and the last 10 history lines |

#### The goals tab

`Now` lists the open goals. `Past` lists the others, the newest end first. Each entry has a header: its mark, node, goal number, times and result (a narrow pane drops the times). The goal number is the goal's place among the goals of its node. It does not count runs or retries. An open goal starts open, and a past goal starts folded to its header and its sentence.

An open entry shows why the goal started, the evidence it answers (`from`), its start, finish and duration, its result and exit code, its evidence, report, brief and steps. A path or a web link is clickable, with the same safety checks as other links. A commit id is plain text. A file that is not there shows `(no such file)`. A file that differs from the checksum of its close shows a red `file changed after this goal closed`. A report that did not exist at the close has no checksum, and the tab says so. A default goal text says `(default text; no goal was given)`.

| Action | Mouse | Keyboard |
| --- | --- | --- |
| Open the tab | Click the goal line, or the tab | `Shift+G` (in the list: click the lane first) |
| Move between entries | — | Up and Down |
| Open or fold an entry | Click its header | Enter; Right opens; Left folds |
| Scroll | Wheel | Up and Down |

Up and Down scroll three rows through an open entry that is longer than the pane. Else they move the cursor (`›`), and the view follows it. The wheel only scrolls. The tab reads one lane file, again after each refresh; a closed lane's file is in `closed/`.

**Graph steps.** A terminal cannot scale text, so zoom has three steps:

1. **List** (always works): one node a row. A node is its mark in the left columns; a line starts at a mark and runs down to each node that needs it, joining it with `├ ╰ ┼ ┴ ┤ ╯`. `│` and `─` only pass. A skipped node shows `○`.
2. **Boxes**, drawn by [termaid](https://github.com/fasouto/termaid) from Mermaid text.
3. **Boxes with details**: each node's state and condition.

The view starts with the boxes when all of them fit, else with the list. `[+]` and `[−]` (keys `+`, `=`, `-`, or the wheel) change the step, `[fit]` (key `0`) takes the largest step that fits. Drag with the mouse, or use the arrows, to pan. From the list to boxes that do not fit, the view centres on the first blocked, failed, running or waiting node.

**Boxes are optional.** Install the renderer yourself; the panel installs nothing:

```bash
uv tool install termaid==0.14.1
```

`termaid` is a Python program (3.9 or later). It is not a plugin script, and everything but steps 2 and 3 works without it. The status line says why boxes are off:

| Status | Cause |
| --- | --- |
| `boxes off: lines would mislead` | The graph fails the shape check: for any two nodes, the sets of nodes that need them must be equal or have nothing in common. In other shapes, the joined lines of the boxes show needs that do not exist. All shipped patterns pass |
| `boxes off: no termaid` | Not on the `PATH` (`GRAPH_MERMAID_BIN` names another one) |
| `boxes off: timed out` | A call took more than 2 s |
| `boxes off: render error` | An error or bad output, a version that is not tested, more than 30 nodes, or too much text (8 KiB in, 256 KiB out) |

The panel accepts only the versions whose layout passed an edge test (now `0.14.1`). Before you add one to `GV_TESTED` in `scripts/src/graphview.sh`, check every drawn edge of the real renderer's output against the graph: the plugin's tests use a stub. Pan and scroll never render; a text that failed is not tried again while the panel runs.

**Links.** Every file path and web link in the goals, report and info tabs is clickable, also on each row of one that wraps. A web link opens in the browser; a file opens as a file click in the list does. A relative path starts at the lane's repository, else at the report's folder; a `:line` at the end is left out. The status line says what opened.

**Report files are not trusted.** The panel reads only a regular file that is not a symbolic link, at most 256 KiB (the summary gets its first 2000 lines and 2 s; past that it says so and `[open]` shows the file, and the same text is not tried again), removes control, direction and zero-width characters, shows wide characters as `□`, and runs, follows and fetches nothing. A click on a link from a file or lane text, or on the report's `[open]`, never opens a symbolic link, a folder, a program or a launcher (`.command`, `.desktop`, `.app`, `.exe`, `.ps1` and the like); the report offers `[open]` only for a regular file that is not a symbolic link, and the click checks again. The summary follows fixed rules, with no model: the title and everything up to the second `##` heading (at most 40 rows), then the other headings; code is cut at 8 lines, a table that does not fit becomes one item a row, and a Mermaid block is not drawn.

**With the filters.** The [filter sheet](#filters) and the view are never open together. While the sheet is open, a click on the list, `[detail]` included, only closes the sheet; a second click opens the view. `Shift+F` does nothing in the view. `[detail]` works in the `‼ HIDDEN, NEED YOU` group too, and the group stays after `[close]`. When a refresh moves the open lane to where the filters hide it, the view stays open; `[close]` then selects nothing and says `lane <name> is hidden by your filters`.

**Size.** Each row of the view is one screen row, from 28 columns up. Below 10 rows it shows only `pane too short for detail [close]`. A resize keeps the tab, the step and the position.

**Terminal.** While the view is open, the panel also asks for drag reports (mode 1002) and takes `+ = - 0`, the arrows, Enter (goals tab), `Shift+G` and Esc; it turns them off on close. Esc shows its effect up to 1 s late. No key is lost: a byte that follows Esc still arrives, except that a click which was already waiting when Esc closed the view is dropped, because it was aimed at the view. Not checked in a real Herdr pane: focus, drag and the width of the line characters in your terminal and font.

### Filters

`[filters]` in the footer, or `Shift+F` while the panel pane has the focus, opens and closes a filter sheet. The panel draws it above the footer, and the list above it changes at once.

```text
 ── Filters ───────────────────── 5 of 17 lanes [close]
 S state  N · needs you 2  P ✓ planning 1
          W ✓ working 3  V ✓ reviewing 1  M ✓ merging 1
          A ✓ waiting to merge 0  E ✓ merged 0  D ✓ done 2
          C ✓ closed 7
 P PRs    R ✓ filter by PR
          O ✓ open 3  D ✓ draft 2  M · merged 5
          C ✓ closed 2
 T type   1 ✓ fast 2  2 ✓ investigate 4  3 ✓ pair 2
 G repo   1 ✓ billing-api 5  2 ✓ infra 4  3 ✓ web-app 8
 ┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄
 S P T G, then a key · T all on/off · R reset
 P R next PR view · P M merged · ↑↓ · Shift+F/Esc close
 ──────────────────────────────────────────────────────────
 filtered: 12 of 17 lanes hidden · filter by PR   [reset]
 ‼ 2 hidden lanes need you                         [show]
 updated 08:26:49 · every 5s      [filters 2] [◷ 5s] [↻]
```

- **Groups:** state (each section, also one the panel does not know), PRs, lane type (as shown, so also `custom: <name>`) and repository. Values in one group combine with OR, the groups with AND. A chip's number counts every lane with that value. Click a chip, or use its two keys.
- **Pull requests:** `P R` goes through `any` (no filter), `has PRs`, `filter by PR` and `has NO PRs`. Only `filter by PR` shows the state chips (open, which includes approved and changes requested; draft; merged; closed). It also hides the PR lines of unticked states (`+1 PR hidden by the filter`).
- **Limit:** `status.sh` gives the same empty list for "no pull request" and "not fetched yet". So `has NO PRs` also passes a lane whose pull requests are not fetched yet. When no lane has any, the panel says `no lane has PR data (none, or not fetched yet)`.
- **Keys, only while the sheet is open** (either case):

  | Keys | What |
  | --- | --- |
  | `S` then `N` `P` `W` `V` `M` `A` `Q` `E` `D` `C` | needs you, planning, working, reviewing, merging, waiting to merge, queued, merged, done, closed |
  | `P R` | the next PR view |
  | `P` then `O` `D` `M` `C` | open, draft, merged, closed (in `filter by PR`) |
  | `T` then `1`-`9`, `G` then `1`-`9` | one lane type, one repository (more than nine: click) |
  | a group letter, then `T` | all of that group on, or off when all are on. `T` alone then repeats it, also right after `P R` reaches `filter by PR`, until another key, a click or `Esc` |
  | `R` | reset every filter (no undo) |
  | `Esc` | cancel a pending letter or the repeating `T`, else close. It can act up to 1 s late |
  | `Enter`, `Shift+F` | close |
  | Up, Down, the wheel over the sheet | scroll the sheet |

  There is no time limit for the second key. Type and repository numbers stay fixed only while the sheet is open, so read the number before you press it. Pasted text in an open sheet runs as keys. To see only one type: `T T`, `Esc`, then `T` and its number. A type that appears later still shows.
- **Safety:** while the sheet is open, a click on the list only closes it. If `Esc` closed the sheet and a click was already waiting, that click is dropped. While the filter hides a closed lane, `[clear all]` and `[clear all reviews]` do not show. A filter change removes a `[confirm]`.
- **Needs-you lanes:** when the filter hides one, a red footer row says so. A click on the row shows those lanes in a `‼ HIDDEN, NEED YOU` group at the top, with all their buttons, and leaves the filters as they are. The orchestrator's own entries are never hidden.
- **Since last look** lists visible lanes only. A hidden lane keeps what you last saw of it, so a change shows once the lane does. A click or `Shift+F` counts as a look; a chord does not.
- **Narrow and short panes:** every footer and sheet row is cut or wrapped to one pane row (28 columns or more). A tall sheet scrolls (`↕`) and jumps to the group whose letter you pressed. In a pane lower than the footer plus 5 rows, one row says `pane too short for filters [close]` and no key changes a filter.
- **Saved:** `${XDG_STATE_HOME:-~/.local/state}/herdr-graph/panel-filters.json`, written after each change; only unticked values are stored, so a new type, repository or state shows. A file the panel cannot read gives every lane and a message, and is kept until you change a filter. With two panels, each keeps its own view and the last write wins at the next start.
- Filters change this panel only: `display`, the tab bar, notifications and "next lane that needs me" do not change.
- **Clients:** the filters are part of the Herdr pane program. They use no skill, hook or client API, so they are the same with Claude Code, Codex and OpenCode.

## Feedback loop

Off by default. `/herdr-graph-engineering:feedback-loop` turns it on or off for one orchestrator session (it asks with the client's question tool where there is one, in plain text otherwise), and the orchestrator asks the same once at its start. The choice is stored in the session file (`session.sh set --key feedback --value on|off`), so it survives a compaction; the resume block shows it as `FEEDBACK LOOP: on|off`.

When it is on:

1. **Before a lane is cleaned up**, `cleanup.sh check` prints `FEEDBACK <lane>` and `cleanup.sh run` refuses (`FEEDBACK DUE`) until the orchestrator has asked the lane's still-live agents how the whole flow (pattern, roles, briefs, gates, reviews, panel, scripts, the orchestrator's behaviour) could have been better, and written its own note. Both are also asked which guidance helped or prevented a mistake. `feedback.sh add` keeps these raw notes in `${XDG_STATE_HOME:-~/.local/state}/herdr-graph/sessions/feedback/<session>.yaml`, outside every repository.
2. **Notes become lessons.** The orchestrator writes general lessons from the notes with `feedback.sh lesson`, which stores one only when the sanitiser finds no task detail in it. Each lesson names the notes that support it (`--from-note`), and the script records them with their lanes; `feedback.sh lessons --support` shows them to you when a lane is offered, and no brief or repository gets them.
3. **Lessons become pull requests.** Every few lessons, at the end of a session, or when you ask, the orchestrator offers an improvement lane in the plugin's own repository. Its brief is the open lessons (`feedback.sh lessons`) and nothing else; it changes only the plugin's instructions, skills, roles, patterns, references and scripts. Its commit messages and pull request body must pass `feedback.sh sanitize` before the pull request opens, and you merge it as any other. While it is open its lessons wait (`feedback.sh proposed`); they count as used only after the pull request merged (`feedback.sh used --ref`, which asks `gh`), and a pull request closed unmerged reopens them with the reason (`feedback.sh reopen`). Lessons about the repository the lanes worked in go to that repository's documentation instead (below).

### Lessons about the repository

The loop has a second target besides the plugin: the documentation of the repository a lane worked in. Before cleanup, the agents and the orchestrator are also asked how that repository's `AGENTS.md`, `CLAUDE.md`, READMEs and docs could have helped more: guidance that was missing or wrong, rules agents kept tripping over, context that was hard to find, places where agents read too much or too little (context to trim, split or point to), commands that did not work as documented. These notes and lessons carry `--target repo --repo R` and are kept apart from the plugin's: `feedback.sh lessons` lists the plugin's, `feedback.sh lessons --target repo --repo R` that repository's, and each improvement lane gets only its own.

A repository's improvement lane runs in that repository, follows its own rules for branches, commits, checks and pull requests, and edits only its documentation (`AGENTS.md`, `CLAUDE.md`, READMEs, docs), never code, configuration or tests. The bar is higher: a repository lesson must be a general improvement that helps other tasks there ("the agent instructions should say how to run a single test and where its output goes"), never the task, ticket, pull request, branch, service-specific bug or data that produced it. `feedback.sh lesson --target repo` checks it with `--strict`, which also refuses identifiers (`snake_case` words, words with digits) and any inline code; the pull request body and commits pass `feedback.sh sanitize --strict`, and the orchestrator reads the diff.

### Keeping what the skills know

An instruction that is improved again and again can lose the specific knowledge that made it useful, one reasonable edit at a time. So the loop adds and extends, and a removal is deliberate, visible and approved:

- **The brief** of every improvement lane asks for the smallest targeted edit: no rewrite, merge, shortening or move of existing instruction text, and a question before any removal or weakening. A note that someone read something and did not need it never becomes a deletion by itself.
- **The preservation check**, `guard.sh check --repo <lane worktree> --base origin/<main> [--target repo] [--allow <file>]`, compares the instruction text of the branch with its merge base. For the plugin that is everything under `skills/`, `roles/`, `patterns/` and `references/`, plus every line of the existing tests and of the check itself; for a repository, `AGENTS.md`, `CLAUDE.md`, READMEs and the text files under `docs/`. It splits Markdown into sentences, headings, table rows and code lines (reflowing, list markers and table alignment change nothing), reports each one `REMOVED`, `CHANGED` or `MOVED` (another file, place or section; into a comment or code block counts as changed), and exits 3 until each is in the allow file as `<id> <reason>`. Pure additions pass. It needs no model, and it does not guess which sentences matter.
- **Out of the lane's reach.** The orchestrator runs its installed copy, with an allow file it keeps outside every checkout. The script refuses to run from inside the checkout it judges, or with an allow file there. This is a process barrier, not a security one: an agent running as the same user can write any file, and an installed copy can be older than the repository's.
- **Your yes.** You see each removal or weakening as old → new with its reason, and nothing is allowed without your yes. An id covers the old and the new text, so a later change needs a new one.
- **A second reader.** The `improve` pattern ends with a reviewer, of another agent kind when one is installed, whose brief is to check that existing expertise is preserved.

#### What the preservation check cannot see

- a new sentence that cancels, narrows or adds an exception to an old one: the old one is still there. The preservation review and your reading of the diff cover this;
- what a script does: it reads instruction text and the lines of tests, not behaviour;
- whether an edit makes anything better: nothing here runs the instructions on a task. The loop limits loss; it does not measure gain;
- files outside the paths above, and uncommitted changes.

### The no-leak rule

What reaches a repository is the general lesson, never a detail of a task: "a gate's result was lost when the caller died", not which repository, service, branch, file, pull request or person it happened to. Raw notes never leave the state folder, and the improvement lane's agent never sees them, so it cannot copy a detail it was never given.

`feedback.sh sanitize` refuses (exit 3, one `LEAK <kind> line N: <what>` per finding) text that holds a link, an email, an `@handle`, a token or key, a `#number`, issue, pull request or ticket number, a long number, a commit id, an IP address, a path or branch (anything with `/` or `~`, except the plugin's own files), a file or domain name (except the plugin's own files), code (a fenced block, an inline code span that does not start with a plugin script or `herdr`/`git`/`gh`/`jq`/`yq`/`bash`, braces, `==`, `&&`, `$(`), quoted words (double or curly quotes, a quoted phrase in single quotes, a `>` quote line), a capitalised name in the middle of a sentence or a CamelCase word anywhere, and every denied word. Denied words are the names of the lanes and the repositories in the session's notes and queue (for each repository: its folder name, its remote's owner and name, its branches, its commit authors), plus `--repo DIR` and `--deny WORD`. `--strip` drops the leaking lines instead and refuses only when none is left.

### What the sanitiser cannot catch

It is a conservative pattern check, not an understanding of the text. It refuses rather than guesses, so it also refuses some harmless text (a sentence with a long number, a capitalised word mid-sentence); rewrite the lesson more generally. It cannot know:

- a name written in lower case that is not a denied word (a service or product named by a common word), or a capitalised name at the start of a sentence that is not an author of a repository it was given;
- a description precise enough to identify the task without naming it ("the payments retry bug from last week");
- a detail spelled to slip past it (a name split up, a paraphrased quote);
- anything in the diff itself: it checks the lessons, commit messages and pull request body, not code or instruction changes.

So the orchestrator also reads the improvement lane's diff for task details before its pull request opens, and you review it before merging.

## Surviving a compaction

The orchestrator is one long chat. When the client compacts it, the conversation is summarised and details are lost, so nothing the orchestrator needs may live only in the chat:

- **Lane facts** go in the lane file: `lane.sh note` (a follow-up sent to a node, scope you added, a brief or file path) and `lane.sh done-extra` (a done criterion beyond the pattern's, such as "merged to main and this window runs the new plugin version"; `--met N` marks it).
- **Session facts** go in the session file, `${XDG_STATE_HOME:-~/.local/state}/herdr-graph/sessions/<name>.yaml`, written only by `session.sh`: the orchestrator's pane and scratch folder, your standing answers that have no file of their own (such as the worktree approval), renames, notes and scratch files (queued lanes are lanes: see "Queued lanes"). One file per orchestrator and per user, because lanes span repositories. Text that looks like a token, key or password is refused.
- **`resume.sh`** prints all of it in one block: every open lane of every repository with lanes (nodes, agents live or gone, what a finished agent printed as its RESULT line (it runs `drift.sh --quiet` first), open question, pull requests, done checks, notes) with its next action, then the queued lanes with their start conditions, the standing answers, and the standing kind and dialog choices that `kind.sh --remember` and the orchestrator keep in `<scratch>/graph-kinds` and `<scratch>/graph-dialogs`, renames, notes and files. The orchestrate skill runs it first after a compaction or in a new session, then re-starts `herdr:listen` only where the user asked to watch an agent.

`start.sh` is the orchestrator's first command, so the session file exists from the start; it also holds AFK, auto-merge and the recorded decisions, and `resume.sh` prints them with the open events.

**Claude Code and Codex** do this by themselves through the plugin's hooks (`hooks/hooks.json`; Codex once you trusted them): `PreCompact` writes a fresh block to `<session folder>/<name>.resume.md`, and `SessionStart` with the `compact` matcher puts the block back into the chat. Both do nothing outside the orchestrator's pane (the session whose `pane` is `$HERDR_PANE_ID`) and never fail the chat. In a pane whose agent is named `graph` with no session file, the block still comes back and says why it has no session. To compact by hand, give the summary a focus:

```text
/compact Keep: that I am the graph orchestrator (herdr-graph-engineering:orchestrate), my session name, and every user decision not yet written with lane.sh or session.sh. Lane and session state is in the files: after compacting, run resume.sh and follow it.
```

**OpenCode** does it through `opencode/herdr-graph.js`: `experimental.session.compacting` writes the snapshot, and after `session.compacted` the block goes back into the chat as a message that starts no turn. Where no hook or plugin runs, after a compaction or in a new session run `bash <plugin>/scripts/resume.sh` (or start the orchestrate skill again, which runs it first).

### Compacting at 40%

The orchestrator compacts by itself at 40% of its context: early and often, so the chat stays fast and the files carry the state. A plugin cannot set this (Claude Code reads it only from its environment or a settings file's `env`, and plugins ship neither), so `autocompact.sh` prints how and checks it, and writes only with `--write`:

| Client | Setting | Scope it to the orchestrator |
| --- | --- | --- |
| Claude Code | `CLAUDE_AUTOCOMPACT_PCT_OVERRIDE=40` (documented: the percentage of the auto-compact window at which auto-compaction triggers; it only lowers the threshold) | start only the orchestrator with it, or `autocompact.sh --write` puts it in `<folder>/.claude/settings.local.json` of the folder the orchestrator starts in (backup first; the home folder, which would be the global settings, is refused) |
| Codex | `model_auto_compact_token_limit` (a token count: 40% of the model's window, `--window`) | `codex -c model_auto_compact_token_limit=N` for the orchestrator only |
| OpenCode | `compaction.reserved` (a token count kept free: 60% of the window, `--window`; OpenCode 1.19.4 has no share setting and uses it only for a model that declares an input limit) | the `opencode.json` of the folder the orchestrator starts in |

The orchestrate skill runs `autocompact.sh check` at the start; when it is not on, it asks once, "Compact at 40% (Recommended)" first, and records the answer as a standing answer (no question after a compaction). `/herdr-graph-engineering:auto-compact on [percentage]|off|status` (`autocompact.sh on|off|status --dir <folder>`) sets, removes or shows it at any time. Lane agents keep the default. In Claude Code the `PreCompact` hook has no matcher, so it runs on an automatic compaction as on `/compact`, and `SessionStart` with `compact` brings the block back either way.

## Tests

```bash
bash plugins/herdr-graph-engineering/tests/run-tests.sh
```

Hermetic: throwaway repositories and a stub `herdr`; no live session.

## Next

## Measuring

Run it on 10 to 20 real ideas, then `measure.sh` (or ask the orchestrator "how did the lanes go"): per lane the outcome, minutes, retries, questions to you and failures, and totals per pattern. Judge by the end state: did the lanes finish, how often were you asked, did retries run out. Remove a part (a node, a pattern, a check) that does not earn its place.
