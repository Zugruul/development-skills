# When the orchestrator needs the user itself

<!-- Read by the orchestrator when the orchestrate skill points here, section "When you need the user yourself". Paths are written ../../scripts/ as in the skills. -->

You cannot type your own client's slash commands (`/reload-plugins`, `/compact`) or restart yourself, and a line in this chat is easy to miss. Whenever you need the user for such a thing, or for a decision that belongs to no lane, **record it as well as saying it**:

```bash
bash "../../scripts/session.sh" add --list needs --title "Reload the plugins" --text "Reload the plugins so the new version runs" --prompt "/reload-plugins"
```

Say it TL;DR first: one line with what to do and why; the long reason goes in `--text` only if the user needs it to decide.

It shows at the top of the panel's NEEDS YOU under its `--title`: a few words (one line) that say what to do; the `--text` stays below it as the detail (TL;DR first). Give one `--prompt` for each text the user has to enter, in order, exactly as your client takes it (one line each, never starting with `-`). Enter (or a second click) on a prompt line clears your input box and puts that text there; the user presses Enter. It works only while this session's `pane` is recorded (`session.sh set --key pane`) and you are idle or done. A lane's question stays on its lane (`lane.sh ask`), not here.

When the user did it, remove the entry at once: `session.sh del --list needs --id <n>` (`ADDED needs <n>` printed the number; `session.sh show` and `resume.sh` list the open ones). Check this before each report. The user can also remove it with the panel's `[x]`.

While AFK is on, resolve it yourself first when it is simple and non-destructive, and record it with `decide.sh` (the `settings` skill, `afk`, the tier 1 tables). Add a need only for what you cannot resolve: a destructive action, an approval the user keeps, spending, installs or secrets, or a real choice that no recorded word settles. Never block on it yourself: send the work to the lane's agent or to a new agent.
