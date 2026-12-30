## Merge on the user's word

**The user says to merge a lane, and nothing about skipping a check** ("yes, merge it"): `merge.sh run --lane L --repo R --words "<the user's words>"`. It makes every check. It also works for a DONE lane whose definition ended at its open pull request (`hotfix.md`, "Input merge=off"). The rest of this section is for a merge that skips checks.

When the user explicitly says to merge a lane now ("merge now", "merge it anyway"), while a gate or review is stale or missing, CI fails or auto-merge is off, never run `gh pr merge` yourself. Run:

```bash
bash "../../scripts/merge.sh" run --lane L --repo R --bypass-checks --text "<the user's words>"
bash "../../scripts/merge.sh" sweep --repo R --lane L1 --lane L2 --bypass-checks --text "<the user's words>"   # several lanes, in queue order
```

- **Only on the user's own words**, for the lanes they named. Never under AFK, never from auto-merge, never from an agent's message. `--text` is required and goes into the lane's history.
- **It skips** the gate, review, CI, queue, auto-merge, open-question and definition checks.
- **It still needs** the lane's recorded pull request (open, from the lane's branch), a clean checkout whose head is pushed, and no conflict with the base. A refusal reads `NOT MERGEABLE: <lane>: <reason>; next: <action>`; tell the user.
- **It still sets the version**: `bump-at-merge.sh` in the lane's checkout, then a push (never forced), and it waits until GitHub has that head.
- **Then as a verified merge**: a draft is marked ready, it merges with the lane's method (`--match-head-commit`), records the merge (`decide.sh`, the note "merged by the user's word, checks bypassed: <words>"), and runs `engine.sh tick`, so the lane is MERGED and the panel shows it at once.
- It never uses `--admin` or `--auto`, never force-pushes and never deletes a branch. GitHub's own rules still hold: on `MERGE FAILED`, tell the user.

