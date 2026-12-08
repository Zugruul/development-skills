---
name: auto-update
description: Turns auto-update on or off for the graph engineering orchestrator (off by default), for this session or one repository - while it is on, a pull request that merges in the repository the installed plugins come from updates the plugins at once for Claude Code, Herdr, Codex and OpenCode, and types /reload-plugins into each idle Claude Code orchestrator, then wakes it so it resumes. Use for '/herdr-graph-engineering:auto-update on', '/herdr-graph-engineering:auto-update off', '/herdr-graph-engineering:auto-update status', 'update yourself as changes land'. Requires jq, yq and git.
allowed-tools: Bash, AskUserQuestion
---

# Auto-update

An alias: run the `settings` skill (OpenCode names it `settings`) with `auto-update` and the argument, `$ARGUMENTS` (a client that leaves that placeholder as it is: take it from the user's message). The settings skill holds the table and every rule of this setting.
