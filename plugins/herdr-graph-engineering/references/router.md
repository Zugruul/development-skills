# Router

How the orchestrator turns one idea into one lane. Rules first; your own judgement only when no rule matches; a question to the user when it is still unclear. Never guess.

## One idea, one lane

- One idea, one task or one report is **one** lane. Never split it into lanes by your own choice: not one lane per phase, per part or per action item.
- The lane does the whole task. One branch with one pull request is the default. When the work is too big for one pull request, the same lane opens several pull requests in sequence, one by one.
- A split is a **suggestion** to the user, never a decision. When smaller lanes would land more easily (independent parts, a large diff, different reviewers or risk), add one option to the lane type question (section 6): "Split into N lanes: <parts>", with the reason. Recommend it only when the parts are independent and each one lands alone; else "One lane" stays recommended.
- Make split lanes only after the user says yes. Under AFK a split suggestion waits for the user: AFK never splits.
- New work for a task that a lane runs goes to that lane (`lane.sh note`, a follow-up prompt), not to a new lane.

## 1. Which repository

- The idea names it ("in monorepo", a path, a pull request URL): use that.
- Otherwise the repository of the orchestrator's own checkout, **only if** the user has been working in only that one this session. Anything else: ask, listing the repositories that have a Herdr workspace open.
- The target repository is `git -C <target> rev-parse --show-toplevel` of the checkout being changed. A standalone clone nested inside another repository (its own `.git`, gitignored there) is its own target, even when the orchestrator runs from the enclosing one.

## 2. Which pattern

Read every available pattern's `when:` line (the repository's `.herdr-graph/patterns/`, then `~/.config/herdr-graph/patterns/`, then the plugin's `patterns/`; the first with a name wins). Then:

| The idea | Pattern |
| --- | --- |
| asks to implement, add, fix, change, remove, refactor, update something | `solo` |
| is an improvement lane the feedback loop offered and the user accepted (never an ordinary idea) | `improve` |
| the same, and the user asks for a review or a second opinion, or the change touches security, authentication, data deletion or migration, money, or a public interface | `pair` |
| a fast fix: asks for `fast` by name, or says fast, or wants the pull request as soon as possible, with the gate still run | `fast` |
| a hotfix: asks for `hotfix` by name, or says hotfix or urgent | `hotfix` (`--input merge=off` when the user wants no merge: the lane ends at the open pull request; details in `hotfix.md`) |
| is a user-facing change and the user wants to see a plan or a UI preview before implementation | `preview` |
| asks to explore and document UI options for a screen or feature with the user's picks, and no code (a design report: the user picks on the ui-design hub; only approved options go in the report) | `design-report`, optional `--input design_system=<name, path or link>`, `screens`, `refs`, `swipe=on` (asked with the lane type question, below) |
| asks for an atomic **lane**, **atomic commits** or **commit-by-commit review**, or a draft pull request from the start that grows | `atomic` |
| asks to do or fix something that is not a code change: set up or repair a tool, a machine, a service, an account or a configuration, sort or move files, prepare a document to send (a change to the repository's files is `solo` or another changing pattern) | `task` |
| asks why, how, where, what, whether; asks to investigate, find out, explain, compare, check | `investigate` |
| asks to watch, monitor or keep an eye on something (lanes, a pull request, a deploy, a process, a URL, a log, a cluster) and report back | `monitor`, with `--input targets=<lanes, PR URLs or cmd: <read command>>`; optional `probes` (a probes file you write from the user's words: anything that can be read, shown once at approval), `interval`, `until`, `report` (see `monitor.md`) |
| asks to feed work from a source as ongoing work runs out (GitHub issues, Jira tickets, ClickUp tasks, an epic, any command that prints JSON lines) | `ingest`, started with `ingest.sh new` (not `lane.sh new`): `--source`, `--scope`, `--query`, `--command` (the adapter), `--gate` (the gate the user approved for the lanes it feeds); mode `propose` by default: each item is a question on the ingest lane; relay the answer with `ingest.sh start` or `ingest.sh skip`, and under AFK never answer it yourself; writeback off (see `ingest.md`) |
| names one pull request to review | `review`, with `--input pr=<url>` |
| names two or more related pull requests to review together | a stack: `make-review-stack.sh --pr <url> --pr <url> ... --out <scratch>/<lane>.yaml`, then `--pattern-file` |
| explicitly asks to take over or adopt agents that already run outside the graph | the orchestrate skill's "Adopting an agent": `adopt.sh` for one still at work, the `adopt` pattern for one already finished; never otherwise |
| matches the `when:` of a repository or user pattern better than the above | that pattern |
| fits none, or would need steps no pattern has | `plan`: a planner drafts a custom graph; the user approves it before it runs |
| fits two | ask the user, naming the candidates |

Pick the **smallest** pattern that does the job. One agent is the default; more agents only when the pattern says so. Never pick `fast` by default: only when the user asked for it in the words above. It still has a focused test and the gate; it only opens the draft pull request before the gate runs. Never pick `hotfix` by default either: only for the words above. It has no gate and no review node, and with auto-merge on it merges at once; when in doubt between `fast` and `hotfix`, ask.

**A ticket** ([Tickets](../README.md#tickets)): any pattern carries one. When the idea names a ticket, start the lane with `--input ticket=<id>`; an `investigate` lane and the lane that builds what it found can share it. A ticket made after the lane started: `lane.sh set --lane <lane> --key ticket --value <id>`. No ticket is fine: never ask for one.

About `atomic`:

- "Atomic" as a property of the code does **not** match: "make the file write atomic" is `solo`.
- On your own judgement, recommend `atomic` only for a change with several separate steps that a person will review commit by commit. For a small change, recommend `solo`.
- Urgent stays `fast` or `hotfix` (hotfix and urgent: `hotfix`). "Plan first" stays `preview`.
- If `pair` and `atomic` both fit, ask.
- It is only a recommendation: an `atomic` lane starts only from the user's answer to the lane type question (the orchestrate skill, "The atomic lane").

About a browser check in a stubbed harness (the `browser-check` node, a custom graph):

- When the idea changes what a user sees or does in a browser (a server template or partial, a client script, event wiring, a DOM swap after a request, styles set by code, a timed effect), also offer the picked pattern with a `browser-check` node after its gate, as a `custom` option. Recommend it when the user asks to check the change in a browser.
- The node uses the `browser-checker` role: the real template, client script and libraries in a real browser, with only the network layer stubbed. It is read-only and reports pass or fail with evidence.
- No shipped pattern carries this harness check (the `browser` node below checks a running environment instead), because `when:` cannot test which files a change touches. How to add it, the graph and its limits: `browser-check.md`.
- It has three video inputs: `record_video` (`on` records the run), `video_post` (`description`, `comment` or `both` of the lane's pull request) and `video_host` (default `release`: a draft release asset; also `branch` or `local`). Start the lane with recording and posting off; set one only when the user asks. Never post a video unless `record_video=on` and `video_post` names a place: `browser-check.md`, "Video options".

About the browser check of a running environment (the `browser` node, built into `pair`, `preview` and `atomic`; [Running nodes](running.md), "Browser check"):

- Propose it only for a **user-facing change** (a page, a flow, a form, UI copy users see) or a lane that **targets a running environment** (the idea names a URL, staging, a preview environment). Otherwise do not mention it.
- It exists in only `pair`, `preview` and `atomic`: never propose it for `solo`, `fast`, `investigate`, `monitor`, `review`, `improve`, `adopt`, `plan` or `task`. It never changes which pattern you recommend.
- It runs only when the lane gets a `url`. Never guess a URL, and never propose a production one.

About the inputs of a `design-report` lane. Ask them when the lane is about to start, in the same dialog as the lane type question (section 6), only when `design-report` is the chosen type or the recommended one:

- **Swipe step.** Add the question "Add a like/dislike (swipe) step to learn your taste?" with the answers No first (it is optional) and Yes. Yes starts the lane with `--input swipe=on`. No sets nothing: the prefs node then runs its rounds only.
- **Design system.** Only when it cannot be inferred from the idea or the repository: "Which design system should the options follow?", with the candidates you found and "Find it in research". A name, path or link starts the lane with `--input design_system=<it>`. "Find it in research" sets nothing: the research node finds it, or asks.
- **Reference sites.** "Add reference sites to Dribbble and Mobbin?", with No first. Sites the user names start the lane with `--input refs=<the sites, with Dribbble and Mobbin unless the user removes them>`.
- No question tool: ask them in plain text with the lane type question, lettered, the defaults first.

## 3. Lane name

A lowercase slug of at most 24 characters, saying what the lane is about: `task-rate-limit`, `why-sync-slow`. Unique among the repository's open lanes (`lane.sh list`). A lane of the `monitor` pattern is named `monitor-<slug>`: `monitor-deploy`, `monitor-pr-42` (`lane.sh new` warns about another name, and keeps it). An ingest lane is named `ingest-<instance>` by `ingest.sh new` (override with `--lane`); it has no branch and no checkout.

## 4. Gate command (patterns with a `{gate}` node)

Read the repository's own instructions (`AGENTS.md`, `CLAUDE.md`, contributing notes) and its manifest (`package.json` scripts, `Makefile`, `pyproject.toml`, ...). Propose the narrowest command that proves the change: the package's own tests rather than the whole monorepo. Show it in the lane approval; it runs only after the user approved it. A command proposed by a pattern that came from a cloned repository is shown the same way: nothing runs that the user has not seen.

For `atomic`, also propose the quick command and the base ref (`--input quick=... --input base=...`), and find the push remote (below). The quick command runs at each commit alone, so it must work in a **clean checkout**: it includes any necessary install step. With no such command, propose `none` and say what that means.

### The push remote (`atomic`)

Take it from the push configuration of the repository, in this order: `git config branch.<lane branch>.pushRemote`, then `git config remote.pushDefault`, then the only remote when there is only one. In each other case (`ASK`), ask the user.

- Do not use `branch.<lane branch>.remote`: a lane branch made from `upstream/main` can track `upstream`, and in a fork a push there publishes unreviewed code upstream.
- Find the remote of `base` with `git rev-parse --symbolic-full-name <base>`, matched against `git remote`. A local base, such as `main`, has none.
- If the push remote is different from the remote of `base`, ask the user before the lane starts.
- The offer shows the URL of `git remote get-url --push <remote>`. Remove any user name or token from the URL before you show or store it.
- For a fork, the first `pr` node must give `gh pr create` the base repository, and `<owner>:<branch>` as the head.

These functions are those rules; run them in the lane's repository:

<!-- push-remote -->
```bash
push_remote() { # lane branch -> a remote name, or ASK
    git config "branch.$1.pushRemote" || git config remote.pushDefault ||
        { [ "$(git remote | grep -c .)" -eq 1 ] && git remote; } || echo ASK
}
base_remote() { # base ref -> its remote, or nothing for a local ref
    local full r
    full="$(git rev-parse --symbolic-full-name "$1")"
    for r in $(git remote); do
        case "$full" in "refs/remotes/$r/"*) echo "$r" ;; esac
    done
}
push_url() { # remote -> its push URL, without a user name or token
    git remote get-url --push "$1" | sed -E -e 's#^([A-Za-z][A-Za-z0-9+.-]*://)[^/]*@#\1#' -e 's#^[^/:]*@##'
}
```

## 5. Branch and worktree

- Make the lane's checkout with the `herdr:worktree` skill (`herdr worktree create`): it is what Herdr links to the repository, and what cleanup removes with `herdr worktree remove`. A workspace from `herdr workspace create` has no such link. A standalone clone is only for when the user asks for one; its lanes are still visible through the registry `lane.sh new` writes.
- Changing patterns (`solo`, `pair`, `fast`, `preview`, `atomic`), and `hotfix`: branch `feat/<lane>`, base a freshly fetched `origin/<main branch>`.
- The `improve` pattern changes files too, and takes the same branch and base.
- `design-report` changes only `docs/`: branch `feat/<lane>`, the same base. Its gate is fixed (`docs-only.sh`), not the repository's test command.
- Read-only patterns (`investigate`, `plan`, `monitor`): branch `look/<lane>` from the same base. It exists so the checkout is the lane's alone.
- `task`: branch `task/<lane>` from the same base. Its survey writes the lane's graph of steps (references/steps.md), the user approves it once, and the engine runs it; the work happens where the task lives (input `target`), and the lane opens no pull request. For a folder with no git, pass it as `--repo`: the lane lives in the state folder.
- Review patterns: one worktree per pull request at its head. Fetch the head first (`git fetch origin pull/<n>/head:look/pr-<n>` on GitHub, which also works for forks), then a worktree on `look/pr-<n>`. A merged pull request gets no worktree and no review: it is read from the default branch as reference only.
- Path: a worktree location rule counts only from that repository's own instructions (at its toplevel), otherwise Herdr's default. A rule from an enclosing repository, or from the orchestrator's own checkout, never applies to a nested standalone clone. The path must not fall inside another repository's working tree unless the target's own rule puts it there; `herdr:worktree` checks this.
- A lane that needs one more checkout (another repository, or a second checkout of its own): offer the options of [Worktree options](worktree-options.md), "Same lane, new Git worktree" among them.

## 6. The lane type question

`scripts/lane-types.sh --recommend <pattern> --repo <repo>` prints every lane type the lookup finds (repository, user and plugin patterns), ranked by fit, one line each: name, label, origin, reason (the pattern's `when:`). Add `--stack` for a review stack and `--custom <name>` when you propose a hand-written graph. Every lane type stays selectable: never drop one, also not at an option limit.

- **Order.** Put the recommended one first with its reason. When `atomic` fits and is not recommended, it is second. When it is recommended, it is only first. `atomic` fits an idea that changes files and is not in this list: `atomic` is **never** offered for `improve`, `adopt`, `investigate`, `plan`, `review` or a review stack. Nor for `monitor`, `design-report` or `task`. Then come the other lane types in the script's order: the changing patterns, `design-report`, `task`, the repository and user patterns, the reading patterns, then `improve` and `adopt` (after a reading recommendation the reading patterns come first). `custom` takes a place only when you propose a hand-written graph, and it is last. `fast` can be an option; recommend it only as this router allows.
- **A split option.** When smaller lanes would land more easily ("One idea, one lane", above), add one option "Split into N lanes: <parts>" after the lane types, with the reason in its description. Recommend it only when the parts are independent and each one lands alone. It is never chosen for the user, also not under AFK.
- **Each option** carries its graph as the option's `preview` (nodes, `needs`, retries). Where the question tool has no `preview`, write each graph in the details file and name it in the question (`running.md`, "Question dialogs"). Each option's description is one sentence: when this lane type fits.
- **Labels.** Only a pattern shipped in the plugin's `patterns/` is labelled with its bare name (`check-pattern.sh` prints `(plugin)`). Label every other option (a hand-written graph, a pattern file, a user or repository pattern) `custom` or `custom: <name you suggest>`; the lane then shows as that everywhere. To keep a suggested name, start the lane with `--pattern <name> --pattern-file <file>`. When you propose a hand-written graph, it is one more option labelled `custom`, and its `preview` shows that graph. Never start a hand-written graph without that choice.
- **With an option limit** (four in AskUserQuestion), page through the list. Write the full ranked list in the question text, numbered, one line per type with its reason. Offer the first 3 types as options and a fourth option `More lane types`. When the user picks `More lane types`, ask again with the next 3 types and `More lane types`; the last page offers up to 4 types. A typed answer ("Other") with a name from the list also selects it. Why this shape: one question per page keeps the ranked order, shows every type in the text from the first page, and keeps every type one pick away. Several questions in one call do not fit: each one needs its own answer.
- **Without such a limit**, also without a question tool, show every lane type, in this order.
