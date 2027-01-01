---
name: ignore-ci-gates
description: A failed or running GitHub CI check does not stop auto-merge; the lane's local gate stays the gate (per repository, session or lane).
allowed-tools: Bash, AskUserQuestion
---

# Ignore CI

An alias: run the `settings` skill (OpenCode names it `settings`) with `ignore-ci` and the argument, `$ARGUMENTS` (a client that leaves that placeholder as it is: take it from the user's message). The settings skill holds the table and every rule of this setting: the local gate stays the gate, agents do not wait for CI, `pr-ci.sh --wait` ends at once, and an `off` of a repository or a lane that still wins is shown as a `WARNING`.
