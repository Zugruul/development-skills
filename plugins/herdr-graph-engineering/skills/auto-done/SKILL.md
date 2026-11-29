---
name: auto-done
description: Turns auto-done on or off for the graph engineering orchestrator (off by default), for this session, one repository or one lane - while it is on, a finished lane's agent is disposed of without asking and the lane shows DONE. Use for '/herdr-graph-engineering:auto-done on', '/herdr-graph-engineering:auto-done off', 'turn auto-done on for this lane'. Requires jq, yq and git.
allowed-tools: Bash, AskUserQuestion
---

# Auto-done: on or off

**Clients.** If this skill folder is a symlink (an install by the repository's `./install-skills.sh`), take `../../` from the folder it links to (`cd -P <this skill folder> && pwd` prints it). Only Claude Code fills in the argument placeholder: in a client that leaves that placeholder as it is, take the argument from the user's message. Where this skill says AskUserQuestion, use your client's question tool: AskUserQuestion in Claude Code, `question` in OpenCode, `request_user_input` in Codex when it is offered. Without a question tool (Codex by default), ask in plain text with lettered options, end your turn and wait.

Paths are relative to this `SKILL.md`; the scripts are in `../../scripts/`. The argument is `$ARGUMENTS`.

Auto-done is **off by default**, and a new orchestrator session starts off. **Only this command changes it.** Never turn it on from other words, from AFK or from another toggle.

## Set it

1. Read the argument: `on` or `off` (or `status`), and optionally a scope: `session`, `repo` (or a repository path), or `lane <name>`.
2. If it lacks `on`/`off`, or `on` lacks a scope, ask with one AskUserQuestion dialog (without a question tool, ask in plain text and wait). Question 1: "Auto-done?" with **Off** first, then **On**. Question 2: "For what?" with "One lane" (name them), "This repository", "This whole session". No answer means off. `status` asks nothing.
3. Run it. The session is what `bash "../../scripts/session.sh" find --pane "$HERDR_PANE_ID"` prints (nothing: `graph`).

| Choice | Command |
| --- | --- |
| this session | `bash "../../scripts/session.sh" autodone on --session <session>` |
| one repository | `... autodone on --repo <dir> --session <session>` |
| one lane | `... autodone on --repo <dir> --lane <lane> --session <session>` |
| off for one repository or lane | the same with `off`; it wins over a wider "on" |
| off for everything | `... autodone off --session <session>` |
| status | `... autodone status [--repo <dir> --lane <lane>] --session <session>` |

4. Say in one line what is on or off.

## What on means

`bash "../../scripts/cleanup.sh" check` then runs `dispose.sh` for a lane that is recorded done and ready (its pull request merged or its review posted, the checkout clean and pushed). It records each agent's kind and session id, closes its pane and records the disposal for the user (`decide.sh digest`). It never disposes of a working or blocked agent, or an adopted one, and never removes a worktree (that is auto-close).

With auto-done off, ask the user, and only on their yes run `bash "../../scripts/dispose.sh" --lane L --repo R --yes`.
