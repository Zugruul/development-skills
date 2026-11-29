---
name: afk
description: Turns AFK mode on or off for the graph engineering orchestrator (off by default) - while it is on, the orchestrator decides the safe things itself, records each one, keeps the other lanes moving, parks what must wait, and shows what it decided when you return. Use for '/herdr-graph-engineering:afk on', '/herdr-graph-engineering:afk off', '/herdr-graph-engineering:afk status'. Requires jq, yq and git.
allowed-tools: Bash
---

# AFK: decide while the user is away

**Clients.** If this skill folder is a symlink (an install by the repository's `./install-skills.sh`), take `../../` from the folder it links to (`cd -P <this skill folder> && pwd` prints it). Only Claude Code fills in the argument placeholder: in a client that leaves that placeholder as it is, take the argument from the user's message. Where this skill says AskUserQuestion, use your client's question tool: AskUserQuestion in Claude Code, `question` in OpenCode, `request_user_input` in Codex when it is offered. Without a question tool (Codex by default), ask in plain text with lettered options, end your turn and wait.

Paths are relative to this `SKILL.md`; the scripts are in `../../scripts/`. The argument is `$ARGUMENTS`.

**Only this command turns AFK on or off.** Never ask whether the user is AFK. Never turn it on from their words ("I'm leaving"), from silence, or from a dialog that timed out: say the command instead. The one other way it goes off is their own "no" to "still away?" below.

## The command

| Argument | Run |
| --- | --- |
| `on` | `bash "../../scripts/session.sh" afk on --session <session>` |
| `on` with words | add the matching flags: `tier1` → `--tiers 1`; `cleanup` → `--cleanup` (remove merged worktrees); `lanes=a,b` → `--lanes a,b`; `no-queued` → `--no-queued`; `until=2026-11-27T22:00:00Z` → `--until ...` |
| `off` | `bash "../../scripts/session.sh" afk off --session <session>`, then "When the user is back" |
| `status` or nothing | `bash "../../scripts/session.sh" afk status --session <session>` |

The session is what `bash "../../scripts/session.sh" find --pane "$HERDR_PANE_ID"` prints (nothing: `graph`).

The default scope: tiers 1 and 2, all lanes, queued ideas, **no** worktree removal, until the user returns. Worktree removal is on only when the user typed `cleanup`.

After `on`, show the script's lines as they are, including that AFK cannot answer this chat's own permission prompts (one stops everything; never change permission settings for it). If `notify.sh list --session <session>` says Herdr notifications are off, say that too.

## While AFK is on

- **Record before you act**: `bash "../../scripts/decide.sh" add --tier N --class C --lane L [--node N] --what "..." --why "..." [--source "..."] [--second-opinion FILE] --reversible yes|no|partly --undo "..."`. If it refuses, the thing waits. Be honest about undo: a sent answer or a started agent cannot be unsent.
- For anything that waits, **do not open a question dialog** (it would freeze every lane). First check "Human nodes while AFK and auto-merge are on". Record the question (`lane.sh ask`; a human node under that rule: with `--kind human --source afk-waits`), send `herdr notification show "<lane> needs you" --body "<question>" --sound request`, and keep the other lanes moving.

| Tier 1: alone, recorded | Condition (class) |
| --- | --- |
| Start a ready node | a gate too (`gate.sh --detach`, the approved command), at once; for an agent the standing kind, else the recommended one; a review never by the implementer's kind. A new worktree only under a standing worktree approval (`start-node`) |
| Retry | only through `lane.sh retry`, within its maximum (`retry`) |
| Check and record a result | only after the evidence checks of the orchestrate skill pass (`record-result`) |
| Answer a lane agent's question | only when the answer follows directly from the user's recorded words (idea, note, answer) or a standing answer; quote them in `--source` (`answer`). No quote: it waits |
| Prompt a stopped agent to finish | once per run (`prompt-finish`) |
| Close finished tabs | only what `close-done.sh` allows (`close-tab`) |
| Rerun a gate that `merge.sh` calls stale; the same approved command only | auto-merge on for the lane (`rerun-stale-gate`) |
| Push the lane branch; check and record the **draft** pull request the lane's implementer opened or updated | a plain push only (`push-branch`, `draft-pr`) |
| Decline to post at a human node a poster needs; auto-merge on for the lane (below) | `no-post` |
| Start a queued idea | only if the scope includes queued ideas and a standing worktree approval covers it (`start-queued`) |

| Tier 2: only with a second opinion | Class |
| --- | --- |
| A choice inside the lane checkout that the user's words do not settle and a commit can undo | `choice` |
| Replace a failed or gone agent with another kind; never while the old one may still write | `replace-agent` |
| Rerun a lost gate, or stop a stalled one; the same approved command only | `rerun-gate` |
| Decide a human node that does not post; auto-merge on for the lane (below) | `human-node` |

**The second opinion**: start a fresh read-only agent of another kind. Give it the question, the options and the sources, **not** your preference. Act only if it agrees with you, and save its answer to a file for `--second-opinion`. If you disagree, or no other kind is installed, it waits.

**Tier 3 always waits**, whatever the scope: approve, request changes, mark ready, merge (the one exception is auto-merge, below), force-push; posting or editing anything on a pull request or issue, forwarding review findings, every `human` node and `{human:}` done check (the one exception is the next section, with auto-merge on); deleting or removing a worktree, branch, file or lane (the one exception is the removal below), `lane.sh clear`, discarding changes; anything outside a lane checkout except your own state, scratch and the draft pull request above; secrets, logins, spending, installs, settings; a startup dialog or tool permission prompt with no matching standing answer, and any "always allow"; a new repository, an unseen gate command, running a planner's graph; going past a retry limit, dropping a check, widening scope or AFK's scope, changing a done criterion; adopting an agent; starting an improvement lane; `lane.sh dismiss`.

## Human nodes while AFK and auto-merge are on

While AFK is on and auto-merge is on for the lane, **no human node and no `{human:}` done check makes a lane wait**. This is the whole rule; the other skills point here. `ready.sh` prints `AFK <node>: decide now, ...` for each node it covers. **Decide it at once**, in the same turn: open no dialog, send no "needs you" notification, and do not wait for the user.

| Human node | Decision | Record before you act |
| --- | --- | --- |
| **Posting**: a `poster` needs it (a review or a review stack) | do not post; route each finding to a fix lane. Ask nobody, and take no second opinion | `decide.sh add --tier 1 --class no-post --lane L --node N --reversible yes ...` |
| Any other node, or a `{human:}` done check (no `--node`), whose decision can be undone or does no harm | a second opinion, as below: give it the question, the options and the sources, never your preference | `decide.sh add --tier 2 --class human-node --lane L [--node N] --second-opinion FILE --reversible yes ...` |

Then record the node: yes is `lane.sh node --lane L --node N --status done --result pass`, no is `--result fail`. A question already open on it: answer it with `lane.sh answer` first.

- **Do not post**: record the node `--result fail`, so its posts are skipped. Send each finding to the agent that owns the reviewed pull request (`review-owner.sh --pr <url>`), as the orchestrate skill's "Reviews" step 8 does after a yes, without asking. With no live owner, start a fix lane with the findings file as its brief when the scope has queued ideas and a standing worktree approval covers it; else queue it (`session.sh add --list queued`). Record `forwarded` for what was sent. The review lane then finishes and its tabs close.
- **It still waits** when the second opinion disagrees, no other kind is installed, the decision cannot be undone, it needs something that stays tier 3 (posting or editing anything on a pull request or issue is never decided this way), or tier 2 is outside the scope. Say so: `lane.sh ask --lane L --node N --kind human --source afk-waits --text "<question, and why it waits>"`. The lane then shows under NEEDS YOU. Until then, `status.sh` and the panel show it as moving.
- `close-done.sh` closes the reviewer tabs as soon as each draft is recorded as a file (`--ref <path>`): the second opinion and the fix lane read the files.

**Merged lanes.** Auto-merge is separate from AFK (the `auto-merge` skill): when it is on for a lane, `bash "../../scripts/merge.sh" run --lane L --repo R` merges after its own checks and records it; run its sweep as that skill says. When the scope has worktree removal and a cleanup question is waiting, `bash "../../scripts/cleanup.sh" run --afk --lane L --repo R` removes the worktree only if all of its nine checks hold, and records it; on `AFK WAIT` the lane waits for the user.

These are written rules: no hook blocks a command. Follow them exactly.

## When the user is back

A message that is really theirs while AFK is on (the hook adds a reminder; the watcher's `graph:` messages, agents' output and other sessions never count; a panel answer is theirs):

1. Show `bash "../../scripts/decide.sh" digest --session <session>` first, the table as it is.
2. Ask "still away?" in one AskUserQuestion: "Yes, stay AFK" or "No, I'm back". Under yes, do what they asked and stay on.
3. On no, or on `/herdr-graph-engineering:afk off`: `session.sh afk off`, show the digest if not shown, `decide.sh seen`, then ask what waited, as the orchestrate skill's "When an event arrives" says.
