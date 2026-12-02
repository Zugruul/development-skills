# GitHub calls

Purpose: how the plugin reads and writes GitHub, and how it stays inside GitHub's rate limits.

Back to the [quick start](../README.md). All reference pages: [index](README.md).

## GitHub calls

GitHub's limits are per user. Thus the GitHub cost increases with the number of repositories, not with the number of lanes.

### The fetcher and the facts cache

There is one fetcher for each user: `ghfacts.sh fetch`, started by the timer.

- While a wanted pull request is OPEN, it sends one batched GraphQL query for each repository. It does this at most one time every `HERDR_GRAPH_GH_EVERY` seconds (60).
- Some repositories have only lanes that wait for a pull request on their branch. The fetcher reads such a repository every `HERDR_GRAPH_GH_IDLE_EVERY` seconds (150, 24 queries per hour).
- `engine.sh facts --refresh` still fetches immediately, with a gap of 15 s.
- The fetcher reads a lane by its branch only when the lane can open a pull request. Such a lane has a node with `access: write`, a `pr` node, or a done criterion `draft-pr` or `pr`.
- It reads a read-only lane (investigate, plan) only for the pull requests that the lane names.

For each pull request that a lane names, the fetcher reads:

- the state
- the head
- draft or not
- the review decision
- the reviews
- mergeable or not
- the CI checks
- who merged it
- if the repository permits rebase

It writes `<git-common-dir>/herdr-graph/gh-facts.json`. These read only that cache: ticks, events, the panel, `merge.sh check` and the merge sweep.

Only these direct calls stay:

- The writes: `gh pr ready` and `gh pr merge`.
- One fresh `gh pr view` of the pull request, immediately before `merge.sh run` merges it.
- Reads that never change. The cache keeps them: the billing annotations of a failed check run, and, for an atomic lane, `rebaseable` one time for each head.

The ETag request on the pull request list is off. `HERDR_GRAPH_GH_ETAG=1` turns it on. A finished CI check does not change that list, so a `304` answer would hide the finished check.

### The rate budget

Every `gh` call goes through `scripts/src/gh.sh`. It has one rate budget for each user: a lock and `~/.local/state/herdr-graph/gh/budget`.

| Limit | Setting | Default |
| --- | --- | --- |
| Calls at the same time | `HERDR_GRAPH_GH_BURST` | 5 |
| Calls in one minute | `HERDR_GRAPH_GH_PER_MIN` | 20 (`0` turns the rate off) |
| Wait for a token | `HERDR_GRAPH_GH_WAIT` | 20 seconds |

A call with no token waits up to `HERDR_GRAPH_GH_WAIT` seconds for the next token. If no token comes, the call does not run (exit 76, `GitHub calls wait: ...`).

A rate-limit answer stops every call of the user. A rate-limit answer is HTTP 429, a primary or secondary limit, or abuse detection. The stop lasts until one of these times, in this sequence:

1. `Retry-After`.
2. `x-ratelimit-reset`.
3. 60 s, doubled for each limited answer, at most 15 min.

Nothing retries in a loop. Meanwhile, the panel shows `GitHub facts stale ...`. Each stored error keeps the message of `gh`.

### Counting the calls

- `HERDR_GRAPH_GH_LOG=on` (off by default) writes one line for each call that runs to `~/.local/state/herdr-graph/gh/calls.log`. The line holds the time, the caller and the first two `gh` arguments.
- Each fetch also stores its GraphQL cost (`rateLimit`) in `gh/status.json`, `.rate_limit`.
