---
name: concurrency
description: Teaches an orchestrator how to run many lanes and agents at once without them stepping on each other - spotting lanes that edit the same files, folding an ask into a running lane or starting a new one, merge order, merging origin/main into a running branch, version bumps at merge time, one writer per checkout, and how to honour a cap the user asks for. Pure guidance, no state. Use for '/herdr-graph-engineering:concurrency', 'how many agents should run', 'keep at most 3 agents', 'these lanes conflict', 'which PR merges first'.
---

# Concurrency: running many lanes at once

**Clients.** If this skill folder is a symlink (an install by the repository's `./install-skills.sh`), take `../../` from the folder it links to (`cd -P <this skill folder> && pwd` prints it). Only Claude Code fills in the argument placeholder: in a client that leaves that placeholder as it is, take the argument from the user's message. OpenCode names a skill without its plugin: there `herdr:worktree` is the `worktree` skill, and so on.

This skill is judgement only. It keeps no files, no state and no config, and it adds no rule the scripts enforce. Read it when several lanes run at once, when lanes may collide, or when the user asks about a cap. If invoked with an argument (`$ARGUMENTS`), treat it as the situation to reason about.

## No limit by default

An orchestrator has **no limit by default**: no maximum of open lanes, no maximum of running agents, no queue. Every idea the user gives becomes a lane and starts as soon as its worktree is approved. What keeps that safe is the judgement below, not a number.

## When the user asks for a cap

The user may say "keep at most N agents" (or N lanes). Then, for the rest of the session:

- Count running agents (or open lanes) before starting one. At the cap, the new work waits as a **queued lane** (`lane.sh new ... --queued --after slot`, `docs/lane-types.md`, "Queued lanes"), in the order it arrived. With `HERDR_GRAPH_CAP` set, the engine starts it when a slot is free; otherwise start it yourself (`lane.sh set --lane L --key after --value now`).
- Say so: every report lists the queue (`queued: lane-a, lane-b`) and why it waits ("cap of 3 agents reached").
- When an agent finishes, the next queued lane starts (by the engine, or by you as above); say so. A lane that must wait for another lane's merge is queued with `--after merged:<lane>`.
- The cap holds until the user lifts or changes it. Do not invent a cap yourself; you may suggest one when cost or attention calls for it.

The engine honours a cap set as `HERDR_GRAPH_CAP` (the `cap` row of the `settings` skill): `engine.sh start` waits with "agent cap N reached". Overlapping lanes, merge order, merging main in, version bumps and one writer per checkout: `../../references/concurrency.md`.
