# Feedback loop

Purpose: how the feedback loop turns lane notes into improvement pull requests without task details.

Back to the [quick start](../README.md). All reference pages: [index](README.md).

## Feedback loop

The feedback loop is off by default.

- `/herdr-graph-engineering:feedback-loop` turns it on or off for one orchestrator session. It asks with the question tool of the client where there is one, else in plain text.
- The orchestrator asks the same question once at its start.
- The session file stores the choice (`session.sh set --key feedback --value on|off`), so the choice survives a compaction.
- The resume block shows it as `FEEDBACK LOOP: on|off`.

When the loop is on:

1. **Before a lane is cleaned up**, the orchestrator collects notes:
   - It asks the agents of the lane that are still live how the whole flow could have been better: pattern, roles, briefs, gates, reviews, panel, scripts, the behaviour of the orchestrator.
   - It writes its own note.
   - It asks the agents, and itself, which guidance helped or prevented a mistake.

   `feedback.sh add` keeps these raw notes in `${XDG_STATE_HOME:-~/.local/state}/herdr-graph/sessions/feedback/<session>.yaml`, outside every repository. Until the orchestrator has a note for the lane, `feedback.sh due --lane L` prints `FEEDBACK <lane>`. While it does, the engine does not release the agents of a merged lane (`dispose.sh`: `NOT DISPOSED: feedback due`). The engine prints `DO <lane> feedback due: ...` and sends the orchestrator one feedback-due event. `dispose.sh --yes` still releases the agents, with a `WARNING` on stderr.
2. **Notes become lessons.** The orchestrator writes general lessons from the notes with `feedback.sh lesson`. The script stores a lesson only when the sanitiser finds no task detail in it.
   - Each lesson names the notes that support it (`--from-note`). The script records these notes with their lanes.
   - `feedback.sh lessons --support` shows them to you when a lane is offered.
   - No brief and no repository gets them.
3. **Lessons become pull requests.** The orchestrator offers an improvement lane in the repository of the plugin. It does this every few lessons, at the end of a session, or when you ask.
   - Its brief is the open lessons (`feedback.sh lessons`) and nothing else.
   - It changes only the instructions, skills, roles, patterns, references and scripts of the plugin.
   - Its commit messages and pull request body must pass `feedback.sh sanitize` before the pull request opens.
   - You merge it as any other pull request.
   - While it is open, its lessons wait (`feedback.sh proposed`).
   - The lessons count as used only after the pull request merged (`feedback.sh used --ref`, which asks `gh`).
   - A pull request closed unmerged opens its lessons again, with the reason (`feedback.sh reopen`).

   Lessons about the repository that the lanes worked in go to the documentation of that repository instead (below).

### Lessons about the repository

The loop has a second target in addition to the plugin: the documentation of the repository that a lane worked in. Before cleanup, the orchestrator also asks the agents and itself how the `AGENTS.md`, `CLAUDE.md`, READMEs and docs of that repository could have helped more:

- guidance that was missing or wrong;
- rules that agents often tripped over;
- context that was hard to find;
- places where agents read too much or too little (context to trim, split or point to);
- commands that did not work as documented.

These notes and lessons carry `--target repo --repo R`. They are kept apart from the lessons of the plugin:

| Command | Lists |
| --- | --- |
| `feedback.sh lessons` | the lessons of the plugin |
| `feedback.sh lessons --target repo --repo R` | the lessons of that repository |

Each improvement lane gets only its own lessons.

The improvement lane of a repository:

- runs in that repository;
- follows the rules of that repository for branches, commits, checks and pull requests;
- edits only its documentation (`AGENTS.md`, `CLAUDE.md`, READMEs, docs), never code, configuration or tests.

The bar is higher. A repository lesson must be a general improvement that helps other tasks there, for example "the agent instructions should say how to run a single test and where its output goes". It is never the task, ticket, pull request, branch, service-specific bug or data that produced it.

- `feedback.sh lesson --target repo` checks the lesson with `--strict`. This also refuses identifiers (`snake_case` words, words with digits) and all inline code.
- The pull request body and commits must pass `feedback.sh sanitize --strict`.
- The orchestrator reads the diff.

### Keeping what the skills know

An instruction that is improved again and again can lose the specific knowledge that made it useful, one reasonable edit at a time. Thus the loop adds and extends. A removal is deliberate, visible and approved:

- **The brief** of every improvement lane asks for the smallest targeted edit. It allows no rewrite, merge, shortening or move of existing instruction text. It asks for a question before any removal or weakening. A note that says someone read something and did not need it never becomes a deletion by itself.
- **The preservation check**, `guard.sh check --repo <lane worktree> --base origin/<main> [--target repo] [--allow <file>]`, compares the instruction text of the branch with its merge base.
  - For the plugin, the instruction text is everything under `skills/`, `roles/`, `patterns/` and `references/`, plus every line of the existing tests and of the check itself.
  - For a repository, it is `AGENTS.md`, `CLAUDE.md`, READMEs and the text files under `docs/`.
  - It splits Markdown into sentences, headings, table rows and code lines. Reflowing, list markers and table alignment change nothing.
  - It reports each one as `REMOVED`, `CHANGED` or `MOVED` (to another file, place or section). A move into a comment or a code block counts as changed.
  - It exits 3 until each one is in the allow file as `<id> <reason>`.
  - Pure additions pass.
  - It needs no model, and it does not guess which sentences are important.
- **Out of the reach of the lane.** The orchestrator runs its installed copy, with an allow file that it keeps outside every checkout. The script refuses to run from inside the checkout that it judges. It also refuses an allow file there. This is a process barrier, not a security barrier. An agent that runs as the same user can write any file. An installed copy can be older than the copy in the repository.
- **Your yes.** You see each removal or weakening as old → new with its reason. Nothing is allowed without your yes. An id covers the old and the new text, so a later change needs a new id.
- **A second reader.** The `improve` pattern ends with a reviewer, of another agent kind when one is installed. Its brief is to check that the existing expertise is preserved.

#### What the preservation check cannot see

- A new sentence that cancels, narrows or adds an exception to an old one: the old one is still there. The preservation review and your reading of the diff cover this.
- What a script does: the check reads instruction text and the lines of tests, not behaviour.
- Whether an edit makes anything better: nothing here runs the instructions on a task. The loop limits loss. It does not measure gain.
- Files outside the paths above, and uncommitted changes.

### The no-leak rule

What reaches a repository is the general lesson, never a detail of a task. For example: "a gate's result was lost when the caller died". It never says the repository, service, branch, file, pull request or person. Raw notes never leave the state folder. The agent of the improvement lane never sees them, so it cannot copy a detail that it never got.

`feedback.sh sanitize` refuses text that holds any of these (exit 3, one `LEAK <kind> line N: <what>` per finding):

- a link, an email, an `@handle`, a token or key;
- a `#number`, an issue, pull request or ticket number, a long number, a commit id, an IP address;
- a path or branch: anything with `/` or `~`, except the files of the plugin;
- a file or domain name, except the files of the plugin;
- code: a fenced block, braces, `==`, `&&`, `$(`, or an inline code span that does not start with a plugin script or `herdr`/`git`/`gh`/`jq`/`yq`/`bash`;
- quoted words: double or curly quotes, a quoted phrase in single quotes, a `>` quote line;
- a capitalised name in the middle of a sentence, or a CamelCase word anywhere;
- every denied word.

Denied words are:

- the names of the lanes and the repositories in the notes and the queue of the session. For each repository: its folder name, the owner and name of its remote, its branches, its commit authors;
- the words from `--repo DIR` and `--deny WORD`.

`--strip` drops the lines that leak instead. It refuses only when no line is left.

### What the sanitiser cannot catch

The sanitiser is a conservative pattern check. It does not understand the text. It refuses rather than guesses, so it also refuses some harmless text, for example a sentence with a long number or a capitalised word in the middle of a sentence. Then write the lesson more generally. It cannot know:

- a name in lower case that is not a denied word, such as a service or product named by a common word;
- a capitalised name at the start of a sentence that is not an author of a repository it got;
- a description so precise that it identifies the task without its name, such as "the payments retry bug from last week";
- a detail spelled to get past it, such as a name split into parts or a paraphrased quote;
- anything in the diff itself: it checks the lessons, commit messages and pull request body, not code or instruction changes.

Thus the orchestrator also reads the diff of the improvement lane for task details before its pull request opens. You review it before you merge it.
