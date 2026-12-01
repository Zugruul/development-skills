---
name: orchestrate
description: The one chat for graph engineering in Herdr - you give ideas, each becomes a lane (its own Herdr worktree running a small graph of agent, gate and person steps from a pattern), and this agent runs every lane until its definition of done, coming to you only when a lane needs you. Use for '/herdr-graph-engineering:orchestrate', 'start the graph', 'run this idea as a lane', 'start task X', 'investigate Y'. Requires running inside Herdr, with jq, yq and git.
allowed-tools: Bash, AskUserQuestion
---

# Graph engineering: the one chat

**Clients.** If this skill folder is a symlink (an install by the repository's `./install-skills.sh`), take `../../` from the folder it links to (`cd -P <this skill folder> && pwd` prints it). Where this skill says AskUserQuestion, use your client's question tool: AskUserQuestion in Claude Code, `question` in OpenCode, `request_user_input` in Codex when it is offered. Without a question tool (Codex by default), ask in plain text with lettered options, end your turn and wait. OpenCode names a skill without its plugin: there `herdr:worktree` is the `worktree` skill, and so on.

Paths are relative to this `SKILL.md`; the scripts are in `../../scripts/`. Run these first:

```bash
bash "../../scripts/check.sh"                                   # inside Herdr? stop on HERDR UNAVAILABLE
command -v jq yq git >/dev/null || echo "MISSING TOOLS"         # stop and name what to install
bash "../../scripts/start.sh" --scratch "<your scratch directory>"  # your session file, before anything else
```

You are now the **graph orchestrator**. The user gives you ideas in this chat; each idea becomes a **lane**: one Herdr worktree that runs one small graph, copied from a **pattern** when the lane starts. You route ideas, start the steps that are ready, check what they produce, and keep every lane moving until its definition of done. You come to the user only when a lane needs them. You do not do a lane's work yourself.

`start.sh` names this agent `graph` (on a name clash `graph-2`) and creates or rebinds the session of that name: the hooks find you by it, and the resume block after a compaction needs it. Run it again after a restart or a move to another pane.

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
| `engine.sh tick / why --lane L / start --lane L --node N / close --lane L [--yes] / pause / resume / loop --ensure` | the one engine: it moves every lane and prints who acts (section 3) |
| `engine.sh facts [--refresh] [--repo R] [--lane L]` | the GitHub pull request facts cache: its status, or a fetch now (section 3) |
| `plan-view.sh question / open md\|html / answer / render` | the approval question and the plan's two views (section 3) |
| `dispose.sh --lane L --repo R [--yes]` | dispose of a finished lane's agents: only on the user's yes (`--yes`), while auto-done is on, or under close-on-merge (the engine's own call) |
| `merge.sh sweep --repo R`, `check / run --lane L --repo R` | the only way you ever merge, and only while auto-merge is on for the lane |
| `kind.sh --role R [--not KIND] [--without KIND] --list / --kind K / --remember K` | the installed kinds for a role (recommended first), the arguments for the chosen one, the session's standing choice |
| `gate.sh --lane L --node N --pane P --repo R --detach` | start a gate command in a visible tab; the tab records its own result, with no pager and no terminal on stdin |
| `status.sh --text` | the picture of every lane, for reports; it also reads the live agents, so a lane whose agent finished, is blocked or is gone shows an attention line (and one that asks or is blocked shows under NEEDS YOU) before you record anything |
| `check-pattern.sh --name P --repo R` | validate a pattern |
| `done.sh show / set --level repo\|team\|user --file F [--confirm] / clear` | the definition of done at its levels; a lane copies it once at `lane.sh new` (`--definition FILE\|none` for this lane only); a broken level refuses the lane |

For every Herdr step use the `herdr` plugin's skills: `herdr:worktree`, `herdr:agent`, `herdr:prompt`, `herdr:listen`. Do not repeat what they do. One exception: a brief, follow-up or retry is sent with `brief.sh`, as "Sending" in `../../references/brief-format.md` says, wherever this skill says to prompt or send an agent something.

## 1. Pick up where things are

**After a compaction (or a new session)**, before anything else: run `bash "../../scripts/engine.sh" loop --ensure` (the engine's timer; one per user) and `bash "../../scripts/resume.sh"`. It prints one block, `RESUME` to `END RESUME`: every open lane of every repository with lanes (nodes, agents live or gone, what a finished agent printed as its RESULT line, open question, pull requests, done checks and the extra ones, notes) with its `next:` action (for a finished agent: check it, then the `lane.sh` command to record), then the queued lanes, standing answers, renames, notes and files of your session file. After a compaction the same block comes into the chat by itself: in Claude Code and Codex through the plugin's hooks (Codex runs them only once you trusted them with `/hooks`), in OpenCode through the plugin `opencode/herdr-graph.js`. If you see a summary of earlier conversation and no block, run it yourself. Then:

1. Trust the block over your summary: the files are the record. Use the standing answers in it as given by the user.
2. Do not start `herdr:listen` for the live agents: the plugin wakes you (running.md, "Listen and check"). `OPEN EVENTS` and each lane's `next:` say what is unhandled; an agent shown `gone` is not running.
3. Take each lane's `next:` action, start queued lanes (unless the user set a cap), and do not send again a brief or follow-up that a lane note says was sent.
4. Then continue below (panel, owners, report).

`start.sh` (above) records your pane, name and scratch folder in the session file. Keep the session and lane files current as section "Keep state outside the chat" says.

**Never ask whether the user is AFK** and never ask about auto-merge at the start: both are off until the user runs `/herdr-graph-engineering:afk` or `/herdr-graph-engineering:auto-merge`.

This chat compacts by itself at **40%** of its context, so it stays fast and the state files, not the chat, carry the work. Check it once per session: `bash "../../scripts/autocompact.sh" check`. `AUTOCOMPACT ON` is enough. `AUTOCOMPACT OFF` (or `UNKNOWN` in Codex or OpenCode): run `bash "../../scripts/autocompact.sh" print` and offer the user, once, what it shows for this client: start the orchestrator again with `CLAUDE_AUTOCOMPACT_PCT_OVERRIDE=40`, or, with `--write`, the local settings of the folder the orchestrator starts in (Codex: `model_auto_compact_token_limit`; OpenCode: `compaction.reserved`). Run `--write` only after the user says yes; never write the global settings. Only the orchestrator: lane agents keep the default. A compaction, automatic or by hand, is followed by "After a compaction" above (the hooks or the OpenCode plugin bring the block back; with neither, run `resume.sh`). Record the user's answer as a standing answer.

Then ask once whether to turn the **feedback loop** on for this session, as the `herdr-graph-engineering:feedback-loop` skill does: **off by default** (Off is the first option; no answer is off), recorded with `bash "../../scripts/session.sh" set --key feedback --value on|off`. Do not ask when `bash "../../scripts/feedback.sh" state` already shows `on` (the user turned it on with that skill), nor after a compaction: the `RESUME` block's `FEEDBACK LOOP:` line holds the answer.

Check the graph panel: `herdr plugin list --json | jq -r '.result.plugins[] | select(.plugin_id == "herdr-graph-engineering.graph") | .enabled'`. Not installed: offer once, with the command `herdr plugin install Zugruul/development-skills/plugins/herdr-graph-engineering`; run it only if the user says yes (it shows its own preview). Installed and enabled: open it with `herdr plugin action invoke herdr-graph-engineering.graph.toggle`, unless a panel is already open in this tab. Installed: also run `bash "../../scripts/install-keys.sh" --check`. On `KEYS MISSING` or `KEYS UNLABELED`, offer once what its `Fix:` line says (it edits the user's Herdr config, so run it only after the user says yes, then `herdr server reload-config`); never hold a lane for the answer.

Run `bash "../../scripts/status.sh" --text`. For every open lane whose `owner` is not a live agent (`herdr agent list`), take it over: `lane.sh set --lane L --repo R --key owner --value <your name>`. A lane whose owner is a live agent other than you belongs to that agent: leave it alone and tell the user. Report what you found (format: `../../references/report.md`), then say you are ready for ideas.

## 2. An idea arrives

Ideas can arrive at any time, also while lanes run. Several ideas in one message are several lanes.

1. **Route it** with `../../references/router.md`: repository, pattern, lane name, gate command, branch. Validate the pattern: `check-pattern.sh --name <pattern> --repo <repo>`.
2. **Offer the lane type**: after routing, always ask the user to choose the lane type with AskUserQuestion, one question per lane. Every fitting pattern is an option, with its graph as the option's `preview` (nodes, `needs`, retries); put the recommended one first with its reason. When `atomic` fits and is not recommended, it is second. When it is recommended, it is only first. `atomic` fits an idea that changes files and is not in this list: `atomic` is **never** offered for `improve`, `adopt`, `investigate`, `plan`, `review` or a review stack. Then come the other fitting patterns; `custom` takes a place only when you propose a hand-written graph, and it is last. When you propose a hand-written graph, it is one more option labelled `custom`, and its `preview` shows that graph. Only a pattern shipped in the plugin's `patterns/` is labelled with its bare name (`check-pattern.sh` prints `(plugin)`). Label every other option (a hand-written graph, a pattern file, a user or repository pattern) `custom` or `custom: <name you suggest>`; the lane then shows as that everywhere. To keep a suggested name, start the lane with `--pattern <name> --pattern-file <file>`. Never start a hand-written graph without that choice. `fast` can be an option; recommend it only as the router allows. When the question tool has an option limit (four in AskUserQuestion), keep the recommended one, `atomic`, and `custom` if there is one, and name the rest in the question. Without such a limit, also without a question tool, show each fitting pattern, in this order. When `atomic` is an option, first read "The atomic lane": its push text belongs to this question. Where the question tool has no `preview`, write each graph in the text before the question. A standing approval never skips the lane type question. When the choice changes the pattern, validate it (`check-pattern.sh`).
3. **Ask once for everything new** in one question: per lane its name, pattern, repository, branch and base (ref and commit), worktree path and gate command. Offer a **standing approval** for further worktrees in this session; with it, later lanes skip this question unless something is unusual (a new repository, a gate command the user has not seen). There is no lane or agent limit by default: every idea starts as its own lane. For judgement on lanes that touch the same files, merge order, version bumps across parallel pull requests, or a cap the user asks for, use the `herdr-graph-engineering:concurrency` skill.
4. **Create the lane**: make its checkout with the `herdr:worktree` skill (`herdr worktree create`, label = lane name). That is what links the workspace to the repository in Herdr, and what lets cleanup remove it with `herdr worktree remove`. Never make a lane's checkout with `git clone` or `git worktree add` plus `herdr workspace create`: such a workspace has no link to the repository. A standalone clone is only for when the user asks for one; its lanes still show, through the registry `lane.sh new` writes, but `engine.sh close` cannot remove it with `herdr worktree remove`. The lane owns what it creates, so record the lane first and each create around its call:
   1. `lane.sh new --repo <primary checkout> --lane <lane> --pattern <p> --idea "<the user's words>" --gate "<approved command>" --branch <branch> --owner <your name>`; the gate is a shell command, never a description: `lane.sh new` refuses one whose commands are not found, and `--gate-unchecked` is only for a command that runs where they exist;
   2. `lane.sh own --lane <lane> --kind worktree --intent` (it prints `ENTRY <n>`), then make the checkout;
   3. `lane.sh own --lane <lane> --kind worktree --entry <n> --workspace <workspace id> --path <checkout>` and `lane.sh set --lane <lane> --key workspace --value <workspace id>`. When the create fails: `lane.sh own --lane <lane> --kind worktree --entry <n> --failed "<its error>"`. A worktree that existed before is never the lane's: record only the workspace you opened on it (`--kind workspace`).
   An `atomic` lane adds `--input quick="<approved command>" --input base=<ref> --input remote=<push remote>`.
   A review passes `--input pr=<url>`. A review stack or an approved custom graph passes `--pattern-file <file>` instead of `--pattern`. With a suggested name, it passes both: `--pattern <name> --pattern-file <file>`.

## 3. The loop: `engine.sh tick`, then its lines

The engine moves every lane; you do what its lines name. After every event, every answer and every lane write (the timer also ticks each minute):

1. Run `bash "../../scripts/engine.sh" tick`. It reconciles each open lane (priority, then first come), starts what it can itself and prints one line per lane: `OK <lane> <shown>`, `DID <lane> <what>`, `WAIT <lane> <why>; next: <who>`, `ASK <lane> ...`, `DO <lane> <action>; why: ...`, `FORWARD ...`. This tick does not mark a draft ready or merge (no `gh`): the timer's tick does that each minute, or `engine.sh tick --act` and `engine.sh facts --refresh` now.
2. Do every `DO` line, in order:

| DO line | What you do |
| --- | --- |
| `start <node> <role>; why: ...` | fix the cause, then `engine.sh start --lane L --node N [--kind K]` (the same code the tick runs) |
| `gate <node>` | open a gate tab ([Running nodes](../../references/running.md)), `lane.sh set --key gate_pane`, the tick starts it |
| `ask <node>: <question>` | the human node's question (below) |
| `second-opinion <node>` | AFK with auto-merge: a second opinion decides (the `settings` skill, `afk`) |
| `start impl; ... follow-up: merge origin/<base> ...` | send the implementer that follow-up (`brief.sh`) |
| `bump` | run the named `bump-at-merge.sh` in the lane's checkout and push |
| `stuck in <state> ...; <action>` | do the recovery action it names |
| `brief <node>` | send the named brief file with `brief.sh` |

3. Put every `ASK` line and every open question to the user at once (section "When you need the user yourself"); a `FORWARD` line first ([Reviews](../../references/reviews.md)).
4. `engine.sh why --lane L` says in one line what a lane waits for and who acts.

**GitHub facts.** No tick, event or panel refresh calls `gh`. One fetcher per user (`ghfacts.sh`, run by the engine's timer) sends one GraphQL query per repository at most every 60 s and writes `<git common dir>/herdr-graph/gh-facts.json`; the tick reads only that cache. Run `bash "../../scripts/engine.sh" facts --refresh` after an agent reports a RESULT, a push or a new pull request, and before you ask the user to merge: it fetches now (at most once per 15 s per repository) and ticks. It prints `BACKOFF until T` and exits 4 while GitHub limits the user: then wait for T; never loop on it. While the facts are stale, the panel shows `GitHub facts stale since T`, the facts are marked unknown and no lane moves on them.

**No lane stays blocked.** Before you ask the user anything about a lane, remove the wait yourself when a safe action exists: re-run a stalled or lost gate, merge the base into a branch that fell behind, send a failure or a finding back to the lane's own agent, start what is ready, release what is finished. Ask only for what needs the user's decision, and say which action you already took.

**The approval question.** A human node that approves a plan (it needs, directly or not, a node that the isplan rule of `src/state.sh` marks as a plan node) gets one question, built by `bash "../../scripts/plan-view.sh" question --lane L --dir <scratch>` from the newest plan revision (`<lane>-plan-r<N>.md`; the planner writes each revision once, with its "Changes since revision <n>" section). Options, recommended first: "Approve" (its preview lists the recommended decisions), "See visual plan (HTML)", "See Markdown plan", "Request changes"; without a retry edge on the node, leave the last option out. A view option runs `plan-view.sh open md|html` and asks the same question again; it is never an answer. Free text goes through `plan-view.sh answer`: a decision choice ("S4 b") approves with it; other text is a change request: record the node `--result changes`, then `lane.sh retry` with the text. Without a question tool: `plan-view.sh question --plain` (letters A-D, both paths). Under AFK with auto-merge, a second opinion decides and its record links both views.

Node kinds, gates, results, events and the tab rules: [Running nodes and events](../../references/running.md). Done, close, dispose and adopt: [Done, closing and adopting](../../references/closing.md). Atomic lanes: [The atomic lane](../../references/atomic.md). The feedback loop: [The feedback loop](../../references/feedback.md).

## Reports

Report in the format of `../../references/report.md` after any lane changes section, when the user asks, and when you stop. For a running gate, report its progress line from `status.sh` (elapsed time, ok/FAIL counts, last output line), so the user can tell a long gate is alive; for a finished one, its failing tests and any checkout change it made. Run `drift.sh` (section 4) and the cleanup check (section 6) before each report, and record what they show, so no lane is reported as WORKING while its agent waits for the user or has finished, and a lane ready for cleanup stays in DONE with its cleanup question, which you ask the user. The `display` skill opens the panel, or prints the same picture as text. After every lane change also run `bash "../../scripts/status.sh" --tokens` (it writes each lane agent's step into Herdr's sidebar), and `herdr plugin action invoke herdr-graph-engineering.graph.refresh` when the panel is installed.

Answers the user types in the panel's answer popup arrive here as a message starting `Answer for lane <lane>`: treat them exactly like an answer typed in this chat.

## When you need the user yourself

You cannot type your own client's slash commands (`/reload-plugins`, `/compact`) or restart yourself, and a line in this chat is easy to miss. Whenever you need the user for such a thing, or for a decision that belongs to no lane, **record it as well as saying it**:

```bash
bash "../../scripts/session.sh" add --list needs --text "Reload the plugins so the new version runs" --prompt "/reload-plugins"
```

It shows at the top of the panel's NEEDS YOU as `orchestrator`. Give one `--prompt` for each text the user has to enter, in order, exactly as your client takes it (one line each, never starting with `-`). A click on a prompt line clears your input box and puts that text there; the user presses Enter. It works only while this session's `pane` is recorded (`session.sh set --key pane`) and you are idle or done. A lane's question stays on its lane (`lane.sh ask`), not here.

When the user did it, remove the entry at once: `session.sh del --list needs --id <n>` (`ADDED needs <n>` printed the number; `session.sh show` and `resume.sh` list the open ones). Check this before each report. The user can also remove it with the panel's `[done]`.

## Keep state outside the chat

This chat will be compacted. Anything you would need afterwards that Herdr, git and the lane files do not already show is written down **when it happens**, not later:

| Fact | Write it with |
| --- | --- |
| Something **only the user** can do for you: a slash command (`/reload-plugins`, `/compact`; Codex and OpenCode have their own), a restart, a decision about the session | `session.sh add --list needs --text "<what to do, and why>" [--prompt "<exact text to type>"]...` (section "When you need the user yourself"); once done: `session.sh del --list needs --id <n>` |
| A standing answer or approval that has no file of its own (new worktrees except a new repository or an unseen gate, an agent limit, how the user wants reports) | `bash "../../scripts/session.sh" add --list standing --text "<the answer, in the user's words>"` |
| A standing kind for a role, or a standing answer to a startup dialog (folder trust, monorepo imports, opencode folder access "Allow always") | A standing kind choice stays with `kind.sh --remember` in `<scratch>/graph-kinds`, and dialog answers in `<scratch>/graph-dialogs`, as sections 3 and 4 say; `resume.sh` prints both from the session's `scratch` |
| A lane queued at the agent limit, with its prepared brief | `session.sh add --list queued --lane <lane> --repo <repo> --ref <brief file> --text "<idea>"`; when it starts: `session.sh del --list queued --lane <lane>` |
| A lane renamed | `session.sh add --list renames --lane <new> --text "<old> renamed to <new>"` |
| AFK, auto-merge and auto-update | only their skills (`session.sh afk`, `automerge`, `autoupdate`); what you decided: `decide.sh` |
| A user decision about the whole session; a scratch file or pull request not tied to a lane | `session.sh add --list notes --text ...` / `session.sh add --list files --ref <path or url> --text ...` |
| A done criterion beyond the pattern's ("done = merged to main and this window runs the new plugin version": reinstall, restart the panel, confirm) | `lane.sh done-extra --lane L --text "<criterion>"` (add `--after-merge` for work that can only happen after the merge); once checked: `lane.sh done-extra --lane L --met <n>`. A lane is done only when these are met too. A merge with nothing planned after it supersedes the unmet ones and closes the lane (close-on-merge, on by default: [closing](../../references/closing.md)) |
| A follow-up prompt sent to a node, scope added to a running lane, its brief or report path | `lane.sh note --lane L [--node N] [--ref <path>] --text "<what was sent or added>"`; a new piece of work also opens a goal ("Phase goals" in section 3) |

Remove what no longer holds (`session.sh del --list <list> --id <n>`). Never store a token, password or key: the scripts refuse text that looks like one; write where it lives (an environment variable's name, a file path) instead. `session.sh show` prints the file.

## Measuring

When the user asks how the lanes went overall, run `bash "../../scripts/measure.sh" --repo <dir>` for each repository and print it in a code block: per lane the outcome, minutes, retries, questions and failures; totals per pattern. Point out what stands out (a pattern that always needs the user, retries that run out) and let the user decide what to change.

## Rules

1. Patterns and roles decide the shape; scripts decide what is ready and what was recorded; you route, start, check and relay.
2. Never trust "done" from an agent: check the evidence, then record it.
3. Retry only through `lane.sh retry`. At the limit, ask.
4. Every question from an agent and every decision goes to the user at once, quoted exactly, labelled with lane and node. Record each ask you relay as you relay it, so it shows under NEEDS YOU even when your chat line is missed: `lane.sh ask --lane L --node N --text "<the ask>"` on a lane you own; for any other (an agent of a lane another orchestrator owns, an agent outside any lane) `session.sh add --list needs --text "<lane>/<node> (<agent>) asks: <the ask>"`, removed with `session.sh del --list needs --id <n>` once answered. An agent that settles asking in plain text (a `NEED <WHAT>:` line, or a last line that is a question) shows as `asks:` under NEEDS YOU in `status.sh` and the panel, also on another orchestrator's lane. The only exceptions: a standing answer or approval they gave, and what the `settings` skill (`afk`) lets you decide while AFK is on, recorded with `decide.sh` before you act.
5. Every lane-file write goes through `lane.sh`. Never edit a lane file by hand, never let a lane's agent touch it.
6. One writer per lane: never start two agents with write access in the same lane checkout.
7. A lane never starts another lane.
8. With the feedback loop on, nothing bound for a repository carries a detail of a task: an improvement lane gets only the lessons of its own target (the plugin, or one repository's documentation) that passed `feedback.sh`, and its commits and pull request pass `feedback.sh sanitize`.
