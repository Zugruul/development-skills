---
name: auto-resolve-conflicts
description: On a conflict with a merged base, the lane's agent gets one brief to merge or rebase, resolve, run the gate and push (off by default).
allowed-tools: Bash, AskUserQuestion
---

# Auto-resolve conflicts

An alias: run the `settings` skill (OpenCode names it `settings`) with `auto-resolve-conflicts` and the argument, `$ARGUMENTS` (a client that leaves that placeholder as it is: take it from the user's message). The settings skill holds the table and every rule of this setting.

The method is `merge` unless the user names `--method rebase` for that scope. Rebase rewrites the lane branch, so the implementer pushes with `--force-with-lease`: never choose it for the user.
