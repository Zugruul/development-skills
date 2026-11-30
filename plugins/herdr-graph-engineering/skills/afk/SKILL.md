---
name: afk
description: Turns AFK mode on or off for the graph engineering orchestrator (off by default) - while it is on, the orchestrator decides the safe things itself, records each one, keeps the other lanes moving, parks what must wait, and shows what it decided when you return. Use for '/herdr-graph-engineering:afk on', '/herdr-graph-engineering:afk off', '/herdr-graph-engineering:afk status'. Requires jq, yq and git.
allowed-tools: Bash, AskUserQuestion
---

# AFK

An alias: run the `settings` skill (OpenCode names it `settings`) with `afk` and the argument, `$ARGUMENTS` (a client that leaves that placeholder as it is: take it from the user's message). The settings skill holds the table and every rule of this setting.
