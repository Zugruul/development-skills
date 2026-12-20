---
name: artifact-proofs
description: Turns artifact-proofs on or off for the graph engineering orchestrator (off by default), for this session, one repository, one lane type or one lane, with optional extra instructions - while it is on, a lane agent attaches the proof of its change (a screenshot, a browser-check capture, a benchmark, a test log, a coverage report) to its pull request as GitHub pull request artifacts. Use for '/herdr-graph-engineering:artifact-proofs on', '/herdr-graph-engineering:artifact-proofs off', '/herdr-graph-engineering:artifact-proofs status', 'attach screenshots to the PR', 'set up pull request artifacts'. Requires jq, yq and git; gh with the gh-pr-artifact extension for uploads.
allowed-tools: Bash, AskUserQuestion
---

# Artifact proofs

An alias: run the `settings` skill (OpenCode names it `settings`) with `artifact-proofs` and the argument, `$ARGUMENTS` (a client that leaves that placeholder as it is: take it from the user's message). The settings skill holds the table and every rule of this setting.

If this skill folder is a symlink (an install by the repository's `./install-skills.sh`), take `../../` from the folder it links to (`cd -P <this skill folder> && pwd` prints it); paths are relative to this `SKILL.md`. For `setup`, run `bash "../../scripts/artifact-proofs.sh" setup [--pr <pull request url>]` and show its lines as they are. It only reads: never install the extension and never change a GitHub setting for the user.
