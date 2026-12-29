---
name: auto-open-files
description: Opens the files a question is about right before the orchestrator asks it (on by default, at most 4, never under AFK). Use for 'show me the files'.
allowed-tools: Bash, AskUserQuestion
---

# Auto-open files

An alias: run the `settings` skill (OpenCode names it `settings`) with `auto-open-files` and the argument, `$ARGUMENTS` (a client that leaves that placeholder as it is: take it from the user's message). The settings skill holds the table and every rule of this setting.
