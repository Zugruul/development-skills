## Orchestrator start

Detail the orchestrate skill points to.

**Clients.** Without a question tool (Codex by default), ask in plain text with lettered options, the detail in a details file, end your turn and wait. That details file is the one of "Question dialogs". Only AskUserQuestion has an option `preview`; in the other clients the detail goes to that file.

**The resume block.** `resume.sh` prints every open lane of every repository with lanes (nodes, agents live or gone, what a finished agent printed as its RESULT line, open question, pull requests, done checks and the extra ones, notes) with its `next:` action (for a finished agent: check it, then the `lane.sh` command to record). Then come the queued lanes (state QUEUED, with their start conditions), and the standing answers, renames, notes and files of your session file.

**Graph panel.** Check it: `herdr plugin list --json | jq -r '.result.plugins[] | select(.plugin_id == "herdr-graph-engineering.graph") | .enabled'`. Not installed: name once the command `herdr plugin install Zugruul/development-skills/plugins/herdr-graph-engineering`; run it only if the user says yes (it shows its own preview). Installed and enabled: open it with `herdr plugin action invoke herdr-graph-engineering.graph.toggle`, unless a panel is already open in this tab. Installed: also run `bash "../../scripts/install-keys.sh" --check`. It prints one `KEYS` line for PREFIX then Alt+G (the panel) and one for PREFIX then Alt+D (the data pane). Handle any `KEYS MISSING` or `KEYS UNLABELED` as "Panel keys" says.

**Panel keys.** On `KEYS MISSING` or `KEYS UNLABELED` from `install-keys.sh --check`, for either key, name once what its `Fix:` lines say: one `--write` adds or labels each key that is free; a key that something else already uses is never written: offer its hand-binding `Fix:` line. It edits the user's Herdr config, so run it only after the user says yes, then `herdr server reload-config`. Never hold a lane for the answer.

**The startup questions.** One dialog, one question per setting that is still open, recommended first; what each yes runs is in the orchestrate skill's table, and the skills behind them (`auto-compact`, `feedback-loop`, `session-monitor`) are for configuring a setting by hand. Do not ask a question another answer already holds:

- **Auto-compact** (40% of the context): not when `bash "../../scripts/autocompact.sh" check` says `ON`, and not after a compaction.
- **Feedback loop**: off by default, recorded with `bash "../../scripts/session.sh" set --key feedback --value on|off`. Do not ask when `bash "../../scripts/feedback.sh" state` already shows `on`, nor after a compaction: the `RESUME` block's `FEEDBACK LOOP:` line holds the answer.
- **Session monitor**: do not ask when the setting answers it (`bash "../../scripts/session.sh" setting session-monitor status` shows `on` or `off (session)`), when a standing answer holds it, nor after a compaction: while it is on, `start.sh` and `resume.sh` already start it. After a compaction the `SETTINGS` lines of the resume block hold it.

**A finished plan.** You decide it (`DO <lane> decide <node>`, or `PLAN <lane> decide` of `lane.sh plan`): it goes to its review and then to the build. A plan waits for the user only when they reserved the approval (a standing answer with `--limit plan-approval`): then the lane puts it in NEEDS YOU itself.

- A plan node's plan: the engine records it when the plan approval node comes up (`lane.sh plan --person limit --node <approval node>`).
- An agent's plan, such as a plan-only follow-up: the agent records it with `lane.sh plan --lane L --ref <plan .md or .html>`.
- `plan-view.sh open` records the plan it opens.

`lane.sh plan` renders the HTML of a Markdown plan (`plan-view.sh render-file`). With `--person limit` it records the plan approval question with the options approve, decline, steer and fix.

The item is titled "Plan r<N> waits for you: <file>". Its text has a changed-since note and a `file://` link to the HTML.

The panel shows `[open plan] [approve] [decline] [steer] [fix]` under it. `[open plan]` opens the HTML in the browser.

A new revision replaces the open item. `lane.sh plan --withdraw` clears it. A merged or done lane takes none.

You get an `ask-plan #N` event, with or without auto-ask. While AFK is on, none comes: the plan waits under NEEDS YOU, and the event comes when AFK goes off.

With `auto-open-plans` on (the `settings` skill), the HTML also opens in the browser, once per revision, never while AFK is on.

Read each answer with `plan-view.sh answer`:

- `approve`: `APPROVE`. Record the answer, then record the approval node `--result pass`.
- `decline`: `DECLINE <why>`. Record the answer, then stop the plan step: the approval node `--result fail` with no retry; for a plan-only follow-up, tell the agent with `brief.sh`.
- `steer: <text>` and `fix: <text>`: `STEER` or `FIX`. Send the text to the lane's agent with `brief.sh`. Record `lane.sh asked`, never `lane.sh answer`: the item stays open until the agent records its new revision.

**Plan revisions.** The approval question reads the newest plan revision, `<lane>-plan-r<N>.md`. The planner writes each revision once, with its "Changes since revision <n>" section.

**Plain-text asks.** An agent that settles asking in plain text (a `NEED <WHAT>:` line, or a last line that is a question) shows as `asks:` in `status.sh` and the panel, also on another orchestrator's lane. Answer it at once ("An agent is blocked"). A question stands in words, for you and for each agent: [orchestrator-needs](orchestrator-needs.md), "A question stands in words".

**Resume hooks.** The hooks bring the resume block after a compaction (Codex: once trusted with `/hooks`; OpenCode: `opencode/herdr-graph.js`).

**Queued lanes.** Queue a lane, after the user approved it as any new lane: `lane.sh new --lane <lane> --pattern <p> --idea "<idea>" --gate "<gate>" --branch <branch> --queued --after slot|merged:<lane>|done:<lane>|user|now --brief <brief file>`. The engine makes its worktree and starts it when the condition holds (`docs/lane-types.md`). `--after now` starts it at once, so one command starts a lane; `--gate-policy <value>` and `--input model=<model>` go in the same command (gate-policy.md, "Scopes"). Start a lane queued `--after user`: `lane.sh set --lane <lane> --key after --value now`. Old session entries of queued work: `session.sh migrate-queued`.
