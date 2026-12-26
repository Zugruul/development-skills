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
- With the session monitor on, one `gh run list` for each health check. While the calls wait, the check shows the last known state with its age.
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

A rate-limit answer stops every call of the plugin. Only these are a rate-limit answer:

- HTTP 429.
- HTTP 403 with `Retry-After`, with `x-ratelimit-remaining: 0`, or with no message.
- The GraphQL error type `RATE_LIMITED`, also with HTTP 200.
- A failed answer whose message says it: a primary limit, a secondary limit or abuse detection.

The words of a title, a branch or a check name never count. The stop lasts until one of these times, in this sequence:

1. `Retry-After`.
2. `x-ratelimit-reset`.
3. 60 s, doubled for each limited answer, at most 15 min.

Nothing retries in a loop. Meanwhile, the panel shows `GitHub facts stale ...`. Each stored error keeps the message of `gh`.

The fetcher also waits after other failures. The panel and the waiting calls give the true reason:

| Reason | Panel text | Longest wait |
| --- | --- | --- |
| A rate limit with no time in its answer | `rate limited` | 15 min |
| A network error: no connection, DNS, a timeout, a 5xx answer | `network error` | 2 min |
| Another error | its message | 10 min |

### What the limit was

`~/.local/state/herdr-graph/gh/limits.log` keeps the last 50 limit answers. A success does not clear it. Each line has five parts, with tabs between them:

1. The time (UTC).
2. The HTTP status code (`-` when `gh` did not say it).
3. The limit headers: `retry-after` and `x-ratelimit-*`.
4. The message of GitHub.
5. The caller: script, line and function.

It holds no token and no query text.

- `x-ratelimit-remaining: 0` is the primary limit: the points of the hour are used.
- A message with `secondary rate limit` is the secondary limit: too many calls in a short time.
- No new line at the time of the alert: GitHub gave the plugin no limit answer.

### CI of a pull request

`scripts/pr-ci.sh --pr URL` tells the CI state from the facts cache. `--wait --timeout S` waits for it. It sends nothing to GitHub.

- An answer gives the age of the facts. Facts older than `HERDR_GRAPH_CI_FACTS_MAX` seconds (300) give `unknown`.
- Right after a push, the facts are of the commit before it, or of the commit that a rebase or an amend replaced. The state is then `running`.
- Without the engine loop, the facts do not change. The command says so, and a wait ends immediately.
- A lane of the repository must name the pull request. When the last fetch did not read it, when GitHub did not return it (the line gives the cause), or when it is merged or closed, the state is `unknown`. The line then gives the last known state with no age, because its age is not known.
- With the gate policy `ci-browser` on the lane of the pull request, and `ignore-ci` not `on`, CI must really have passed. No check, or only skipped checks, is `running`. A job that GitHub never started over billing is `failed`. Other policies and `ignore-ci` do not change the state.

Agents use this command. They do not poll `gh pr checks`: one such call is 4 GraphQL requests, and a poll every 30 s is 480 requests an hour.

### Counting the calls

- `HERDR_GRAPH_GH_LOG=on` (off by default) writes one line for each call that runs to `~/.local/state/herdr-graph/gh/calls.log`. The line holds the time, the caller and the first two `gh` arguments.
- Each fetch also stores its GraphQL cost (`rateLimit`) in `gh/status.json`, `.rate_limit`.
