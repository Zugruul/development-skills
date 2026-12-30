## Listen and check

You do not poll. When nothing is left to do, **end your turn**: the plugin wakes you. Lane agents' hooks, Herdr events and gates say "go look", one script decides whether something changed (`notify.sh`), and a full sweep every 300 s catches what no event reports (pull request merges, stalled or lost gates, lost events). In Claude Code a hook arms a waiter after each of your turns, and in OpenCode the plugin `opencode/herdr-graph.js` does; it wakes you with a `graph:` message and types nothing. In Codex, or with no waiter alive, the Herdr plugin types that message into this chat, only when your input box is empty. OpenCode without that plugin has no waiter, no hook claims and no resume block: check `bash "../../scripts/notify.sh" list --session <session>` and say that `./install-skills.sh opencode --global`, run in a clone of the repository, installs it. Use `herdr:listen` only when the user asks you to watch an agent.

Every round you send with `brief.sh` to an agent whose node is already finished wakes you once when the agent settles: `do-followup-result`, or `do-late-result` when it reports a new RESULT with `report.sh`.

That event comes whether the round ends with a RESULT line, the same RESULT as before, no RESULT, or a question.

It stays until you ack it, so a busy tick lock or stale GitHub facts only delay it; a second round gives a second event.

