# Graph panel in Ink

The new graph side panel (plan: `docs/panel-ink-plan.md` at the repository root). It needs Node 20 or later. It shows mocked data (`src/model/fixture.ts`), or one lane folder's `view.json` with `--view-dir`. It runs no plugin script, calls no Herdr command and calls no `gh`: GitHub facts come only from the facts cache through `view.json`, and `r` asks `engine.sh facts --refresh`.

The bash panel (`scripts/panel.sh`) stays the default. `scripts/panel-ink.sh` starts this panel only with `GRAPH_PANEL=ink` in the environment or a `panel=ink` line in the plugin config file (`$HERDR_PLUGIN_CONFIG_DIR/config`). Without Node 20 or without `dist/panel.mjs` it starts the bash panel and shows the reason in its footer.

`dist/panel.mjs` is committed, so an install needs no `npm`. After a change in `src/`, run `npm run build` and commit the new bundle: `tests/section-panel-ink.sh` checks that the build gives the committed file byte for byte.

## Run

```bash
cd plugins/herdr-graph-engineering/panel
npm ci                         # packages only in this folder, never global
npm start                      # builds dist/panel.mjs, then runs it in this terminal
node dist/panel.mjs --live     # the mock engine moves a gate every 3 s
node dist/panel.mjs --big 8    # 136 lanes, for speed
node dist/panel.mjs --timings  # the footer shows input to React layout (not terminal output)
node dist/panel.mjs --view-dir DIR [--poll-only] [--poll-ms N]   # read DIR/view.json on change
node dist/panel.mjs --probe    # prints time to first frame, then exits
```

Make the terminal at least 110 columns wide to see the list and the lane preview side by side.
Ctrl+C quits (in Herdr the panel closes with the pane).

## Keys

| Key | Action |
| --- | --- |
| ↑ ↓ or j k | move |
| PgUp PgDn, g G | page, first, last |
| n | next lane that needs you |
| Enter | lane: detail · PR row: open · prompt row: type it · question row: answer · "… more": show all |
| ← → Space | fold, unfold, toggle |
| Tab, [ ] | detail tabs: graph, goals, activity, info |
| a | answer popup (type, Enter sends) |
| f | focus the lane agent |
| o | open the pull request |
| r | ask for new GitHub facts (`engine.sh facts --refresh`) |
| x | close a DONE lane, clear a CLOSED lane (asks first; Enter or y confirms) |
| / | filter by name, repository, branch or pattern |
| Esc | back, close a popup, clear the filter |
| ? | key help |
| ! | every problem and the last message, in full |
| in the detail view and popups | ↑↓ j k PgUp PgDn g G and the wheel scroll |
| wheel, click | scroll; click selects, a second click acts |

## Check

```bash
npm run typecheck   # tsc --noEmit
npm test            # node --test: model, state, store, input, render, FileSource, facts age
npm run build && node bench/pty-bench.mjs --rounds 40 > bench/results.json   # input and view.json change to terminal output, in a PTY
FORCE_COLOR=3 npm run capture   # text captures in captures/
```
