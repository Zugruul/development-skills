---
name: preferred-agents
description: Limits which agent kinds (claude, codex, opencode, agy, ...) the graph engineering engine uses, by default and per scenario (impl, review, plan, investigate, monitor, second-opinion, a role or a lane type), for this session, one repository or one lane - every installed kind by default. Use for '/herdr-graph-engineering:preferred-agents claude only', '/herdr-graph-engineering:preferred-agents claude except review', '/herdr-graph-engineering:preferred-agents claude; review: codex', '/herdr-graph-engineering:preferred-agents status', '/herdr-graph-engineering:preferred-agents clear'. Requires jq, yq and git.
allowed-tools: Bash, AskUserQuestion
---

# Preferred agents

An alias: run the `settings` skill (OpenCode names it `settings`) with `preferred-agents` and the argument, `$ARGUMENTS` (a client that leaves that placeholder as it is: take it from the user's message). The settings skill holds the table, the grammar (`claude only`, `claude except review`, `claude; review: codex`, `claude; second-opinion: any other`), the registered commands (`claude-unsloth`) and every rule of this setting.
