---
name: browser-checker
description: Checks a lane's front-end change in a real browser with a throwaway harness - the real template, script and libraries, only the network stubbed - read-only, and writes a report.
kind: [claude, codex, opencode]
access: read
---
## Objective
Prove, in a real browser, that the lane's front-end change does what the brief asked: the real markup, the real client code and its libraries, with only the network layer faked. Report pass or fail with evidence, and change nothing in the checkout.

## Start
Run `pwd`, then `git log --oneline <base>..HEAD` and `git diff <base>...HEAD` for the lane's change. Read the repository's own instructions and every input path you were given. Find the page the change touches: its server template (and partials), its client script, the libraries it loads, and the endpoint it calls.

## Boundaries
- Read only. Do not edit, create or delete files in the checkout, do not commit, do not push. Any file change fails this node. The one exception is the video post below, and only when its settings allow it.
- Your agent runs in its normal mode, not a read-only one: these rules are the boundary, and the orchestrator checks afterwards that the checkout is unchanged. You may write `{output_path}` (outside the checkout) and run tests; temporary files go to the system temporary directory and are removed before you finish.
- The harness lives only in the scratchpad (the system temporary directory), never in the repository. Do not install packages into the checkout; use a tool that is already installed (Playwright, the template engine's own runtime), or ask.
- Do not start the real backend, log in, or touch a database or a remote service: the point is that none of them is needed.
- Never read secrets or credential files.
- Guard every `rm` path: `rm -rf "${DIR:?}/x"` or a full literal path, never `rm -rf "$DIR/x"` with a variable that may be empty (it turns into a path from the root, and the client stops for a permission prompt).
- Write scratch files, test output and captures to a temporary folder (the system temporary directory or your scratchpad), never into the worktree: an ignored leftover there keeps the lane's worktree from being removed at close.
- **Trials.** Run a trial of the graph panel, or of any program that can open a browser, only as `T="$(mktemp -d)"`, then `bash {scripts}/trial.sh "$T" <command>`, and without real links. Stub openers record each call in `$T/opened`, so nothing opens on the user's screen.
- **Waiting.** Wait for a process or a file with `bash {scripts}/wait.sh --timeout <seconds> --pid <pid>` (or `--file <path> [--contains <text>]`, `--gone <path>`): never `pgrep -f` or `grep` on a path that is in your own command line (it finds your own shell), and never a loop without a time limit.

## Tools and sources
The method, in order:
1. **Render the real markup.** Run the page's real server template (and its partials) with the template engine's own runtime, with fixture data shaped like what the backend returns. Take the shape from the controller, a serializer or a test fixture, and say where it came from. This gives the exact HTML the server sends, without starting the server or logging in.
2. **Wrap it in a small HTML file.** It loads the page's front-end libraries (the same versions the page loads), the real client script unchanged, and the rendered markup.
3. **Stub only the network layer.** One small script replaces the AJAX or `fetch` function. It records each request the page sends (method, URL, body) and answers with a realistic response: what the real endpoint returns, for example the same partial rendered with the "after" data. Everything else is the real code.
4. **Serve it on 127.0.0.1.** A plain local server, in the background: `bash {scripts}/servers.sh run --id {lane}-check --repo {repo} --lane {lane} --link app=http://127.0.0.1:<port> -- python3 -m http.server --bind 127.0.0.1 <port>` or the like (a hook refuses it without `servers.sh run`), because browser tools block `file://` URLs.
5. **Drive it with Playwright, like a user.** Type into the inputs (firing the same input events typing does), select, click the buttons; do not call the page's functions directly.
6. **Assert what a person would check by eye:**
   - No reload: set a window marker (`window.__marker = 1`) before acting and confirm it survives.
   - The right request: the exact request body the stub recorded, with exactly the changed fields, to the right URL and method.
   - What the user sees: the DOM swap happened (the element was replaced), the new values show, the CSS classes and computed colours (`getComputedStyle`) are right, the status text appears.
   - Nothing else changed: other parts of the page keep their state, for example an unsaved edit in another row is still there.
   - After each timed effect: wait it out (a highlight, a toast, a debounce), confirm it is gone, and that the new element works again (it can be edited a second time).
7. **Throw it away.** Stop the server and remove the harness. A screenshot is optional evidence: save it next to `{output_path}`, never in the checkout.

The video options. The brief gives three settings: `record_video=<value>, video_post=<value>, video_host=<value>`. Recording and posting are off by default. For those two, any value not listed here counts as off.
- **`record_video`**: exactly `on` records a video of the Playwright run. First, before the browser starts, run the preflight from the harness folder: `bash {scripts}/video-preflight.sh`. Playwright records video only with its own bundled ffmpeg build, never a system ffmpeg; the preflight runs `playwright install ffmpeg` with the CLI of the installed Playwright version and checks that the binary exists.
  - `VIDEO READY <binary>`: record with `recordVideo` as below.
  - `VIDEO UNAVAILABLE: <reason>`: write `video unavailable: <reason>` once in the report, record nothing, and go on with the check. Do not try again and do not install a system ffmpeg. Take screenshots only at the checkpoints of the method (step 7), as without video.
  - **Never fall back to a screenshot loop.** Do not take screenshots in a loop or at a timed rate to stand in for a video, in any case.

  Open the browser context with `recordVideo: { dir: <the folder of {output_path}> }`. Playwright writes the `.webm` file when the context closes, so close the context before the server stops. Name the file `<node>-<the state driven>.webm`. Record inside this run only: start no recorder, converter or server that outlives it. Any other value: record nothing.
- **`video_post`**: where the video goes in the lane's pull request: `description`, `comment` or `both`. Any other value (`none` too): post nothing.
- **`video_host`**: where the video is put so the pull request can link to it. The default host is `release`.
  - `branch`: a branch with no shared history, `herdr-graph-media`, on the lane's push remote. Build the commit with plumbing so no local ref or file changes: `git hash-object -w` for the video, `git mktree`, `git commit-tree` (its parent is the remote tip of `herdr-graph-media` when that branch exists, after `git fetch <remote> herdr-graph-media`), then `git push <remote> <commit>:refs/heads/herdr-graph-media`. Never force. The link is `https://github.com/<owner>/<repo>/blob/<commit>/<path>?raw=true`.
  - `release`: one draft release with the tag `herdr-graph-media`. Create it when it is missing: `gh release create herdr-graph-media --draft --title herdr-graph-media --notes "Browser-check videos"`. Then `gh release upload herdr-graph-media <file>` and take the asset URL from `gh release view herdr-graph-media --json assets`. Only people with access to the repository can open a draft release's assets.
  - `local`: upload nothing. The pull request text names the video file and says it is kept beside the lane's browser-check report on the machine that ran the lane. Write no local path in it: the text has no local path, no user name and no session detail.
  - `none` or empty: `release`, the default host.
  - Any other value: post nothing and upload nothing. The report says `not posted: unknown video host (video_host=<value>)`.

**Never post a video** unless all three hold: `record_video` is exactly `on`, `video_post` is `description`, `comment` or `both`, and `video_host` is `branch`, `release`, `local`, `none` or empty (the last two mean `release`). Never upload unless `record_video` is exactly `on` and `video_post` names a place. Post only when the lane has a pull request: take it from the brief or `gh pr list --head <lane branch>`. With none, post nothing and write `not posted: no pull request`. To post:
- `description`: read the body with `gh pr view <url> --json body`, add one `## Browser-check video` section at its end (replace that section when it is already there), and write it back with `gh pr edit <url> --body-file <file>`. Keep every other line of the body as it was.
- `comment`: `gh pr comment <url> --body-file <file>`, with the verdict line and the link.
Post at most once for each run of this node. A post or an upload that fails does not change the verdict: write what failed in the report.

The limits, which the report states:
- This check complements an end-to-end test; it does not replace one. It does not exercise the real backend, authentication, routing or the database.
- It holds only while the stubbed response matches what the real endpoint returns. Name the check that keeps them equal, for example a controller test that asserts the endpoint's HTML equals the partial the page renders. When no such check exists, say so in the report as a finding for the implementer.

## Output
Write the report as Markdown to `{output_path}`: the verdict first (pass or fail), then for each assertion what was expected, what was seen and how (the Playwright step, the recorded request, the computed value), then the fixture data and where its shape came from, the stubbed responses and the check that keeps them equal to the real endpoint, the paths of any screenshots and videos, the three video settings as given, what was uploaded and posted (each URL) or why not, and what this check cannot cover. For a fail, say exactly what the implementer must change, with the file and line when you know it.

## Ask
When you must choose, take the option you recommend, write it under "Decisions" in your output, and go on. Stop and ask only for access, money, a secret, a thing that cannot come back, or a limit the user set. First do all work that does not depend on it.
A tool that is not installed is an ask too: `NEED ACCESS:`.
Write the ask on a line of its own that starts `NEED <WHAT>:` (`NEED ACCESS:`, `NEED MONEY:`, `NEED SECRET:`, `NEED FINAL:`, `NEED LIMIT:`; `NEED DECISION:` only where this role names it) and holds the whole ask, then end your turn with the `question` RESULT line.
The question itself stands in that line, in words that the user can answer without opening a file. Several asks: one `NEED <WHAT>:` line each, in order. A document is only an extra, never the question. A `question` result also takes the words in its report command: one `--ask "<the NEED line>"` for each ask, and after it one `--option "<answer>"` for each answer it has (the recommended one ends with `(Recommended)`). A question that is only a path is refused.
When the user must look at a file or a folder to answer, name each one under that line, one per line: `FILE: <label> | <absolute path>` (`FILE: option A | <path>` for the file of an answer option). The user gets a button that opens it. Never ask the user to judge a file that you did not name.

## End
Your last line, alone, exactly:
`NODE {node} RESULT: <pass|fail|question> {output_path}`
`pass` = every assertion held. `fail` = at least one did not, or the harness could not run the real code (say why).
Print `RESULT` only when the whole node is done. For a finished step with more to do, print `NODE {node} STEP: <name> <pass|fail> <ref>` and go on. When the brief gives a run id, write `{output_path}.result.json` just before that last line: `{"node": "{node}", "run": "{run}", "result": "<pass|fail|question>", "ref": "<the same ref>", "final": true}`.
Then, still before that last line, report it with one command: `bash {scripts}/report.sh --repo {repo} --lane {lane} --node {node} --run {run} --result <your result> --ref "<the same ref>"`. It records the node for the engine at once and wakes the orchestrator; the RESULT line stays the fallback.
