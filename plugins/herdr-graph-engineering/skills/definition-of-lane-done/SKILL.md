---
name: definition-of-lane-done
description: Sets what done means for graph engineering lanes - for this session, this repository (private or committed for the team) or all repositories - with a short dialog that ends in done.sh. Use for '/herdr-graph-engineering:definition-of-lane-done', 'lanes are done when merged', 'require the review bot', 'show the definition of done'. Requires jq, yq and git.
allowed-tools: Bash, AskUserQuestion
---

# Definition of lane done

**Clients.** If this skill folder is a symlink (an install by the repository's `./install-skills.sh`), take `../../` from the folder it links to (`cd -P <this skill folder> && pwd` prints it). Only Claude Code fills in the argument placeholder: in a client that leaves that placeholder as it is, take the argument from the user's message. Where this skill says AskUserQuestion, use your client's question tool: AskUserQuestion in Claude Code, `question` in OpenCode (write each option's YAML in the text before it), `request_user_input` in Codex when it is offered. Without a question tool (Codex by default), ask in plain text with lettered options and the YAML above them, end your turn and wait.

The argument is `$ARGUMENTS`: `show`, `set` or `clear`. The levels, the format and the defaults are the `done` row of the `settings` skill's table; this skill holds no rule of its own.

1. Run `bash "../../scripts/done.sh" show --repo <dir>`: the definition in force and its level. For `show`, say it and stop.
2. Ask in one AskUserQuestion dialog, one decision per question, recommended first, each option with a preview of the resulting YAML:
   - "For what?": This repository, private (recommended) | This session | This repository, committed for the team | All my repositories
   - "Done when?": PR merged into the default branch | PR open and ready | Draft PR
   - "Reviews?": Adversarial review until clean, 3 rounds, another kind (recommended) | None | 1 round
   - "Bot approval?" (several may be chosen): the bot accounts that reviewed recent pull requests, then None
3. Only when needed, a second dialog: "Merged into?" (the default branch first, or another) and "Anything else?" (No first, or a custom text, then before or after the merge).
4. Show the final YAML. On yes, write it to a file and run `bash "../../scripts/done.sh" set --level session|repo|team|user --file <file> --repo <dir>`. For the team level ask once more, then add `--confirm`; the user commits the file. To clear a level: `done.sh clear --level <level>`.

Only this skill and the lane-type question write a definition: never from AFK or from other words. A running lane keeps its definition until the user runs `done.sh reapply --lane L`. A DONE lane is not reapplied: to merge its open pull request on the user's word, `merge.sh run --lane L --words "<their words>"`.
