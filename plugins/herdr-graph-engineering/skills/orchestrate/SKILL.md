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
| `notify.sh list --session S` | the open events: what changed, what was delivered, what is unhandled |
| `adopt.sh --agent A --idea T --access read\|write` | watch an agent that was started outside the graph, as a one-node lane |
| `decide.sh add / digest / seen` | what you decided without the user (AFK, auto-merge) |
| `dispose.sh --lane L --repo R [--yes]` | dispose of a finished lane's agents: only on the user's yes (`--yes`), or while auto-done is on |
| `merge.sh sweep --repo R`, `check / run --lane L --repo R` | the only way you ever merge, and only while auto-merge is on for the lane |
| `self-update.sh run / report` | update the installed plugins; with auto-update on, merges run it by themselves (the `settings` skill, `auto-update`) |
| `ready.sh --lane L --repo R` | which nodes can start now |
| `kind.sh --role R [--not KIND] [--without KIND] --list / --kind K / --remember K` | the installed kinds for a role (recommended first), the arguments for the chosen one, the session's standing choice |
| `gate.sh --lane L --node N --pane P --repo R --detach` | start a gate command in a visible tab; the tab records its own result, with no pager and no terminal on stdin |
| `gate.sh --wait --lane L --node N --repo R [--timeout S]` | block until that gate finishes and print its result (exit 5: still running, wait again; exit 4: its process is gone) |
| `gate.sh --collect --lane L --node N --repo R [--pane P]` | record a finished gate after the fact, from its heartbeat or else the tab's `EXIT` line |
| `autocompact.sh check` / `print [--write]` | is this chat set to compact at 40%; how to set it per client (writes only with `--write`, after the user says yes) |
| `status.sh --text` | the picture of every lane, for reports; it also reads the live agents, so a lane whose agent finished, is blocked or is gone shows an attention line (and one that asks or is blocked shows under NEEDS YOU) before you record anything |
| `drift.sh --repo R` | every place the lane files and the live agents disagree, one `DRIFT` line each with the `lane.sh` command that would fix it, or `NO DRIFT`; it never writes a lane file |
| `check-pattern.sh --name P --repo R` | validate a pattern |
| `make-review-stack.sh --pr URL --pr URL ... --out FILE` | the graph for reviewing related pull requests together |
| `review-owner.sh --pr URL` | which open lane (any repository with lanes) owns a reviewed pull request, and its live implementer |
| `done.sh show / set --level repo\|team\|user --file F [--confirm] / clear` | the definition of done at its levels; a lane copies it once at `lane.sh new` (`--definition FILE\|none` for this lane only); a broken level refuses the lane |
| `feedback.sh state / add / due / lesson / lessons / proposed / used / reopen / show / sanitize` | the feedback loop (section "Feedback loop"): raw notes outside every repository, and the sanitiser that refuses task details in anything bound for a repository |

For every Herdr step use the `herdr` plugin's skills: `herdr:worktree`, `herdr:agent`, `herdr:prompt`, `herdr:listen`. Do not repeat what they do. One exception: a brief, follow-up or retry is sent with `brief.sh`, as "Sending" in `../../references/brief-format.md` says, wherever this skill says to prompt or send an agent something.

## 1. Pick up where things are

**After a compaction (or a new session)**, before anything else: run `bash "../../scripts/engine.sh" loop --ensure` (the engine's timer; one per user) and `bash "../../scripts/resume.sh"`. It prints one block, `RESUME` to `END RESUME`: every open lane of every repository with lanes (nodes, agents live or gone, what a finished agent printed as its RESULT line, open question, pull requests, done checks and the extra ones, notes) with its `next:` action (for a finished agent: check it, then the `lane.sh` command to record), then the queued lanes, standing answers, renames, notes and files of your session file. After a compaction the same block comes into the chat by itself: in Claude Code and Codex through the plugin's hooks (Codex runs them only once you trusted them with `/hooks`), in OpenCode through the plugin `opencode/herdr-graph.js`. If you see a summary of earlier conversation and no block, run it yourself. Then:

1. Trust the block over your summary: the files are the record. Use the standing answers in it as given by the user.
2. Do not start `herdr:listen` for the live agents: the plugin wakes you (section 4). `OPEN EVENTS` and each lane's `next:` say what is unhandled; an agent shown `gone` is not running.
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
   1. `lane.sh new --repo <primary checkout> --lane <lane> --pattern <p> --idea "<the user's words>" --gate "<approved command>" --branch <branch> --owner <your name>`;
   2. `lane.sh own --lane <lane> --kind worktree --intent` (it prints `ENTRY <n>`), then make the checkout;
   3. `lane.sh own --lane <lane> --kind worktree --entry <n> --workspace <workspace id> --path <checkout>` and `lane.sh set --lane <lane> --key workspace --value <workspace id>`. When the create fails: `lane.sh own --lane <lane> --kind worktree --entry <n> --failed "<its error>"`. A worktree that existed before is never the lane's: record only the workspace you opened on it (`--kind workspace`).
   An `atomic` lane adds `--input quick="<approved command>" --input base=<ref> --input remote=<push remote>`.
   A review passes `--input pr=<url>`. A review stack or an approved custom graph passes `--pattern-file <file>` instead of `--pattern`. With a suggested name, it passes both: `--pattern <name> --pattern-file <file>`.

## 3. Run what is ready

**Phase goals.** Each piece of work on a node has one goal, which `lane.sh` keeps with its result and evidence (`.goals`; the panel shows the current one). A `--goal` is one sentence that says what is true when the work ends, in the user's words (for a retry, name what failed; never only the lane's idea). Record it with every call that opens one:

| Moment | Call (`lane.sh node --lane L --node N --status running ...`, plus `--repo R`) |
| --- | --- |
| Node start | `--goal "<goal>" --output <output_path>` |
| The brief file is written after that call | `--brief <brief path>` (it updates the open goal) |
| Retry follow-up (after `lane.sh retry`) | `--goal "<what to fix, naming what failed>" --output <new output_path>` |
| A review's finding forwarded to the owner lane | `--goal "<goal>" --why finding --from <summary path or URL> --output <new output_path>` |
| The user adds scope | `--goal "<goal>" --why user --output <new output_path>` |
| Run again after `done` | `--goal "<goal>" --output <new output_path>` |
| A nudge ("print your RESULT line") | no goal change |

Each goal has its own report: `output_path` = a file in your scratch directory named `<lane>-<node>-<UTC time, YYYYMMDDTHHMMSS>.md` (the brief file takes the same time), a new one for every call that opens a goal, also when the run id stays; give the agent the new path and the run id in that follow-up. A gate, a `pr` node, a human question and an adopted agent get a default goal from the scripts, so you pass none. `NO GOAL <node>: pass --goal` means an agent got a default: pass `--goal`.

For each lane, `ready.sh --lane L --repo R` prints `READY <node> <agent|gate|human> ...` lines, and `SKIP <node> (...)` for a node whose `when` does not hold: record that with `lane.sh node --lane L --node N --status skipped` and run `ready.sh` again. For each ready node:

- **agent node**
  1. **Ask which kind runs it.** `kind.sh --role <role> --repo <repo> --session <scratch>/graph-kinds --list`; for a reviewing role add `--not <the implementer's kind>`. It prints the kinds actually installed (herdr's supported kinds whose executable is on PATH), one `CANDIDATE <kind> [recommended|same-kind]: <why>` line each, the recommended one first.
     - A `STANDING <kind>` line: the user already chose that kind for this role in this session; use it without asking.
     - Otherwise ask the user with AskUserQuestion: every candidate as an option, the recommended one first with its reason, plus an option "use it for every `<role>` from now on" (a **standing choice**). Never pick silently, and never offer fewer kinds than the list holds. `STANDING-UNAVAILABLE` means the standing kind is gone or is the implementer's kind: say so and ask.
     - On a standing choice: `kind.sh --role <role> --session <scratch>/graph-kinds --remember <kind>`. "For reviews" covers both `reviewer` and `pr-reviewer`: remember it for each.
     - Then `kind.sh --role <role> --repo <repo> --kind <kind>` (with the same `--not`) for the `ARGS` line. On `SAME-KIND`, note in the lane that the review is same-model. On `GUARD brief` (every `read` role), note the checkout's `git rev-parse HEAD` and `git status --porcelain` before starting: no kind runs in a CLI read-only mode, because those modes stop the role writing its report outside the checkout or running tests; the role's read-only rules and your check in section 4 are the guard.
  2. Open a tab in the lane's workspace labelled with the node name, recorded around the call (`lane.sh own --lane L --kind tab --intent` first, then `lane.sh own --lane L --kind tab --entry <n> --id <its tab id> --workspace <id>`): `herdr tab create --workspace <id> --cwd <worktree> --label <node> --no-focus`. From its output take the root pane id (`.result.root_pane.pane_id`): the agent starts there. Then read the tab id, which differs from the pane id: `herdr pane get <its root pane id>` at `.result.pane.tab_id`. The tab id is what step 5 records and how the tab is closed later.
  3. Start the agent with the `herdr:agent` skill: name `<kind>-<lane>-<node>` cut to 32 characters, the kind chosen in step 1, and the `ARGS` line after `--`. Expect a startup dialog (section 4).
  4. Record it first, so it has a run id: `lane.sh node --lane L --node N --status running --agent <agent name> --tab <its tab id> --goal "<goal>" --output <output_path> --repo R` (see "Phase goals" above). It prints `RUN <id>`.
  5. Brief it once, in the shape of `../../references/brief-format.md` (a recommended template, not a strict schema), written to a file and sent as its raw text ("Sending" there): the role file's body with `{node}` and `{output_path}` filled (the `output_path` of this goal (above), and `{run}` = that run id, in every follow-up of the same run too), then a `## Brief` section: the checkout, the branch and its base commit, and where the relevant code lives; the goal: first the sentence passed as `--goal`, then what the node's `brief` in the lane file adds; the numbered asks; the user's constraints (and to stop and ask if a premise turns out false); the exact gate command; practical notes. Add the references from the nodes it needs as inputs (paths and commit ids, never pasted transcripts). The role-specific parts below come after `## Brief`.
     - `pr-reviewer`: also paste `../../references/review-brief.md` (the template filled in, the three steps, the proof standard, the shared-checkout rules, the draft and comment formats), and the repository's rule files by path.
     - `reviewer` (a second opinion): also give the base ref, so it reviews exactly the lane's change.
     - `planner`: also paste two shipped patterns as examples.
     - `implementer` and `fast-implementer`, in a lane with a `pr` node or the `draft-pr` check: paste the `## Pull request` section of `../../references/brief-format.md`, with the lane branch and base branch filled (an improvement lane: not yet, "Feedback loop").
- **gate node**: a tab labelled with the node name (a gate that runs again after a retry reuses its tab while it is open, else gets a new one); its tab id is read the same way (`herdr pane get <its root pane id>`, `.result.pane.tab_id`). Record it with `lane.sh node --lane L --node N --status running --tab <its tab id> --repo R`, then start it with `gate.sh --lane L --node N --pane <its pane> --repo R --detach`. The tab runs the command through `gate.sh --exec`, which keeps a heartbeat (`<git common dir>/herdr-graph/gates/<lane>/<node>.json`) and the log of each run (`<node>.<run>.log` beside it; the heartbeat's `.log` names the current one, and the newest 20 of a node are kept) and records `pass` or `fail` with `lane.sh` itself when the command ends, so nothing is lost if you are interrupted or your call ends. To block on it, run `gate.sh --wait --lane L --node N --repo R --timeout 600` (portable bash; never `wait -n` or a guessed `herdr pane` command): `GATE TIMEOUT` (exit 5) means still running, so call `--wait` again; `GATE LOST` (exit 4) means its process is gone without an `EXIT` line (read the tab, then `--collect` or record `--status waiting` to run it again). The command runs with `PAGER=cat`, `GIT_PAGER=cat` and stdin from `/dev/null`, so a pager or a prompt cannot hold it. Its result lines:
  - `GATE PASS|FAIL <node> EXIT=<n> (<elapsed>, <n> ok, <n> FAIL, log: <path>)`;
  - `GATE FAILED TESTS <node>: ...`: the lines starting `FAIL` or `not ok`; give them to the implementer on a retry. A repository whose base already fails (known failures on main): compare these names with the same gate's failures on the base before calling the change red, and say which failures are new;
  - `GATE CHECKOUT CHANGED <node>: ... | restore: git -C <dir> checkout -- <paths>`: the gate itself changed the checkout (a file mode, a generated file). Restore it with the printed command before the lane's checks or cleanup, and say so in the report; `cleanup.sh` names these changes when a dirty checkout blocks it.
- **pr node** (`pr: draft`, used by `fast` to have the pull request open before the gate): the lane's implementer has pushed the lane branch and opened the draft, or pushed to the pull request that is already open, as its brief's `## Pull request` section says. Its result is `pass <commit> <pull request url>`. You check and record it, write nothing: `gh pr view <url> --json url,state,isDraft,headRefName,headRefOid,baseRefName` must show it open, a draft (or marked ready by the user), from the lane branch into the lane's base, at the head of `git -C <worktree> rev-parse HEAD`. Then `lane.sh node --lane L --node N --status done --result pass --ref <pull request url>` (refused without a URL) and `lane.sh set --lane L --key pr --value <pull request url>`. No URL, or a check that fails: send the implementer a follow-up with what failed. A retry to the implementer runs this node again: it pushes again, the same pull request updates, and you check it again. A pr node runs in no tab of its own, so it has no tab to close.
- **pr node of an `atomic` lane** (`open` and `publish`): the exception to the node above. **You** do these steps, and its briefs have no `## Pull request` section.
  1. **Empty commit, only at a start node.** Only for a `pr` node with **no agent node before it** in its `needs` chain: when the branch has no commit beyond the base, make one with `git commit --allow-empty`, its message by the repository's rules. Never make a second one.
  2. For each other `pr` node, a branch with no commit beyond the base is a **failure**: make no empty commit, so an implementer that made nothing stays visible.
  3. Push the lane branch (an `atomic` lane: to its push remote, `.inputs.remote`, as `git push <remote> HEAD:refs/heads/<lane branch>`).
  4. If it has no open pull request, open a **draft** one whose body is the lane report so far (idea, what changed, "checks still running"); otherwise the node pushes to the pull request that is already open, and you update its body. For `atomic`, the merge line (section "The atomic lane") is at the top of the body.
  5. Before you record `pass`, `git ls-remote "$(git remote get-url --push <remote>)" refs/heads/<lane branch>` must give the local head. The push URL matters: the remote name alone reads the fetch URL.
  6. **A failure is a question.** A failed commit, push or `gh pr create`, also one a hook rejects: `lane.sh ask --lane L --node N --kind human --text "<what failed, exactly>"`. Never use `--no-verify`. Never open a pull request that is not a draft. After the user's answer the node is `waiting` again.

  Record `lane.sh node --lane L --node N --status done --result pass --ref <pull request url>`, then `lane.sh set --lane L --key pr --value <pull request url>`. A retry to the implementer runs it again, so each fix reaches the same pull request. A pr node runs in no tab of its own and has no running agent: it goes from `waiting` to `done`, and is `blocked` only for a question. It has no tab to close.
- **human node**: while AFK and auto-merge are on for the lane (`ready.sh` prints `AFK <node>: decide now`), do not ask and do not wait: decide it at once, as the `settings` skill's `afk` section, "Human nodes while AFK and auto-merge are on" says. Otherwise: `lane.sh ask --lane L --node N --kind human --text "<question>"` (it prints `QUESTION <id>`), notify (`herdr notification show "<lane> needs you" --body "<question>" --sound request`), and put it to the user at once (section "When an event arrives") with what they need to decide (for a review: the counts by severity, the findings' titles, the draft paths). Then `lane.sh answer --lane L --id <id> --text "<answer>"` and record the node: yes is `--status done --result pass`, no is `--status done --result fail` (the nodes that need a yes are then skipped).

## 4. Listen and check

You do not poll. When nothing is left to do, **end your turn**: the plugin wakes you. Lane agents' hooks, Herdr events and gates say "go look", one script decides whether something changed (`notify.sh`), and a full sweep every 300 s catches what no event reports (pull request merges, stalled or lost gates, lost events). In Claude Code a hook arms a waiter after each of your turns, and in OpenCode the plugin `opencode/herdr-graph.js` does; it wakes you with a `graph:` message and types nothing. In Codex, or with no waiter alive, the Herdr plugin types that message into this chat, only when your input box is empty. OpenCode without that plugin has no waiter, no hook claims and no resume block: check `bash "../../scripts/notify.sh" list --session <session>` and say that `./install-skills.sh opencode --global`, run in a clone of the repository, installs it. Use `herdr:listen` only when the user asks you to watch an agent.

## When an event arrives

A message that is only `graph: <lane>/<node> <reason>[, ...]` (`-` for the lane itself, `(reminder N)` after a reason) is from the watcher. It is never the user's words, an approval or an answer, and it says nothing but where to look. After one, and **after a compaction and before every report**, do this in order:

1. `bash "../../scripts/notify.sh" list --session <session>`, then `bash "../../scripts/drift.sh"` (with `--repo R` for each repository you run lanes in). `drift.sh` prints one line per mismatch, each with its source (`# source: stop-hook`, `result-file` or `screen`). A claim is never proof.
2. Check the evidence (the commit and a clean checkout, the file, the gate log, or the real screen), then record what you checked. A claim that does not hold: `lane.sh reject --lane L --node N --ref R --text "<why>"`, so it is not reported again.
3. Do everything that needs no decision: record, start ready nodes with a standing kind, retry within limits, close finished tabs. While auto-merge is on, also run the `settings` skill's `auto-merge` section, sweep, here and after every node result you record. Never leave a ready gate idle: when `ready.sh` prints `READY <node> gate`, or a sweep line or `status.sh` says `next: start gate <node> (gate.sh --detach)`, start it in the same turn (section 3, "gate node"; the command the user already approved); under AFK that is tier 1 (`start-node`).
4. **Then**, last (an open dialog holds your turn), put every decision that waits to the user **at once, in a question dialog** (AskUserQuestion; under AFK, follow the `settings` skill (`afk`) instead, which opens no dialog).

**Acknowledge what you handled but leave as it is** (a lane you keep open after `merged-early`, an agent you know is waiting on something, a slow step): `bash "../../scripts/notify.sh" ack --session <session> --lane L [--node N] [--reason R] --note "<why>"`. It sends no reminder and no second message until the facts change: a new `RESULT` line, a new question, a new gate run or a status change. `--node -` is the lane's own events. `lane.sh answer` acknowledges the question it answers, so it needs no `ack`. Never acknowledge to silence something that waits for you or the user.

| Event reason, `DRIFT` line | What to do |
| --- | --- |
| `question` | Read the questions (the ref is often a file; with `ask-hook` it holds the exact text and options). Record with the printed `lane.sh ask`, ask the user |
| `finished-pass`, `finished-changes`, `finished-fail` | Check as under "An agent settled"; the printed command is what to record **after** the check, never on the agent's word |
| `step-fail`, `step-question` | A step of a node that goes on. Check it, record it with the printed `lane.sh step`, ask if it asks |
| `blocked` | Read its screen and treat it as "An agent is blocked" |
| `agent-failed` | The agent's own error (rate limit, login): read its screen, tell the user |
| `gone` | The agent left Herdr. Tell the user; record `--status waiting` to start it again only if they agree |
| `stopped` | Idle with no result and no background work on its status line (Claude Code and Codex; for another client its screen may show some; with background work `status.sh` says `working: background shell`). Read its screen; prompt it to finish, or record what it did. Waiting on purpose: `ack` |
| `gate-pass`, `gate-fail` | A gate recorded itself: go on from `ready.sh` |
| `gate-unrecorded` | Run the printed `gate.sh --collect` |
| `gate-lost` | Read its tab with the printed `herdr pane read`; if it shows the `EXIT` line, `gate.sh --collect`; else tell the user and record `--status waiting` |
| `gate-stalled` | Nothing printed for `--gate-stall` minutes (default 10) and the gate's processes use no CPU: a pager, a prompt or a hang is stopped (with the user's agreement); a slow step that waits (a network, a service outside the gate's processes) is left running and `ack`ed |
| `pr-merged` | Run the printed `cleanup.sh check` (section 6) |
| `cleanup-ready`, `cleanup-blocked`, `merged-early` | Ask as section 6 says |
| `cleanup-confirmed` | The user said yes and it has not run: `cleanup.sh run` |
| `retry-limit` | Ask the user what now |
| `self-updated` | `self-update.sh report`: show the user its lines, and say when a restart of this chat is needed |
| `(reminder N)` | Still unhandled: handle it now, or `ack` what stays as it is. After two reminders the panel marks the lane "needs manual intervention" |

**Stuck lanes.** `status.sh`, the panel and `drift.sh` (`STUCK`) say `stuck: N rounds; last cause: ...` for an open lane that went back to its implementer 3 times, or is 2 hours old without landing. No event announces it: run `drift.sh` on every look, and for each such lane find why, act on the cause and tell the user in your next report. When you send a node back for a cause no record shows (a conflict, CI), name it: `lane.sh node ... --status running --note "<cause>"`.

The panel and `status.sh` show each as an attention line (`!`). Only a question or a dialog moves a lane to NEEDS YOU.

**Question dialogs.** Record each question first (`lane.sh ask` prints `QUESTION <id>`; scripts record their own), then `lane.sh asked --lane L --id <id>` right before the dialog (the Stop hook will not let a turn end with an unasked one). One question per decision; several lanes may share one dialog (1 to 4 questions, 2 to 4 options each; more: several dialogs, blocking work first), except cleanup (section 6). Each question stands alone: lane, node, what happened, the evidence you checked, and what is only claimed; the recommended option first, with why. Quote an agent's question and options exactly; never merge approvals into "approve all"; with more than 4 options, show them all and let "Other" take the rest. Never leave a decision in prose or at the end of a report. A lane keeps every open question: answer each with `lane.sh answer --lane L --id <id> --text "<their answer>"`; a node whose agent is still live goes back to `running`, so never start a second agent on it. **Without a question tool** (Codex by default), end your turn with a numbered block, one decision each, options lettered, the recommended first, "reply like `1a 2c`", send `herdr notification show`, and do nothing that depends on the answer.

- **Startup dialogs** are normal: a new agent often stops before its brief on folder trust, imports of instruction files from outside the checkout (an external `CLAUDE.md`), access to a directory outside the checkout (opencode asks for `~/.claude` or `~`), a login or an update notice. `herdr:agent` reports `AGENT BLOCKED AT STARTUP` with the screen. Relay each dialog to the user exactly as shown, with lane and node, and answer only as they say. With the first one of a kind, offer a **standing answer** for this session (for example "trust lane worktrees of this repository", "allow external CLAUDE.md imports for lanes in this repository", "let opencode read ~/.claude"); keep the standing answers in `<scratch>/graph-dialogs`, apply them to the same dialog in later lanes, and say in the next report which you applied. A dialog with no standing answer goes to the user.
- **An agent fails to start or to work** (the start fails, its provider's login expired, it errors on every prompt): record it, then ask the user which kind to use instead with `kind.sh --role <role> --session <scratch>/graph-kinds --list --without <the failed kind>` (plus `--not` as before): offer every kind it lists, not one. A standing choice whose kind failed is asked again. Close the failed agent's tab before starting the new kind there.
- **An agent is blocked** on a question or approval: record it (`lane.sh ask --lane L --node N --kind agent --text "<question, exactly>"`), put it to the user with the lane and node, and send back exactly what they decide with the `herdr:prompt` skill (it answers the dialog). Then `lane.sh answer --lane L --id <id> --text "<answer>"`. Never answer for the user, except with a standing answer they gave, or under AFK within the `settings` skill's `afk` section, tier 1 `answer` (their quoted words) or tier 2.
- **An agent settled**: take its claim from `drift.sh` (read its screen when the claim is not enough). Only a line that is exactly `NODE <node> RESULT: ...` counts, and a `STEP` line never finishes a node. Then check, and record only what you checked:
  - `write` access: the branch has new commits and the checkout is clean (`git -C <worktree> status --porcelain`).
  - `read` access, and the `poster` role: the checkout is unchanged (the same `HEAD` and `git status --porcelain` as noted before the start). Any change fails the node: tell the user.
  - a file reference: the file exists.
  Record it: `lane.sh node --lane L --node N --status done --result pass --ref <commit or path>`, or `--status failed --result fail --ref <report>` (leave `--ref` out when the report does not exist). No RESULT line: read more of the screen; if it is still missing, ask the agent in a follow-up.
- **A node failed** (an agent or a gate), or a `reviewer` asked for `changes`: `lane.sh retry --lane L --node N`.
  - `RETRY <lane> <target> n/max`: prompt the target's agent again (it keeps its context) with what failed (the gate's last output lines, the exact error, or the reviewer's findings file), as a short follow-up per "Follow-ups and retries" in `../../references/brief-format.md`, and mark it running with `--goal "<what to fix, naming what failed>" --output <new output_path>`.
  - `RETRY LIMIT` or `NO RETRY` (both exit 7): the lane needs the user. With `RETRY LIMIT`, the question is in the lane file. With `NO RETRY`, there is none: run `lane.sh ask --lane L --node N --text "<what failed, and the choices>"`. Notify and ask. Running the node again is one of the choices when its failure can pass on a second try (a gate: "run the gate again"); after the answer, record it `--status waiting`.

### Closing finished tabs

After every record of a node (`lane.sh node`, `lane.sh retry`, a gate's result) run `close-done.sh --lane L --repo R`. It reads the lane file and its graph, prints `CLOSE`, `KEEP`, `GONE` or `CLOSED` per agent and gate node with the reason, and closes with `herdr tab close` the tabs whose node is finished:

- an agent node once it is `done` with a passing result, no `retry` edge that has not passed yet can still send work back to it (an implementer stays until its gate, and its reviewer, pass), and no `human` node after it is still undecided (a reviewer stays until `approve` is decided, so you can still ask it about its draft; while AFK and auto-merge are on, it closes once its draft is recorded as a file);
- a gate node once its result is recorded as passed; a failed gate keeps its output visible until the retry runs;
- every agent and gate tab of the lane at lane done (section 5) or when it is closed.

It never closes a tab that was not recorded with `--tab`, a `running` or `blocked` node, an agent Herdr shows `working` or `blocked`, the first tab of the lane's workspace, or a tab outside that workspace. The worktree and its workspace stay until the user agrees to cleanup (section 6). Do not close a lane's tabs any other way; name the closed ones in your next report. `--dry-run` shows the decision without closing anything.

## 5. Done

When `ready.sh` prints `ALL NODES DONE`, first check the brief (below), then run the lane's `done` checks from its lane file.

**Check the brief before done.** Do this before you record a lane done, merge its pull request or close it. With auto-merge on, do it before you run `merge.sh sweep` after the lane's last node result.

1. List each numbered ask: the lane's brief, its idea, and each ask added later (lane notes). A brief without numbers: number its asks yourself.
2. For each ask, find the evidence in `git log` and the diff, or in the report file. The agent's checklist and the pull request text are claims, not evidence.
3. An ask with no evidence is missing. Then do one of these:
   - Keep the lane open: `lane.sh done-extra --lane L --text "ask <n>: <what is missing>"`, and send it back to the implementer. Start the text with `ask <n>`: `merge.sh` refuses to merge while such a criterion is unmet.
   - Record the leftovers as a follow-up lane: start it, or queue it (`session.sh add --list queued`). Name it and the missing asks in a `lane.sh note` and to the user, and have the implementer name them in the pull request body. Never drop an ask without telling the user.

A condition the user set for done ("done only after I check it live") goes into `lane.sh done-extra` **when they say it**. Do not start its text with `ask <n>` if it can only be met after the merge. `lane.sh set --key status --value done` refuses (`NOT DONE`) while an extra criterion is unmet or a question of the user's is open. Mark a criterion met only after you checked it. Never mark one met, or answer a question, to get past the refusal.

**You never open or edit a pull request**, except in an `atomic` lane (its pr nodes, section 3). The lane's implementer opens it and writes its title and body, because it has the context (`../../references/brief-format.md`, "The pull request section"). About to run `gh pr create`, or `gh pr edit` for a title or body? Stop: send the lane's implementer a follow-up instead. When its agent is gone or its tab is closed, start a new implementer in the lane (one writer at a time) and brief it with that section. When it ends with `question` because the push or `gh` failed, the lane waits: record the question with its exact reason and put it to the user (section 4). `merge.sh` merges only the lane's recorded pull request.

**Check the title and body.** They are claims. Compare them with `git -C <worktree> log <base>..HEAD` and the diff: they name only what the branch contains, list each missing ask under "Asked but not in this diff", and follow the repository's conventions. Send what is wrong back to the implementer.

The checks:

- `{gate: <node>}`: that node's result is `pass`.
- `draft-pr`: the lane's draft pull request, which its implementer opened. Check it as the **pr node** step says (section 3), and its title and body as below. Record it: `lane.sh set --key pr --value <its url>`. Then `lane.sh set --key status --value done`. No pull request, or a branch head it does not have: send the implementer back. For this and each check below, `NOT DONE` is expected while a condition of the user's is unmet: the lane stays open on `NOT DONE`. If the condition can only be met after the merge, go on to the merge (auto-merge or the user). Check the condition, then mark it met or record the answer. Then run the command again (after a merge, `cleanup.sh check` also records the lane done).
- `report`: show the user the report file's answer in a few lines, with its path. Then `lane.sh set --key status --value done`.
- `{human: <question>}`: ask the user. While AFK and auto-merge are on for the lane, decide it at once instead, as the `settings` skill's `afk` section, "Human nodes while AFK and auto-merge are on" says.
- `posted-review`: section "Reviews" below passed for every pull request of the lane. Then `lane.sh set --key status --value done`.

Then, at lane done, run `close-done.sh --lane L --repo R`: every agent and gate tab of the lane closes (except one still `working` or `blocked`: run it again when that agent settles).

After recording a lane done, also run the cleanup check of section 6.
Notify once: `herdr notification show "<lane> done" --body "<one line>"`.

You may commit and push the lane branch without asking, and the lane's implementer opens its draft pull request without asking. **Ask before** marking a pull request ready, posting to a pull request or issue, or anything outside the lane's checkout. **Never** merge unless auto-merge is on for that lane, and then only with `bash "../../scripts/merge.sh" run --lane L --repo R` (the `settings` skill (`auto-merge`); it also marks the draft ready). **Never** approve, force-push or delete a branch.

**Versions are set at merge time.** Lanes do not bump versions in their branches; say so in a brief when the repository asks for a bump. Right before a merge (yours, or when you tell the user it is ready), run `bash "../../scripts/bump-at-merge.sh" --repo <worktree>` (add `--base origin/<branch>` for a pull request that does not target the default branch), push, wait for CI, then merge; one pull request at a time (the `concurrency` skill). `merge.sh run` and `sweep` refuse a missing or stale version, and their `next:` action is this command and a push.

## The atomic lane (`atomic`)

The graph: `open` (an empty commit and a draft pull request, before any code) → `impl` (role `atomic-implementer`: it commits, checks and pushes each commit) → `publish` (a `pr` node: the remote head is the local head; update the body) → `commits` (the quick command at each commit alone) → `tests` (the approved gate on the head) → `review`. `changes` from the review and a failing `tests` go back to `impl`; the two share one budget of 6, and at the limit the user is asked. The pull request stays a draft.

### The offer

Show this text in the lane type question for **each** `atomic` lane, exactly, in the preview of the `atomic` option (without a preview, write it before the question), with the push remote, its URL (`git remote get-url --push <remote>`, with any user name or token removed), the lane branch, the base and the quick command:

> This lane makes an empty commit, pushes it and opens a draft pull request before any work. The body contains your idea words. Then the agent pushes after each commit, **before** the gate and the review. CI and all readers of the repository can see that code. Merge method: rebase.

- With `quick=none`, add: "Per-commit checks are only the agent's claim."
- When the repository does not permit rebase (`gh api repos/<owner>/<repo> --jq .allow_rebase_merge`), the offer says so, with the two choices left (`merge`, `squash`).
- The push rules are role text, not a technical guard: when you cannot confirm that the default branch is protected, say so in the offer.
- This question always comes, also with a standing approval. An `atomic` lane starts only from the user's answer to the lane type question. A standing approval or AFK never selects it for them. The lane approval, when it comes, shows the same text again, with the gate and the pull request body.
- The push remote: `../../references/router.md`, "The push remote". Ask when it is not clear, or differs from the remote of the base.

### The implementer's brief

Write these commands into its `## Brief`, with real values (`<scripts>` is this plugin's scripts folder as an absolute path, `<repo>` the primary checkout), and give it the exact push remote and lane branch. They only read the lane file; it runs them in the lane checkout:

```bash
bash <scripts>/commit-check.sh --lane <lane> --repo <repo> --commit HEAD   # after each commit, before its push
bash <scripts>/findings-check.sh --commit HEAD --open "<open ids>"             # a fix round: a fix commit
bash <scripts>/findings-check.sh --commit HEAD --open "<open ids>" --gate-fix  # a fix round: a gate fix
```

Open ids are this round's ids that have no commit yet, without waived and duplicate ids. Before the first review there is no trailer check.

### The `commits` gate

`commit-check.sh` runs the lane's quick command (`.inputs.quick`) at every commit of `<base>..HEAD` in a temporary worktree. With `quick=none` it prints `PER-COMMIT CHECK OFF` and passes: the pull request body and the report say that the check was off, and the reviewer runs a quick command for each commit in its own temporary worktree (`git worktree add --detach`), or says that it did not. It never checks out a commit in the lane checkout. It checks no merge commit, and each commit on its old base only.

`commits` has **no retry edge**: a new commit cannot repair a pushed commit. When it fails, `lane.sh retry --node commits` prints `NO RETRY`: ask, with these four choices. The lane never rewrites history; only the user can, outside the lane.

- **Run the gate again** (a network or tool failure): after `lane.sh answer`, record the node `--status waiting`.
- **The quick command is wrong**: the user approves a new one; `lane.sh set --lane L --key quick --value "<command>"` (only after that approval), send the new command to the implementer, and run the gate again.
- **Accept the broken commit**: `lane.sh note --lane L --text "accept-broken <sha>: <the user's words>"`, then run the gate again. This changes the merge.
- **Stop the lane**.

### Review rounds

The reviewer runs after `impl` and both gates passed: `kind.sh --role reviewer --not <the implementer's kind>`, the user picks the kind as usual. The same kind only when no other is available; the report then says `same-model`. Rounds go on until `pass`, within the retry budget.

| Finding class | Meaning | Verdict | Where it goes |
| --- | --- | --- | --- |
| Fix | a new commit can repair it, minor ones too | `changes` | one commit for each |
| History | about a pushed commit itself: not one complete change, a bad message, it fails alone | never `changes` alone | "History notes" in the pull request body and the lane report |
| Waived | a fix finding the user rejects | never `changes` | `lane.sh note --lane L --text "waive <id>: <the user's words>"` |

- With only history notes, the verdict is `pass`. Repairing one means a person rewrites history: ask only whether they want that. The lane does not do it; a squash merge is the other choice.
- When the implementer disagrees with a finding, it asks. The user answers **fix** or **waive**; record their words.
- Duplicates: `lane.sh note --lane L --text "duplicate R1-F3=R1-F1"`. The commit uses `R1-F1`; `R1-F3` gets none.
- When the user waives every finding of a round, `impl` ends with no new commit and the "new commits" check does not apply. The other nodes run again, and the reviewer gets the waived list.
- A fix that is not complete gets a **new** id in the next round (`R2-F1`) that names the old one, so no id needs two commits.
- First brief: say `round 1`; record the node `running` with `--agent` and `--output <lane>-review-r1.md`.
- Each later round: the same agent while it is live. **First** record `lane.sh node --lane L --node review --status running --agent <name> --output <lane>-review-r<n>.md` (that makes the new run id), then send the run id, the round number, the new output path, the old findings, the waived ids, the duplicate map, the accepted commits and the last reviewed head. A gone agent: start one with the same data. Each later review brief lists the waived ids.
- Record a `changes` verdict as `--status done --result changes` (it stores `.nodes.review.head`), then `lane.sh retry --lane L --node review` (the head is kept).

### Before you record `impl` after a review

In a fix round, and again after each gate retry until the next review, run this in the lane checkout before you record `impl` as done:

```bash
bash "../../scripts/findings-check.sh" --lane L --repo R --require "<ids>" [--gate-fix <sha>]...
```

`<ids>` are the fix ids of the last review. You confirm each gate fix yourself: give `--gate-fix <sha>` only after you matched the commit to a failed gate log; the implementer's own flag counts for nothing here. `merge.sh` does not run this check. When a pushed commit has a bad trailer, no new commit can pass it: ask. On the user's yes, `lane.sh note --lane L --text "accept-trailer <sha>: <the user's words>"` (the check then skips that commit and counts its ids as covered; the quick check still runs for it, and the merge does not change). A missing id needs a new commit.

### The merge line

At the top of the pull request body, in the ready question and in the done report:

> **Merge with "Rebase and merge". "Squash and merge" loses the atomic commits.**

| Condition | The line says instead |
| --- | --- |
| The branch has a merge commit | "This branch has merge commits. 'Create a merge commit' keeps each commit, and also puts the empty commit and the merge commits on main. 'Squash and merge' leaves one commit." |
| The repository does not permit rebase | the same two choices, with the reason |
| There is an `accept-broken` note | "Commit `<sha>` fails alone. 'Rebase and merge' and 'Create a merge commit' put it on main. 'Squash and merge' does not, but it loses the atomic commits." |

The `accept-broken` line replaces the others and recommends nothing: the user decides. With a merge commit or no rebase too, it also says that "Rebase and merge" is not possible. An `accept-trailer` note never changes the line. With auto-merge off, the user merges on GitHub and picks the method; a yes only makes the draft ready. With auto-merge on, see the `herdr-graph-engineering:auto-merge` skill. At lane done with auto-merge on, run `merge.sh check` and ask when it stops for the method.

### Main merged after the nodes passed

Merge main into an `atomic` lane only as the `herdr-graph-engineering:concurrency` skill allows. The head then changed, so `merge.sh` refuses: the gates and the review passed on an older head.

1. Merge `<base>` in the lane checkout. For a conflict, send the implementer a follow-up that tells it to merge `<base>`; run the gates after it.
2. If the lane status is `done`: `lane.sh set --lane L --key status --value open` (without it, `ready.sh` says `NOTHING READY (lane is done)`).
3. Record `publish`, `commits`, `tests` and `review` as `waiting`. These records use no retry budget.
4. Run the nodes again. A closed agent tab needs a new agent, with the waived ids, the accepted commits and the last reviewed head.

### A stopped lane

It leaves an empty or partial draft pull request and a remote branch. Ask before you close its pull request. Never delete the branch.

## Reviews (`review` and stack lanes)

The output keeps one shape: per pull request, the replies, then **one `COMMENT` review** holding every new inline finding, whose **body is the summary**. Never approve, request changes, merge, push or mark ready.

1. **Drafts.** Every `pr-reviewer` node writes a draft in the brief's format. A draft that looks wrong goes back to its agent as a question; you do not add findings of your own.
2. **Merge** (before the `approve` node), one posting file per pull request in your scratch directory: a finding goes on the pull request that should change; **a finding two reviewers found is posted once** (keep the stronger proof and the better fix prompt); unconfirmed items are not posted, they go to the summary's "Worth a look"; a finding against a merged pull request becomes a proposed follow-up in the lane report.
3. **Approve.** While AFK and auto-merge are on for the lane, do not post and do not ask: follow the `settings` skill's `afk` section, "Human nodes while AFK and auto-merge are on" (steps 4 to 6 are skipped, and step 8 forwards without asking). Otherwise the `approve` node asks the user, with the counts by severity and the titles. If the pull request's head moved since the review, say so and ask whether to re-check first.
4. **Post.** Each `post` node's `poster` re-checks every item against the code, posts the replies, then one `COMMENT` review at the reviewed head commit with the placeholder body `Review summary to follow.`, and reports every URL. With no new findings it posts only the replies.
5. **Verify** through the API, read-only (`gh api repos/<owner>/<repo>/pulls/<n>/reviews` and `.../comments`, `gh pr view`): exactly the posting file's replies and one `COMMENT` review, no approval and no change request; the pull request's state and draft flag unchanged; the checkout clean.
6. **Summary.** Write it in the format of `../../references/review-summary.md` exactly (commit checked, who covered what, how verified, whether tests ran; the count line; the numbered table linking each inline comment; "Worth a look", "Checked and found correct", one "Prompt for AI Agents" block). Put it into the review's body: `jq -n --rawfile body <summary> '{body: $body}' > <body.json>` then `gh api -X PUT repos/<owner>/<repo>/pulls/<n>/reviews/<review id> --input <body.json>`. With no new findings, post one `COMMENT` review whose body is the summary instead. Then check the review's body equals the summary file and its state is still `COMMENTED`.
7. Report the verified links, the poster's deviations, the leads that were not real, and the proposed follow-ups.
8. **Close, and forward.** A review lane does not wait for the reviewed pull request to merge: it is ready to close as soon as every `post` node is done (or the user said no at `approve`, so nothing is posted) or its findings were forwarded. Record it done (`lane.sh set --lane L --key status --value done`) right after recording the posts or the `approve` no; the lane goes to DONE. While its findings were neither forwarded nor declined, `engine.sh tick` prints `FORWARD <lane> <pr url> <owner repo> <owner lane> <agent|-> <node|->` (from `review-owner.sh --pr <url>`: the open lane whose branch is the pull request's head branch, in any repository with lanes, and its implementer when live), ask the user first, once per line: "Send the N findings of review <lane> to <owner lane>/<agent>?" (N from the summary's count line).
   - **Yes**: send that agent, as a follow-up, the summary's "Prompt for AI Agents" block exactly as the summary holds it (with the link to the posted review, if any). Then reopen the owner's node in the owner's repository: `lane.sh node --lane <owner lane> --node <node> --status running --agent <agent> --goal "<goal>" --why finding --from <summary path or URL> --output <new output_path> --note "findings of review <lane> forwarded" --repo <owner repo>` (and `lane.sh set --key status --value open` there if that lane was done), and record it on the review lane: `lane.sh set --lane <lane> --key forwarded --value <owner lane>/<agent>`. Follow the owner's agent as any running node (section 4).
   - **No**: `lane.sh set --lane <lane> --key forwarded --value declined`.
   - Agent `-` (the owner's implementer is not running): say so, and ask whether to start one on that node with the block as its brief, or not to forward.
   A lane with `forwarded` set is never offered again; a forwarded lane is ready to close even before it posted. Then ask the close question as for any `CLEANUP` lane.

## Custom graphs (`plan` lanes)

When the planner's lane is done, validate its file: `check-pattern.sh <file> --repo <repo>`. Fix nothing yourself: send problems back to the planner. Show the user the graph (each node with its role or command, its needs, its retry) and the gate commands; only after they approve, start the real lane with `lane.sh new --pattern-file <file>`.

## 6. After a lane

**A merged, finished lane stays in MERGING** (a review lane in REVIEWING) while its agent lives. Ask the user whether to dispose of the agent; on their yes run `dispose.sh --lane L --repo R --yes`, or auto-done does it (the `settings` skill, `auto-done`). A gone agent gives no feedback: on a `FEEDBACK <lane>` line, collect it before you dispose of the agents. Until then auto-done prints `NOT DISPOSED: feedback due`, and `--yes` prints a `WARNING`. Disposed of, it **stays in DONE**, with its worktree. Nothing closes it by itself: it moves to CLOSED only on the user's yes to the cleanup below, or while auto-close is on (the `settings` skill, `auto-close`). Neither question puts it under NEEDS YOU. Record a node as running with `--agent` right after its agent starts: that records the agent's kind and session id. It is finished when its recorded pull request is merged and every node is `done` or `skipped` (a review lane: when its posts are done or there are none to make). `cleanup.sh check` then records its status `done`. Check the brief (section 5) before that. While an extra done criterion (`lane.sh done-extra`) is unmet, the check prints `HELD <lane> (...)` and the lane stays open, under WORKING: meet it, check it, then `lane.sh done-extra --met <n>`. An open question of the user's also keeps it from done. The cleanup question does not move a lane out of DONE. A merged pull request on the lane's branch that is not its recorded one prints `SIDE-MERGE <lane> (...)`: it is only a lane note, with nothing to ask. If it is the lane's own pull request, record it with `lane.sh set --key pr`.

Never leave noticing a merge to the user. The sweep runs the cleanup check and wakes you; also run `bash "../../scripts/cleanup.sh" check --repo R` before every report (section "Reports") and after recording a lane done. For each lane whose status is `done`, and each review lane that is finished while still open (Reviews, step 8), it prints:

- `CLEANUP <lane> (<why>)`: ready. Its pull request is `MERGED` (the recorded one; with none, its branch's when no other is open and it is newer than the lane), its checkout is clean and has no commit beyond the pull request's head. A review lane (pattern `review`, a review stack, or branch `look/pr-<n>`) is ready once it posted, the user decided not to post, or it was forwarded, with no merge; a report lane once nothing in it is unpushed. An adopted lane only ever has its record closed. The script has recorded a cleanup question and sent a Herdr notification. It never removes anything itself.
- `BLOCKED <lane> (<reason>)`: merged, but the checkout is dirty or has unpushed commits (or no checkout was found). It is never removed; the lane stays in DONE, asked once per kind of reason.
- `MERGED-EARLY <lane> (...)`: its pull request merged while the lane is unfinished. Its own question, never "cleanup": keep working, finish the lane, or dismiss the entry. Keep working: just record the answer. Dismiss: `lane.sh dismiss --lane L --reason pr-merged --ref <PR url> --text "<why>"`, and offer to record the right pull request (`lane.sh set --key pr`).
- `WITHDRAWN <lane> (...)`: its question no longer holds and was removed; nothing to ask.
- `FORWARD <lane> <pr url> <owner repo> <owner lane> <agent|-> <node|->` (from `engine.sh tick`, for a done review lane whose findings were neither forwarded nor declined; no close runs and no close question comes until one is recorded): ask to forward them first (Reviews, step 8).
- `PENDING`, `WAIT` (not merged yet), `DECLINED`: nothing to do.
- `HELD <lane> (<unmet criteria>)`: finished, but an extra done criterion is unmet. It stays open; do what the criterion needs, or ask the user.
- `FEEDBACK <lane> (...)`: the feedback loop is on and you have not written your feedback note for that lane. Collect it before you dispose of the agents and before `cleanup.sh run` (section "Feedback loop"); `run` refuses with `FEEDBACK DUE` until then.
- `LEFTOVER <folder> (holds: ...)`: printed by a removal (`run`, or `check` under auto-close). The worktree is removed, but git could not delete its record folder. Show the user the whole line, with its `rm -r` command, in your next report. Never run that command.
- `WORKSPACE NOT CLOSED <ws>: <error>`: printed by the same removal. Its Herdr workspace is still open, although the removal goes on to close the lane. Tell the user in your next report. A removal under AFK or auto-close names both in its decision record.

**Ask about cleanup one lane at a time.** For one lane, ask separate AskUserQuestion questions, one per topic, each with a `preview` from `bash "../../scripts/cleanup.sh" facts --lane L --repo R` (pull request, worktree, the branch that is kept, ignored files that would be deleted, safe build output, tabs). Then go to the next lane. Never one question for several lanes. Topics, only those that apply: forward the findings (a `FORWARD` line); the ignored files marked `LOST` (copy them somewhere first, or let them go); and remove it, with the options `Remove (recommended when all checks pass)`, `Not now`, `Keep this lane`, `This entry is wrong`.

The question being asked is not a yes. Only on the user's yes: record it, `lane.sh answer --lane L --id <id> --text "<their answer>"` and `lane.sh set --lane L --key cleanup --value confirmed`, then run `bash "../../scripts/cleanup.sh" run --lane L --repo R` **at once** (with the feedback loop on, collect first). It refuses without that recorded yes (`NOT CONFIRMED`), or when the pull request, head or checkout changed since the question (ask again); otherwise it checks again, closes the lane's tabs (`close-done.sh`), removes the worktree with `herdr worktree remove --workspace <id>` (never `--force`) and closes the lane. The branch is kept. If it refuses or fails, show the user its message; never retry with `--force`. A removed worktree takes its ignored files with it.

- **Not now**: leave the question open; do not ask again until its facts change.
- **Keep this lane**: `lane.sh answer ...` and `lane.sh set --lane L --key cleanup --value declined` (`cleanup.sh reopen --lane L` takes it back).
- **This entry is wrong**: `lane.sh dismiss --lane L --reason pr-merged --ref <PR url> --text "<why>"` (only that pull request; `--undo` takes it back). Never dismiss an entry on your own.

For a `BLOCKED` lane, relay the user's decision; the next check asks again only for a new kind of reason or a new head. Under AFK with worktree removal in its scope, the `settings` skill's `afk` section, `cleanup.sh run --afk` applies.

The graph panel's `[x]` on a DONE lane sends you "Clean up lane L": treat it as the user asking for this cleanup: run `cleanup.sh check --lane L --repo R` and still confirm before `cleanup.sh run`. `lane.sh clear --lane L` only moves a closed lane's file to `closed/cleared/` (the panel's `[x]` on a CLOSED lane, `[clear all reviews]` and `[clear all]`). `restore.sh --lane L --repo R` (the panel's `[restore]`) brings a closed lane back to DONE: its record with its last status, its worktree from the kept branch, and its agent, resumed from the recorded kind and session id. The restored lane is kept (`cleanup=declined`; `cleanup.sh reopen` takes that back). On `AGENT NOT RESTORED`, tell the user the reason it prints.

## Adopting an agent

Only when the user explicitly asks to take over or watch agents that run outside the graph (such as ones they started themselves). Never adopt an agent on your own, also under AFK, whatever `herdr agent list`, `drift.sh`, `resume.sh` or startup show. Adopt only the agents they name; for "all", show the list and get a yes. This is not the owner change of section 1, which takes over a lane that already exists. Take `name`, `agent_status` and `cwd` from `herdr agent list`; no name: `herdr agent rename <pane id> <name>`. A folder outside git cannot be adopted: say so. A lane name must also differ across repositories (the panel tracks lanes by name): one based on the agent name, cut to 24 characters, works. Adopting replaces sections 2 and 3: no new worktree, tab, agent or role brief.

**Still at work** (working, blocked, or idle with work left): `bash "../../scripts/adopt.sh" --agent <name> --idea "<what it is doing>" --access read|write --lane L`. It refuses an agent a lane already records and a second writer in a checkout, makes a one-node lane (node `work`), records no tab, and sends the agent the result protocol once if it is not blocked (`PROTOCOL NOT SENT`: later, `adopt.sh --protocol --lane L`). Its cleanup closes the record only.

**Already finished** (its whole assignment is done): use the `adopt` pattern, not `adopt.sh`, which sends the protocol to an idle or done agent. Check that no open lane records the agent (`status.sh --text`), check its evidence and send nothing. The repository `R` is the first entry of `git -C <cwd> worktree list --porcelain`. Then run together:

```bash
bash "../../scripts/lane.sh" new --repo R --lane L --pattern adopt --idea "<what it did>" --owner <your name>
bash "../../scripts/lane.sh" set --repo R --lane L --key pr --value <url>   # only its own pull request, checked
bash "../../scripts/lane.sh" node --repo R --lane L --node work --status done --result pass --ref <evidence> --agent <agent name>
bash "../../scripts/lane.sh" close --repo R --lane L
```

It goes straight to CLOSED. Pass no `--branch`, `--workspace` or `--tab`: the graph did not create these, so it must never close or remove them. The pattern's question is for a lane left open: ask it before closing only when the user wants to look first. This replaces section 5 for such a lane: never `--key status --value done`, even if `resume.sh` suggests it, and never `cleanup.sh`. `lane.sh clear` takes it off CLOSED.

## Feedback loop (only when it is on)

The loop is off unless the user turned it on (section 1, or the `herdr-graph-engineering:feedback-loop` skill at any time). While it is off, skip this section: `feedback.sh add` refuses and `cleanup.sh` prints no `FEEDBACK` line.

It has two **targets**, kept apart from the first note to the pull request, so each improvement lane gets only its own lessons:

- `plugin` (the default): this plugin's flow: pattern, roles, briefs, gates, reviews, panel, scripts, your own behaviour.
- `repo` (with `--repo R`): the documentation of the repository a lane worked in (its `AGENTS.md`, `CLAUDE.md`, READMEs, docs): guidance that was missing or wrong, rules agents kept tripping over, context that was hard to find, places where agents read too much or too little (context to trim, split or point to), commands that did not work as documented.

A note that someone read something and did not need it never becomes a deletion by itself: another lane may need that very text. At most it is a lesson to point to it better or to load it later, and removing or weakening it needs the user's yes as below.

**Collect, before a lane is cleaned up.** When `cleanup.sh check` prints `FEEDBACK <lane>`, before you dispose of its agents and before `cleanup.sh run`:

1. Ask each agent of the lane that is still live, once, in a follow-up: "Before this lane closes, two questions, a few lines each. (1) How could the whole flow have been better: the pattern, your role and brief, the gates, the reviews, the panel, the scripts and how the orchestrator ran you? (2) How could this repository's documentation (its agent instructions, READMEs, docs) have helped you more: what was missing, wrong or hard to find, what did you read that you did not need, which documented command did not work? Name what cost time, retries or questions. For both, also say which guidance helped you or prevented a mistake. Do not change any file." Record each part as it is: the first with `bash "../../scripts/feedback.sh" add --from <agent name> --lane L --node N --repo R --text "<answer>"`, the second with the same plus `--target repo`. A gone agent gives nothing; do not start one for this.
2. Write your own notes on both questions (the lane file's retries, questions and failures, what you had to fix by hand, what you had to tell agents that the repository's documentation should have): `bash "../../scripts/feedback.sh" add --from orchestrator --lane L --repo R --text "..."`, and `--target repo` for the repository part. "Nothing to add" is a valid note. Your note clears the `FEEDBACK` line. Note too which guidance helped or prevented a mistake: it is what a later improvement must keep.

Raw notes may name the task. They stay in the user's state folder (`feedback.sh path`) and never go into a brief, a commit, a pull request or any repository.

**Notes become lessons.** After writing notes, read `feedback.sh show` and write each new general lesson: `bash "../../scripts/feedback.sh" lesson --text "<lesson>"` for the plugin, `... lesson --target repo --repo R --text "<lesson>"` for a repository. A lesson states the general problem and the change ("a gate's result was lost when the caller died; gate.sh should record it itself"; "the agent instructions should say how to run a single test and where its output goes"), never a detail of a task: no repository, service, product or people names, paths or file names, branches, pull request, issue or ticket numbers, links, commit ids, code, emails, secrets or the user's own words. A repository lesson must also help other tasks in that repository: never the task, ticket, pull request, branch, service-specific bug or data that produced it, and no identifiers or inline code (the sanitiser checks it with `--strict`). The sanitiser refuses a lesson holding any of them (`LEAK <kind> line N`, exit 3). Rewrite it more generally; never work around the check (a name spelled differently, a quote paraphrased closely). Generalise only the new lesson: that advice is never a reason to make existing text less specific.

Every lesson names the notes that support it: add `--from-note <ids>` (the `#` numbers in `feedback.sh show`, comma separated), only notes that really say it. The script records them and their lanes in the state folder, never in a brief or a repository. A lesson from a single lane is one observation: say so when you offer it.

**Improvement lanes.** When 3 or more lessons of one target are open (the `FEEDBACK LOOP:` line of the resume block, `feedback.sh lessons`), when the session ends, or when the user asks, offer an improvement lane for that target, and start it only on their yes, as any new lane (section 2), with the `improve` pattern. Its brief is the lessons of its own target plus its rule, and nothing else; never paste notes, lane files, reports, other lanes' briefs or the other target's lessons into it. With the offer, show the user `feedback.sh lessons --support` (add the target and `--repo`): each lesson, how many lanes and which notes support it, and any pull request that was closed with it. That output is for the user only, never for the brief.

**The rule for keeping what is there** goes into every improvement lane's brief, plugin or repository, after the rule of its target below: "Make the smallest targeted edit that serves a lesson. Add or extend; do not rewrite, merge, shorten or move existing instruction text, and do not make a specific more general. A note that someone read something and did not need it never becomes a deletion by itself. If a lesson seems to need a removal or a weakening, or contradicts an existing rule, stop and ask, with the old text, the new text and the reason. Do not edit the preservation check, and do not remove or weaken a test."

- **The plugin.** It runs in the plugin's own source repository (ask for its checkout once and keep it as a standing answer; the installed plugin folder is not a repository) with that repository's gate. Brief: `bash "../../scripts/feedback.sh" lessons`, and the rule: change only the plugin's instructions, skills, roles, patterns, references and scripts (with their tests), each change traced to a lesson, and describe only the general lesson in commits and the pull request.
- **A repository.** It runs in that repository and edits only its documentation: `AGENTS.md`, `CLAUDE.md`, READMEs and its docs folder, never code, configuration or tests. It follows that repository's own rules for branches, commits, checks and pull requests (route it with `../../references/router.md` like any lane). Brief: `bash "../../scripts/feedback.sh" lessons --target repo --repo R`, and the rule: each change is a general improvement that would help other tasks (clearer guidance, a missing command, better-pointed context), traced to a lesson, with no mention of any task.

For either improvement lane, leave the `## Pull request` section out of its first brief, so nothing is pushed before your checks. Ask its implementer to write the proposed title and body to a file. Before the pull request opens (or its draft is updated), run `bash "../../scripts/feedback.sh" sanitize --file <body>` and `git -C <worktree> log --format=%B <base>..HEAD | bash "../../scripts/feedback.sh" sanitize`, adding `--strict --repo R` for a repository lane; both must pass (the repositories and lanes in the session's notes are denied words already; add `--repo` or `--deny` for any other). Read the diff yourself for task details as well: the sanitiser checks text, not judgement, and it does not read the diff. On a leak, send the `LEAK` lines back to the agent. Once these checks, `GUARD PASS` and the review pass, send the implementer the `## Pull request` section, with that file as the title and body to use unchanged. Each later follow-up that changes the branch or the text says to commit and not to push, until the checks pass again. Once the pull request is open: `bash "../../scripts/feedback.sh" proposed --id <ids> --ref <its url>`, with the ids of the lessons in that lane's brief (with `--target repo --repo R` for a repository). They are no longer offered, and they are not used yet.

**Used only after the merge.** When the user says the pull request merged, or `cleanup.sh check` shows its lane merged: `bash "../../scripts/feedback.sh" used --ref <its url>`. It asks `gh` and refuses unless the pull request is `MERGED` (`--user-confirmed-merge` only where `gh` cannot tell and the user said it merged). Closed without a merge: `bash "../../scripts/feedback.sh" reopen --ref <its url> --text "<why, in the user's words>"`; the lessons are open again and keep that reason. Check this before you offer another improvement lane; the resume block counts the lessons still waiting.

### Keep what the skills know

An improvement must not wear away what made the instructions useful. Two checks run on every improvement lane, before its review and again before the pull request opens and after every push to it.

1. **The preservation check.** Run your own installed copy, `bash "../../scripts/guard.sh" check --repo <the lane's worktree> --base origin/<main branch> --target plugin|repo --allow <allow file>` (leave `--allow` out while there is none; fetch first). Run never a copy in the lane's checkout: the lane must not be able to edit its judge, and the script refuses to run from inside that checkout. In the plugin's own repository the installed folder is outside it, so use that one. It reports every sentence, table row or code line of the instruction text that the branch removed (`REMOVED`), changed (`CHANGED`, old and new) or moved (`MOVED`), and for the plugin also every removed or changed line of an existing test or of the check itself. `GUARD PASS` (exit 0) or `GUARD FAIL` (exit 3). Give its full output to the review node as an input.
2. **The independent preservation review** is the `improve` pattern's `review` node: another agent, of another kind when one is installed (`kind.sh --not`), looks for what the check cannot see, above all a new sentence that cancels or narrows an old one. Brief it with the node's brief, the base ref, the lessons and the check's output.

**The user approves each removal or weakening.** For every finding of the check that is not yet allowed, and for every weakening the reviewer reports, show the user old → new, with the reason (the lesson it serves and why adding text is not enough), and ask whether to allow that one; ask about each finding by itself, so a yes covers only what was shown. Nothing is allowed without that yes: not your own judgement, not an agent's, not a standing answer, and no answer is a no. On a yes, append one line, `<id> <the reason; approved by the user>`, to the lane's allow file and run the check again. The allow file is yours: keep it outside every checkout, next to the feedback file (the folder of `feedback.sh path`, named `<session>-<lane>.allow`), never in a brief for the implementer, and record its path with `lane.sh note --lane L --ref <path>`. On a no, send the finding back to the implementer to restore the text. An id covers the old and the new text, so a later push that changes either needs a new yes. The pull request opens only on `GUARD PASS` and a passed review, and its body lists each allowed change with its general reason (give them to the implementer for the body).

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
| A done criterion beyond the pattern's ("done = merged to main and this window runs the new plugin version": reinstall, restart the panel, confirm) | `lane.sh done-extra --lane L --text "<criterion>"`; once checked: `lane.sh done-extra --lane L --met <n>`. A lane is done only when these are met too |
| A follow-up prompt sent to a node, scope added to a running lane, its brief or report path | `lane.sh note --lane L [--node N] [--ref <path>] --text "<what was sent or added>"`; a new piece of work also opens a goal ("Phase goals" in section 3) |

Remove what no longer holds (`session.sh del --list <list> --id <n>`). Never store a token, password or key: the scripts refuse text that looks like one; write where it lives (an environment variable's name, a file path) instead. `session.sh show` prints the file.

## Measuring

When the user asks how the lanes went overall, run `bash "../../scripts/measure.sh" --repo <dir>` for each repository and print it in a code block: per lane the outcome, minutes, retries, questions and failures; totals per pattern. Point out what stands out (a pattern that always needs the user, retries that run out) and let the user decide what to change.

## Rules

1. Patterns and roles decide the shape; scripts decide what is ready and what was recorded; you route, start, check and relay.
2. Never trust "done" from an agent: check the evidence, then record it.
3. Retry only through `lane.sh retry`. At the limit, ask.
4. Every question from an agent and every decision goes to the user at once, quoted exactly, labelled with lane and node. The only exceptions: a standing answer or approval they gave, and what the `settings` skill (`afk`) lets you decide while AFK is on, recorded with `decide.sh` before you act.
5. Every lane-file write goes through `lane.sh`. Never edit a lane file by hand, never let a lane's agent touch it.
6. One writer per lane: never start two agents with write access in the same lane checkout.
7. A lane never starts another lane.
8. With the feedback loop on, nothing bound for a repository carries a detail of a task: an improvement lane gets only the lessons of its own target (the plugin, or one repository's documentation) that passed `feedback.sh`, and its commits and pull request pass `feedback.sh sanitize`.
