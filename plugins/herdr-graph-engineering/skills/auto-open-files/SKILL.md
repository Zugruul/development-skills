---
name: auto-open-files
description: Turns auto-open-files on or off for the graph engineering orchestrator (on by default), for this session, one repository or one lane - while it is on, the files a question is about open on your screen right before the orchestrator asks it, at most 4 by themselves, never while AFK is on. Use for '/herdr-graph-engineering:auto-open-files on', '/herdr-graph-engineering:auto-open-files off', '/herdr-graph-engineering:auto-open-files status', 'do not open files by yourself', 'show me the files before you ask'. Requires jq, yq and git.
allowed-tools: Bash, AskUserQuestion
---

# Auto-open files

An alias: run the `settings` skill (OpenCode names it `settings`) with `auto-open-files` and the argument, `$ARGUMENTS` (a client that leaves that placeholder as it is: take it from the user's message). The settings skill holds the table and every rule of this setting.
