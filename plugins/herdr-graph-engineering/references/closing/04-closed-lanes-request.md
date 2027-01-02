## Closed lanes request

The CLOSED section of the graph panel has `[remove all]` (`X`), `[remove some]` (`K`) and `[configure]` (`C`) at its bottom right. The first click shows a red `[confirm?]`; the second click sends one message to one live orchestrator (the one in the panel's own tab, else the owner of the newest CLOSED lane, else the others by name). The message has a fixed size, no repository path and no lane name:

```
Closed lanes request v1
request: remove-all | remove-some | configure
at: <the time of the second click; information only>
snapshot: sha256:<hash> (<n> lanes, <m> repositories: every CLOSED lane of the view)
closed-keep seen: smallest <N|all>, largest <N|all>
commands:
  list:    lane.sh clear-closed --every-repo --list
  all:     lane.sh clear-closed --every-repo --all --expect-snapshot <hash>
  keep:    session.sh setting closed-keep <N|all> [--repo R]
Follow "Closed lanes request" in references/closing.md.
```

Treat it as the user's own request. The scripts are in `../../scripts/`.

`[dispose all worktrees]` (`W`), beside these buttons, sends no request: the panel itself runs `engine.sh dispose-worktree --lane L --repo R --yes` for each closed lane with a kept worktree. Every lane stays in CLOSED. When the user asks for the same in the chat, run that command for each closed lane whose `kept_worktrees` in `view.json` is more than 0; never `lane.sh clear-closed`, which removes lanes from the list.

**The snapshot.** One line `<root>\t<lane>\t<close_id>` per CLOSED lane of the view, sorted bytewise, then the SHA-256 of the lines (each with its newline), lower-case hex; the empty set has the hash of the empty string. `close_id` is the id of one close (written when the lane closes; the engine gives one to an older closed lane). `lane.sh clear-closed` builds the same hash from the lane files (`src/common.sh` `snapshot_hash`; `tests/fixtures/closed-snapshot` holds lines and their hash). A lane closed after the view, a lane replaced by another of the same name, a lane cleared or restored, or another set of repositories gives another hash: then nothing is cleared.

**Counts.** Every count you show comes from a `--dry-run` of the exact command the option runs: its `REPO <repo> <count>` lines and `TOTAL <count> SNAPSHOT <hash>`. Do no arithmetic of your own. Run the chosen option with `--expect-snapshot <that hash>`, so it removes exactly the lanes you showed. `SNAPSHOT DIFFERS` (it prints the counts now), `NO CLOSE ID <repo> <lane>` and `LOCK BUSY <repo>` exit 6 and clear nothing.

**`remove-all`.** The user confirmed twice in the panel: run the `all` command of the message as it is, with no new question. On exit 6, nothing was cleared: run `lane.sh clear-closed --every-repo --all --dry-run`, show the panel's total and the count per repository now, and ask: "Remove the lanes there are now, or cancel?". A yes runs `--all --expect-snapshot <the new dry run's hash>`. On exit 1, each `NOT CLEARED <repo> <lane>: <reason>` lane stays in CLOSED: tell the user which ones and why; only the `CLEARED` lines were removed.

**`remove-some`.** Run the `list` command, then one dry run per option, then ask one question:

1. "The oldest N of all, so 25 stay": `--every-repo --oldest <total - 25>` (one list over all repositories by close time); show its split per repository.
2. The same with 100 staying, when the total is past 100.
3. "Closed more than 7 days ago": `--every-repo --older-than 7`, with its split.
4. "Only in one repository": ask which, then show that repository's own dry runs (`--repo R`).
5. "Pick by name": the list, oldest first; `--repo R --lanes a,b`, one call per repository.
6. "Cancel".

**`configure`.** The keep limit is per repository. Ask the scope first: "This repository (R)" (recommended) or "My default for every repository with no value of its own" (name those repositories). Then ask "Keep at most how many CLOSED lanes per repository?" with `25`, `50`, `100`, `all (default)` and another number. For each option show the effect from `lane.sh clear-closed --repo R --keep N --dry-run` on each repository the scope covers: removed per repository, the total removed, the total that stays. Leave a repository with its own value out of a user-default question, and name it ("keeps its own 50"). Then run `session.sh setting closed-keep <N|all> [--repo R]`. Each tick then clears the oldest closed lanes past N of each repository (`WARN closed-keep: ...` when it cannot). `all` clears nothing.

Each answer says once: the lane file moves to `closed/cleared/`; `restore.sh` cannot bring it back; a manual move back to `closed/` can. Branches, pull requests, reports and open lanes are never touched.

Ask with your client's question tool: `AskUserQuestion` (Claude Code), `request_user_input` where it is offered, else plain text with lettered options (Codex), `question` (OpenCode). Without a question tool, ask in plain text, end your turn and wait.

