---
name: preferred-agents
description: Limits which agent kinds the engine uses (claude, codex, opencode, agy), by default and per scenario, per session, repository or lane.
allowed-tools: Bash, AskUserQuestion
---

# Preferred agents

An alias: run the `settings` skill (OpenCode names it `settings`) with `preferred-agents` and the argument, `$ARGUMENTS` (a client that leaves that placeholder as it is: take it from the user's message). The settings skill holds the table, the grammar (`claude only`, `claude except review`, `claude; review: codex`, `claude; second-opinion: any other`), the registered commands (`claude-unsloth`) and every rule of this setting.
