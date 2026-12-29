---
name: ui-mode
description: Checks the status of, turns on, or turns off Iterative UI mode, which hands UI design decisions to the human through the local decision hub instead of the agent deciding alone. Use with 'status' (default), 'on', or 'off' — when the user asks whether the mode is active, wants UI questions to stop (going AFK), or wants them back.
---

# Iterative UI mode — status / on / off

**Clients.** If this skill folder is a symlink (an install by the repository's `./install-skills.sh`), take `../../` from the folder it links to (`cd -P <this skill folder> && pwd` prints it).

One command does everything; run it with the action the user asked for (`status` if unspecified):

```bash
bash "../../scripts/ui-mode.sh" status   # ON, or OFF with the reason
bash "../../scripts/ui-mode.sh" off      # this clone stops delegating UI decisions
bash "../../scripts/ui-mode.sh" on       # delegate again
```

Report the script's output verbatim — it names the mechanism, the `.claude/ITERATIVE_UI_OFF` flag in the main checkout. The flag is local and gitignored: toggling never affects other clones or CI, and every worktree of the repository sees the same flag.

After turning **off**: check for decisions still pending in the hub (`bash "../../scripts/ui-hub.sh" status`); if any, tell the user those cards will now be decided by the agent unless they answer them first.
After turning **on**: remind the user of the index URL, `http://127.0.0.1:4747`, if the index is running (`bash "../../scripts/ui-index.sh" status`). The index lists every active ui-mode card of every repository and lane and opens each one. What waits for the human is on top; answered designs are below, one line per design. A card whose hub stopped opens with the same **Open** button: the index starts the hub again and then shows the page. From a shell: `bash "../../scripts/ui-index.sh" list` shows such a card as `down`, and `bash "../../scripts/ui-index.sh" restore --id <id>` starts it again.

**This skill only toggles the mode — it never itself presents UI options.** If the human's request (in the same message, or shortly before/after invoking this skill) is to see, compare, or choose between UI design alternatives, and status comes back ON, that's the `ui-options` skill's job: invoke it next, before doing any other UI-mockup work. Do NOT reach for the `Artifact` tool for this — publish-to-artifact breaks the answer channel back to this session (the hub is what routes the human's pick back to the agent), so a UI-comparison page built as an Artifact is a dead end even if it looks fine to the human. This applies even when the human's message only says something like "/ui-mode" or "let's use ui-mode for this" without naming `ui-options` explicitly — mentioning ui-mode in the context of a design/layout decision IS the cue to route through `ui-options`, not just to report the toggle status.
