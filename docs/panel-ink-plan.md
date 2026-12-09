# Graph side panel in Ink: plan

Date: 2026-11-30. Base `main` at herdr-graph-engineering 0.48.4. Approved by the user on 2026-11-30, after five review rounds of a functional mock. The mock is now `plugins/herdr-graph-engineering/panel/` (PR 1, section 14).

## 1. Answer

A functional Ink mock of the new panel runs with mocked data. It is modular and tested. The plan replaces `scripts/panel.sh` (1,409 lines of bash and jq) with one long-lived Node process. That process reads `view.json` only when the file changes, and it runs no `jq` per key.

All Ink numbers below are **input (or file change) to the first byte of terminal output**, measured in a real PTY by `bench/pty-bench.mjs` (`bench/results.json`). Pane 80 × 50, 136 lanes, 40 rounds per row, Node v24.14.1. Each frame reached the PTY as 1 or 2 output chunks (the burst row: 10 moves in one write gave 1 chunk in three runs and 2 in one). The table shows the approved run.

| Action | Bash panel today (fx, 128 lanes) | Target (r2) | Ink mock: p50 / p95 / max |
| --- | --- | --- | --- |
| Start to first frame | 246–272 ms | ≤ 200 ms | 118–127 ms (`--probe`, 6 runs) |
| Move (`j`/`k`) | 100–140 ms | p95 ≤ 16 ms, max ≤ 33 ms | 6.4 / 10.0 / 12.2 ms |
| Page (PgDn/PgUp) | about 130 ms | p95 ≤ 16 ms, max ≤ 33 ms | 7.4 / 10.8 / 11.4 ms |
| Wheel notch | 3–18 ms (after #663) | p95 ≤ 16 ms, max ≤ 33 ms | 5.4 / 6.2 / 6.4 ms |
| Fold (Space) | about 130 ms | p95 ≤ 16 ms, max ≤ 33 ms | 6.6 / 7.5 / 7.8 ms |
| Open detail / back | 218 ms | p95 ≤ 33 ms | 6.3 / 9.9 / 10.6 ms |
| 10 moves in one write | 10 draws | one frame | first output 5.6 ms, 1 chunk |
| Action key to its result line (mock effect) | `herdr` call in the foreground | ≤ 50 ms after the effect ends | `o`: 5.3 ms; answer Enter: 26.9 ms (two frames: popup closes, then the result; the second waits for Ink's 60 fps limit) |
| `view.json` mv to output, watch path | 135–272 ms (refresh every 5 s) | p95 ≤ 60 ms, max ≤ 250 ms | 27.6 / 34.6 / 129.3 ms |
| `view.json` mv to output, poll path only | — | max ≤ poll period + 100 ms = 1,100 ms | 757 / 909 / 909 ms (12 rounds) |
| A file problem after an action message (review round 3 repro) | — | the alert shows ≤ 250 ms after the file goes | warning 29.3 ms after the `rm`; recovery output 27.5 ms after the valid file returns |
| Idle | wakes every 5 s, about 21 spawns a refresh | 0 spawns | 0 spawns; one `stat` per lane folder per second |
| Memory | not measured | ≤ 100 MB RSS | 86 MB RSS |


Bash numbers: the panel performance measurements of #662 and #663. The watch and poll rows use a scratch lane folder on the Linux file system (`/tmp`), not on `/mnt/*` (section 15).

Decisions taken with the approval (section 14, PR 0):

1. Node 20 or later becomes the second exception to the "bash only" rule (AGENTS.md "Rules for every plugin"). Without Node, the bash panel stays.
2. The bundle `panel/dist/panel.mjs` (about 460 KB, minified) is committed, so an install needs no `npm`.
3. Keys act in the Ink panel, and the mouse too. The bash panel keeps ignoring keystrokes ("Click first", `panel.sh` header).
4. The mock's look and the added content of section 7 are approved.

## 4. Run the panel with mocked data

```bash
cd plugins/herdr-graph-engineering/panel
npm ci                         # packages only in this folder
npm start                      # build, then run in this terminal (Ctrl+C quits)
node dist/panel.mjs --live     # the mock engine moves a gate every 3 s
node dist/panel.mjs --big 8    # 136 lanes
node dist/panel.mjs --timings  # input-to-layout time in the footer (not terminal output)
node dist/panel.mjs --view-dir /some/lane/folder   # read a real view.json, watch and poll
```

Use a terminal of 110 columns or more to see the list and the lane preview side by side.

Keys: `↑↓`/`j k` move (in the detail view and in popups they scroll, as do `PgUp PgDn g G` and the wheel) · `!` every problem and the last message in full · `PgUp PgDn g G` page, first, last · `n` next lane that needs you · `Enter` acts on the row (lane: detail; PR: open; prompt: type it; question: answer; "… more": show all) and confirms in a popup · `← → Space` fold · `Tab [ ]` detail tabs · `a` answer · `f` focus agent · `o` open PR · `r` refresh · `x` close/clear (asks first; Enter or `y` confirms) · `/` filter · `Esc` back · `?` help · wheel scrolls, click selects, a second click acts.

Checks:

```bash
npm run typecheck                                  # tsc --noEmit: exit 0
npm test                                           # 48 tests, 48 pass
npm run build && node bench/pty-bench.mjs --rounds 40 > bench/results.json   # about 90 s
FORCE_COLOR=3 npm run capture
```

Packages are only in `panel/`: `ink@6.8.0`, `react@19.2.9`; dev: `esbuild@0.28.1`, `typescript@6.0.3`, `ink-testing-library@4.0.0`, `@types/react@19.2.18`, `@types/node@22.10.2`. Nothing global.

## 5. Today's panel (evidence)

| Fact | Source |
| --- | --- |
| The pane runs `bash scripts/panel.sh`, placement `split`; popups `answer` (70% × 14) and `viewer` (90% × 80%) run `popup.sh` | `herdr-plugin.toml:12-32` |
| Actions `toggle`, `refresh`, `next-needs-me`, `open-link`; startup `restore`, `notify.sh sweep`, `engine.sh loop --ensure`; events call `signal.sh herdr` | `herdr-plugin.toml:34-93` |
| One bash process: draw, read a key with a timeout, act, refresh when the interval passed | `panel.sh:1382` main loop, `read_key` `panel.sh:1116` |
| A refresh reads `status.sh --json --cached` (no tick since #662), then `ghfacts.sh stale-line`, then `orch_needs` (1 `yq` + 2 `jq` per session file) | `panel.sh:155-176`, `panel.sh:144-153` |
| Every draw runs `body`, one `jq` over the whole view: 95–106 ms with 82 lanes | `panel.sh:292`, perf report "Panel render" |
| After #662/#663: a wheel notch 3–18 ms; a click or arrow still 100–140 ms on 128 lanes, because `body` runs again for the new selection | verify report, "Are PR 3 and PR 4 still needed?" |
| Alternate screen, cursor off, SGR mouse on, title `herdr-graph-panel` | `panel.sh:1323` |
| `toggle` and `restore` find the panel by its terminal title or by the pane id they opened | `panel-action.sh:10-13`, `panels()` |
| Detail view (graph, goals, report, info tabs) is `src/detailview.sh` (651 lines); the graph list is `src/graphview.sh` (209 lines, optional termaid boxes) | `wc -l` |
| Filters: chips by state, PR, lane type, repository, saved in a file | `src/filters.sh` (373 lines) |
| Panel tests: `section-panel.sh`, `section-detail.sh`, `section-filters.sh`, `section-goals.sh`, `section-goalsview.sh`, `section-restore-open.sh`, `section-panelperf.sh`; 14 test files call `panel.sh` | `ls tests`, `grep -l panel.sh tests/*.sh` |
| `view.json`: 64 entries, 259 KB on the real development-skills folder; sections closed 42, merged 9, needs 6, done 3, working 2, landable 1, planning 1 | `jq` on `.git/herdr-graph/view.json` (read only) |
| An entry's keys: attention, branch, cleanup, closed, disposed, finished, gate, gate_pane, gh, goal, held, history, idea, lane, last, manual, next, nodes, open_criteria, own_merged, owner, pattern, pattern_name, paused, pr_merged, prs, question, question_live, questions, queue, recent, recorded_pr, repo, root, section, state, state_reason, state_since, status, stuck, waiting_merge, workspace | the same `jq` |

## 6. What Herdr's plugin pane allows

| Subject | Fact | Source |
| --- | --- | --- |
| Process | A pane runs `command` as a process in a PTY. A relative `command[0]` with a `/` joins the plugin root (Herdr 0.9.0 and later). | `herdr-plugin.toml`; third-party notes a third-party plugin's Herdr API notes, "Command resolution" |
| Environment | `HERDR_SOCKET_PATH`, `HERDR_PANE_ID`, `HERDR_TAB_ID`, `HERDR_WORKSPACE_ID`, `HERDR_PLUGIN_ID`, `HERDR_PLUGIN_ROOT`, `HERDR_PLUGIN_CONFIG_DIR`, `HERDR_PLUGIN_STATE_DIR`, `HERDR_PLUGIN_ENTRYPOINT_ID` | the same notes, "Runtime env" |
| Input | Keys arrive on stdin. Mouse reports (SGR, wheel too) arrive when the app asks for them and Herdr has `ui.mouse_capture`. | `README.md:419`, `panel.sh:1323` |
| Size | The PTY size; a resize sends SIGWINCH. Ink reads `stdout.columns/rows` and the `resize` event. | `panel.sh` header; `src/ui/useTermSize.ts` in the mock |
| Colours | 24-bit ANSI works; `NO_COLOR` turns it off. | `README.md:418` |
| Install | `herdr plugin install` takes a GitHub subfolder; `[[build]]` entries can run a command at install, with the checkout as cwd. | `herdr plugin install --help`; the same notes "Build entries" |
| Socket | Newline-delimited JSON on `HERDR_SOCKET_PATH`; long-lived methods such as `events.subscribe` (Herdr 0.9.3 and later). Our minimum is 0.9.5. | the same notes "Transport" |
| Keys | A plugin cannot declare key bindings; the user binds actions in Herdr's config. | `README.md:357` |

## 7. More expansive: what the panel adds

| Addition | Why | Cost |
| --- | --- | --- |
| Wide layout: at 110 columns or more, the list on the left and the selected lane's detail on the right | You see the graph, question and PRs of a lane without opening it | One more pure component; same data |
| Node chain with times: `impl ✓ 40m → tests ⟳ 45m 212/340 → review ·` | Shows where the lane is and how long each step took | Needs `started_at`/`ended_at` per node in `view.json` (new, section 10) |
| Gate progress bar: `████████░░░░ 212 pass · 3 fail · 340 total · api` | A running gate shows progress, not only "running" | Uses the existing `nodes[].gate` |
| The open question in full, wrapped, in red; the answer popup shows it again | Today's popup shows it, the list can cut it | None |
| PR state with review and checks: `#790 · open · review required · checks pass` | One line tells if the PR can land | `checks` is new in the GitHub facts (section 10) |
| Attention lines and badges: `asks`, `‼ manual`, `queue 2/3` | Things that need a person show on the lane's first line | Uses `attention`, `manual`, `queue` |
| Activity tab: the lane's `recent` lines, newest first | What happened, without opening the lane file | Uses `recent` |
| Info tab: state and how long, pattern, branch, repository, owner, PRs, idea | One place for the facts | None |
| Quick keys: `n` next needs-you, `a` answer, `f` focus agent, `o` open PR, `x` close or clear, `/` filter, `?` help | Fewer clicks; the help is one key away | None |
| Footer: "N need you", the view's write time, the GitHub facts age ("facts 3m", from the facts cache), key hints, last frame time with `--timings` | You see that the data is fresh | None |
| Scroll everywhere text can be long: the detail tabs, the answer popup, the help, and the `!` problems popup, with a "lines a–b of n" row | Nothing you must read is cut (revision 5) | None |

Kept from today: section order and colours, NEEDS YOU with the orchestrator needs and `▶` prompt lines, CLOSED folded with "… n more", fold chevrons, the `herdr-graph-panel` title, `NO_COLOR` with `◂`.

Not in the mock yet (needed for parity, PR 4): filter chips and the saved filter file (`src/filters.sh`), "Since last look", `[restore]`, `[clear all reviews]`, the goals tab click, the report tab, prompt retry while the orchestrator works, clickable buttons on the lane line.

## 8. Performance first

How the Ink panel stays fast:

1. **One long-lived process.** Node starts once (about 120 ms to the first frame). No `jq`, `yq` or `stty` per key.
2. **Data on change, not on a timer.** `FileSource` (`src/source/file-source.ts`, in the mock now) has two paths:
   - Watch: `fs.watch` on each lane folder. The engine writes `view.json` with `mv` (`engine.sh:544-546`), so the folder sees a rename. A trailing debounce of 20 ms joins a burst of events. Then one `stat`, one read and one `JSON.parse` per changed file.
   - Poll: one `stat` per `view.json` every 1,000 ms. It reads only when mtime, size or inode changed. It covers file systems where watch is silent.
   - A file that is missing or does not parse is an alert line in the footer (its own line, section 3c). Its last good lanes stay.
3. **No tick from the panel.** The panel never runs `status.sh`, `engine.sh tick` or `notify.sh tick` (the rule from #662). `r` runs only `engine.sh facts --refresh` (no tick).
   **No `gh` call, ever** (user rule, 2026-11-30: never hit GitHub limits, however many lanes run). The panel reads GitHub facts only from the facts cache (`gh-facts.json`, #657) through `view.json`, shows their age on the status line ("facts 3m"), and asks for new facts only through `engine.sh facts --refresh`, which keeps the 15 s gap per repository and the backoff. `tests/section-panel-ink.sh` runs the panel with a counting `gh` stub and checks 0 calls.
4. **State outside React.** `store.dispatch()` applies each intent at once and runs its effect itself. A burst of input applies in order, and React draws once.
5. **Pure row model, cached.** `buildRows(snapshot, folds, filter, width)` makes flat rows, one terminal line each. A one-entry cache returns the same rows until one of those inputs changes: a cursor move does not run it again.
6. **Windowed render.** `ListView` draws only the rows in the pane's height. The cost follows the pane, not the lane count.
7. **Memoised rows.** `React.memo` on each row: a move re-renders two rows.
8. **Incremental output, 60 fps limit.** `render(..., {incrementalRendering: true, maxFps: 60})`. One input from idle is written at once; outputs closer than 16.7 ms wait for the next frame. The targets allow for that (max ≤ 33 ms).
9. **Coalesced input.** One stdin chunk with many wheel notches is one scroll (`mouseIntents`). One chunk with many keys is one intent per key, and one frame (`keysToIntents`; bench: 10 moves, 1 output chunk).
10. **Effects never block.** In PR 3, `herdr agent focus`, `lane.sh clear` and `notify.sh prompt` run detached (`child_process.spawn`). The footer shows the result when the process exits. Later, use the Herdr socket directly for focus and send-text.

Targets, and how each is measured. "Output" is the first byte the panel writes to its PTY after the input or the file change.

| Path | Target | How measured |
| --- | --- | --- |
| Start to first frame | ≤ 200 ms | `node dist/panel.mjs --probe`: process start to the first Ink render |
| Key or wheel to output (move, page, wheel, fold) | p95 ≤ 16 ms, max ≤ 33 ms | `bench/pty-bench.mjs`: `script` gives the panel a PTY; the bench writes the key to the PTY and timestamps each stdout chunk. 40 rounds, 120 ms apart, after 60 ms of quiet |
| Open detail, back | p95 ≤ 33 ms | the same |
| Action key to its result line | ≤ 50 ms after the effect's process ends | the same bench, waiting for the result text; PR 3 adds a slow stub `herdr` and checks that keys still draw while it runs |
| `view.json` mv to output, watch | p95 ≤ 60 ms, max ≤ 250 ms | the same bench: a scratch lane folder; the bench writes a temporary file, then renames it to `view.json` with a new lane name, and waits for that name in the output |
| `view.json` mv to output, poll only | max ≤ poll period + 100 ms (1,100 ms) | the same, with `--poll-only`; the rename lands at a random point in the period |
| Idle | 0 spawns, < 1% CPU | counting wrappers for `jq`, `yq`, `git`, `herdr` on `PATH`, as `section-panelperf.sh` does; `ps` over 60 s |
| Memory | ≤ 100 MB RSS | `/proc/<pid>/status` VmRSS after 10 min with 128 lanes |

Layout-only numbers (not terminal output): the `--timings` footer and the `ink-testing-library` budget test measure input to React layout. They catch a slow component early in `npm test`; they do not prove a target.

Durations such as "45m" come from the snapshot's time. In PR 2 a 30 s clock updates "now" for the times only; it reads no file and spawns nothing.

## 9. Module layout

One job per module. The model and state have no React and no I/O.

```text
plugins/herdr-graph-engineering/panel/
  package.json, package-lock.json, tsconfig.json
  src/
    main.tsx               entry: flags, source, effects, render()
    model/types.ts         the view.json contract (typed subset)
    model/derive.ts        marks, durations, chain text, PR labels, gate bar, wrap
    model/rows.ts          snapshot + folds + filter + width -> flat rows
    model/rows-cache.ts    buildRows with a one-entry cache
    model/alerts.ts        problems the user must see: file problems, needs hidden by the filter
    model/lines.ts         coloured segments wrapped to a width (fitSegs): no text is ever dropped
    model/detail-lines.ts  each detail tab as lines: graph (question first), goals, activity, info
    model/popup-lines.ts   the scrolling part of each popup: question, keys, problems
    model/scroll.ts        one window rule: content rows, last first line, indicator row
    model/layout.ts        popup and detail sizes shared by the views and update()
    model/tones.ts         colour names per section, node status, PR state
    state/context.ts       contextFor(state, inputs): rows, alerts, list height, scroll extents
    model/fixture.ts       mocked data (tests and the mock)
    state/intent.ts        what the user asked for
    state/update.ts        PanelState + one pure update(state, intent, ctx) -> [state, effect]
    state/store.ts         the state outside React: dispatch, subscribe, effects
    input/keys.ts          (input, key, mode) -> intents; the key help table
    input/mouse.ts         SGR mouse chunk -> intents; wheel bursts coalesced
    source/view-source.ts  ViewSource and MockSource
    source/file-source.ts  FileSource: watch + poll, last good view on errors
    source/parse-view.ts   view.json text -> checked lanes
    source/effects.ts      Effects: mock now, spawn-based in PR 3
    ui/App.tsx             wiring only: store, input, layout
    ui/ListView.tsx        the visible window of rows
    ui/RowView.tsx         one row by kind
    ui/LaneHead.tsx        a lane's first line and badges
    ui/SectionHeader.tsx   "NEEDS YOU (3)"
    ui/DetailView.tsx      header, tabs, a scrolling window of the tab's lines
    ui/LinesView.tsx       a window of lines and its "lines a–b of n" indicator
    ui/Footer.tsx          divider, message or filter, status
    ui/Popup.tsx           answer, confirm, help, problems; long content scrolls
    ui/theme.ts            colours, NO_COLOR
    ui/useTermSize.ts      size and resize
  test/                    node --test files, capture.tsx
  bench/pty-bench.mjs      input and file change to terminal output, in a PTY
  dist/panel.mjs           the committed bundle (decision 2)
scripts/panel-ink.sh       launcher (section 11)
```

The mock has exactly this `src/` tree (`plugins/herdr-graph-engineering/panel/src`).

## 10. Data contract with the engine

The panel reads `<lane folder>/view.json` of each repository (`lane_repos`), the session files, and the GitHub facts status. It writes nothing; every write goes through `lane.sh`, `session.sh` or `notify.sh`, as today.

Fields the panel reads (typed in `model/types.ts`): `lane, repo, root, pattern_name, section, branch, idea, owner, question, question_live, questions[], attention[], recent[], prs[] (number, url, state, isDraft, reviewDecision, mergedAt, error), nodes[] (node, status, result, retries, needs, when, retry, agent, live, ref, human, gate, progress), goal, state_since, closed, finished, manual, queue`.

Additions to the engine (optional fields; an old panel ignores them, a new panel draws without them):

| Field | Where | Who writes it |
| --- | --- | --- |
| `nodes[].started_at`, `nodes[].ended_at` | `view.json` | `src/view.sh` view_build, from the lane file's history |
| `prs[].checks`: `pass`, `fail`, `pending` or null | `gh-facts.json`, copied into `view.json` | `ghfacts.sh` (one more field in its `gh` query) |
| `view_version`: 1 | each entry | `src/view.sh`; the panel shows "update the plugin" for a newer major |
| `needs` of the orchestrators (today `session.sh add --list needs` in YAML) | a JSON mirror beside each session file (`sessions/<s>.json`, written by `session.sh` and `decide.sh`) | each writer of a session file on each change (`write_session`); the Ink panel still runs `yq -o=json` once per changed session file |

Repository discovery: `lane_repos` (`src/common.sh:220`) calls `herdr workspace list`, `herdr pane list` and `git rev-parse`. The panel runs it once at start, then on a Herdr socket event (`events.subscribe`: workspace and pane changes), and at most once a minute.

## 11. How it replaces panel.sh in herdr-plugin.toml

```toml
[[panes]]
id = "panel"
title = "Graph"
placement = "split"
command = ["bash", "scripts/panel-ink.sh"]
```

**Done (user, 2026-12-01): the bash panel is removed and the Ink panel is the only panel.** `scripts/panel-ink.sh` no longer chooses: it checks Node 20 and the bundle, runs `exec node panel/dist/panel.mjs`, and otherwise prints a clear error and exits 1. `GRAPH_PANEL` and `panel=` lines are ignored. The text below is the plan as it was.

`scripts/panel-ink.sh` (small bash) chooses the panel with one precedence:

1. `GRAPH_PANEL` in the environment, when it is `ink` or `bash`.
2. Else the last `panel=ink` or `panel=bash` line in `$HERDR_PLUGIN_CONFIG_DIR/config` (the file that holds `refresh=10s` today).
3. Else the default: `ink` (moved forward from PR 5 at the user's request, 2026-12-01; `panel=bash` opts out).

When the choice is `ink`, the launcher checks `node --version` (20 or later) and that `panel/dist/panel.mjs` exists. Then it runs `exec node panel/dist/panel.mjs`. When a check fails, it runs `exec bash scripts/panel.sh` with `GRAPH_PANEL_NOTE` set to the reason, and the bash panel shows that reason once in its footer. When the choice is `bash`, it runs `exec bash scripts/panel.sh` and checks nothing.

So with Node installed and no setting, PR 1 to PR 4 still start the bash panel. Only `GRAPH_PANEL=ink` or `panel=ink` starts the Ink panel.

The popups `answer` and `viewer` stay `popup.sh` in PR 1 to PR 3. In the Ink panel they become in-pane popups (the mock's `a` popup). The Herdr popup entrypoints stay for `open-link` and the link handlers. The actions `toggle`, `restore`, `refresh` and `next-needs-me` do not change: the Ink panel sets the same title, and it reads `ESC [ 99 ~` as "refresh now".

## 12. Migration and fallback

| Stage | Default | How to get the other panel |
| --- | --- | --- |
| PR 1 to PR 4 | `bash` | `panel=ink` in the config file, or `GRAPH_PANEL=ink` |
| PR 5 (after the parity list passes) | `ink` | `panel=bash`, or `GRAPH_PANEL=bash`; no Node 20: bash, with the reason in the footer |
| PR 6 (one minor version after PR 5) | `ink` | done 2026-12-01: the bash panel is removed; no Node 20 gives a clear error |

Parity list (all must pass before PR 5): filter chips and the saved filter file (`src/filters.sh`); "Since last look"; the report tab; goals click to the goals tab; `[restore]`; `[clear all]` and `[clear all reviews]`; the orchestrator needs from the session files with prompt typing and retry while the orchestrator works; clickable buttons on the lane line; the answer and viewer popups in the pane; the `herdr-graph-panel` title for `toggle` and `restore`; `ESC [ 99 ~`; `NO_COLOR`; and every behaviour that `section-panel.sh`, `section-detail.sh`, `section-filters.sh`, `section-goals.sh`, `section-goalsview.sh` and `section-restore-open.sh` check, ported to the Ink panel.

Other rules:

1. `/herdr-graph-engineering:display` without Herdr prints the same picture as text today. It does not change: it does not need Node.
2. Claude Code, Codex and OpenCode: the panel is a Herdr plugin pane, the same for the three clients. The skills do not change. The README's `## Clients` section says that the Ink panel needs Node 20 and that the bash panel is the fallback.

## 13. Style guide: what applies and how

Source: https://google.github.io/styleguide/rustguide.html (read 2026-11-30). The page names no function-length rule and no TypeScript.

Applies (general principles):

| Principle (guide section) | How the panel follows it |
| --- | --- |
| Readability and maintainability over writeability; rules "pull their weight" (goals) | Small modules, one job each; no clever metaprogramming |
| Favour automation; do not skip the formatter for personal style (formatting) | `tsc --strict` with `noUncheckedIndexedAccess`; one formatter (Biome or Prettier) in CI, max width 100 |
| Avoid abbreviations an outsider does not know (naming) | `laneKey`, `selectedLane`, `cursorIndex`; no `sel`, `CUR`, `ckey` |
| Name source files after their primary item (code organization) | `LaneHead.tsx` exports `LaneHead`; `rows.ts` exports `buildRows` |
| Non-leaf modules only declare and re-export (code organization) | `main.tsx` and `App.tsx` wire; the logic is in the leaf modules |
| No glob imports (code organization) | Named imports only; no `export *` |
| Prefer an enum over a bool where the bool's purpose is not obvious (function inputs) | `Intent` and `Effect` are unions; `fold` takes `open: true / false / null` (open, close, toggle); the confirm popup takes `verb: 'close' \| 'clear'`, not a bool |
| Prefer named fields over tuples (types) | Records everywhere; the one tuple, `[state, effect]`, is local to `update` |
| Newtype when values mix up (types) | Lane identity is `laneKey` (root + name), never the bare name; PR 2 makes it a branded type |
| Report failures to fit the contract; panic only for bugs (error handling) | A missing or bad `view.json` is a value (the panel shows "no view yet"), never a crash. A broken invariant throws, and a top-level boundary logs it and falls back to the bash panel |
| Pattern matching over check-then-use (error handling, general form) | Exhaustive `switch` on `kind` and `type`; TypeScript checks every case |
| Document public APIs; comments say what the code does not say (documentation) | A header per module; `/** */` on exports; no comment that repeats a name |
| Context strings on assertions (testing) | Every `assert` in the mock's tests names why it should hold |
| Do not overuse type inference (implementation) | Explicit types on exports and on parse results (`JSON.parse` returns `unknown`, then a checked type) |
| Direct iteration where a long chain is unclear (implementation) | `buildRows` uses `for` loops; short `map`/`filter` only |
| No code before main (other) | No side effects at import, except `theme.ts` reading `NO_COLOR` once |

Does not apply (Rust mechanics): ownership and borrowing, `Rc`/`Arc`, `clone`, lifetimes, `unsafe` and `SAFETY:`, traits, `#[derive]`, extension traits, `From`/`Into`, `#[must_use]`, `#[non_exhaustive]`, `const fn`, macros, `rustfmt`/`clippy` configuration, `catch_unwind`, mutex poison, Chromium/Fuchsia rules (`async` ban, thread ban, import macro), crate and flat-file rules for `rust_library`, `as_`/`to_`/`into_` method names. The closest TypeScript forms we take instead: `readonly` types for "prefer borrows", and the `strict` compiler for "use the lints".

## 14. PR breakdown

Each PR has its own lane, its hermetic tests, and the gate. No version bump in a lane; the bump is at merge time (AGENTS.md).

| PR | Content | Default after it | Tests |
| --- | --- | --- | --- |
| 0 (decision, docs only) | AGENTS.md: Node 20 as the second exception for the Ink panel, with the bash fallback; this plan in `docs/` | `bash` | `check-marketplaces.sh` |
| 1 | `panel/` with the mock's modules, `MockSource`, the committed bundle, `scripts/panel-ink.sh` with the precedence of section 11 | `bash` | `tests/section-panel-ink.sh`: `node --test` when Node 20+ is on `PATH`, else SKIP with the reason; `npm run build` gives the committed bundle byte for byte; the launcher with a stub `node`: no setting gives bash, `panel=ink` gives Ink, `GRAPH_PANEL=bash` wins over `panel=ink`, Node 18 gives bash with the note |
| 2 | `FileSource` from the lane folders (`lane_repos`), session needs, GitHub stale line (an alert line, never the message line); engine adds `started_at`/`ended_at` and `view_version` | `bash` | watch and poll paths from `mv` to PTY output within the section 8 targets; a bad file keeps the last good view; no `jq`/`yq`/`git`/`herdr` spawn while idle (counting wrappers) |
| 3 | Effects: focus, open URL, answer through the orchestrator, type prompt, close/clear, restore; detached spawns, footer result | `bash` | stub `herdr` and stub `lane.sh` calls recorded; a slow stub (2 s) must not delay a key's output past 33 ms |
| 4 | Parity list of section 12; README panel section rewritten | `bash` | the ported panel sections |
| 5 | Default `ink`; CI `setup-node` 20 in the tests job | `ink` | the full gate, and the PTY bench in CI with wide bounds |
| 6 | Bash panel removed (2026-12-01) | `ink` | `tests/section-panel-ink.sh`: the launcher error without Node 20 |

## 15. Still unknown, and how to find out

| Unknown | How to find out |
| --- | --- |
| Does `fs.watch` fire on `/mnt/*` (drvfs, WSL2) when the engine renames `view.json`? The bench used `/tmp` | `BENCH_DIR=/mnt/c/<scratch> node bench/pty-bench.mjs` on a scratch folder (never a lane folder). The poll path (max 890 ms measured) covers it either way |
| One bench run lost one `n` key sent after 30 wheel reports. Four later tries did not reproduce it (wheel and key in one chunk, in two chunks, 30 alternations, the full bench) | PR 1 keeps the bench's state check (it waits for output after each setup key) and runs the bench 10 times; a lost key fails the run |
| Does Herdr pass keystrokes to a split plugin pane while the user means another pane? | Try the mock in a real Herdr split pane (`herdr plugin link` of a scratch plugin; never the live config) |
| Herdr socket method names for focus and send-text from Node | Herdr `socket-api.mdx`; `herdr --skill`; or keep the CLI spawn |
| Node on the users' machines (macOS has none by default) | The launcher's note in the footer; count reports |
| Which Node minimum: Ink 6.8.0 runs on Node 20 and later; Ink 7.1.1 and 8.0.0 need Node 22. Node 20 reached end of life on 2026-04-30 (Node release schedule, from memory: check) | Decide in PR 0. The mock uses Ink 6.8.0 for the wider reach; moving to Ink 8 changes no module layout |
| `incrementalRendering` with Herdr's terminal emulator | Run the mock in a Herdr pane; compare with it off |
| Memory with 300+ lanes | `--big 20` and VmRSS |

## 16. Evidence

- `npm view ink@6 engines` → node >=20; `npm view ink@7.1.1 engines` → node >=22; `ink@8.0.0` → node >=22, react >=19.3.
- `npm run typecheck` → "No errors found". `npm test` → `ℹ pass 48`, `ℹ fail 0`.
- `node bench/pty-bench.mjs --rounds 40`, approved run (`bench/results.json`): move 6.4/10.0/12.2 ms; page 7.4/10.8/11.4; wheel 5.4/6.2/6.4; fold 6.6/7.5/7.8; detail/back 6.3/9.9/10.6; 10 moves in one write: first output 5.6 ms, 1 chunk; answer Enter 26.9 ms; `o` 5.3 ms; watch 27.6/34.6/129.3 ms; poll 757/909/909 ms; missing-view warning after an action message 29.3 ms, recovery 27.5 ms. Bundle 464 KB.
- `--probe`: first frame 118–127 ms, the same for 17 and 136 lanes.
- Real `view.json` (259 KB, read only): `JSON.parse` 0.40 ms, read 4.09 ms (mean of 50).
- VmRSS of the mock with 136 lanes: 86,360 kB.
- Bugs found and fixed in the mock by its own tests and bench: a lane key holds a path, so `/` cannot join a row id to its lane (r1, `ID_SEP`); effects set inside a React updater (r2, review finding 1); Enter in a popup (r2, finding 2); a burst of keys in one chunk was dropped (r2, found by the PTY bench); a missing `view.json` cleared its lanes (r3, review round 2); an action message hid the file problem (r4, review round 3); a long question or graph was cut with no way to read it, and a deep graph indented past the pane (r5, review round 4 and its sweep).
