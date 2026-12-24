# The atomic lane

<!-- Read by the orchestrator when the orchestrate skill (or a DO line) points here. Paths are relative to this file's skill: the scripts are in ../scripts/ seen from here, written ../../scripts/ as in the skills. -->

## The atomic lane (`atomic`)

The graph: `open` (an empty commit and a draft pull request, before any code) → `impl` (role `atomic-implementer`: it commits, checks and pushes each commit) → `publish` (a `pr` node: the remote head is the local head; update the body) → `commits` (the quick command at each commit alone) → `tests` (the approved gate on the head) → `review`. `changes` from the review and a failing `tests` go back to `impl`; the two share one budget of 6, and at the limit the user is asked. The pull request stays a draft.

### The offer

Show this text in the lane type question for **each** `atomic` lane, exactly, in the preview of the `atomic` option (without a preview, in the details file the question names), with the push remote, its URL (`git remote get-url --push <remote>`, with any user name or token removed), the lane branch, the base and the quick command:

> This lane makes an empty commit, pushes it and opens a draft pull request before any work. The body contains your idea words. Then the agent pushes after each commit, **before** the gate and the review. CI and all readers of the repository can see that code. Merge method: rebase.

- With `quick=none`, add: "Per-commit checks are only the agent's claim."
- When the repository does not permit rebase (`merge.sh check` says so: it reads `settings.rebaseMergeAllowed` from the facts cache, `gh-facts.json`; no `gh api` call of your own), the offer says so, with the two choices left (`merge`, `squash`).
- The push rules are role text, not a technical guard: when you cannot confirm that the default branch is protected, say so in the offer.
- This question always comes, also with a standing approval. An `atomic` lane starts only from the user's answer to the lane type question. A standing approval or AFK never selects it for them. The lane approval, when it comes, shows the same text again, with the gate and the pull request body.
- The push remote: `../../references/router.md`, "The push remote". Ask when it is not clear, or differs from the remote of the base.

### The implementer's brief

Write these commands into its `## Brief`, with real values (`<scripts>` is this plugin's scripts folder as an absolute path, `<repo>` the primary checkout), and give it the exact push remote and lane branch. They only read the lane file; it runs them in the lane checkout:

```bash
bash <scripts>/commit-check.sh --lane <lane> --repo <repo> --commit HEAD   # after each commit, before its push
bash <scripts>/findings-check.sh --commit HEAD --open "<open ids>"             # a fix round: a fix commit
bash <scripts>/findings-check.sh --commit HEAD --open "<open ids>" --gate-fix  # a fix round: a gate fix
```

Open ids are this round's ids that have no commit yet, without waived and duplicate ids. Before the first review there is no trailer check.

### The `commits` gate

`commit-check.sh` runs the lane's quick command (`.inputs.quick`) at every commit of `<base>..HEAD` in a temporary worktree. With `quick=none` it prints `PER-COMMIT CHECK OFF` and passes: the pull request body and the report say that the check was off, and the reviewer runs a quick command for each commit in its own temporary worktree (`git worktree add --detach`), or says that it did not. It never checks out a commit in the lane checkout. It checks no merge commit, and each commit on its old base only.

`commits` has **no retry edge**: a new commit cannot repair a pushed commit. When it fails, `lane.sh retry --node commits` prints `NO RETRY`: ask, with these four choices. The lane never rewrites history; only the user can, outside the lane.

- **Run the gate again** (a network or tool failure): after `lane.sh answer`, record the node `--status waiting`.
- **The quick command is wrong**: the user approves a new one; `lane.sh set --lane L --key quick --value "<command>"` (only after that approval), send the new command to the implementer, and run the gate again.
- **Accept the broken commit**: `lane.sh note --lane L --text "accept-broken <sha>: <the user's words>"`, then run the gate again. This changes the merge.
- **Stop the lane**.

### Review rounds

The reviewer runs after `impl` and both gates passed: `kind.sh --role reviewer --not <the implementer's kind> --repo <repo> --lane <lane>`, the user picks the kind as usual. The same kind only when no other is available; the report then says `same-model`. Rounds go on until `pass`, within the retry budget.

| Finding class | Meaning | Verdict | Where it goes |
| --- | --- | --- | --- |
| Fix | a new commit can repair it, minor ones too | `changes` | one commit for each |
| History | about a pushed commit itself: not one complete change, a bad message, it fails alone | never `changes` alone | "History notes" in the pull request body and the lane report |
| Waived | a fix finding the user rejects | never `changes` | `lane.sh note --lane L --text "waive <id>: <the user's words>"` |

- With only history notes, the verdict is `pass`. Repairing one means a person rewrites history: ask only whether they want that. The lane does not do it; a squash merge is the other choice.
- When the implementer disagrees with a finding, it asks. The user answers **fix** or **waive**; record their words.
- Duplicates: `lane.sh note --lane L --text "duplicate R1-F3=R1-F1"`. The commit uses `R1-F1`; `R1-F3` gets none.
- When the user waives every finding of a round, `impl` ends with no new commit and the "new commits" check does not apply. The other nodes run again, and the reviewer gets the waived list.
- A fix that is not complete gets a **new** id in the next round (`R2-F1`) that names the old one, so no id needs two commits.
- First brief: say `round 1`; record the node `running` with `--agent` and `--output <lane>-review-r1.md`.
- Each later round: the same agent while it is live. **First** record `lane.sh node --lane L --node review --status running --agent <name> --output <lane>-review-r<n>.md` (that makes the new run id), then send the run id, the round number, the new output path, the old findings, the waived ids, the duplicate map, the accepted commits and the last reviewed head. A gone agent: start one with the same data. Each later review brief lists the waived ids.
- Record a `changes` verdict as `--status done --result changes` (it stores `.nodes.review.head`), then `lane.sh retry --lane L --node review` (the head is kept).

### Before you record `impl` after a review

In a fix round, and again after each gate retry until the next review, run this in the lane checkout before you record `impl` as done:

```bash
bash "../../scripts/findings-check.sh" --lane L --repo R --require "<ids>" [--gate-fix <sha>]...
```

`<ids>` are the fix ids of the last review. You confirm each gate fix yourself: give `--gate-fix <sha>` only after you matched the commit to a failed gate log; the implementer's own flag counts for nothing here. `merge.sh` does not run this check. When a pushed commit has a bad trailer, no new commit can pass it: ask. On the user's yes, `lane.sh note --lane L --text "accept-trailer <sha>: <the user's words>"` (the check then skips that commit and counts its ids as covered; the quick check still runs for it, and the merge does not change). A missing id needs a new commit.

### The merge line

At the top of the pull request body, in the ready question and in the done report:

> **Merge with "Rebase and merge". "Squash and merge" loses the atomic commits.**

| Condition | The line says instead |
| --- | --- |
| The branch has a merge commit | "This branch has merge commits. 'Create a merge commit' keeps each commit, and also puts the empty commit and the merge commits on main. 'Squash and merge' leaves one commit." |
| The repository does not permit rebase | the same two choices, with the reason |
| There is an `accept-broken` note | "Commit `<sha>` fails alone. 'Rebase and merge' and 'Create a merge commit' put it on main. 'Squash and merge' does not, but it loses the atomic commits." |

The `accept-broken` line replaces the others and recommends nothing: the user decides. With a merge commit or no rebase too, it also says that "Rebase and merge" is not possible. An `accept-trailer` note never changes the line. With auto-merge off, the user merges on GitHub and picks the method; a yes only makes the draft ready. With auto-merge on, see the `herdr-graph-engineering:auto-merge` skill. At lane done with auto-merge on, run `merge.sh check` and ask when it stops for the method.

### Main merged after the nodes passed

Merge main into an `atomic` lane only as the `herdr-graph-engineering:concurrency` skill allows. The head then changed, so `merge.sh` refuses: the gates and the review passed on an older head.

1. Merge `<base>` in the lane checkout. For a conflict, send the implementer a follow-up that tells it to merge `<base>`; run the gates after it.
2. Only an open lane takes this. A DONE lane takes no new work (a new done item or a node that runs again opens it, [closing.md](closing.md), but not for this step): start a follow-up lane instead.
3. Record `publish`, `commits`, `tests` and `review` as `waiting`. These records use no retry budget.
4. Run the nodes again. A closed agent tab needs a new agent, with the waived ids, the accepted commits and the last reviewed head.

### A stopped lane

It leaves an empty or partial draft pull request and a remote branch. Ask before you close its pull request. Never delete the branch.
