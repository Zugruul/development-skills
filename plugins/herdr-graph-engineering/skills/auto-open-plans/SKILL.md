---
name: auto-open-plans
description: Turns auto-open-plans on or off for the graph engineering orchestrator (off by default), for this session, one repository or one lane - while it is on, a lane's finished plan opens in the browser once per revision as soon as its NEEDS YOU item is recorded, never while AFK is on. Use for '/herdr-graph-engineering:auto-open-plans on', '/herdr-graph-engineering:auto-open-plans off', '/herdr-graph-engineering:auto-open-plans status', 'open plans in my browser'. Requires jq, yq and git.
allowed-tools: Bash, AskUserQuestion
---

# Auto-open plans

An alias: run the `settings` skill (OpenCode names it `settings`) with `auto-open-plans` and the argument, `$ARGUMENTS` (a client that leaves that placeholder as it is: take it from the user's message). The settings skill holds the table and every rule of this setting.
