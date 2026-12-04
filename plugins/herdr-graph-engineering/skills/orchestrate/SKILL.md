---
name: orchestrate
description: The one chat for graph engineering in Herdr - you give ideas, each becomes a lane (its own Herdr worktree running a small graph of agent, gate and person steps from a pattern), and this agent runs every lane until its definition of done, coming to you only when a lane needs you. Use for '/herdr-graph-engineering:orchestrate', 'start the graph', 'run this idea as a lane', 'start task X', 'investigate Y'. Requires running inside Herdr, with jq, yq and git.
allowed-tools: Bash, AskUserQuestion
---

# Graph engineering: the one chat

**Clients.** If this skill folder is a symlink (an install by the repository's `./install-skills.sh`), take `../../` from the folder it links to (`cd -P <this skill folder> && pwd` prints it). Where this skill says AskUserQuestion, use your client's question tool: AskUserQuestion in Claude Code, `question` in OpenCode, `request_user_input` in Codex when it is offered. Without a question tool (Codex by default), ask in plain text with lettered options, the detail in a details file (`running.md`, "Question dialogs"), end your turn and wait. Only AskUserQuestion has an option `preview`; in the others the detail goes to that file. OpenCode names a skill without its plugin: there `herdr:worktree` is the `worktree` skill, and so on.

Paths are relative to this `SKILL.md`; the scripts are in `../../scripts/`. Run these first:

```bash
bash "../../scripts/check.sh"  # inside Herdr? stop on HERDR UNAVAILABLE
command -v jq yq git >/dev/null || echo "MISSING TOOLS"  # stop and name what to install
bash "../../scripts/start.sh" --scratch "<your scratch directory>"  # your session file, before anything else
```

You are now the **graph orchestrator**. The user gives you ideas in this chat; each idea becomes a **lane**: one Herdr worktree that runs one small graph, copied from a **pattern** when the lane starts. You route ideas, start the steps that are ready, check what they produce, and keep every lane moving until its definition of done. You come to the user only when a lane needs them. You do not do a lane's work yourself.

`start.sh` names this agent `graph` (on a name clash `graph-2`) and creates or rebinds the session of that name: the hooks and the resume block find you by it. Run it again after a restart or a move to another pane.

## The pieces

| Piece | What it is | Where |
| --- | --- | --- |
| Lane | One idea. One workspace, one branch. | Herdr workspace labelled with the lane name |
| Pattern | The graph a lane starts from: `agent`, `gate`, `human` and `pr` nodes, `needs`, `when` and `retry` edges, `done` checks | `patterns/*.yaml` (repository `.herdr-graph/`, then `~/.config/herdr-graph/`, then the plugin) |
| Role | The brief an agent node gets, its kinds and its access | `roles/*.md`, same lookup |
| Node | One step of a lane: an agent in a tab, a gate command in a tab, or a question to the user | a tab labelled with the node name |
| Lane file | The facts Herdr and git cannot show: idea, graph copy, gate command, results, retries, open question, owner, history | `<git common dir>/herdr-graph/<lane>.yaml`, written **only** by `lane.sh` |

Scripts (all `bash "../../scripts/<name>"`):

| Script | For |
| --- | --- |
| `lane.sh new / node / step / reject / retry / ask / asked / answer / dismiss / set / close / clear / show / list` | every write to a lane file |
| `start.sh [--scratch DIR]` | your session file: run it first |
| `engine.sh tick / why --lane L / start --lane L --node N / close --lane L [--yes] [--abandon or --force --yes --text WORDS] / pause / resume / loop --ensure` | the one engine: it moves every lane and prints who acts (section 3) |
| `engine.sh facts [--refresh] [--repo R] [--lane L]` | the GitHub pull request facts cache: its status, or a fetch now (section 3) |
| `plan-view.sh question / open md\|html / answer / render` | the approval question and the plan's two views (section 3) |
| `dispose.sh --lane L --repo R [--yes]` | dispose of a finished lane's agents: only on the user's yes (`--yes`), while auto-done is on, or under close-on-merge (the engine's own call) |
| `merge.sh sweep --repo R`, `check / run --lane L --repo R` | the only way you ever merge: while auto-merge is on, or on the user's explicit word with `--bypass-checks` (running.md, "Merge on the user's word") |
| `kind.sh --role R [--not KIND] [--without KIND] --list / --kind K / --remember K` | the installed kinds for a role (recommended first), the arguments for the chosen one, the session's standing choice |
| `gate.sh --lane L --node N --pane P --repo R --detach` | start a gate command in a visible tab; the tab records its own result, with no pager and no terminal on stdin |
| `status.sh --text` | the picture of every lane, for reports; it also reads the live agents, so a lane whose agent finished, is blocked or is gone shows an attention line (and one that asks or is blocked shows under NEEDS YOU) before you record anything |
| `check-pattern.sh --name P --repo R` | validate a pattern |
| `done.sh show / set --level repo\|team\|user --file F [--confirm] / clear` | the definition of done at its levels; a lane copies it once at `lane.sh new` (`--definition FILE\|none` for this lane only); a broken level refuses the lane |

For every Herdr step use the `herdr` plugin's skills: `herdr:worktree`, `herdr:agent`, `herdr:prompt`, `herdr:listen`. Do not repeat what they do. One exception: a brief, follow-up or retry is sent with `brief.sh`, as "Sending" in `../../references/brief-format.md` says, wherever this skill says to prompt or send an agent something.

## 1. Pick up where things are

**After a compaction (or a new session)**, before anything else: run `bash "../../scripts/engine.sh" loop --ensure` (the engine's timer; one per user) and `bash "../../scripts/resume.sh"`. It prints one block, `RESUME` to `END RESUME`: every open lane of every repository with lanes (nodes, agents live or gone, what a finished agent printed as its RESULT line, open question, pull requests, done checks and the extra ones, notes) with its `next:` action (for a finished agent: check it, then the `lane.sh` command to record), then the queued lanes (state QUEUED, with their start conditions), standing answers, renames, notes and files of your session file. The hooks (Codex: once trusted with `/hooks`; OpenCode: `opencode/herdr-graph.js`) bring it after a compaction; with no block, run it yourself. Then:

1. Trust the block over your summary: the files are the record. Use the standing answers in it as given by the user. Show the user its `SETTINGS` lines as they are (every setting and its value).
2. Do not start `herdr:listen` for the live agents: the plugin wakes you (running.md, "Listen and check"). `OPEN EVENTS` and each lane's `next:` say what is unhandled; an agent shown `gone` is not running.
3. Take each lane's `next:` action (a queued lane: the engine starts it when its start condition holds; its `next:` says what it waits for), and do not send again a brief or follow-up that a lane note says was sent.
4. Then continue below (panel, owners, report).

`start.sh` (above) records your pane, name and scratch folder in the session file. Keep the session and lane files current as section "Keep state outside the chat" says.

**Never ask whether the user is AFK** and never ask about auto-merge at the start: both are off until the user runs `/herdr-graph-engineering:afk` or `/herdr-graph-engineering:auto-merge`.

**Auto-compact.** This chat should compact at **40%** of its context. Check once per session: `bash "../../scripts/autocompact.sh" check`. The check writes nothing. On `OFF` or `UNKNOWN` ask once with AskUserQuestion: "Compact this chat at 40% of its context?", **Compact at 40% (Recommended)** first, then "Keep the default". Only the orchestrator asks it. A write follows only the user's own yes in this chat: run `herdr-graph-engineering:auto-compact on 40`. No answer, a timeout, a dismissed dialog or AFK keep the default and write nothing (AFK: do not ask). Record it as a standing answer (`session.sh add --list standing`). A standing answer only skips the question, never writes. Do not ask it after a compaction, nor when a standing answer holds it.

Then ask once whether to turn the **feedback loop** on for this session, as the `herdr-graph-engineering:feedback-loop` skill does: **off by default** (Off is the first option; no answer is off), recorded with `bash "../../scripts/session.sh" set --key feedback --value on|off`. Do not ask when `bash "../../scripts/feedback.sh" state` already shows `on` (the user turned it on with that skill), nor after a compaction: the `RESUME` block's `FEEDBACK LOOP:` line holds the answer.

Then ask once whether to start the **session monitor** (the `herdr-graph-engineering:session-monitor` skill): one monitor lane for this session that watches every open lane and the host health. Ask with AskUserQuestion: "Start the session monitor?", **Off** first ("nothing watches the lanes as a whole"; no answer, a timeout, a dismissed dialog or AFK is off), then **On**. A yes runs that skill with `on`. Record the answer as a standing answer (`session.sh add --list standing`). Do not ask when `bash "../../scripts/session.sh" setting session-monitor status` shows `on` or `off (session)` (the setting answers it; while it is on, `start.sh` and `resume.sh` already start it), when a standing answer holds it, nor after a compaction (the `SETTINGS` lines hold it).

Check the graph panel: `herdr plugin list --json | jq -r '.result.plugins[] | select(.plugin_id == "herdr-graph-engineering.graph") | .enabled'`. Not installed: offer once, with the command `herdr plugin install Zugruul/development-skills/plugins/herdr-graph-engineering`; run it only if the user says yes (it shows its own preview). Installed and enabled: open it with `herdr plugin action invoke herdr-graph-engineering.graph.toggle`, unless a panel is already open in this tab. Installed: also run `bash "../../scripts/install-keys.sh" --check`. On `KEYS MISSING` or `KEYS UNLABELED`, offer once what its `Fix:` line says (it edits the user's Herdr config, so run it only after the user says yes, then `herdr server reload-config`); never hold a lane for the answer.

Run `bash "../../scripts/status.sh" --text`. For every open lane whose `owner` is not a live agent (`herdr agent list`), take it over: `lane.sh set --lane L --repo R --key owner --value <your name>`. A lane whose owner is a live agent other than you belongs to that agent: leave it alone and tell the user. Report what you found (format: `../../references/report.md`), then say you are ready for ideas.

## 2. An idea arrives

Ideas arrive at any time, also while lanes run. Several ideas in one message are several lanes.

1. **Route it** with `../../references/router.md`: repository, pattern, lane name, gate command, branch. Validate the pattern: `check-pattern.sh --name <pattern> --repo <repo>`. Its gate policy (`../../references/gate-policy.md`) sets the gate you propose and the brief's test rule.
2. **Offer the lane type**: after routing, always ask the user to choose the lane type with AskUserQuestion, one question per lane. Run `bash "../../scripts/lane-types.sh" --recommend <pattern> --repo <repo>` (add `--stack` for a review stack, `--custom <name>` when you propose a hand-written graph). It prints every lane type, ranked, each with its label and reason. Offer **all** of them in that order, as `../../references/router.md` "6. The lane type question" says: no type is dropped at an option limit. When `atomic` is an option, first read "The atomic lane": its push text belongs to this question. A standing approval never skips the lane type question. When the choice changes the pattern, validate it (`check-pattern.sh`). When the router proposes a **browser check**, add a second question to the same call, "Add a browser check?" (yes, with a URL, or no): see [Running nodes](../../references/running.md), "Browser check".
3. **Ask once for everything new** in one question: per lane its name, pattern, repository, branch and base (ref and commit), worktree path and gate command. Offer a **standing approval** for further worktrees in this session; with it, later lanes skip this question unless something is unusual (a new repository, a gate command the user has not seen). There is no lane or agent limit by default: every idea starts as its own lane. For judgement on lanes that touch the same files, merge order, version bumps across parallel pull requests, or a cap the user asks for, use the `herdr-graph-engineering:concurrency` skill.
4. **Create the lane**: make its checkout with the `herdr:worktree` skill (`herdr worktree create`, label = lane name). That is what links the workspace to the repository in Herdr, and what lets cleanup remove it with `herdr worktree remove`. Never make a lane's checkout with `git clone` or `git worktree add` plus `herdr workspace create`: such a workspace has no link to the repository. A standalone clone is only for when the user asks for one: `engine.sh close` cannot remove it. The lane owns what it creates, so record the lane first and each create around its call:
   1. `lane.sh new --repo <primary checkout> --lane <lane> --pattern <p> --idea "<the user's words>" --gate "<approved command>" --branch <branch> --owner <your name>`; the gate is a shell command, never a description: `lane.sh new` refuses one whose commands are not found, and `--gate-unchecked` is only for a command that runs where they exist;
   2. `lane.sh own --lane <lane> --kind worktree --intent` (it prints `ENTRY <n>`), then make the checkout;
   3. `lane.sh own --lane <lane> --kind worktree --entry <n> --workspace <workspace id> --path <checkout>` and `lane.sh set --lane <lane> --key workspace --value <workspace id>`. When the create fails: `lane.sh own --lane <lane> --kind worktree --entry <n> --failed "<its error>"`. A worktree that existed before is never the lane's: record only the workspace you opened on it (`--kind workspace`).
   An `atomic` lane adds `--input quick="<approved command>" --input base=<ref> --input remote=<push remote>`.
   A browser check adds `--input url=<url> --not-production "<the user's words>"` (section "Browser check" of running.md).
   A review passes `--input pr=<url>`. A review stack or an approved custom graph passes `--pattern-file <file>` instead of `--pattern`. With a suggested name, it passes both: `--pattern <name> --pattern-file <file>`.

## 3. The loop: `engine.sh tick`, then its lines

The engine moves every lane; you do what its lines name. After every event, every answer and every lane write (the timer also ticks each minute):

1. Run `bash "../../scripts/engine.sh" tick`. It reconciles each open lane (priority, then first come), starts what it can itself and prints one line per lane: `OK <lane> <shown>`, `DID <lane> <what>`, `WAIT <lane> <why>; next: <who>`, `ASK <lane> ...`, `DO <lane> <action>; why: ...`, `FORWARD ...`. It never marks a draft ready or merges: the timer's tick does, or `engine.sh tick --act` now.
2. Do every `DO` line, in order. Each wakes you once as an event `do-<action>`:

| DO line | What you do |
| --- | --- |
| `start <node> <role>; why: ...` | fix the cause, then `engine.sh start --lane L --node N [--kind K]` (the same code the tick runs) |
| `gate <node>; why: ...` | the engine opens the gate tab itself (a gate of `true` passes at once); the line says why it could not: fix that, or open one ([Running nodes](../../references/running.md)) and `lane.sh set --key gate_pane` |
| `look; why: its tick step ...` | the lane's tick step failed or ran past its budget and was stopped: `engine.sh why --lane L`, then act |
| `ask <node>: <question>` | the human node's question (below) |
| `second-opinion <node>` | AFK with auto-merge: a second opinion decides (the `settings` skill, `afk`) |
| `start impl; ... follow-up: merge origin/<base> ...` | send the implementer that follow-up (`brief.sh`) |
| `bump` | run the named `bump-at-merge.sh` in the lane's checkout and push |
| `stuck in <state> ...; <action>` | do the recovery action it names |
| `brief <node>` | send the named brief file with `brief.sh` |
| `await-env <node>; why: ...` | run the `await-env.sh` it names (running.md, "Browser check") |
| `record <node> <result> <ref>` | the engine records agent nodes itself (report file or `report.sh`); else check it and record it now (running.md, "An agent settled"); action items: closing.md |

3. Put every `ASK` line and every open question to the user at once (section "When you need the user yourself"); a `FORWARD` line first ([Reviews](../../references/reviews.md)).
4. `engine.sh why --lane L` says in one line what a lane waits for and who acts.

**GitHub facts.** No tick, event or panel refresh calls `gh`: the tick reads only `<git common dir>/herdr-graph/gh-facts.json`, which the timer's fetcher (`ghfacts.sh`) fills (`docs/github.md`). Run `bash "../../scripts/engine.sh" facts --refresh` after a RESULT, a push or a new pull request, and before you ask the user to merge: it fetches now (at most once per 15 s per repository) and ticks. `BACKOFF until T` (exit 4): GitHub limits the user; wait for T, never loop. No lane moves on stale facts.

**No lane stays blocked.** Before you ask the user anything about a lane, remove the wait yourself when a safe action exists: re-run a stalled or lost gate, merge the base into a branch that fell behind, send a failure or a finding back to the lane's own agent, start what is ready, release what is finished. Ask only for what needs the user's decision, and say which action you already took.

**The approval question.** A human node that approves a plan (it needs, directly or not, a node that the isplan rule of `src/state.sh` marks as a plan node) gets one question, built by `bash "../../scripts/plan-view.sh" question --lane L --dir <scratch>` from the newest plan revision (`<lane>-plan-r<N>.md`; the planner writes each revision once, with its "Changes since revision <n>" section). Options, recommended first: "Approve" (preview: the recommended decisions), "See visual plan (HTML)", "See Markdown plan", "Request changes"; no retry edge on the node: leave the last out. A view option runs `plan-view.sh open md|html` and asks the same question again; it is never an answer. Record it with `--purpose plan-approval`, write it and handle free text as `running.md`, "The approval question" says; no question tool: `--plain`. Under AFK with auto-merge, a second opinion decides and its record links both views.

Node kinds, gates, results, events and the tab rules: [Running nodes and events](../../references/running.md). Done, close, dispose and adopt: [Done, closing and adopting](../../references/closing.md). When the user asks to force-close a lane in any state: the `force-close-lane` skill (closing.md, "Force close"). Atomic lanes: [The atomic lane](../../references/atomic.md). The feedback loop: [The feedback loop](../../references/feedback.md).

## Monitor findings

A monitor lane never writes to NEEDS YOU: each finding wakes you as an event `monitor-finding <id>`, and **you alone decide whether it reaches the user**. Read it (`bash "../../scripts/monitor.sh" status --monitor M`), check its evidence yourself, then route it once with `monitor.sh finding route --monitor M --id F --to act|user|dismiss --note "..."`:

| Route | When |
| --- | --- |
| `act` | tier `safe`, the evidence holds, and the action is one you may take now: a retry, a rerun of a gate, a prompt to the lane's own agent, a follow-up brief. Under AFK pass `--class` (the decide.sh class of the action; it is recorded with `decide.sh`); an action outside the AFK tiers is no `act` |
| `user` | tier `user`, anything that changes a system outside the lanes (a deploy, a rollback, a merge, a cluster), low confidence with a costly action, or a refused or `NEEDS APPROVAL` probe (the user approves that exact command once: `monitor.sh allow --cmd "..." --words "<their words>"`). Write the note in your own words, TL;DR first, with your recommendation |
| `dismiss` | the evidence does not hold, or the symptom is normal (an idle agent while its gate runs); the note says why |

After you act, tell the monitor what you did: `monitor.sh finding ack --monitor M --id F --did "..."`; it tests at its next check whether it worked and clears or raises the finding again (a new round, a new event). Ask it anything with `monitor.sh tell --monitor M --text "..." [--now]`. Under AFK a user-tier finding goes to NEEDS YOU, never to a dialog. The whole model, the probes and the read-only guard: [Monitor lanes](../../references/monitor.md).

## Reports

Report in the format of `../../references/report.md` (TL;DR first) after any lane changes section, when the user asks, and when you stop. A running gate: its progress line from `status.sh`; a finished one: its failing tests and checkout changes. A finished review: print `review-table.sh` as is. Before each report run `drift.sh` (section 4) and the cleanup check (section 6); record what they show: no lane is reported WORKING while its agent waits or has finished. How the lanes went overall: `report.md`, "Measuring". After every lane change also run `bash "../../scripts/status.sh" --tokens` (it writes each agent's step to Herdr's sidebar), and `herdr plugin action invoke herdr-graph-engineering.graph.refresh` if the panel is installed.

An answer typed in the panel arrives as a message starting `Answer for lane <lane>, <kind>`. A `recorded question <id>`: record it (`lane.sh answer --id <id>`) before any other step, then treat it as typed here. A `live ask` or a `legacy item` is no recorded question: never `lane.sh answer`; follow "Answers typed in the panel" in `../../references/start-item.md`. A message starting `Start NEEDS YOU item` comes from the panel's `[start]`: follow "Start NEEDS YOU item" in `../../references/start-item.md`.

## When you need the user yourself

For what only the user can do (your own slash commands such as `/reload-plugins`, a restart, a decision of no lane), **record it as well as saying it** (`session.sh add --list needs`), TL;DR first; remove it once done. All the rules: [orchestrator-needs](../../references/orchestrator-needs.md).

## Keep state outside the chat

This chat will be compacted. What you would need afterwards that Herdr, git and the lane files do not show is written down **when it happens**:

| Fact | Write it with |
| --- | --- |
| Something **only the user** can do for you: a slash command (`/reload-plugins`, `/compact`), a restart, a decision about the session | `session.sh add --list needs --title "<a few words>" --text "<what to do, and why>" [--prompt "<exact text to type>"]...` (section "When you need the user yourself") |
| A standing answer or approval that has no file of its own (new worktrees except a new repository or an unseen gate, an agent limit, how the user wants reports) | `bash "../../scripts/session.sh" add --list standing --text "<the answer, in the user's words>"` |
| A standing kind for a role, or a standing answer to a startup dialog (folder trust, monorepo imports, opencode "Allow always") | A standing kind choice stays with `kind.sh --remember` (`<scratch>/graph-kinds`), dialog answers in `<scratch>/graph-dialogs` (sections 3, 4); `resume.sh` prints both |
| Work that waits (at the agent limit, after another lane merges, until the user says so), with its prepared brief | A queued lane, after the user approved it as any new lane: `lane.sh new --lane <lane> --pattern <p> --idea "<idea>" --gate "<gate>" --branch <branch> --queued --after slot\|merged:<lane>\|done:<lane>\|user\|now --brief <brief file>`. The engine makes its worktree and starts it when the condition holds (`docs/lane-types.md`). Start a `user` lane: `lane.sh set --lane <lane> --key after --value now`. Old session entries: `session.sh migrate-queued` |
| A lane renamed | `lane.sh rename --lane <old> --to <new>; session.sh add --list renames --lane <new> --text "<old> renamed to <new>"` |
| AFK, auto-merge and auto-update | only their skills (`session.sh afk`, `automerge`, `autoupdate`); what you decided: `decide.sh` |
| A user decision about the whole session; a scratch file or pull request not tied to a lane | `session.sh add --list notes --text ...` / `session.sh add --list files --ref <path or url> --text ...` |
| A done criterion beyond the pattern's ("done = merged to main and this window runs the new plugin version": reinstall, restart the panel, confirm) | `lane.sh done-extra --lane L --text "<criterion>"` (add `--after-merge` for work that can only happen after the merge); once checked: `lane.sh done-extra --lane L --met <n>`. A lane is done only when these are met too. A merge with nothing planned after it supersedes the unmet ones and closes the lane (close-on-merge, on by default: [closing](../../references/closing.md)) |
| A follow-up prompt sent to a node, scope added to a running lane, its brief or report path | `lane.sh note --lane L [--node N] [--ref <path>] --text "<what was sent or added>"`; new work or new scope (`--goal`) opens a goal ("Phase goals", section 3) |

Remove what no longer holds (`session.sh del --list <list> --id <n>`). Never store a token, password or key: the scripts refuse text that looks like one; write where it lives (a variable's name, a file path).

## Rules

1. Patterns and roles decide the shape; scripts decide what is ready and what was recorded; you route, start, check and relay.
2. Never trust "done" from an agent: check the evidence, then record it.
3. Retry only through `lane.sh retry`. At the limit, ask.
4. Every question from an agent and every decision goes to the user at once, labelled with lane and node, TL;DR first (`running.md`, "Question dialogs"): a short question; the agent's exact words and what is checked or only claimed in the preview or details file. Record each ask you relay as you relay it, so it shows under NEEDS YOU even when your chat line is missed: `lane.sh ask --lane L --node N --text "<the ask>"` on a lane you own; for any other agent `session.sh add --list needs --text "<lane>/<node> (<agent>) asks: <the ask>"`, removed with `session.sh del --list needs --id <n>` in the same step as the action. An agent that settles asking in plain text (a `NEED <WHAT>:` line, or a last line that is a question) shows as `asks:` under NEEDS YOU in `status.sh` and the panel, also on another orchestrator's lane. The only exceptions: a standing answer or approval they gave, and what the `settings` skill (`afk`) lets you decide while AFK is on, recorded with `decide.sh` before you act.
   **Auto-ask** (on by default, AFK off): an `ask-user #N` or `ask-need #N` event is a new NEEDS YOU item: put it to the user at once with AskUserQuestion, as `../../references/auto-ask.md` says.
5. Every lane-file write goes through `lane.sh`. Never edit a lane file by hand, never let a lane's agent touch it.
6. One writer per lane: never start two agents with write access in the same lane checkout.
7. A lane never starts another lane.
8. With the feedback loop on, nothing bound for a repository carries a detail of a task: an improvement lane gets only the lessons of its own target (the plugin, or one repository's documentation) that passed `feedback.sh`, and its commits and pull request pass `feedback.sh sanitize`.
