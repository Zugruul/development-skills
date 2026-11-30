---
name: ignore-ci-gates
description: Turns ignore-ci on or off for the graph engineering orchestrator, for the repositories, this session or one lane - while it is on, a failed or running GitHub CI check does not stop auto-merge; the lane's local gate stays the gate. Use for '/herdr-graph-engineering:ignore-ci-gates on', '/herdr-graph-engineering:ignore-ci-gates off', 'ignore CI for this lane'. Requires jq, yq and git.
allowed-tools: Bash, AskUserQuestion
---

# Ignore CI

An alias: run the `settings` skill (OpenCode names it `settings`) with `ignore-ci` and the argument, `$ARGUMENTS` (a client that leaves that placeholder as it is: take it from the user's message). The settings skill holds the table and every rule of this setting.
