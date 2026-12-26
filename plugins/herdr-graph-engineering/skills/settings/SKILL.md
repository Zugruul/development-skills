---
name: settings
description: Turns a graph engineering setting on or off, or shows it - afk, auto-ask, wait-guard, auto-merge, auto-done, auto-close, auto-open-plans, auto-open-files, prune, auto-update, auto-compact, feedback, session-monitor, ignore-ci, ci-local, gate-policy, preferred-agents, closed-keep, pr-abbrev, artifact-proofs, auto-resolve-conflicts - for this session, one repository or one lane, and holds the table of every setting. Use for '/herdr-graph-engineering:settings auto-merge on', 'turn auto-close on for this lane', 'only use claude', 'what settings are on'. Requires jq, yq and git.
allowed-tools: Bash, AskUserQuestion
---

# Settings

**Clients.** If this skill folder is a symlink (an install by the repository's `./install-skills.sh`), take `../../` from the folder it links to (`cd -P <this skill folder> && pwd` prints it). Only Claude Code fills in the argument placeholder: in a client that leaves that placeholder as it is, take the argument from the user's message. Where this skill says AskUserQuestion, use your client's question tool: AskUserQuestion in Claude Code, `question` in OpenCode, `request_user_input` in Codex when it is offered. Without a question tool (Codex by default), ask in plain text with lettered options, end your turn and wait.

Paths are relative to this `SKILL.md`; the scripts are in `../../scripts/`. The argument is `$ARGUMENTS`: a setting name, `on`, `off`, `status` or `clear`, and a scope.

Every setting is **off by default**, except `auto-ask`, `wait-guard`, `auto-open-files`, `close-on-merge` and `prune`, which are on. Settings are kept in the session file, so they persist across sessions and compactions; at session start and after a compaction the plugin prints every setting and its value (`resume.sh --settings` prints them at any time). **Only the user's command changes one**: never from other words, from AFK or from another setting.

## The table

| name | values | default | scopes | repository file | what the engine does |
| --- | --- | --- | --- | --- | --- |
| `afk` | on, off, status (tiers 1 or 1,2; lanes; until) | off | session | no | decides the safe things itself and records each one; a human node under AFK with auto-merge gets a second opinion, never a wait |
| `auto-ask` | on, off, status | **on** (`HERDR_GRAPH_AUTO_ASK=off` turns the default off) | session | no | while AFK is off, each new NEEDS YOU item (a lane question never put to the user, a session need) is a watcher event (`ask-user #N`, `ask-need #N`) that says to put it to the user at once in one AskUserQuestion dialog; with AFK on, the AFK rules decide (`../../references/auto-ask.md`) |
| `wait-guard` | on, off, status | **on** (`HERDR_GRAPH_WAIT_GUARD=off` turns the default off) | session | no | a hook (`hook.sh send`) stops a shell command of the orchestrator's chat that waits 5 s or more in the foreground, and names the right way; it only denies; lane agents are not touched (`wait-guard` below) |
| `auto-merge` | on, off, status | off | session, repository, lane | no | lands a landable lane: bump, then `merge.sh` (the only merge path); a hotfix lane lands without a gate pass or CI (`../../references/hotfix.md`) |
| `merge` (a hotfix lane's input) | on, off | on | lane (`lane.sh new --input merge=off`) | no | the merge step of a hotfix lane: `on` merges it at once while auto-merge is on, then its `assert` node checks the fix on the base; `off` ends the lane at the open draft pull request, which then waits for your merge under NEEDS YOU (`merge.sh run --lane L --words "<your words>"` merges it later, every check kept) |
| `auto-done` | on, off, status | off | session, repository, lane | no | releases a merged lane's agents (not while paused, nor while an after-merge entry is open: `../../references/closing.md`), then DONE |
| `auto-close` | on, off, status | off | session, repository, lane | no | closes a DONE lane and releases what it created (`engine.sh close`); never while its pull request is open: the user is asked to merge it or keep it |
| `auto-open-plans` | on, off, status, clear | off | session, repository, lane | no | when a lane's finished plan is recorded in NEEDS YOU (`lane.sh plan`), opens its HTML in the browser once per plan revision; never while AFK is on; the item and its `[open plan]` button show either way |
| `auto-open-files` | on, off, status, clear | **on** (`HERDR_GRAPH_AUTO_OPEN_FILES=off` turns the default off) | session, repository, lane | no | right before the orchestrator asks about files, opens them (`open-files.sh show`), at most 4 by themselves; more are offered; never while AFK is on; the item's `[open]` buttons show either way |
| `close-on-merge` | on, off, status, clear | **on** (`HERDR_GRAPH_CLOSE_ON_MERGE=off` turns the default off) | session, repository, lane | no | a MERGED lane with no work planned after the merge and no other PR of it still open: the PR read again, unmet criteria superseded by the merge (never met), its agents disposed of, DONE, then closed (`engine.sh`, `../../references/closing.md`) |
| `prune` | on, off, status, clear | **on** (`HERDR_GRAPH_PRUNE=off` turns the default off) | session, repository, lane | no | a running lane keeps one finished agent, the one of the node that started last (the farthest node reached), plus any whose node still runs, is blocked or asks, and the agent a retry edge targets while that edge can still fire (an implementer stays while its review or gate can send work back; a written feedback note does not change this; the implementer also stays while an after-merge entry is open): every other finished agent of the lane is disposed of, its kind and session id recorded; `reopen.sh --lane L --agent NAME` brings one back (`prune.sh`). Never another orchestrator's lane, an adopted one, or a working or blocked agent |
| `auto-update` | on, off, status | off | session, repository | no | updates the installed plugins when a pull request merges in their repository, then types `/reload-plugins` into each idle Claude Code orchestrator and wakes it |
| `auto-compact` | on [percentage], off, status | off; 40% recommended for the orchestrator | the folder the orchestrator starts in (its `.claude/settings.local.json`, never the global one) | no | nothing: the client compacts the orchestrator's chat by itself; set with the `auto-compact` skill (`autocompact.sh on|off|status`), not `session.sh`; lane agents keep the default |
| `feedback` | on, off | off | session | no | collects notes on the flow before a lane is cleaned up |
| `session-monitor` | on, off, status, clear | off | session | no | one monitor lane per session (`monitor-session-<session>`; an old `session-monitor-<session>` is found too) watches every open lane (its watched set follows the lanes; each tick runs `session-monitor.sh sync`) and the host health (`session-monitor.sh health`, read-only); while on, `start.sh` and `resume.sh` start it when it is missing, never a second one; off: STOP -> DONE. Set with the `session-monitor` skill |
| `look` | a style per chart kind: line `today` `axes` `area` `area+axes`, bars `today` `eighths` `eighths+pie`, spark `today` `marks`, heatmap `today` `ramp`, diagrams `today` `boxes`, motion `off` `spinner` (opt-in; about 40 to 50 MB more panel memory while it turns) | today (every kind; motion `off`) | user (`panel-ui.json`, key `look`) | no | nothing: the graph panel draws with it. Set it in the panel's Look popup (`V`; `0` = today's look), not with a command (`panel/README.md`, "Look: a drawing style per chart kind") |
| `closed-keep` | a number from 1 to 10000, `all`, status, clear | `all` | repository, user default (no session) | no | each tick clears the oldest CLOSED lanes past N of each repository (`lane.sh clear-closed --keep N`; the files move to `closed/cleared/`); the panel shows `keep N` on the CLOSED header and the section's `[configure]` asks for it (`references/closing.md`, "Closed lanes request"). Set with `session.sh setting closed-keep <N\|all\|clear\|status> [--repo <dir>]` |
| `pr-abbrev` | 1 to 8 letters or digits, status, clear | none: made from the name (the initials of its words split at `-` `.` `_`, without a leading `com`/`br`/`io` and a trailing domain part, 2 or 3 letters: `development-skills` is `ds`) | repository, repository file (no session) | yes | the short name of the repository before a PR number in the PRs column of the epics screen (`ds#1052`); two repositories with the same short name get unique ones (a letter more), and the screen says so in its notes; a short name of the user wins. Set with `session.sh setting pr-abbrev <abbr\|clear\|status> --repo <dir>`, or the key `pr-abbrev` in `.herdr-graph/settings.yaml` (the first one wins) |
| `ignore-ci` | on, off, status, clear | off | session, repository, lane | yes | a GitHub check that did not pass counts as skipped (`src/ci.sh`); GitHub's own rules still apply |
| `gates` | on, off, status, clear | **on** | session, repository, lane | no | off: the engine records each ready gate node skipped by the setting ("gates off") instead of starting it; `merge.sh` counts that skip as passed and says `(gates off)` in its MERGED line and the `decide.sh` record; every other merge check stays; on again reruns no past skip |
| `preferred-agents` | directives: a default list of kinds and overrides per scenario (`claude only`, `claude except review`, `claude; review: codex`, `claude; second-opinion: any other`), status, clear | every installed kind | session, repository, lane (the narrowest that holds one wins, whole) | no | every agent kind pick obeys it (`kind.sh`, `src/prefs.sh`): the engine's agent nodes and retries, a review, a monitor, a replaced agent, an AFK second opinion, `--kind`, the standing kind. Never a kind outside it; a listed kind that is not installed is ignored with a warning. When it leaves a review or a second opinion no kind but the implementer's (or yours), a fresh agent of that kind runs it and the lane notes `kind diversity off`. The `preferred-agents` skill is its alias; section below |
| `plan-format` | `default`, `skill:<name>`, `command:<command>` (environment only) | default | user (`HERDR_GRAPH_PLAN_FORMAT`, wins), repository file | yes | the HTML view of a plan or any other lane document uses the preferred presentation (a `command:` only from the environment, never from the repository file); else one fixed template: a header, a plain-words part, a technical part, SVG diagrams and charts, offline (`../../references/brief-format.md`, "Plan files" and "Document views") |
| `browser-forbid` | host globs (a list, or one string split at spaces or commas) | none | repository file | yes | the browser check never opens a matching host (`url_forbidden` in `src/common.sh`); a restriction only |
| `monitor_allow` | exact commands (a list), or `mcp: server.tool` | none | repository file | yes | a monitor probe the read-only guard calls NEEDS APPROVAL runs only when that exact command is here (`monitor.sh allow --words`, after the user approved it once); a refused command never runs (`../../references/monitor.md`) |
| `artifact-proofs` | on, off, status, clear; `on --text "..."`: one line of extra instructions (for example "only UI changes: one screenshot per changed screen, light and dark") | off | session, repository, lane type (`--pattern`), lane: lane > lane type > repository > session, like `gate-policy` | no | off: nothing changes, no brief gets a word more. On for a lane: the brief of its implementer, browser-check and review agents gets a short "Artifact proofs" section (`src/artifactproofs.sh`): what counts as proof, the `gh pr-artifact publish` command, never secrets, `.env*` files, tokens, private data or full logs with credentials, the extra text, and to list the uploaded links in the report (`report.sh --artifact`, recorded with the node). A missing extension or a failed upload never fails a lane: the agent writes `ARTIFACTS SKIPPED: <reason>` and goes on. `status` shows each scope and, when it is on, the install command and the feature preview line; `artifact-proofs.sh setup [--pr URL]` checks the setup, read-only. The `artifact-proofs` skill is its alias |
| `auto-resolve-conflicts` | on, off, status, clear; `on --method merge\|rebase` (default `merge`); `on --text "..."`: one line of extra instructions | off | session, repository, lane type (`--pattern`), lane: lane > lane type > repository > session, like `artifact-proofs` | no | off: nothing changes; a conflicting pull request gets the `merge-base` DO line and the `pr-conflicts` event, as before. On for a lane whose open pull request conflicts with its base (mergeable `CONFLICTING`) and whose nodes are all done: the engine sends the lane's implementer (the agent that owns the pull request) one brief (`engine.sh autoresolve_step`, `src/autoresolve.sh`): fetch, merge `origin/<base>` (or rebase), resolve keeping both sides' intent, run the lane's gate, push, end with a RESULT line. A gone implementer is reopened first (`reopen.sh`). Once per head and base commit, never a loop; recorded in the lane history; the `pr-conflicts` event is acked. An agent that cannot resolve ends with `RESULT: question`, and its follow-up event brings the question to the user. `merge` is one merge commit and a plain `git push`; `rebase` rewrites the branch and needs `git push --force-with-lease`, so only use it when the user set `--method rebase` for that scope. The `auto-resolve-conflicts` skill is its alias |
| `build_output` | paths relative to the checkout's top (a list, or one path) | none | repository file | yes | git-ignored folders or files that are this repository's build output (`build_output: [dist, src/reader/core]`): the close counts them as build output, like `target/` or `node_modules/` (`src/lost.sh`), and removes them with the worktree. A listed path that is absolute, holds `..`, has a symlink on its way or is not ignored by git is refused: the close stops with `build_output paths refused: <path> (<why>)`. It starts nothing |
| `gate` | a command | none | repository file | yes | the gate the lane-type question proposes (and ci-local takes) |
| `ci-local` | on, off, status, clear | off | session, repository, lane | no | a new lane takes the repository's `gate` without the question |
| `gate-policy` | `hotfix`, `fast`, `strict`, `ci-browser`, `ci-only`, `none`, `custom --text "..."`, status, clear | per lane type: hotfix none + self-review, no CI wait; fast focused + shellcheck, CI per ignore-ci; solo focused + shellcheck, CI per ignore-ci; pair, preview, atomic, improve full + shellcheck, CI + code review; investigate, plan, review, adopt no gate (no PR) | lane > lane type (`--pattern`) > repository > session > default | yes | a set policy only: CI not waited for (`hotfix`, `fast`) skips failed checks as `(gate-policy)`; `ci-browser` lands only when CI passed; `strict` takes the repository's `gate` as ci-local does; an explicit `ignore-ci` or `ci-local` wins. Each brief and follow-up has the policy as "Tests here and on GitHub"; a change prints the lanes whose agent does not know it. The `gate-policy` skill, `../../references/gate-policy.md` |
| `done` | a definition (`done.sh set --level`, the `definition-of-lane-done` skill): one `pr:` (draft, ready or merged, `base:` only with merged), `adversarial-review-clean`, `bot-approved` per bot, `custom` | the pattern's done | lane, session, repository, team, user (the first found wins, whole; copied at lane start) | no | what counts as done (`src/defn.sh`, `src/done.sh`); a team `pr: ready` acts only while auto-merge is on |
| `stuck` | `HERDR_GRAPH_STUCK` state=seconds | planning 60, working 60, reviewing 45, landable 20, merged 5, done 10 min | user | no | recovery first, then one question; the retry clock's advice |
| `cap` | `HERDR_GRAPH_CAP` number | none | user | no | the engine starts no agent past it |
| `gh-log` | `HERDR_GRAPH_GH_LOG=on` | off | user (the environment of the loop and the scripts) | no | one line per gh call that runs, in `~/.local/state/herdr-graph/gh/calls.log`: the time, the caller, the first two gh arguments (`src/gh.sh`); to count the real calls |

The repository file is `<checkout>/.herdr-graph/settings.yaml`, committed by the user. It may hold only the keys marked yes (`REPO_SETTING_KEYS` in `src/common.sh`); any other key there is ignored and said. Every session setting wins over it.

## Set it

1. Read the argument: the name, `on`/`off`/`status`/`clear`, and a scope: `session`, `repo` (or a repository path), or `lane <name>`.
2. If it lacks `on`/`off`, or `on` lacks a scope, ask with one AskUserQuestion dialog, recommended first, one sentence per option, with a preview of the resulting setting (without a question tool, ask in plain text and wait). Question 1: "<name>?" with **Off** first, then **On**. Question 2: "For what?" with "One lane" (name them), "This repository", "This whole session". No answer means off. `status` asks nothing.
3. Run `bash "../../scripts/session.sh" setting <name> <on|off|status|clear> [--repo <dir> [--lane <lane>]] --session <session>`. The session is what `bash "../../scripts/session.sh" find --pane "$HERDR_PANE_ID"` prints (nothing: `graph`). A narrower scope wins: off for one lane wins over on for its repository; a plain `off` turns every scope off.
4. Say in one line what is on or off.

## `afk`: AFK

**Only this command turns AFK on or off.** Never ask whether the user is AFK. Never turn it on from their words ("I'm leaving"), from silence, or from a dialog that timed out: say the command instead. It goes off only with `/herdr-graph-engineering:afk off` (or `session.sh afk off`, its `--until` time, or the user's `[turn off]` on the graph panel's AFK card: a message that starts `AFK off request v1`, which you treat as that command). While it is on, never open a question dialog, also not "still away?": an open dialog blocks every lane until a human answers.

### The command

| Argument | Run |
| --- | --- |
| `on` | `bash "../../scripts/session.sh" afk on --session <session>` |
| `on` with words | add the matching flags: `tier1` → `--tiers 1`; `cleanup` → `--cleanup` (remove merged worktrees); `lanes=a,b` → `--lanes a,b`; `no-queued` → `--no-queued`; `until=2026-11-27T22:00:00Z` → `--until ...` |
| `off` | `bash "../../scripts/session.sh" afk off --session <session>`, then "When the user is back" |
| `status` or nothing | `bash "../../scripts/session.sh" afk status --session <session>` |

The session is what `bash "../../scripts/session.sh" find --pane "$HERDR_PANE_ID"` prints (nothing: `graph`).

The default scope: tiers 1 and 2, all lanes, queued ideas, **no** worktree removal, until the user returns. Worktree removal is on only when the user typed `cleanup`.

After `on`, show the script's lines as they are, including that AFK cannot answer this chat's own permission prompts (one stops everything; never change permission settings for it). If `notify.sh list --session <session>` says Herdr notifications are off, say that too.

### While AFK is on

- **Record before you act**: `bash "../../scripts/decide.sh" add --tier N --class C --lane L [--node N] --what "..." --why "..." [--source "..."] [--second-opinion FILE] --reversible yes|no|partly --undo "..."`. If it refuses, the thing waits. Be honest about undo: a sent answer or a started agent cannot be unsent.
- **Resolve it yourself first.** Every simple, non-destructive situation of the next table is yours: decide it, record it, act, and keep the lanes moving. Never queue it under NEEDS YOU, and never block on it yourself: send work to the lane's agent or to a new agent (a temporary lane).
- **NEEDS YOU gets only what you cannot resolve**: a destructive action (closing a lane, deleting a branch or a file, a force-push, killing a process, stopping a monitor); an approval the user keeps for themselves (plan approvals the user reserved, and the other approvals the user reserved); spending, installs, secrets and logins; and all of tier 3.
- **Wait only when it is strictly needed.** A choice that no recorded word settles is tier 2 when it can be undone: a split of work into lanes, a choice between plan options, a choice inside the lane checkout. Decide it with a second opinion (below); it does not wait. Only tier 3 waits, and a decision that cannot be undone.
- For anything that waits, **do not open a question dialog** (it would freeze every lane). The one exception: a click in the graph panel ("When the user is back"). First check "Human nodes while AFK and auto-merge are on". Record the question so it shows under NEEDS YOU (`lane.sh ask`; a human node under that rule: with `--kind human --source afk-waits`; a question of no lane you own, auto-ask items and `[start]` items included: `session.sh add --list needs`), send `herdr notification show "<lane> needs you" --body "<question>" --sound request`, and keep the other lanes moving.

| Tier 1: alone, recorded | Condition (class) |
| --- | --- |
| Start a ready node | a gate too (`gate.sh --detach`, the approved command), at once; for an agent the standing kind, else the recommended one, both within `preferred-agents`; a review never by the implementer's kind while another kind is allowed. A new worktree only under a standing worktree approval (`start-node`) |
| Retry | only through `lane.sh retry`, within its maximum (`retry`). A failure that looks flaky is a retry of the gate node too: never run tests, gates, builds or package managers in a lane checkout yourself (the orchestrate skill, rule 9) |
| Check and record a result | only after the evidence checks of the orchestrate skill pass (`record-result`) |
| Answer a lane agent's question | only when the answer follows directly from the user's recorded words (idea, note, answer) or a standing answer; quote them in `--source` (`answer`). No quote: it waits |
| Prompt a stopped agent to finish | once per run; never after a refused action (event `refused`: it waits for the user) (`prompt-finish`) |
| Close finished tabs | only what `close-done.sh` allows (`close-tab`) |
| Rerun a gate that `merge.sh` calls stale; the same approved command only | auto-merge on for the lane (`rerun-stale-gate`) |
| Push the lane branch; check and record the **draft** pull request the lane's implementer opened or updated | a plain push only (`push-branch`, `draft-pr`) |
| Decline to post at a human node a poster needs; auto-merge on for the lane (below) | `no-post` |
| Start a queued idea: queue it as a lane (`lane.sh new ... --queued`), or start a queued `user` lane (`lane.sh set --lane L --key after --value now`). A queued lane whose start condition holds is started by the engine, not by you | only if the scope includes queued ideas and a standing worktree approval covers it (`start-queued`) |
| Choose the lane type of a new lane: open no dialog, take the type from the router table (`../../references/router.md`, sections 2 and 6), and start the lane with `--why "<reason>"` | record the type and the reason first. AFK alone never permits `hotfix`: only the user's words do (`--words`); without them take `solo` (`lane-type`) |

| Tier 1: simple, non-destructive situations, resolved alone | What you do (class) |
| --- | --- |
| a stale question or advice item (its lane closed or merged, its question answered, its cause gone) | read its id fresh from `lane.sh show --repo <root> --lane <lane> --json` (`.questions`, open ones only), then `lane.sh withdraw --repo <root> --lane <lane> --id <n> --reason "stale: <why>"`; for a need `session.sh del --list needs --id <n>`. Never withdraw without `--id`: one id, one question (`withdraw-stale`) |
| the retry clock's advice while the lane still moves (a new commit, a new run since the last move back) | read the open advice question's id fresh from `lane.sh show --repo <root> --lane <lane> --json`, `[.questions[] \| select(.kind == "advice" and .answer == null) \| .id]`, then answer that one: `lane.sh answer --repo <root> --lane <lane> --id <n> --by afk --text "keep going"`. No open advice question, or `NO QUESTION`: answer nothing, never another question (it could release an agent without the user's word). A lane that does not move: retry it, or send its agent a follow-up (`advice`) |
| a startup dialog with a standing answer | give that answer, exactly (`startup-answer`) |
| a merge-main follow-up for a pull request conflict | send the lane's agent the follow-up to merge `origin/main` (a merge commit, never a rebase), then rerun its gate (`merge-main`) |
| a missed result, a review or gate that did not record itself, a late result | check its evidence as the orchestrate skill says, then record it (`record-result`) |
| a review at the engine's review round limit with findings left | the engine counted the round as passed, the change lands, and the findings became a follow-up need. Never retry it past the limit. Queue the follow-up lane with the findings file as its brief (`lane.sh new ... --queued --brief <findings file>`) and remove the need, only as "Start a queued idea" above allows; else the need waits (`start-queued`) |
| a duplicate monitor finding | read both ids from `monitor.sh status --monitor <monitor lane>`, then `monitor.sh finding route --repo <root> --monitor <monitor lane> --id <duplicate id> --to dismiss --note "duplicate of <first id>"`; the first finding stays as it is (`dismiss-duplicate`) |

| Tier 2: only with a second opinion | Class |
| --- | --- |
| A choice that the user's words do not settle and that can be undone: a split of work into lanes (queue the lanes; each starts only as "Start a queued idea" allows; then remove the split item), a choice between plan options, a choice inside the lane checkout that a commit can undo | `choice` |
| Replace a failed or gone agent with another kind that `preferred-agents` allows (`kind.sh --without <the failed kind> --repo R --lane L`); never while the old one may still write | `replace-agent` |
| Rerun a lost gate, or stop a stalled one; the same approved command only | `rerun-gate` |
| Decide a human node that does not post; auto-merge on for the lane (below) | `human-node` |

**The second opinion**: start a fresh read-only agent, a new session that has not seen your reasoning, of the kind `kind.sh --role reviewer --scenario second-opinion --repo R --lane L` picks (it obeys `preferred-agents`; never a kind outside it). It may be your own kind or the implementer's kind. It is of another kind only when `preferred-agents` says so (for example `second-opinion: any other`). Give it the question, the options and the sources, **not** your preference. Act only if it agrees with you, and save its answer to a file for `--second-opinion`. If it disagrees, it waits. Reviews of a lane's own change keep their kind rules (a review never by the implementer's kind while another kind is allowed). The second opinion of a lane with a data rules mark: `kind.sh` reads the lane's mark (`--lane L`) and prints `PROFILE` and `ENV` lines; set `HERDR_GRAPH_VERIFY_FILE=<git common dir>/herdr-graph/protected/verify/<agent name>.json` and remove that file before `herdr tab create`; start the agent with `herdr tab create --env` for each `ENV` line, `HERDR_GRAPH_PROFILE=<the PROFILE kind.sh printed>` and `HERDR_GRAPH_VERIFY_FILE`; wait with `bash "../../scripts/wait.sh" --timeout 30 --file <that file>`; give it the question only when the file holds `"result": "VERIFIED"` and `"profile": "<the PROFILE kind.sh printed>"`, else stop the agent and let the decision wait for the user (`references/data-rules.md`, "Second opinions"). On `NO ALLOWED PROFILE`, no second opinion: it waits for the user.

**Tier 3 always waits**, whatever the scope: approve, request changes, mark ready, merge (the one exception is auto-merge, below), force-push; posting or editing anything on a pull request or issue (the one exception: a lane's own review round on its own draft pull request, "Post steps" below), forwarding review findings, every `human` node and `{human:}` done check (the one exception is the next section, with auto-merge on); deleting or removing a worktree, branch, file or lane (the one exception is the removal below), `lane.sh clear` and `lane.sh clear-closed` (a `Closed lanes request v1` from the panel is the user's own two clicks), discarding changes; anything outside a lane checkout except your own state, scratch and the draft pull request above; secrets, logins, spending, installs, licences or terms, settings; a startup dialog with no matching standing answer; every permission prompt of an agent and any "always allow" (no standing answer counts for them), and an agent whose action was refused; a new repository, an unseen gate command, running a planner's graph; going past a retry limit, dropping a check, widening scope or AFK's scope, changing a done criterion; adopting an agent; starting an improvement lane; `lane.sh dismiss`.

**Post steps.** Posting a lane's **own** review round on the lane's **own** draft pull request (a post step: a `poster` that needs a `reviewer` directly, `review-post`, `impl-review-post`) is a routine step of the lane, **not a tier-3 decision**. Under AFK, with or without auto-merge, it never waits for the user and is never declined: the tick starts it at once, as with AFK off, and records it (`decide.sh` tier 1, `start-node`). Then the round goes on (its retry, or the merge path). An open question to post such a round, from an older rule, is withdrawn at the next tick. Posting on a pull request the lane does not own (a review lane of another person's pull request: a human node a poster needs) stays as below.

### Human nodes while AFK and auto-merge are on

While AFK is on and auto-merge is on for the lane, **no human node and no `{human:}` done check makes a lane wait**. This is the whole rule; the other skills point here. `ready.sh` prints `AFK <node>: decide now, ...` for each node it covers. **Decide it at once**, in the same turn: open no dialog, send no "needs you" notification, and do not wait for the user.

| Human node | Decision | Record before you act |
| --- | --- | --- |
| **Posting**: a `poster` needs it (a review or a review stack) | do not post; route each finding to a fix lane. Ask nobody, and take no second opinion | `decide.sh add --tier 1 --class no-post --lane L --node N --reversible yes ...` |
| Any other node, or a `{human:}` done check (no `--node`), whose decision can be undone or does no harm | a second opinion, as below: give it the question, the options and the sources, never your preference | `decide.sh add --tier 2 --class human-node --lane L [--node N] --second-opinion FILE --reversible yes ...` |

Then record the node: yes is `lane.sh node --lane L --node N --status done --result pass`, no is `--result fail`. A question already open on it: answer that question with `lane.sh answer --repo <root> --lane L --id <n> --by afk` first, its id read fresh from `lane.sh show --repo <root> --lane L --json` (the panel's stats count it as an AFK answer, not yours).

- **Do not post**: a human node a poster needs (a review lane): record the node `--result fail`, so its posts are skipped. A post step (a lane's own review round) is not declined: it posts ("Post steps" above). Send each finding to the agent that owns the reviewed pull request (`review-owner.sh --pr <url>`), as the orchestrate skill's "Reviews" step 8 does after a yes, without asking. With no live owner, start a fix lane with the findings file as its brief when the scope has queued ideas and a standing worktree approval covers it; else queue it as a lane (`lane.sh new ... --queued --after user --brief <findings file>`). Record `forwarded` for what was sent. The review lane then finishes and its tabs close.
- **It still waits** when the second opinion disagrees, the decision cannot be undone, it needs something that stays tier 3 (posting or editing anything on a pull request or issue is never decided this way), or tier 2 is outside the scope. Say so: `lane.sh ask --lane L --node N --kind human --source afk-waits --text "<question, and why it waits>"`. The lane then shows under NEEDS YOU. Until then, `status.sh` and the panel show it as moving.
- `close-done.sh` closes the reviewer tabs as soon as each draft is recorded as a file (`--ref <path>`): the second opinion and the fix lane read the files.

**Merged lanes.** Auto-merge is separate from AFK (the `settings` skill, `auto-merge`): when it is on for a lane, `bash "../../scripts/merge.sh" run --lane L --repo R` merges after its own checks and records it; run its sweep as that skill says. When the scope has worktree removal and a cleanup question is waiting, `bash "../../scripts/cleanup.sh" run --afk --lane L --repo R` removes the worktree only if all of its nine checks hold, and records it; on `AFK WAIT` the lane waits for the user.

These are written rules: no hook blocks a command. Follow them exactly.

### When the user is back

A message that is really theirs while AFK is on (the hook adds a reminder; the watcher's `graph:` messages, agents' output and other sessions never count; a panel answer is theirs):

1. Open no question dialog, also not "still away?" (the one exception: a panel click, step 4). Do what the message asks, and stay AFK.
2. You may show `bash "../../scripts/decide.sh" digest --session <session>` first, short.
3. When something waits for them, say in one line: "AFK is on; run `/herdr-graph-engineering:afk off` to answer what waits." Never ask it.
4. **A click in the graph panel while AFK is on** (a message that starts `Start NEEDS YOU item`, `Answer for lane` or `Clean up lane`: the panel's `[start]`, an answer, a close) means the user is here for that one item. Open **one** question dialog for it (AskUserQuestion, or the client's question tool), with a preview for each option, recommended first; an answer typed in the panel is already the answer, so ask only when it does not settle the item. Record the answer at once and act on it. AFK stays on: no `afk off`, no "still away?", and no other dialog. The hook says the same for such a message. A message that starts `Close lane ` or `Mark lane ` carries the user's panel confirm (`[confirm?]` or the confirm popup): act on it at once (`engine.sh close --yes`, `dispose.sh --yes`) and open no dialog.
5. On `/herdr-graph-engineering:afk off`, or a message that starts `AFK off request v1` (the user pressed `[turn off]` on the graph panel's AFK card): `session.sh afk off`, show the digest if not shown, `decide.sh seen`, then ask what waited, as the orchestrate skill's "When an event arrives" says.

## `auto-ask`: Auto-ask

Auto-ask is **on by default**, for the session only: `bash "../../scripts/session.sh" setting auto-ask on|off|status --session <session>`. While AFK is off, each new NEEDS YOU item reaches the orchestrator as an event that names the item id, and the orchestrator puts it to the user at once: one dialog for the items that came together, up to 4 questions, 2-4 options with a preview each, recommended first. Off restores the earlier behaviour: an unasked question only waits under NEEDS YOU. With AFK on, nothing changes. The detail: `../../references/auto-ask.md`.

## `wait-guard`: Wait guard

The wait guard is **on by default**, for the session only: `bash "../../scripts/session.sh" setting wait-guard on|off|status --session <session>`. **Only the user's command changes it**: never turn it off because a command was stopped. While it is on, a hook denies each shell command of this chat that waits 5 s or more in the foreground (a `sleep`, a loop with a `sleep`, `gh run watch`, `--watch`, `tail -f`, `wait.sh`), and names the right way. The rules: `../../references/chat-rules.md`. `status.sh --text` and `resume.sh` print the proof line, for example `chat rules 1: in use, 0 waits stopped`. Off stops the hook only; the chat rules stay.

## `auto-merge`: Auto-merge

When you turn it on, also say what it allows, in these words: "I may merge this pull request after its gate and reviews pass. A draft pull request is marked ready first."

Auto-merge is **off by default**. A setting persists across sessions and compactions. **Only this command changes it.** Never turn it on from other words, from AFK, or because a lane is waiting to merge.

**No permission stop.** Auto-merge on is the user's standing approval for every merge that `merge.sh` passes; no merge needs a new yes in the chat. Right after turning it on, run `bash "../../scripts/merge-permission.sh" status`. On `AUTOMERGE PERMISSION MISSING` (Claude Code: auto mode's classifier may deny `merge.sh` when the chat holds no approval for that pull request), offer once to run `bash "../../scripts/merge-permission.sh" on`: it adds an allow rule for this plugin's `merge.sh` only, by its full path, to the orchestrator folder's `.claude/settings.local.json` (a backup first; never the global settings, a lane folder or a committed file). `start.sh` and `resume.sh` print the same line. The engine loop's own tick (`engine.sh loop`, `tick --act`) lands these lanes outside the chat too, so when the client stops a `merge.sh` call, never disguise or retry the command in another form: leave the lane to the loop's tick and show the user the `MISSING` line. Codex and OpenCode: `merge-permission.sh print`.


### What on means

Only `bash "../../scripts/merge.sh" check|run --lane L --repo R [--method squash|merge|rebase]` merges; never run `gh pr merge` yourself. It merges only when, all together: auto-merge is on for the lane; the pull request is the lane's recorded one; it is no review lane; no question is open; every node passed (or was skipped, never a gate or a review), with at least one gate; no extra done criterion written as a missing ask (`ask <n>: ...`) is unmet (other criteria, which may need the merge first, do not block it); each gate and each review of the code (one that needs the last implementer node; a plan review does not count here) passed on the pull request's head commit, or on an older one since which the lane's own diff is the same (only merges of the base, version lines and changelog files; base edits next to the lane's lines count as part of a merge that Git made cleanly, with no hand edit); each `plugins/<name>/` that the branch changes has a version above the one on the base, which it fetches from `origin` first; the checkout is clean and pushed; no changes requested or required review missing; no conflict; every CI check passed (exceptions: billing, below; `ignore-ci` on, or a gate policy that does not wait for CI; a hotfix lane does not wait for a check that still runs). It marks a draft ready first, because GitHub merges no draft, and merges only that commit. It pushes only to re-bump a version conflict (below). It never approves, force-pushes, uses `--admin` or `--auto`, or deletes a branch. For every lane but an `atomic` one, pick `--method` as the repository's history does (default `squash`).

**The user's word, every check kept.** When the user says to merge a lane, run `merge.sh run --lane L --repo R --words "<their words>"`. It turns auto-merge on for this lane only and makes every check. It also opens a DONE lane again whose definition ended at its open pull request (`merge=off`, `pr: draft`, `pr: ready`). Only on the user's own words, never under AFK.

**The user's explicit word.** When the user says to merge now while a check holds the lane (a stale or missing gate or review, CI, the queue, or auto-merge off), run `merge.sh run --lane L --repo R --bypass-checks --text "<their words>"` (several lanes: `merge.sh sweep --repo R --lane L1 --lane L2 --bypass-checks --text "<their words>"`, in queue order). Never on other words, AFK or this setting. It skips the gate, review, CI and queue checks, but still needs the recorded pull request, a clean pushed checkout and no conflict, still bumps the versions (`bump-at-merge.sh`, a push, never forced), marks a draft ready, records the merge with their words, and settles the lane at once. Never `--admin`, never a force-push, never a branch deleted. See `../../references/running.md`, "Merge on the user's word".

**`atomic` lanes.** A squash loses their commits, so for an `atomic` lane the default is `rebase`, and `merge.sh` never changes the method by itself. Before it marks anything ready it checks, for `rebase`, that the repository permits it, that the branch has no merge commit and that GitHub says it is rebaseable; and with no `--method`, that no `accept-broken` note names a commit of the branch. Its `NOT MERGEABLE` message names what fails and what each remaining method does on main: put that to the user as it stands. You pass `--method` for an `atomic` lane only after the user's answer. The watcher sends `merge-ready` only when `check` passes, so it never wakes you for a method problem: at lane done, run `merge.sh check` yourself and ask when it stops for this reason.

**Sweep, so a finished lane reaches MERGED by itself.** When a lane's last node passes, check its brief first (the `orchestrate` skill, "Check the brief before done"), and record each missing ask: the sweep merges at once. While auto-merge is on, run `bash "../../scripts/merge.sh" sweep --repo R` (each repository you run lanes in) after every event and every recorded node result. It runs the same checks, merges what passes and prints `MERGED <lane> <pr>` or `WAIT <lane> <reason>; next: <action>`. Do each `next:` action yourself when your permissions and, under AFK, its tiers allow it; else it waits for the user. A ready gate that never ran (`start gate N (gate.sh --detach)`): start it at once, as the `orchestrate` skill starts a gate node, ending with `gate.sh ... --detach`; under AFK this is tier 1 (`start-node`), so record it and do not wait for the user. A merged pull request: run `engine.sh tick`, which settles it whatever the node states are. A stale gate (`rerun gate N on <commit>`): start it again with `gate.sh` without asking; under AFK, first record it (`decide.sh add --tier 1 --class rerun-stale-gate`). A stale review: run the reviewer again on that commit. Only a review that needs the last implementer node can be stale; a plan review never is. `status.sh` and the panel show such a lane as "waiting to merge: <reason>".

**One merge queue per repository.** The sweep takes the lanes with a pull request and auto-merge on in queue order: priority first (`lane.sh set --lane L --key priority --value emergency|high|normal|low`, default `normal`), then first in, first out, by when the lane's implementer first passed or its pull request was first recorded. Set a priority only when the user asks for it, or for a fix they call urgent (`emergency`). Merge with the sweep: `merge.sh run` on one lane does not look at the queue, so use it only for the lane the sweep would merge. `status.sh` and the panel show each place as "queue 2/5".

- **The head is protected.** While a gate, a review or CI of the head runs (or is the next step) on a commit that includes the base, a ready lane behind it prints `WAIT <lane> held for queue head <head>`. Do not merge it, by hand or with `merge.sh run`: moving the base would cost the head another round. Finish the head's round first.
- **The head is skipped** while it waits on its implementer, a person or a fix (a failed node or check, a conflict, a head without the base), and after 45 minutes on one commit (`HERDR_GRAPH_QUEUE_HOLD`, in minutes). Its line says `head <lane> skipped: <why>`, and the next ready lane may merge.
- **An emergency lane** goes first and is never held.

**Versions are set only at merge time, and the sweep refuses a lane without one.** For a lane with no new version, or whose number another merge has reached or passed, `merge.sh check` prints `plugin <name> is at <v> on the branch, not above <v> on <base>`. `merge.sh run` (and so the sweep) runs that `bump-at-merge.sh` in the lane's checkout itself, pushes, waits until GitHub has the new head, then merges; it prints the refusal only when the bump or the push fails. Its commit and its clean merge of the base keep the gate and review passes. A conflict is a separate case, which `merge.sh run` handles: see the `concurrency` skill, "Version bumps happen once, at merge time".

**Billing.** A CI job that GitHub never started because of failed payments or the spending limit counts as skipped, not failed. Every annotation of its check run must say so. All the other conditions still hold, the local gate included. A check that ran and failed, a cancelled or pending check, and a job not started for another reason still block the merge. The `MERGE READY` and `MERGED` lines, the merge record and the lane note tell the real state of CI at the merge, for example `CI: 9 passed, 1 failed (test), ignored: ignore-ci is on`: include it in your report. They say "every CI check passed" only when there is at least one check and all passed; the two lines say nothing about CI then. Do not wait for CI on GitHub for them; if their result is needed, run them locally.

It applies whether the user is present or AFK. Every merge is recorded for the user like any AFK decision (`decide.sh digest`): show it in your next report. `NOT MERGEABLE` names what is missing: wait or fix it; never work around it. `MERGE FAILED`: tell the user, and try nothing else.

With AFK also on, no human node makes a lane wait: decide each at once, as the `herdr-graph-engineering:afk` skill's "Human nodes while AFK and auto-merge are on" says.

With auto-merge off, a merge always waits for the user, and the orchestrator does not merge even on their yes: they merge, or they turn auto-merge on.

## `auto-done`: Auto-done

Auto-done is **off by default**. A setting persists across sessions and compactions. **Only this command changes it.** Never turn it on from other words, from AFK or from another toggle.


### What on means

`engine.sh tick` then runs `dispose.sh` for a MERGED lane that is not paused, whose pull request is verified merged (a paused one holds until `engine.sh resume`; the orchestrate skill's closing reference, "After a merge"). It records each agent's kind and session id, closes its pane and records the disposal for the user (`decide.sh digest`). It never disposes of a working or blocked agent, or an adopted one, and never removes a worktree (that is auto-close).

With auto-done off, ask the user, and only on their yes run `bash "../../scripts/dispose.sh" --lane L --repo R --yes`.

## `auto-open-plans`: Auto-open plans

Auto-open-plans is **off by default**. Set it with `bash "../../scripts/session.sh" setting auto-open-plans on|off|status|clear [--repo DIR [--lane L]]`. The narrowest scope wins: lane, then repository, then session.

While it is on, `lane.sh plan` opens the plan's HTML in the browser as soon as the plan's NEEDS YOU item is recorded. It opens each revision once (the lane file keeps `plans_opened`), never again on later ticks.

While AFK is on, nothing opens: nobody is there to read it. The NEEDS YOU item still waits.

Off: only the NEEDS YOU item, with its `[open plan]` button.

The opener is `HERDR_GRAPH_OPEN_CMD` when it is set, else the system opener.

## `auto-open-files`: Auto-open files

Auto-open-files is **on by default**. Set it with `bash "../../scripts/session.sh" setting auto-open-files on|off|status|clear [--repo DIR [--lane L]]`. The narrowest scope wins: lane, then repository, then session. `HERDR_GRAPH_AUTO_OPEN_FILES=off` turns the default off.

- While it is on, `open-files.sh show` opens the files of a question right before the orchestrator asks it: at most 4. More are offered, and open on the user's yes.
- While it is off, every file is offered, never opened by itself.
- While AFK is on, nothing opens.
- It is on by default because a question about a file that the user never saw cannot be answered, and it opens nothing at any other time.

The format, the buttons, the programs and what never opens: `../../references/file-refs.md`.

## `auto-close`: Auto-close

Auto-close is **off by default**. A setting persists across sessions and compactions. **Only this command changes it.** Never turn it on from other words, from AFK or from another toggle.


### What on means

`engine.sh tick` then runs `engine.sh close` for a DONE lane that is not paused: it releases what the lane created and closes it, with the close checks of the orchestrate skill's closing reference, "Close". Never `--force`; the branch is kept; each close is recorded for the user (`decide.sh digest`). A refused close keeps the lane DONE and names the reason. `bash "../../scripts/restore.sh" --lane L --repo R` (the panel's `[restore]`) brings a closed lane back with its worktree and its agent.

With auto-close off, a lane closes only on the user's yes (`engine.sh close --yes`). No setting force-closes a lane: only the user's explicit word, through the `force-close-lane` skill (`engine.sh close --force --yes`).

An investigate lane never closes by itself, even with auto-close on: it goes to DONE and waits for the user to close it and dispose of its agent (`engine.sh close --yes`), so its report and agent stay at hand for questions. The same holds for any lane whose only done check is `report` and that has no pull request (a plan or a custom plan-only pattern).

## `auto-update`: Auto-update

Auto-update is **off by default**. A setting persists across sessions and compactions. **Only this command changes it.**


### What on means

`merge.sh` (after its merge) and `engine.sh tick` (a merge done elsewhere, settled once, also for a DONE lane) run `self-update.sh merged`, once per pull request. It does something only when the repository is the source of an installed marketplace. It sees only the pull requests of lanes. To update by hand, at any time: `bash "../../scripts/self-update.sh" run --repo <dir>` (safe to run twice).

- A local checkout is fast-forwarded only when it is on `main` and `git merge --ff-only` accepts the update (uncommitted changes the update does not touch stay). On `SKIP checkout`, tell the user why and give the `git` command that line names; never stash, commit, switch or reset there.
- Claude Code: `claude plugin marketplace update`, then `claude plugin update` for each plugin behind. Codex: `codex plugin marketplace upgrade` (a Git marketplace), then `codex plugin add` for each plugin behind. Herdr: `herdr plugin update ID --yes`, tried twice, and the graph panel toggled twice when its plugin changed. OpenCode (and any `./install-skills.sh` install): the installer runs again.
- Reload: after a change, `notify.sh` types `/reload-plugins` into each Claude Code orchestrator, once per update, only while it is idle with an empty input box; a busy one gets it at a later pass. `/reload-plugins` starts no turn, so a wake follows it: once the pane shows `Reloaded:` (or after 60 s, then saying the reload was not confirmed), one `graph: ... Resume:` prompt, once per update, only into an idle orchestrator with an empty input box. Codex and OpenCode chats are not reloaded: the `RESTART:` line says so.

### Old copies after an update

Herdr puts each update in a new `<n>-0` folder and can keep the old folders. Lane agents briefed before the update still call scripts by the old path. The engine does not run old code for them:

- `engine.sh` and `report.sh` start as the newest copy (`newest_scripts`). For a copy in Herdr's `github-installations` folder, this also compares the same plugin in the other `<n>-0` folders. The highest version wins.
- A call by an old copy's path runs again from the newest copy, with the same arguments. This includes a detached tick, the loop, and every script that runs `engine.sh tick` (`lane.sh`, `merge.sh`, `status.sh`, `notify.sh`).
- A tick that runs old code when the update lands (`copy_old`) runs no next round and starts no other repository. The rest goes to one detached tick, which runs from the newest copy.
- A copy outside Herdr's install folder (a worktree, a dev checkout, a test) runs as it is.

### The report

Show the user every `UPDATED`, `SKIP`, `FAILED` and `RELOAD` line. On `RELOAD:`, do not type `/reload-plugins` yourself: it comes in by itself when this chat is idle, and a `graph: ... Resume:` prompt follows it: run the after-a-compaction steps (`engine.sh loop --ensure`, `resume.sh`), then handle the open events. On `RESTART:` (Codex or OpenCode only), say that this chat keeps the old skills and hooks until it restarts (one exception, seen in Claude Code with a marketplace added from a local folder: its hook scripts run from that folder, so they change as soon as the folder does). Do not restart it yourself. On the watcher's `plugins/- self-updated` event (a merge seen by the sweep), run `bash "../../scripts/self-update.sh" report --session <session>`, which prints the kept report once. On `FAILED`, tell the user; try nothing else but `self-update.sh run`.

## `feedback`: Feedback loop

The feedback loop is **off by default**. The choice is stored in the session file (`session.sh`), so it persists across sessions and compactions.

### Toggle it

1. Find the session: `bash "../../scripts/session.sh" find --pane "$HERDR_PANE_ID"` prints its name (no output: use `graph`). Show the current state: `bash "../../scripts/feedback.sh" state --session <name>` prints `FEEDBACK on` or `FEEDBACK off`.
2. If the user already said on or off (the argument `$ARGUMENTS`, or their message), use that. Otherwise ask once. With a question tool (AskUserQuestion in Claude Code, the question tool in OpenCode) ask "Turn the feedback loop on for this session?" with two options, one sentence each: **Off** first ("nothing is collected", the default) and **On** ("lanes leave lessons before cleanup"). Put the detail in the On preview (in the question tool without a preview, after the question): before each lane is cleaned up, its live agents and the orchestrator write how the whole flow, and the repository's documentation, could have been better; general lessons can later become pull requests to this plugin and to that documentation. Without a question tool (Codex), ask the same question in plain text and wait for the answer. No answer counts as off.
3. Record it: `bash "../../scripts/session.sh" set --key feedback --value on --session <name>` (or `off`). With no session file yet this creates it; the orchestrator fills in its pane at its start.
4. Say in one line what is now on or off.

### What on means

The `orchestrate` skill holds the steps (its section "Feedback loop"). In short:

- **Before a lane is cleaned up**, `feedback.sh due` prints `FEEDBACK <lane>` and `dispose.sh` refuses auto-done until the orchestrator asked the lane's still-live agents how the whole flow (pattern, roles, briefs, gates, reviews, panel, scripts, orchestrator behaviour) could have been better, and wrote its own note: `feedback.sh add --from orchestrator --lane <lane> --text ...`.
- **Two targets, kept apart**: notes and lessons about the plugin's flow (the default), and notes and lessons about the repository's documentation the lane worked in (`--target repo --repo R`: its agent instructions, READMEs and docs: missing or wrong guidance, rules agents tripped over, context that was hard to find, too much or too little to read, commands that did not work as documented). Each improvement lane gets only its own target's lessons.
- **What helped is asked too**: which guidance helped or prevented a mistake. A note that someone read something and did not need it never becomes a deletion by itself.
- **Raw notes stay outside every repository**, in the user's state folder (`feedback.sh path`). They may hold task details; they never leave that folder.
- **Lessons** are general rules the orchestrator writes from the notes. `feedback.sh lesson` stores one only when the sanitiser finds no task detail in it: never a detail of a task (repository or service names, paths, branches, pull request or ticket numbers, links, commit ids, code, people, emails, secrets, the user's own words).
- **Improvement lanes**: from time to time, or when the user asks, the orchestrator offers a lane whose brief is the open lessons of one target only. In the plugin's own repository it edits only the plugin's instructions, skills, roles, patterns and scripts. In a repository the lanes worked in it edits only that repository's documentation (`AGENTS.md`, `CLAUDE.md`, READMEs, docs), following that repository's own rules for pull requests. A repository lesson is held to a harder bar: it must help other tasks there, so it never names the task, ticket, pull request, branch, service-specific bug or data that produced it, and holds no identifiers or code.
- **Keeping what is there**: improvement lanes add and extend. They run the `improve` pattern, whose second agent checks that existing expertise is preserved, and the orchestrator runs its own copy of the preservation check (`guard.sh`), which reports every instruction sentence removed, changed or moved; only the user's yes, per finding, allows one.
- **Lessons keep their support**: each names the notes and lanes behind it, and counts as used only after its pull request merged.

Turning it off stops collecting; notes and lessons already written stay in the state folder (`feedback.sh show`).

## `preferred-agents`: Preferred agents

Which agent kinds run which scenario. The argument is `$ARGUMENTS`: the directives, `status` or `clear`, and a scope (`session`, `repo` or a repository path, `lane <name>`). Without a scope it is the session. Run `bash "../../scripts/session.sh" setting preferred-agents "<directives>" [--repo <dir> [--lane <lane>]] --session <session>` (status: `... setting preferred-agents status`; `clear` clears that scope, so the next wider one applies; with no scope set, every installed kind). It prints the setting in its canonical form: say that line. A refused line (`PREFERRED-AGENTS NOT SET: ...`) says what to write instead: show it and ask again.

The directives read as a sentence. Case and extra spaces do not matter.

| The user types | Stored as | Meaning |
| --- | --- | --- |
| `claude only` (or `claude`) | `claude only` | every role claude |
| `claude, codex` | `claude, codex only` | every role claude or codex, in that order of preference |
| `claude except review` | `claude only; review: any other` | every role claude; a review any other installed kind |
| `claude; review: codex`, `claude, review=codex`, `claude, review only codex` | `claude only; review: codex` | every role claude; a review only codex |
| `claude; second opinion: any other` | `claude only; second-opinion: any other` | every role claude; an AFK second opinion another kind |
| `claude; hotfix lanes: codex` | `claude only; hotfix lanes: codex` | the agents of a hotfix lane codex, the rest claude |
| `any` (or `all`), `clear` | `any` / nothing | every installed kind (today's default) |

- **Grammar.** Directives are separated by `;` (a `,` also starts one when the next part names a scenario). A directive is `[scenario:] kinds [except scenario ...]` or `scenario only kinds`; `=` works as `:`. Kinds are a list (`claude, codex`, optional `only`), `any`, or `any other` (an installed kind outside the default list). Names: `claude`, `codex`, `opencode`, `agy` (Antigravity CLI, lane agents only; `any` and `any other` do not mean it, and a review takes it only when it is the only kind allowed), or another kind Herdr supports.
- **Scenarios.** A role group: `impl` (implementer, fast-, hotfix-, atomic-implementer), `review` (reviewer, pr-reviewer), `plan`, `investigate`, `monitor`; `second-opinion` (the AFK second opinion, `kind.sh --scenario second-opinion`); a role's exact name (`pr-reviewer`, `browser-checker`); `<lane type> lanes` (`hotfix lanes`).
- **Which entry wins.** For one pick: the role's exact name, then its group, then the lane's type, then the default list. A second opinion: its own entry, the lane's type, then the default list. A scenario with no entry and no default list: every installed kind.
- **Never a kind outside it.** `kind.sh` offers and picks only allowed kinds; `--kind`, `--remember` and a pattern's pinned kind outside it are refused (`NOT PREFERRED`); pass the lane's `--repo R --lane L` to every call (list, remember, pick), else another scope decides; a standing kind outside it is `STANDING-UNAVAILABLE`. A listed kind that is not installed is ignored with a `WARNING`; none installed is `NO KIND`. `agy` with no known login is left out with a `WARNING` (`NOT SIGNED IN` when it is the only one): it would open the browser, so ask the user to sign in, never start it yourself (`../../docs/agy.md`).
- **A review choice of the implementer's kind** (`--kind`, or a pattern's pinned kind) is refused (`SAME KIND`) while another allowed kind is installed; only the user's own pick of the `same-kind` candidate passes, with `--same-kind-ok` (the engine never passes it).
- **No other kind left.** When the allowed kinds of a review hold only the implementer's kind, `kind.sh` prints `DIVERSITY-OFF`: a fresh agent of that kind runs it, never the implementer's own agent, and the record says kind diversity was off (the engine notes it in the lane; a definition review with kind `other` then still counts). An AFK second opinion needs no other kind: a fresh agent of any allowed kind gives it, and `kind.sh` prints no `DIVERSITY-OFF` for it.

## `gate-policy`: Gate policy

What must pass locally before a lane's agent pushes and reports done, and what must hold on GitHub before the lane is landable. Run the `gate-policy` skill (OpenCode names it `gate-policy`); it holds the steps. `status` prints one row per lane type and per lane with its own policy, each with the scope its value comes from; the SETTINGS block shows the same rows.

## `ignore-ci`: Ignore CI

The argument is `$ARGUMENTS`: `on`, `off` or `status`, and a scope: `repo` (or a repository path), `session`, or `lane <name>`. Without a scope, ask "For what?" with "One lane" first, then "This repository", "This whole session". Then run `bash "../../scripts/session.sh" setting ignore-ci <on|off|status> [--repo <dir> [--lane <lane>]]` and say in one line what is on.

It changes only this plugin's merge check (`src/ci.sh`). A check that GitHub itself requires (branch protection or a ruleset) still applies: GitHub refuses the merge, and the lane asks you. A job GitHub never started over billing counts as skipped without this setting.
