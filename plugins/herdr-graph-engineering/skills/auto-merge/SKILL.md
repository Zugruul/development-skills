---
name: auto-merge
description: Turns auto-merge on or off for the graph engineering orchestrator (off by default), for this session, one repository or one lane - while it is on, the orchestrator may merge a lane's pull request after its gate and reviews pass; while it is off, a finished lane is reported as ready to merge. Use for '/herdr-graph-engineering:auto-merge on', '/herdr-graph-engineering:auto-merge off', 'turn auto-merge on for this lane'. Requires jq, yq, git and gh.
allowed-tools: Bash, AskUserQuestion
---

# Auto-merge

An alias: run the `settings` skill (OpenCode names it `settings`) with `auto-merge` and the argument, `$ARGUMENTS` (a client that leaves that placeholder as it is: take it from the user's message). The settings skill holds the table and every rule of this setting.
