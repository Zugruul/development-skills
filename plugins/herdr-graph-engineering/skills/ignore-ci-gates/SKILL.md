---
name: ignore-ci-gates
description: Turns ignore-ci on or off for the graph engineering orchestrator, for the repositories, this session or one lane - while it is on, a failed or running GitHub CI check does not stop auto-merge; the lane's local gate stays the gate. Use for '/herdr-graph-engineering:ignore-ci-gates on', '/herdr-graph-engineering:ignore-ci-gates off', 'ignore CI for this lane'. Requires jq, yq and git.
allowed-tools: Bash, AskUserQuestion
---

# Ignore CI gates: on or off

**Clients.** If this skill folder is a symlink (an install by the repository's `./install-skills.sh`), take `../../` from the folder it links to (`cd -P <this skill folder> && pwd` prints it). Only Claude Code fills in the argument placeholder: in a client that leaves that placeholder as it is, take the argument from the user's message. Where this skill says AskUserQuestion, use your client's question tool: AskUserQuestion in Claude Code, `question` in OpenCode, `request_user_input` in Codex when it is offered. Without a question tool (Codex by default), ask in plain text with lettered options, end your turn and wait.

The argument is `$ARGUMENTS`: `on`, `off` or `status`, and a scope: `repo` (or a repository path), `session`, or `lane <name>`. Without a scope, ask "For what?" with "One lane" first, then "This repository", "This whole session". Then run `bash "../../scripts/session.sh" setting ignore-ci <on|off|status> [--repo <dir> [--lane <lane>]]` and say in one line what is on.

It changes only this plugin's merge check (`src/ci.sh`). A check that GitHub itself requires (branch protection or a ruleset) still applies: GitHub refuses the merge, and the lane asks you. A job GitHub never started over billing counts as skipped without this setting.
