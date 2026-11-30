---
name: auto-close
description: Turns auto-close on or off for the graph engineering orchestrator (off by default), for this session, one repository or one lane - while it is on, a DONE lane's worktree is removed without asking and the lane moves to CLOSED. Use for '/herdr-graph-engineering:auto-close on', '/herdr-graph-engineering:auto-close off', 'turn auto-close on for this lane'. Requires jq, yq and git.
allowed-tools: Bash, AskUserQuestion
---

# Auto-close

An alias: run the `settings` skill (OpenCode names it `settings`) with `auto-close` and the argument, `$ARGUMENTS` (a client that leaves that placeholder as it is: take it from the user's message). The settings skill holds the table and every rule of this setting.
