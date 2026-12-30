---
name: auto-close
description: Removes a DONE lane's worktree without asking and moves it to CLOSED (off by default, per session, repository or lane). Use for 'turn auto-close on'.
allowed-tools: Bash, AskUserQuestion
---

# Auto-close

An alias: run the `settings` skill (OpenCode names it `settings`) with `auto-close` and the argument, `$ARGUMENTS` (a client that leaves that placeholder as it is: take it from the user's message). The settings skill holds the table and every rule of this setting.
