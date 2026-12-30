---
name: artifact-proofs
description: Attaches a lane agent's proof of its change (screenshot, browser capture, benchmark, test log) to its pull request as GitHub artifacts (off).
allowed-tools: Bash, AskUserQuestion
---

# Artifact proofs

An alias: run the `settings` skill (OpenCode names it `settings`) with `artifact-proofs` and the argument, `$ARGUMENTS` (a client that leaves that placeholder as it is: take it from the user's message). The settings skill holds the table and every rule of this setting.

If this skill folder is a symlink (an install by the repository's `./install-skills.sh`), take `../../` from the folder it links to (`cd -P <this skill folder> && pwd` prints it); paths are relative to this `SKILL.md`. For `setup`, run `bash "../../scripts/artifact-proofs.sh" setup [--pr <pull request url>]` and show its lines as they are. It only reads: never install the extension and never change a GitHub setting for the user.
