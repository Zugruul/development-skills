# What needs a person

**The rule, with AFK on and off:** a question is a decision that you make now. Take the recommended option, record it (`decide.sh add`), go on. Only this list needs a person (`scripts/src/person.sh`):

| Reason | What it is |
| --- | --- |
| `access` | A password, a login, a code, an accept in a client or on GitHub, a hand on a device |
| `money` | To spend, or to start something that costs |
| `secret` | To give out a key, a token or protected data |
| `final` | To delete work or data with no copy, to force-push, or to send a message in the user's name to a person outside (a review of another person's pull request too) |
| `limit` | To break a limit that the user set in their own words. Quote them. A default of the plugin is no limit |

- **AFK off:** ask it once, at once: `lane.sh ask` or `session.sh add --list needs`, with `--person REASON`.
- **AFK on:** the same command makes the same item. It waits under NEEDS YOU with its number and its buttons. Open no dialog, and no event asks the user. Then work around it. When AFK goes off, ask each open item once.
- **Never an item, with AFK on and off:** a decision. Without a reason the command refuses (`DECIDE IT`).

The same item again keeps its number. An item goes when it is answered, or when its lane closes. An automatic close waits while the lane has an open item. What a lane leaves for the user after its end gets `--stays`.

## Decide in this order

1. The user's words, a standing answer or a document of the repository settle it: do that (`--source`).
2. It can be undone: take the recommended option (`--reversible yes --undo "<command>"`). No second agent.
3. It is hard to undo and not on the list: ask a fresh read-only agent (`kind.sh --role reviewer --scenario second-opinion --repo R --lane L`). Give it the question, the options and the sources, never your preference. Then `--reversible no --second-opinion FILE --opinion agrees|disagrees`.
4. It disagrees: take the option that can be undone, else the one that changes the least (`--safer "<option>"`). The lane goes on.

A lane with a data mark: its second opinion runs only on an allowed profile (`data-rules/12-agent-profiles-at-start.md`, "Second opinions").

## Work around it

1. Write the exact action for the user in the item. The lane can go on without the step: `session.sh add --list needs --person REASON --lane L --repo R`, and take the step out of the lane. The lane cannot go on: `lane.sh ask --person REASON`. That lane then shows under NEEDS YOU and waits, and the other lanes go on.
2. Do each other step: use a test value, a switch that is off, or the preview.
3. End the lane with what is done. A lane that depends on it starts from the branch when it can.
4. Never do the step in another way. After a refusal of a client, leave that action out.

## What no decision changes

- The merge checks: a gate, a review, a CI rule, a hold ("ask N") or a done criterion is never dropped, skipped or edited to get past it.
- `auto-merge` and each other setting: only the user's command changes one. A finished lane without auto-merge is one digest line, "ready to merge".
- `hotfix`, and `--words` of any command: only words from a message of the user, exactly. Never words that you wrote or changed.
- One idea is one lane: only the user's yes splits it (`router.md`).
- Protected data: `data-rules.md`.

A limit that must hold in code: `session.sh add --list standing --text "<the user's words>" --limit CLASS[,CLASS] [--lane L] [--repo R]`. `decide.sh` then refuses these classes. `plan-approval` reserves the plans, `start-queued` the start of a lane that the engine makes.
