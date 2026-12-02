# Agents

Purpose: which agent kind runs a node, startup dialogs, adopting an agent, and what the orchestrator may do alone.

Back to the [quick start](../README.md). All reference pages: [index](README.md).

## Agent kinds

A role lists kinds in order of preference (`kind: [claude, codex, opencode]`). The orchestrator never picks a kind silently: before each agent node it runs `kind.sh --role R --list` and asks you, offering every kind that is actually installed (the kinds `herdr agent start --help` supports whose executable is on PATH), the recommended one first with why. For a reviewing role the recommendation is a different kind from the implementer's (`--not`); the implementer's kind is still offered, marked same-model. You can make a choice **standing** for the session ("use opencode for reviews from now on"): `kind.sh --remember` records it and later lanes use it without asking, unless that kind is gone. When an agent fails to start or work (an expired provider login, a dialog it cannot pass), you are offered every other installed kind (`--without` the failed one).

Read roles (`investigator`, `reviewer`, `pr-reviewer`, `planner`) run in each kind's normal mode. The CLI read-only modes stop what these roles must do: write the report or draft to a file outside the checkout, and run the tests.

The `browser-checker` role is a read role too. It checks a front-end change in a real browser with a throwaway harness: the page's real server template rendered with fixture data, its real client script and libraries, only the AJAX or `fetch` layer stubbed, served on 127.0.0.1 and driven with Playwright. The harness stays outside the checkout. A lane gets it as a `browser-check` node after the gate; no shipped pattern has one, because a pattern cannot test which files a change touches. The orchestrator adds the node to the lane's graph and offers it as `custom` (`references/browser-check.md`). It complements an end-to-end test, and it holds only while the stub answers like the real endpoint. Three lane inputs, all off by default, add a video: `record_video=on` records the Playwright run beside the report; `video_post` (`description`, `comment`, `both`) adds it to the lane's pull request; `video_host` (`branch`: the orphan branch `herdr-graph-media`; `release`: a draft release asset; `local`: no upload) says where it is put, default `release`. Nothing is posted unless `record_video=on` and `video_post` names a place, and no recorder outlives the node.

| Kind | CLI read-only mode | Why it is not used |
|---|---|---|
| claude | `--disallowedTools Edit Write NotebookEdit` | blocks the Write tool, so the report could only be written through the shell. A path-scoped deny (`Edit(./**)`) needs shell quoting that the start path does not guarantee. |
| opencode | `--agent plan` | the plan agent cannot write the draft file or run tests (a pr-reviewer ended with `RESULT: question` and no draft) |
| codex | `--sandbox read-only` | cannot write the report or the temporary files tests create |
| any other | none known | |

The guard is the role's read-only rules in its brief and the orchestrator's check that the checkout is unchanged (`HEAD` and `git status --porcelain`, noted before the node and compared after); any change fails the node. `kind.sh` prints `GUARD brief` for a read role to say so.

### Startup dialogs

A new agent often stops before its brief: folder trust, imports of instruction files from outside the checkout, opencode asking to read `~/.claude` or `~`, a login. The orchestrator relays each one exactly, with lane and node, answers only as you say, and offers a **standing answer** for the session ("allow external CLAUDE.md imports for lanes in this repository") so the same dialog in later lanes does not come back to you.

## Adopting an agent

`adopt.sh --agent A --idea T --access read|write` makes a one-node lane around an agent you started yourself. It refuses an agent a lane already records and a second writer in a checkout, records no tab (so nothing closes it), keeps a read adoption's `HEAD` and status as its baseline, and sends the agent the result protocol once, when it is not blocked. Cleanup of an adopted lane closes the record only.

Agents are adopted only when you ask: the ones you name, and for "all" the orchestrator shows the list and gets your yes first. `adopt.sh` is for an agent still at work. For one that already finished, the orchestrator checks its evidence, sends it nothing and records it with the `adopt` pattern, without a branch, workspace or tab; it is done at once and closed with your yes (engine.sh close). An agent in a folder outside git cannot be adopted.

## What the orchestrator may do alone

Start agents and gates, retry within a pattern's limit, commit, push the lane branch. Except in an `atomic` lane (its empty commit and draft pull request, and the agent's pushes, only after your answer to its lane type question), it never opens or edits a pull request: the lane's implementer pushes its own branch (never the default branch, never forced) and opens or updates the **draft** one, by the repository's conventions. In Claude Code, Codex and OpenCode alike, the agent uses your own git credentials and `gh` login in its pane, under that client's permission rules (Codex's `workspace-write` sandbox blocks the network until you approve the command or allow it in your configuration). Where the push or `gh` fails, the agent says why and the lane waits on that question ([references/brief-format.md](../references/brief-format.md)). It asks before marking a pull request ready, posting anywhere, or touching anything outside the lane. It never merges unless auto-merge is on for the lane (then only through `merge.sh`), and never approves, force-pushes or deletes a branch.
