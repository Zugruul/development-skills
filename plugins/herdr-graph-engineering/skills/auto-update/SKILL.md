---
name: auto-update
description: Updates the installed plugins when a pull request merges in the repository they come from, then reloads and wakes each idle orchestrator (off).
allowed-tools: Bash, AskUserQuestion
---

# Auto-update

An alias: run the `settings` skill (OpenCode names it `settings`) with `auto-update` and the argument, `$ARGUMENTS` (a client that leaves that placeholder as it is: take it from the user's message). The settings skill holds the table and every rule of this setting.
