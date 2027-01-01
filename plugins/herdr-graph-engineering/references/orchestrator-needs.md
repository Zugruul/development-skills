# When the orchestrator needs the user itself

<!-- Read by the orchestrator when the orchestrate skill points here, section "When you need the user yourself". Paths are written ../../scripts/ as in the skills. -->

You cannot type your own client's slash commands (`/reload-plugins`, `/compact`) or restart yourself, and a line in this chat is easy to miss. Whenever you need the user for such a thing, and a reason of [needs-person.md](needs-person.md) fits, **record it as well as saying it**:

```bash
bash "../../scripts/session.sh" add --list needs --person access --title "Reload the plugins" --text "Reload the plugins so the new version runs" --prompt "/reload-plugins"
```

Name the reason before you add a need (`--person`). No reason fits: decide it yourself. With AFK on the item is the same: it waits under NEEDS YOU, and you open no dialog for it.

Say it TL;DR first: one line with what to do and why; the long reason goes in `--text` only if the user needs it to decide.

It shows at the top of the panel's NEEDS YOU under its `--title`: a few words (one line) that say what to do; the `--text` stays below it as the detail (TL;DR first). Give one `--prompt` for each text the user has to enter, in order, exactly as your client takes it (one line each, never starting with `-`). Enter (or a second click) on a prompt line clears your input box and puts that text there; the user presses Enter. It works only while this session's `pane` is recorded (`session.sh set --key pane`) and you are idle or done. A lane's question stays on its lane (`lane.sh ask`), not here.

**A step that only the user can do** (a password, a secret, a sign-in, their own YES before a change that cannot be undone): never write "run this command", and never let the user paste a secret in the chat. One of two screens opens below your chat: "Which screen" below. A long program that needs no typing is not such a step: "Where a task runs" comes first.

### A question stands in words

This is the one rule for every question: of a lane agent, and of you (a dialog, a NEEDS YOU item, the chat).

1. The question stands in words where the user reads it. They can answer it without opening a file.
2. Several asks are numbered, in order: `(1) <ask>? (2) <ask>?`. Each one has its options, the recommended one marked.
3. A document is only an extra beside the question: `--file "<label> | <path>"`. Never write "see the report" in place of the question.
4. An answer to several asks goes to the agent whole, with the numbers of the asks.

`report.sh` numbers the asks of an agent (`--ask`, once for each ask) and refuses a `question` with no words. An agent with an old brief can still give only a path. Then the engine reads the question from that file: the part under a heading such as "Question", "Open questions" or "For the owner", else each paragraph that ends with a question mark. It never reads the file of a lane with a data mark.

When it finds no words, the user gets no item. You get the `question` event with "write the question of this agent in words". Read the file, write the question in words, then decide it, or ask the user with it (`lane.sh ask --person REASON`).

Every role that can ask holds this line as it is (`tests/section-askwords.sh` checks it):

<!-- ask-words -->
The question itself stands in that line, in words that the user can answer without opening a file. Several asks: one `NEED <WHAT>:` line each, in order. A document is only an extra, never the question. A `question` result also takes the words in its report command: one `--ask "<the NEED line>"` for each ask, and after it one `--option "<answer>"` for each answer it has (the recommended one ends with `(Recommended)`). A question that is only a path is refused.
<!-- /ask-words -->

### Where a task runs

This table is the only place that says where a long program or a step of the user goes. It is for the orchestrator and for each agent of a lane. Take the first row that is true. You do not need to ask.

| Question | Place |
| --- | --- |
| Must a person type something that only they can give: a password, a secret, YES, an answer? | **A screen below the chat.** The next table says which one. An agent of a lane cannot open it: it asks with `NEED ACTION` |
| Does a person watch it or use it while it runs: a dev server that they test, a play session, a live log? | **A side pane** beside the agent of the lane that owns it: `terminal.sh side` |
| All else: a build, a test run, a wait, a download, a watch. Only the result matters | **The background shell of your own client. No pane.** This is the default |

"It takes long" is no reason for a pane. "The user can want to see it" is no reason: say in one line what runs and where its output is. While AFK is on, nobody watches, so use the background shell.

**The background shell of each client:**

| Client | How to start it | Does its end wake you? | What to do |
| --- | --- | --- | --- |
| Claude Code | The Bash tool with `run_in_background: true`. `/tasks` lists them | Yes | Go on, or end your turn. Read the output file when it ended |
| Codex | A command that runs longer than `yield_time_ms` goes on in a background terminal and gives a session ID. `/ps` lists them, `/stop` ends them | **No** | An agent of a lane reads it with an empty `write_stdin` and a long wait, in the same turn. The orchestrator starts `CMD >FILE 2>&1 &` and ends its turn: the plugin wakes it on the next event. It reads FILE then |
| Antigravity (`agy`) | `run_command`: a command that is not finished after `WaitMsBeforeAsync` goes on as a task. `manage_task` shows and ends it | Yes. Not in print mode (`-p`), where the end of the client can end the task | Go on, or end your turn. Do not poll |
| OpenCode | The shell tool with `background: true`, **only in a version whose tool has that option**. Version 1.19.4 has none | With the option: yes. Without it: **no** | Without the option: `CMD >FILE 2>&1 &`, then read FILE between two steps. The orchestrator ends its turn, as with Codex |

**The side pane:**

```bash
bash "../../scripts/terminal.sh" side --lane L --repo R --title "Dev server" --cwd <folder> --cmd "npm run dev"
```

It starts at once, takes no focus, and has the name of the task. The orchestrator can open one, and so can an agent of that lane from its own pane. Tell the user in one line what it is.

| Case | What happens |
| --- | --- |
| Normal | At the right of the agent. The agent keeps 60% of the width |
| The agent has fewer than 140 columns | Below the agent, which keeps 65% of the height |
| Fewer than 38 rows too, or Herdr cannot split | A tab in the workspace of the lane |
| A second task of the same lane | Below the first side pane, so the agent keeps its size. With no room there: a tab |
| The same task (the same title) again | Refused with `ALREADY OPEN N` |
| The agent is gone or was pruned | A tab in the workspace of the lane |
| The lane has no workspace and no agent | Refused. Use the background shell, or `terminal.sh add` when a person must watch it |
| The task has no lane | Refused, with the same two ways |
| The command has `sudo`, `su`, `doas`, `pkexec` or `runas` | Refused: a person must type, so it goes below the chat |

- **The lane owns it.** While it runs, the close of the lane is refused (`NOT CLOSED`), also with `--force`, and the tab of a finished agent stays open. Ask the user, then use `terminal.sh close --id N --yes` on their word. One that ended goes with the lane.
- **When the program ends**, the pane stays with its last lines and the exit code. Enter closes it. No event and no notification comes: a person watches it. `terminal.sh result --id N` gives the state and the last lines.
- **When the user closes the pane**, the program ends too. Nothing runs on unseen.
- An agent may read the pane. It never types there: the pane is the user's.
- **A server in a side pane**: add `--port 7777/udp` or `--link app=http://localhost:4300` to the call (each one can come more than once). The program then starts through `servers.sh run`: SERVERS shows it as `<lane>-<title>` with its lane, and its entry goes when the program ends. Register it nowhere else.

### Which screen

| What the user does | Screen |
| --- | --- |
| One command: `sudo`, here or on another computer | **The plain pane**: [prepared-terminals](prepared-terminals.md) |
| One command that changes live data: the user reads the whole script and types YES | The plain pane, with `--confirm YES` |
| A token, a secret or a key that must go into a file, also only one | **The guided set-up**: [guided-setup](guided-setup.md) |
| Work on the pages of another site, or a sign-in in the browser, that a check can prove | The guided set-up |
| Two or more steps that belong together, or steps that the user can want to do again | The guided set-up |
| Such steps, and one of them is a command | The guided set-up, with a `command` step. The plain pane shows that step, and then the set-up goes on |
| One click or one decision, with no value and no check | No screen: an entry here, or a question |

With no Node 20, a guided set-up does not open (exit code 4): [the plain way](guided-setup.md#the-plain-way). Both screens write and remove their own entry here. Only one is open at a time. Never use one for what you or an agent may do, and never for an action that a check or the user refused.

### The entry

**An entry for a step of the user has a pane, and the two live and end together.** Only `terminal.sh add` and `setup.sh open` make such a pane, and they make and remove the entry too. Never make the pane or the entry by hand. A hook stops `herdr pane split` below your chat, and a command typed in a shell beside it. `session.sh add --list needs --pane` refuses each pane that these two did not open. `session.sh del` closes the pane when its program ended, and refuses (`NOT REMOVED`) while a program runs or waits there.

For every other entry, when the user did it, remove the entry at once: `session.sh del --list needs --id <n>` (`ADDED needs <n>` printed the number; `session.sh show` and `resume.sh` list the open ones). Check this before each report. The user can also remove it with the panel's `[x]`.

**Link an item to its lane.** When the item is about a lane (a release the user keeps, a check on a device), pass `--lane L --repo R`:

```bash
bash "../../scripts/session.sh" add --list needs --person limit --title "Release 2.0" --text "You keep each release for yourself. The preview is ready" --lane L --repo R
```

While the lane is not settled (an agent of it works, or a node or gate runs), the item is not under NEEDS YOU: the panel and `status.sh --text` show it under the lane as `waiting for the lane: <title>` (view.json `waiting_needs`). When the lane settles again (no working agent, no running node), it is back under NEEDS YOU, with no new write. An item without `--lane` stays under NEEDS YOU as before.

**An agent that waits in its own pane** (a permission prompt, a startup dialog, a sign-in of its client) is a different case: its pane is a tab of the lane, and it stays when the user is done. The engine shows it with `[focus]` by itself (view.json `blocks`), so it needs no item of yours. When you want to say more, add an item with `--lane L --repo R` and no `--pane`:

```bash
bash "../../scripts/session.sh" add --list needs --person access --title "Sign in to the client" --text "Sign in to the client of the impl agent, in its tab" --lane L --repo R
```

`f` or a click on `[focus]` switches Herdr to the pane (its workspace and tab). A gone pane says so and does nothing else. `[focus]` only focuses: never approve the prompt or type into that pane yourself.

**After a live ask or follow-up to a lane**, `brief.sh send` prints `NOTE: needs #ID "<title>" now waits for this lane` for each item linked to that lane. Check those items: if the new work makes one wrong (the merge must wait for the follow-up), remove it (`session.sh del --list needs --id <n>`) and add it again when the lane is ready.
