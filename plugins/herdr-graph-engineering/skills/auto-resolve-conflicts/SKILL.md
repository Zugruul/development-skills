---
name: auto-resolve-conflicts
description: Turns auto-resolve-conflicts on or off for the graph engineering orchestrator (off by default), for this session, one repository, one lane type or one lane, with a method (merge, the default, or rebase) and optional extra instructions - while it is on, when another pull request merges and a lane's open pull request conflicts with its base, the agent that owns that pull request gets one brief to merge or rebase the latest base, resolve, run the gate and push. Use for '/herdr-graph-engineering:auto-resolve-conflicts on', '/herdr-graph-engineering:auto-resolve-conflicts on --method rebase', '/herdr-graph-engineering:auto-resolve-conflicts off', '/herdr-graph-engineering:auto-resolve-conflicts status', 'fix PR conflicts by themselves'. Requires jq, yq and git.
allowed-tools: Bash, AskUserQuestion
---

# Auto-resolve conflicts

An alias: run the `settings` skill (OpenCode names it `settings`) with `auto-resolve-conflicts` and the argument, `$ARGUMENTS` (a client that leaves that placeholder as it is: take it from the user's message). The settings skill holds the table and every rule of this setting.

The method is `merge` unless the user names `--method rebase` for that scope. Rebase rewrites the lane branch, so the implementer pushes with `--force-with-lease`: never choose it for the user.
