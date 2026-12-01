# The browser-check node

A `browser-check` node checks a lane's front-end change in a real browser, read-only, after the gate passed. Its role is `../roles/browser-checker.md`: render the page's real server template with fixture data, load the real client script and its libraries, stub only the AJAX or `fetch` layer, serve it on 127.0.0.1, drive it with Playwright like a user, and assert the DOM, the styles, the requests sent and that the page did not reload. The harness stays in the scratchpad and the server is stopped.

The node name is `browser-check`: node names use `[a-z0-9-]`, so the `browser_check` of a request is written with a hyphen.

## When to offer it

Offer it when the idea changes what a user sees or does in a browser and unit tests do not reach it: a server template or partial, a client script, event wiring, a DOM swap after a request, styles or classes set by code, a timed effect (a highlight, a toast, a debounce). Recommend it when the user asks to check the change in a browser, or when the change swaps DOM after a request.

Do not offer it for back-end only changes, documentation, or a page with no client script. It is not a replacement for an end-to-end test the repository already runs: when one covers the change, the gate runs it and this node is not needed.

## How to add it to a lane

The pattern language has no condition on the files a change touches: `when:` only reads the result of the node a node needs (`pass`, `changes`, `fail`), and the language is frozen. So no shipped pattern carries the node. The orchestrator adds it to the lane's graph instead:

1. Take the pattern the router picked (`solo`, `pair`, `preview`, `atomic`, `fast`).
2. Add one `browser-check` node after the gate: `needs` the gate node, `when: pass`, `access: read`, and `retry: { to: impl, on: fail }` (the implementer's node in that pattern). Add the three video inputs to `inputs:` and the line `Video: record_video={record_video}, video_post={video_post}, video_host={video_host}.` to the node's brief ("Video options").
3. Write the graph to `<scratch>/<lane>.yaml` and validate it: `check-pattern.sh <file> --repo <repo>`.
4. Offer it in the lane type question as `custom: <pattern>-browser` (the orchestrate skill, "Offer the lane type"), with its graph as the preview. Start it with `lane.sh new --pattern <pattern>-browser --pattern-file <file> --input record_video=off --input video_post=none --input video_host=release`. Change a video input only when the user asks for it.

In a pattern with a reviewer, put the node before the review (`review` then needs `browser-check`), so the reviewer reads the browser report too. A repository that wants the node on every lane copies such a graph into its own `.herdr-graph/patterns/`.

`solo` with the node:

<!-- browser-check-graph -->
```yaml
when: "Implement a front-end change and check it in a real browser before the pull request."
inputs: [idea, record_video, video_post, video_host]
nodes:
  impl:
    agent: implementer
    access: write
    brief: "{idea}"
  tests:
    gate: "{gate}"
    needs: [impl]
    retry: { to: impl, on: fail }
  browser-check:
    agent: browser-checker
    access: read
    needs: [tests]
    when: pass
    brief: "Check this lane's front-end change in a real browser. The change was meant to: {idea}. Video: record_video={record_video}, video_post={video_post}, video_host={video_host}."
    retry: { to: impl, on: fail }
done:
  - gate: tests
  - draft-pr
```

## The brief

The node's brief is the role body (as for every agent node, `brief-format.md`), then a `## Brief` section with the page or pages to check, the states to drive (the user's steps), and what the user should see. Name the endpoint the page calls and the test that keeps its response equal to the stub (for example a controller test); when there is none, the node reports it.

## What comes back

A Markdown report at the node's output path: pass or fail first, then each assertion with what was expected and seen, the fixture data and stubbed responses, optional screenshot paths (outside the checkout), and the limits. The RESULT line is `NODE browser-check RESULT: <pass|fail|question> <report>`.

- `pass`: record it (`lane.sh node`), and the lane goes on.
- `fail`: check the report, then `lane.sh retry --lane L --node browser-check`; the implementer gets the report as its follow-up.
- The checkout must be unchanged, as for every read node: any change fails the node.

## Video options

Three lane inputs control a video of the browser run. Recording and posting are off by default; the host defaults to `release`. The pattern language has no default values, so a lane graph with the node declares the three inputs, and `lane.sh new` refuses a lane that does not give them (`MISSING INPUT`). Pass the default values unless the user asks for more.

| Input | Default value | Other values | What it does |
| --- | --- | --- | --- |
| `record_video` | `off` | `on` | Records a `.webm` video of the Playwright run (`recordVideo`), saved beside the node's report, never in the checkout. |
| `video_post` | `none` | `description`, `comment`, `both` | Adds the video to the lane's pull request: a `## Browser-check video` section at the end of the description, a comment, or both. Needs `record_video=on` and a host. |
| `video_host` | `release` (also for `none` or empty) | `branch`, `local` | Where the video is put so the pull request can link to it. Used only while `record_video=on` and `video_post` names a place. |

The host values:

- `branch`: the orphan branch `herdr-graph-media` on the lane's push remote, built with git plumbing (no local ref or file changes) and pushed without force. In a public repository, the video is public.
- `release`: an asset of one draft release, tag `herdr-graph-media` (`gh release upload`). Only people with access to the repository can open it.
- `local`: no upload. The pull request text names the file and says it stays beside the report on the machine that ran the lane. Remote reviewers cannot see it.

The default host is `release`: GitHub has no API to upload a video to a pull request, and a draft release asset is visible only to people with access to the repository. When `video_host` is `none` or empty, the role uses `release`. Any other value it does not know: nothing is uploaded or posted, and the report says `not posted: unknown video host`.

The rules, which the role enforces:

- Playwright records video only with its own bundled ffmpeg build, never a system ffmpeg. With `record_video=on`, the role first runs `scripts/video-preflight.sh` (passed to the role as `{scripts}`): it runs `playwright install ffmpeg` with the CLI of the installed Playwright version (`node_modules/.bin/playwright`, `playwright` or `npx --no-install playwright`) and checks that the binary exists. It prints `VIDEO READY <binary>`, or `VIDEO UNAVAILABLE: <reason>` (exit 3).
- When ffmpeg cannot be installed, the report says `video unavailable: <reason>` once and the check goes on without video, with screenshots only at the method's checkpoints. The verdict does not change. The role never falls back to a screenshot loop.
- A video is posted only when `record_video=on`, `video_post` names a place and `video_host` names a host (or is `none` or empty: `release`). A video is uploaded only when `record_video=on` and `video_post` names a place. For `record_video` and `video_post`, any value the table does not list counts as off.
- A post needs the lane's pull request. Without one, the report says `not posted: no pull request`.
- The recording ends with the browser context. No recorder, converter or server outlives the node.
- A post that fails does not change the verdict. The report says what failed.
- The implementer may later rewrite the pull request description and drop the section. A comment stays.

## Its limits

- It complements an end-to-end test; it does not replace one. It does not exercise the real backend, authentication, routing or the database.
- It holds only while the stubbed response matches what the real endpoint returns. A controller (or request) test that asserts the endpoint's output equals what the page renders keeps them equal.
