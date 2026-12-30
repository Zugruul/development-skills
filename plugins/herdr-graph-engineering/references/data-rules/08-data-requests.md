## Data requests

A lane whose profile may not read a marked source can ask for the data. The user allows each request. A separate fetch agent, on a profile that may read the source, fetches the data and anonymizes it. The requesting lane gets only the anonymized result. It never sees raw data.

### The request

1. The lane agent writes, on a line of its own, `NEED DATA: <source or vendor> | <what: query, ids or item> | <why>`, and ends its turn with the `question` RESULT line.
2. The engine reads that ask on its next tick (the agent's Stop hook claim or its screen) and runs `data-rules.sh request --lane L --node N --line "<the ask>"`. The orchestrator can run the same command with `--source S --what W --why Y`.
3. The request text names the source, ids and fields only, never client data. It gets the same scan as a question of a marked lane: a request with a PII shape, or a key, is refused (`PROTECTED TEXT`, exit 6). Its text is not stored; the lane is told to ask again with ids and fields only.
4. The same ask of the same run of the node is the same request: a tick that reads it again prints `(already recorded)` and does nothing.

| State of the rules, source | What `request` does |
| --- | --- |
| `missing`, `unconfirmed` | refuses: `NOT CONFIRMED: Set the data rules first` (exit 3) |
| `none` | no request is needed: `DATA DIRECT <id>: rules none: read the source directly`. The lane agent gets that answer. |
| `protected`, a source or vendor with no mark | `DATA DIRECT <id>: <source> has no mark: read the source directly` |
| `protected`, a marked source or vendor | one NEEDS YOU item (next section): `DATA REQUEST <id> asked` |
| `protected`, a standing rule for this lane and source | allowed at once, with no item: `DATA REQUEST <id> allowed by the standing rule` |

The request id is `<lane>-dr<n>`. The lane file records each request in `.data_requests`: the id, the node and its run, the source, what, why, the tags, the profile that would fetch, the anonymizer rules and the state. It never holds fetched data.

### The action item

The NEEDS YOU item is a question of kind `data-request`, with the request id as its source. It names the lane, the node, the source and its tags, what, why, the profile that would fetch (or `none`: then an allow ends with `NO PROFILE`) and the anonymizer rules (the source's allow-list, the placeholders, the refusal check). Its options are `Allow once (Recommended)` and `Deny`. The lane shows `waits for data <id>`.

- Only the user decides it. The orchestrator puts it to the user (auto-ask puts it in a dialog when AFK is off) and records the user's own words: `data-rules.sh allow --lane L --id ID --words "<their words>"`, or `data-rules.sh deny ...`.
- It is never decided by the orchestrator (reason `secret`): `allow` and `deny` refuse while AFK is on, the request then waits under NEEDS YOU, and `lane.sh answer --by afk|orchestrator` refuses the question. A plain `lane.sh answer` of it is refused too: it would start nothing.
- The panel's `[x]` on it withdraws the request (state `withdrawn`): nothing is fetched.
- **A standing rule.** Only the user's own command makes one, for one lane and one source: `data-rules.sh allow-fetch --lane L --source S --words "<their words>"`. It is saved in the rule file (`fetch_allow`), under the content hash, never under AFK. Nothing else makes one. Then each request of that lane for that source is allowed with no question.

| Command | Prints | Exit |
| --- | --- | --- |
| `allow` | `ALLOWED <id>: profile P (kind) fetches; next: fetch.sh start ...`, or `NO PROFILE <id>: ...` (the request fails; tell the user) | 0, 6 refused (`NO WORDS`, `FOR THE USER`, `NOT OPEN`, `NO PROFILE`) |
| `deny` | `DENIED <id>: denied by the user`. The lane agent is told `denied by the user`. | 0, 6 refused |
| `allow-fetch` | `STANDING FETCH L S: ...` | 0, 2 usage, 3 `NOT CONFIRMED`, 6 nothing saved |

### The fetch agent

On allow, `fetch.sh start --lane L --id ID` starts the fetch agent (role `fetcher`, `roles/fetcher.md`). The engine tick does it too, for an allowed request; a claim under the lane lock lets only one start go on.

1. It picks the request's profile again (`data-rules.sh pick`). A profile that may no longer read the source fails the request with `NO PROFILE`.
2. It opens a tab of its own in the lane's workspace with `herdr tab create --env`: the profile's env, `HERDR_GRAPH_PROFILE`, `HERDR_GRAPH_VERIFY_FILE`, and the engine's `XDG_CONFIG_HOME` and `HOME`. The lane owns the agent, with its profile.
3. The brief goes only after the agent's own check says `VERIFIED` for that profile. Any other result: the agent is stopped, the request fails, and the user gets one NEEDS YOU item, `Data request failed: <id>`.
4. The fetcher:
   1. fetches only what the request names, with the source's declared command, its CLI or its MCP server;
   2. keeps raw data in memory, or in a `mktemp -d` folder under `protected/tmp/<id>/` that a `trap` in the same shell removes. Nothing raw goes to its brief, report, RESULT line, logs, lane files, events or the panel;
   3. pipes the fetch into `data-rules.sh fetch-write --lane L --id ID [--format json|md]`. It may add its own anonymization step before it, never in place of it;
   4. ends with `NODE fetch RESULT: pass <inbox file>` or `fail <reason>`.
5. A fetch whose agent is gone, or ended with a fail, fails the request; the user gets the NEEDS YOU item. So does a fetch that `fetch-write` refuses: the next tick stops the fetch agent and adds the item, once (`fetcher_stopped_at`).

`fetch-write` reads the raw data on stdin and keeps it in the process. Only a session whose profile (`HERDR_GRAPH_PROFILE`) may read the source writes, and only for a request in state `allowed` or `fetching`. It runs `data-rules.sh sanitize --source S` (JSON lines, one record each; `md`: the free-text step), and the refusal check on the result: a PII shape left writes nothing. It writes `<lane folder>/inbox/<id>.json` (or `.md`), mode 600, with a header: `source`, `request`, `at`, `fields_dropped`, `placeholders`, `refused` (ids only). It also writes the SHA-256 of each raw word (4 characters or more) and each pair of raw words that the result does not hold to `protected/fetch/<id>/raw.sha` (700/600), for the hand-off check. It prints `WRITTEN <id> <inbox file>`.

`data-rules.sh sanitize --check` is the refusal check alone, in every state: exit 3 with one `PROTECTED TEXT line N: <kinds>` line per line with a PII shape (never the value), else 0.

### The hand-off

`fetch.sh handoff --lane L --id ID` (the engine tick runs it for a written request):

1. `data-rules.sh handoff` checks the file again: it is the request's inbox file, it passes `sanitize --check`, and none of its words or pairs of words has a hash in `raw.sha` (no raw value of the fetch). Then the protected fetch folder goes.
2. The requesting agent gets one prompt (`fetch.sh deliver`, `brief.sh send`): the inbox path and the header. The request is `handed-over`.
3. The fetch agent is stopped at once (`dispose.sh --data-rules`).
4. A failed check: the file is removed, the request fails, the lane is told that nothing is handed over, and the user gets one NEEDS YOU item.

Each text for the requesting agent (direct read, refused, denied, failed, handed over) waits in the request's `tell` until `fetch.sh deliver` sends it, once (`told_at`).

