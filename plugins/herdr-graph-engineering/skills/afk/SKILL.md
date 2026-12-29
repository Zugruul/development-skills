---
name: afk
description: Turns AFK mode on or off for the graph engineering orchestrator (off by default) - while it is on, nobody is here: the orchestrator works every lane to its end, opens no dialog, puts what only you can do under NEEDS YOU to wait for you, and shows the digest when you return. Use for '/herdr-graph-engineering:afk on', '/herdr-graph-engineering:afk off', '/herdr-graph-engineering:afk status'. Requires jq, yq and git.
allowed-tools: Bash, AskUserQuestion
---

# AFK

An alias: run the `settings` skill (OpenCode names it `settings`) with `afk` and the argument, `$ARGUMENTS` (a client that leaves that placeholder as it is: take it from the user's message). The settings skill holds the table and every rule of this setting.
