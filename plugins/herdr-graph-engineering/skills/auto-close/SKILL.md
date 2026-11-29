---
name: auto-close
description: Turns auto-close on or off for the graph engineering orchestrator (off by default), for this session, one repository or one lane - while it is on, a DONE lane's worktree is removed without asking and the lane moves to CLOSED. Use for '/herdr-graph-engineering:auto-close on', '/herdr-graph-engineering:auto-close off', 'turn auto-close on for this lane'. Requires jq, yq and git.
allowed-tools: Bash, AskUserQuestion
---

# Auto-close: on or off

**Clients.** If this skill folder is a symlink (an install by the repository's `./install-skills.sh`), take `../../` from the folder it links to (`cd -P <this skill folder> && pwd` prints it). Only Claude Code fills in the argument placeholder: in a client that leaves that placeholder as it is, take the argument from the user's message. Where this skill says AskUserQuestion, use your client's question tool: AskUserQuestion in Claude Code, `question` in OpenCode, `request_user_input` in Codex when it is offered. Without a question tool (Codex by default), ask in plain text with lettered options, end your turn and wait.

Paths are relative to this `SKILL.md`; the scripts are in `../../scripts/`. The argument is `$ARGUMENTS`.

Auto-close is **off by default**, and a new orchestrator session starts off. **Only this command changes it.** Never turn it on from other words, from AFK or from another toggle.

## Set it

1. Read the argument: `on` or `off` (or `status`), and optionally a scope: `session`, `repo` (or a repository path), or `lane <name>`.
2. If it lacks `on`/`off`, or `on` lacks a scope, ask with one AskUserQuestion dialog (without a question tool, ask in plain text and wait). Question 1: "Auto-close?" with **Off** first, then **On**. Question 2: "For what?" with "One lane" (name them), "This repository", "This whole session". No answer means off. `status` asks nothing.
3. Run it. The session is what `bash "../../scripts/session.sh" find --pane "$HERDR_PANE_ID"` prints (nothing: `graph`).

| Choice | Command |
| --- | --- |
| this session | `bash "../../scripts/session.sh" autoclose on --session <session>` |
| one repository | `... autoclose on --repo <dir> --session <session>` |
| one lane | `... autoclose on --repo <dir> --lane <lane> --session <session>` |
| off for one repository or lane | the same with `off`; it wins over a wider "on" |
| off for everything | `... autoclose off --session <session>` |
| status | `... autoclose status [--repo <dir> --lane <lane>] --session <session>` |

4. Say in one line what is on or off.

## What on means

`bash "../../scripts/cleanup.sh" check` then removes the worktree of a DONE lane (its agent disposed of) and closes the lane, only when every removal check of an AFK removal holds: a merged pull request lane, every node and extra criterion done, a clean and pushed checkout, no ignored file that is not build output, no other agent or lane in it, no open question. Never `--force`; the branch is kept; each removal is recorded for the user (`decide.sh digest`). Otherwise it prints `AUTOCLOSE WAIT` with the reason and asks the cleanup question as usual. `bash "../../scripts/restore.sh" --lane L --repo R` (the panel's `[restore]`) brings a closed lane back with its worktree and its agent.

With auto-close off, a worktree is removed only on the user's yes (`cleanup.sh`).
