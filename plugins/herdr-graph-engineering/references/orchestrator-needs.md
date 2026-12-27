# When the orchestrator needs the user itself

<!-- Read by the orchestrator when the orchestrate skill points here, section "When you need the user yourself". Paths are written ../../scripts/ as in the skills. -->

You cannot type your own client's slash commands (`/reload-plugins`, `/compact`) or restart yourself, and a line in this chat is easy to miss. Whenever you need the user for such a thing, or for a decision that belongs to no lane, **record it as well as saying it**:

```bash
bash "../../scripts/session.sh" add --list needs --title "Reload the plugins" --text "Reload the plugins so the new version runs" --prompt "/reload-plugins"
```

Say it TL;DR first: one line with what to do and why; the long reason goes in `--text` only if the user needs it to decide.

It shows at the top of the panel's NEEDS YOU under its `--title`: a few words (one line) that say what to do; the `--text` stays below it as the detail (TL;DR first). Give one `--prompt` for each text the user has to enter, in order, exactly as your client takes it (one line each, never starting with `-`). Enter (or a second click) on a prompt line clears your input box and puts that text there; the user presses Enter. It works only while this session's `pane` is recorded (`session.sh set --key pane`) and you are idle or done. A lane's question stays on its lane (`lane.sh ask`), not here.

**A step that only the user can do** (a password, a secret, a sign-in, their own YES before a change that cannot be undone): never write "run this command", and never let the user paste a secret in the chat. One of two screens opens below your chat. This table is the only place that says which one:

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

When the user did it, remove the entry at once: `session.sh del --list needs --id <n>` (`ADDED needs <n>` printed the number; `session.sh show` and `resume.sh` list the open ones). Check this before each report. The user can also remove it with the panel's `[x]`.

While AFK is on, resolve it yourself first when it is simple and non-destructive, and record it with `decide.sh` (the `settings` skill, `afk`, the tier 1 tables). Add a need only for what you cannot resolve: a destructive action, an approval the user keeps, spending, installs or secrets, or a decision that cannot be undone (all of tier 3). A choice that can be undone (a split of work into lanes, a choice between plan options, a choice inside the lane checkout) is tier 2: decide it with a fresh second opinion; it does not wait. Never block on it yourself: send the work to the lane's agent or to a new agent.

**Link an item to its lane.** When the item is about a lane (a merge, a review, a check on a preview of its pull request), pass `--lane L --repo R`:

```bash
bash "../../scripts/session.sh" add --list needs --title "Merge pull request #12" --text "Review it on the preview, then merge it" --lane L --repo R
```

While the lane is not settled (an agent of it works, or a node or gate runs), the item is not under NEEDS YOU: the panel and `status.sh --text` show it under the lane as `waiting for the lane: <title>` (view.json `waiting_needs`). When the lane settles again (no working agent, no running node), it is back under NEEDS YOU, with no new write. An item without `--lane` stays under NEEDS YOU as before.

**Point an item at its pane.** When the user must act in a pane (a startup dialog, a login), pass `--pane <pane id>`. A lane agent with an open permission prompt or a refused action needs no item of yours: the engine shows one with `[focus]` by itself (view.json `blocks`):

```bash
bash "../../scripts/session.sh" add --list needs --title "Sign in to the client" --text "Sign in to the client of the impl agent" --pane w1:p2
```

The panel shows `[focus]` left of `[start]` on the item; `f` or a click switches Herdr to that pane (its workspace and tab). A gone pane says so and does nothing else. A lane question or live ask of an agent that is blocked on a prompt gets that agent's pane by itself. `[focus]` only focuses: never approve the prompt or type into that pane yourself.

**After a live ask or follow-up to a lane**, `brief.sh send` prints `NOTE: needs #ID "<title>" now waits for this lane` for each item linked to that lane. Check those items: if the new work makes one wrong (the merge must wait for the follow-up), remove it (`session.sh del --list needs --id <n>`) and add it again when the lane is ready.
