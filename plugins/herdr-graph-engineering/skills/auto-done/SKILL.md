---
name: auto-done
description: Disposes of a finished lane's agent without asking, so the lane shows DONE (off by default). Use for 'turn auto-done on'.
allowed-tools: Bash, AskUserQuestion
---

# Auto-done

An alias: run the `settings` skill (OpenCode names it `settings`) with `auto-done` and the argument, `$ARGUMENTS` (a client that leaves that placeholder as it is: take it from the user's message). The settings skill holds the table and every rule of this setting.
