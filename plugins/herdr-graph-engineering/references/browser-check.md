# The browser-check node

A `browser-check` node checks a lane's front-end change in a real browser, read-only, after the gate passed. Its role is `../roles/browser-checker.md`: render the page's real server template with fixture data, load the real client script and its libraries, stub only the AJAX or `fetch` layer, serve it on 127.0.0.1, drive it with Playwright like a user, and assert the DOM, the styles, the requests sent and that the page did not reload. The harness stays in the scratchpad and the server is stopped.

The node name is `browser-check`: node names use `[a-z0-9-]`, so the `browser_check` of a request is written with a hyphen.

## When to offer it

Offer it when the idea changes what a user sees or does in a browser and unit tests do not reach it: a server template or partial, a client script, event wiring, a DOM swap after a request, styles or classes set by code, a timed effect (a highlight, a toast, a debounce). Recommend it when the user asks to check the change in a browser, or when the change swaps DOM after a request.

Do not offer it for back-end only changes, documentation, or a page with no client script. It is not a replacement for an end-to-end test the repository already runs: when one covers the change, the gate runs it and this node is not needed.

## How to add it to a lane

The pattern language has no condition on the files a change touches: `when:` only reads the result of the node a node needs (`pass`, `changes`, `fail`), and the language is frozen. So no shipped pattern carries the node. The orchestrator adds it to the lane's graph instead:

1. Take the pattern the router picked (`solo`, `pair`, `preview`, `atomic`, `fast`).
2. Add one `browser-check` node after the gate: `needs` the gate node, `when: pass`, `access: read`, and `retry: { to: impl, on: fail }` (the implementer's node in that pattern).
3. Write the graph to `<scratch>/<lane>.yaml` and validate it: `check-pattern.sh <file> --repo <repo>`.
4. Offer it in the lane type question as `custom: <pattern>-browser` (the orchestrate skill, "Offer the lane type"), with its graph as the preview. Start it with `lane.sh new --pattern <pattern>-browser --pattern-file <file>`.

In a pattern with a reviewer, put the node before the review (`review` then needs `browser-check`), so the reviewer reads the browser report too. A repository that wants the node on every lane copies such a graph into its own `.herdr-graph/patterns/`.

`solo` with the node:

<!-- browser-check-graph -->
```yaml
when: "Implement a front-end change and check it in a real browser before the pull request."
inputs: [idea]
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
    brief: "Check this lane's front-end change in a real browser. The change was meant to: {idea}"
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

## Its limits

- It complements an end-to-end test; it does not replace one. It does not exercise the real backend, authentication, routing or the database.
- It holds only while the stubbed response matches what the real endpoint returns. A controller (or request) test that asserts the endpoint's output equals what the page renders keeps them equal.
