# Keep state outside the chat

<!-- Read by the orchestrator when the orchestrate skill points here, as it writes a fact down. Paths are written ../../scripts/ as in the skills. -->

This chat will be compacted. In a summary, write a start command with `<type>`, never with a real type. Write down **when it happens** what Herdr, git and lane files do not show:

| Fact | Write it with |
| --- | --- |
| Something **only the user** can do: a slash command (`/reload-plugins`, `/compact`), a restart | `session.sh add --list needs --person access --title "<a few words>" --text "<what, and why>" [--prompt "<exact text>"]...` |
| Their step **in a pane** (a password) | Only `terminal.sh add` or `setup.sh open` |
| A standing answer or approval that has no file of its own (new worktrees except a new repository or an unseen gate, an agent limit, how the user wants reports) | `bash "../../scripts/session.sh" add --list standing --text "<the answer, in the user's words>"` |
| A standing kind for a role, or a standing answer to a startup dialog (folder trust, monorepo imports) | A standing kind choice stays with `kind.sh --remember` (`<scratch>/graph-kinds`), dialog answers in `<scratch>/graph-dialogs` (sections 3, 4); `resume.sh` prints both |
| Work that waits (at the agent limit, after another lane merges, until the user says so), with its prepared brief | A queued lane, after the user approved it as any new lane: `lane.sh new ... --queued --after <condition> --brief <brief file>`; the engine starts it when the condition holds (`running/08-orchestrator-start.md`) |
| A server you start | `servers.sh run` (chat rule 4) |
| A long task; a password, secret, sign-in or YES | `orchestrator-needs.md` (above), "Where a task runs" |
| A lane renamed | `lane.sh rename --lane <old> --to <new>; session.sh add --list renames --lane <new> --text "<old> renamed to <new>"` |
| AFK, auto-merge and auto-update | only their skills (`session.sh afk`, `automerge`, `autoupdate`) |
| what you decided | `decide.sh` (`add`, `digest`, `seen`) |
| A user decision about the session; a scratch file or pull request of no lane | `session.sh add --list notes --text ...` / `session.sh add --list files --ref <path or url> --text ...` |
| A done criterion beyond the pattern's ("merged, and the new plugin version runs here") | `lane.sh done-extra --lane L --text "<criterion>"` (`--after-merge`: work after the merge; holds the lane open); once checked: `--met <n>`. A plain one reopens a DONE lane. Done needs them met, unless a merge with nothing planned after it supersedes them ([closing](closing.md), close-on-merge) |
| A pull request of the lane in another repository, or one the lane works on | `lane.sh pr --lane L --add <PR URL>` (`--remove` drops it), never only a note. `RESULT: pass <sha> <PR URL>` attaches it already. Never makes the lane merged or done (`view-contract/07-the-standup-archive.md`) |
| A follow-up prompt sent to a node, scope added to a running lane, its brief or report path | `lane.sh note --lane L [--node N] [--ref <path>] --text "<what was sent or added>"`; new work or new scope (`--goal`) opens a goal ("Phase goals", section 3); new scope also: `lane.sh standup add --type scope --by orchestrator` (standup skill; also `standup title` at lane start) |

Remove what no longer holds (`session.sh del --list <list> --id <n>`). Never store a token, password or key: write where it lives (a variable, a file).