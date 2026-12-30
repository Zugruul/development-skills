---
name: auto-merge
description: Lets the orchestrator merge a lane's pull request once its gate and reviews pass (off by default); off, a finished lane is ready to merge.
allowed-tools: Bash, AskUserQuestion
---

# Auto-merge

An alias: run the `settings` skill (OpenCode names it `settings`) with `auto-merge` and the argument, `$ARGUMENTS` (a client that leaves that placeholder as it is: take it from the user's message). The settings skill holds the table and every rule of this setting.
