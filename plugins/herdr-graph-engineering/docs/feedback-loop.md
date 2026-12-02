# Feedback loop

Purpose: how the feedback loop turns lane notes into improvement pull requests without task details.

Back to the [quick start](../README.md). All reference pages: [index](README.md).

## Feedback loop

Off by default. `/herdr-graph-engineering:feedback-loop` turns it on or off for one orchestrator session (it asks with the client's question tool where there is one, in plain text otherwise), and the orchestrator asks the same once at its start. The choice is stored in the session file (`session.sh set --key feedback --value on|off`), so it survives a compaction; the resume block shows it as `FEEDBACK LOOP: on|off`.

When it is on:

1. **Before a lane is cleaned up**, `cleanup.sh check` prints `FEEDBACK <lane>` and `cleanup.sh run` refuses (`FEEDBACK DUE`) until the orchestrator has asked the lane's still-live agents how the whole flow (pattern, roles, briefs, gates, reviews, panel, scripts, the orchestrator's behaviour) could have been better, and written its own note. Both are also asked which guidance helped or prevented a mistake. `feedback.sh add` keeps these raw notes in `${XDG_STATE_HOME:-~/.local/state}/herdr-graph/sessions/feedback/<session>.yaml`, outside every repository.
2. **Notes become lessons.** The orchestrator writes general lessons from the notes with `feedback.sh lesson`, which stores one only when the sanitiser finds no task detail in it. Each lesson names the notes that support it (`--from-note`), and the script records them with their lanes; `feedback.sh lessons --support` shows them to you when a lane is offered, and no brief or repository gets them.
3. **Lessons become pull requests.** Every few lessons, at the end of a session, or when you ask, the orchestrator offers an improvement lane in the plugin's own repository. Its brief is the open lessons (`feedback.sh lessons`) and nothing else; it changes only the plugin's instructions, skills, roles, patterns, references and scripts. Its commit messages and pull request body must pass `feedback.sh sanitize` before the pull request opens, and you merge it as any other. While it is open its lessons wait (`feedback.sh proposed`); they count as used only after the pull request merged (`feedback.sh used --ref`, which asks `gh`), and a pull request closed unmerged reopens them with the reason (`feedback.sh reopen`). Lessons about the repository the lanes worked in go to that repository's documentation instead (below).

### Lessons about the repository

The loop has a second target besides the plugin: the documentation of the repository a lane worked in. Before cleanup, the agents and the orchestrator are also asked how that repository's `AGENTS.md`, `CLAUDE.md`, READMEs and docs could have helped more: guidance that was missing or wrong, rules agents kept tripping over, context that was hard to find, places where agents read too much or too little (context to trim, split or point to), commands that did not work as documented. These notes and lessons carry `--target repo --repo R` and are kept apart from the plugin's: `feedback.sh lessons` lists the plugin's, `feedback.sh lessons --target repo --repo R` that repository's, and each improvement lane gets only its own.

A repository's improvement lane runs in that repository, follows its own rules for branches, commits, checks and pull requests, and edits only its documentation (`AGENTS.md`, `CLAUDE.md`, READMEs, docs), never code, configuration or tests. The bar is higher: a repository lesson must be a general improvement that helps other tasks there ("the agent instructions should say how to run a single test and where its output goes"), never the task, ticket, pull request, branch, service-specific bug or data that produced it. `feedback.sh lesson --target repo` checks it with `--strict`, which also refuses identifiers (`snake_case` words, words with digits) and any inline code; the pull request body and commits pass `feedback.sh sanitize --strict`, and the orchestrator reads the diff.

### Keeping what the skills know

An instruction that is improved again and again can lose the specific knowledge that made it useful, one reasonable edit at a time. So the loop adds and extends, and a removal is deliberate, visible and approved:

- **The brief** of every improvement lane asks for the smallest targeted edit: no rewrite, merge, shortening or move of existing instruction text, and a question before any removal or weakening. A note that someone read something and did not need it never becomes a deletion by itself.
- **The preservation check**, `guard.sh check --repo <lane worktree> --base origin/<main> [--target repo] [--allow <file>]`, compares the instruction text of the branch with its merge base. For the plugin that is everything under `skills/`, `roles/`, `patterns/` and `references/`, plus every line of the existing tests and of the check itself; for a repository, `AGENTS.md`, `CLAUDE.md`, READMEs and the text files under `docs/`. It splits Markdown into sentences, headings, table rows and code lines (reflowing, list markers and table alignment change nothing), reports each one `REMOVED`, `CHANGED` or `MOVED` (another file, place or section; into a comment or code block counts as changed), and exits 3 until each is in the allow file as `<id> <reason>`. Pure additions pass. It needs no model, and it does not guess which sentences matter.
- **Out of the lane's reach.** The orchestrator runs its installed copy, with an allow file it keeps outside every checkout. The script refuses to run from inside the checkout it judges, or with an allow file there. This is a process barrier, not a security one: an agent running as the same user can write any file, and an installed copy can be older than the repository's.
- **Your yes.** You see each removal or weakening as old → new with its reason, and nothing is allowed without your yes. An id covers the old and the new text, so a later change needs a new one.
- **A second reader.** The `improve` pattern ends with a reviewer, of another agent kind when one is installed, whose brief is to check that existing expertise is preserved.

#### What the preservation check cannot see

- a new sentence that cancels, narrows or adds an exception to an old one: the old one is still there. The preservation review and your reading of the diff cover this;
- what a script does: it reads instruction text and the lines of tests, not behaviour;
- whether an edit makes anything better: nothing here runs the instructions on a task. The loop limits loss; it does not measure gain;
- files outside the paths above, and uncommitted changes.

### The no-leak rule

What reaches a repository is the general lesson, never a detail of a task: "a gate's result was lost when the caller died", not which repository, service, branch, file, pull request or person it happened to. Raw notes never leave the state folder, and the improvement lane's agent never sees them, so it cannot copy a detail it was never given.

`feedback.sh sanitize` refuses (exit 3, one `LEAK <kind> line N: <what>` per finding) text that holds a link, an email, an `@handle`, a token or key, a `#number`, issue, pull request or ticket number, a long number, a commit id, an IP address, a path or branch (anything with `/` or `~`, except the plugin's own files), a file or domain name (except the plugin's own files), code (a fenced block, an inline code span that does not start with a plugin script or `herdr`/`git`/`gh`/`jq`/`yq`/`bash`, braces, `==`, `&&`, `$(`), quoted words (double or curly quotes, a quoted phrase in single quotes, a `>` quote line), a capitalised name in the middle of a sentence or a CamelCase word anywhere, and every denied word. Denied words are the names of the lanes and the repositories in the session's notes and queue (for each repository: its folder name, its remote's owner and name, its branches, its commit authors), plus `--repo DIR` and `--deny WORD`. `--strip` drops the leaking lines instead and refuses only when none is left.

### What the sanitiser cannot catch

It is a conservative pattern check, not an understanding of the text. It refuses rather than guesses, so it also refuses some harmless text (a sentence with a long number, a capitalised word mid-sentence); rewrite the lesson more generally. It cannot know:

- a name written in lower case that is not a denied word (a service or product named by a common word), or a capitalised name at the start of a sentence that is not an author of a repository it was given;
- a description precise enough to identify the task without naming it ("the payments retry bug from last week");
- a detail spelled to slip past it (a name split up, a paraphrased quote);
- anything in the diff itself: it checks the lessons, commit messages and pull request body, not code or instruction changes.

So the orchestrator also reads the improvement lane's diff for task details before its pull request opens, and you review it before merging.
