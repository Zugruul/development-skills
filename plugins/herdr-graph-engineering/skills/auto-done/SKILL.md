---
name: auto-done
description: Turns auto-done on or off for the graph engineering orchestrator (off by default), for this session, one repository or one lane - while it is on, a finished lane's agent is disposed of without asking and the lane shows DONE. Use for '/herdr-graph-engineering:auto-done on', '/herdr-graph-engineering:auto-done off', 'turn auto-done on for this lane'. Requires jq, yq and git.
allowed-tools: Bash, AskUserQuestion
---

# Auto-done

An alias: run the `settings` skill (OpenCode names it `settings`) with `auto-done` and the argument, `$ARGUMENTS` (a client that leaves that placeholder as it is: take it from the user's message). The settings skill holds the table and every rule of this setting.
