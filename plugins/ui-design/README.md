# ui-design

Mock a UI before it is built, and let the human decide. The agent designs 2–4 genuinely different options at the target's real size, puts them on one page, and serves that page on a local **decision hub**. The human compares the options, then either approves one or asks for changes (points at elements and writes notes, names the closest option, ticks what they like), and one **Send** button brings the answer straight back to the agent. The bar shows the size, theme, colour vision, language and accessibility score of the design, and the controls the design brings itself, each with its value. A note stays when the design changes its state, and its answer says in which state it was made. A note also takes images (a screenshot, a photo): paste, drop or attach them, also after the note was made; the answer names each one as a file that the agent opens. The page thanks them, shows what they sent in plain words, and changes to the next round by itself.

Every page is held to the same bar before the human sees it:

- **Accessibility, in both themes.** WCAG contrast (4.5:1, 3:1 for large text, placeholders included), real semantics (buttons, links, labels, alt text), 24×24 px targets (WCAG 2.5.8), input purpose on email and password fields (WCAG 1.3.5), and an [axe-core](https://github.com/dequelabs/axe-core) sweep over every option. The audit runs on load, on each theme switch and on each language switch, and `ui-gate.sh` runs it in every theme and language in one command; a failing page is fixed, never shown. An axe engine that does not load or throws is a failure, never a silent pass.
- **Keyboard, layout and motion.** A visible focus indicator on every control (WCAG 2.4.7), keyboard reach and focus order (warnings), text that survives WCAG text spacing (1.4.12), no endless animation under reduced motion (2.3.3), the declared canvas (`data-canvas="466x466 round"`) fits, a responsive canvas reflows at 320 px (1.4.10, warning), valid `lang` attributes, and axe with the WCAG 2.0 to 2.2 A/AA tags.
- **i18n, direction and color vision.** With two or more languages the **Language** choice adds a pseudo-locale (**Long words**, 40% longer strings) and a text direction choice, and the audit flags text cut off in either. **Colour vision** (Protan, Deutan, Tritan, Mono) filters the mockups; the audit warns when sibling marks differ only by color. Also: label in name (2.5.3), non-text contrast (1.4.11), target spacing (2.5.8) and, for `data-scope="page"` mocks, heading levels and a `<main>` landmark.
- **Opt-in warnings.** Off by default and never failing: forced colors, focus not obscured (2.4.11), design-token conformance against a tokens JSON, and a performance budget (`ui-gate.sh --checks all --tokens tokens.json`, or `data-checks="..."` in the page).
- **Testability.** Every interactive element carries a stable, unique `data-testid` named `<option>-<name>`, which becomes the real implementation's end-to-end hook; the gate warns when one disappears between rounds.
- **Internationalization when asked.** Text and attributes are keyed (`data-i18n`); English, Portuguese and Spanish plus any language the requirements name; the audit fails on hardcoded or missing strings.
- **True scale.** Each mockup is drawn inside the target's real canvas (a round watch face, a phone viewport, a default window).

The plugin is standalone. It knows no workflow, task tracker or other plugin, and posts nothing anywhere except the hub. Other skills may call it by name (`ui-design:ui-options`) with a design id, a title and the requirements, and act on the decision it returns.

## Skills

| Skill | Purpose |
| --- | --- |
| [ui-mode](skills/ui-mode/SKILL.md) | Show or toggle Iterative UI mode: whether UI decisions go to the human or the agent decides alone. |
| [ui-options](skills/ui-options/SKILL.md) | Mock the options, gate them, ask on the hub, collect the answer, iterate until the human commits, record the pick. |

## Clients

| | Claude Code | Codex | OpenCode |
| --- | --- | --- | --- |
| Install | `claude plugin install ui-design@development-skills` | `codex plugin add ui-design@development-skills` | a clone, then `./install-skills.sh opencode --global` |
| Waiting for the human's pick | `ui-hub.sh wait` in the background; its end wakes the agent | no wake: the agent reads `answers` between steps, then waits in the foreground | the same as Codex |
| "Way back to the agent" on the page | `claude --resume <id>` | `codex resume <id>` | left out: OpenCode gives its shell no session id |

The plugin has no hooks. A sandbox that turns the network off (Codex `workspace-write`) can stop the hub from listening: approve running `ui-hub.sh start` outside it. The hub's state folder is `.claude/ui-hub/` in every client; the name is only a path.

**Tested** (2026-11, isolated config folders): all three clients install the two skills, and Codex 0.165.0's shell receives `CODEX_THREAD_ID`. `ui-hub.sh wait` and the handler are tested with a stub `socat`. Not run: a real hub started from Codex or OpenCode.

## Scripts

| Script | What it does |
| --- | --- |
| `scripts/ui-mode.sh status\|on\|off` | The mode is ON unless `.claude/ITERATIVE_UI_OFF` exists in the main checkout (local, gitignored; every worktree sees the same flag). |
| `scripts/ui-gate.sh <id>\|--file <page>\|--url <url>` | The accessibility gate in one command: `--shots` also saves each option in light and dark, side by side under **Theme** in the page (served by the hub at `/shots/<id>/`) and, from round 2 on, warns (`visual-change`) when an option kept from the last round looks different; one headless Chrome load with `?audit=all` runs the page's audit in both themes and every language, prints each issue as a JSON line and exits 0 (pass), 1 (errors) or 2 (cannot run). Chrome: `$UI_GATE_CHROME`, else found on PATH, in the macOS apps, or as `chrome.exe` under WSL. |
| `scripts/ui-hub.sh start\|status\|stop\|doctor\|ask\|publish\|answers\|wait\|supersede` | The decision hub of one repository on `http://127.0.0.1:4748` (`--port N` or `--port auto`, or `$UI_HUB_PORT`; never the index port 4747). `start` also starts the index and a heartbeat loop (`keepalive`); `ask` and `publish` register the card with the index; `beat` sends one heartbeat. State is plain files under `.claude/ui-hub/` in the main checkout (or `$UI_HUB_STATE`). `ask --draft` serves a page for the gate without a card; `publish` shows it once `ui-gate.sh` passed on that page. `doctor` prints one table of what the hub and the gate need. `status --json` lists pending cards, drafts and answers for other tools. `ask` and `publish` exit 3 when the hub is stopped or its port answers as another hub (`/api/state` names its state dir and hub id); `wait` exits 4 when the hub stops. A round that opens (`ask` without `--draft`, `publish`), or that gets its final answer, closes each older round of the same design that still waits: `<design>-r<N>` replaces `<design>-r<M>` with a lower M, and a bare `<design>`, never another design and never a card of another lane and worktree. The old card leaves `inbox/` and `parked/`, its servers stop, the index shows it as answered, its `wait` ends with `SUPERSEDED`, and a late Send on it gets 409. Its record in `archive/answers/` has `superseded: "<new id>"`; `answers` does not print it. `supersede --id <round id>` does this by hand. `answers --consume` needs `--id` (or `--all`). |
| `scripts/src/hub-handler.sh` (the hub runs it for each request) | **Images of notes.** `POST /api/answer` takes `images: [{note, data}]` with the answer: the number of the element note (from 1) and the file as base64. The hub takes PNG, JPEG, WebP and GIF, and it checks the first bytes, not a name or a type; it refuses SVG and HTML. Limits: 5 MB for one image, 20 MB and 20 images for one answer (`/api/state` names them in `images`). The page makes a larger picture smaller (2560 px on its long side). The hub makes the file name: `images/<card id>/<time>-<pid>-<n>.<ext>` in its state folder. When it refuses one image, it saves nothing and the card still waits. The answer has a line `- Image: <absolute path>` under the note, and `images: [{note, path, type, bytes}]` in its JSON. An answer without images is as before. |
| `scripts/ui-index.sh start\|status\|stop\|list\|unregister\|restore` | The ui-mode index on `http://127.0.0.1:4747` (`$UI_INDEX_PORT`): one page for every repository, lane and session. What waits for the human is on top; answered designs are below, one line per design with the last answer. `/go/<id>` asks the hub first: it redirects to a hub that answers, and it starts a stopped one again behind a short "opens in a few seconds" page. `list` prints the same cards with `live` or `down`. HTTP API: `POST /api/register`, `/api/heartbeat`, `/api/unregister`, `/api/restore`. A hub whose card is not indexed parks it and stops its servers; a hub that finds the index gone starts it again (not after `ui-index.sh stop`, and not with `$UI_INDEX_AUTOSTART=0`), and stops when it cannot reach it for `$UI_INDEX_TTL` s (45). Hub and index do not end with the terminal or agent that started them. The index keeps each card's page, card, answers and their images under `$XDG_STATE_HOME/ui-design/index` (or `$UI_INDEX_STATE`), so `restore` starts a torn-down card again with no answer lost, and a restarted index shows the same list. `$UI_INDEX_OFF=1` turns it off for a hub. |
| `scripts/ui-options.sh new\|next-round\|upgrade` | Writes an options page from the template in one command (`new`: tabs, sections, resume command, `design-meta`; each empty slot fails the audit until filled), the next round's page from the last one (`next-round --keep A,C --slots N`), and re-splices the installed audit into a page from an older template (`upgrade`). Pages record `templateVersion`; the gate warns when a page is older. |
| `scripts/design-registry.sh index\|find --tags\|pick\|check` | Finds past designs by tag and records the final pick in the page's own `design-meta` block; `pick` also saves the chosen option in light and dark to `docs/ui-options/screenshots/<id>/`; `check` reports a hub copy and a tracked copy that differ, and which is newer. |
| `scripts/swipe.sh build\|scores` | Builds the optional swipe page (one card at a time, Like / Dislike / Skip, its own a11y audit) from a cards file, and turns its answer into trait scores. |

The hub server is [socat](http://www.dest-unreach.org/socat/) listening on 127.0.0.1 only and running `scripts/src/hub-handler.sh` for each connection. socat is the one extra dependency: bash cannot accept TCP connections itself, and the `nc` variants differ between systems and serve one connection at a time. When socat is missing, `ui-hub.sh start` falls back to a small inline server in `node`, else in `python3`, with the same handler contract and the same 127.0.0.1-only bind. It prints which server runs: `SERVER socat`, `SERVER node (socat is not installed)` or `SERVER python3 (socat is not installed)`.

Each card that `ui-hub.sh ask` writes (`.claude/ui-hub/inbox/<id>.json`) names the worktree that asked it, in `worktree`.
Other tools may read it. The graph engine plugin uses it, with the hub's `port` file, to show an open decision under that lane's NEEDS YOU.

### Images in a note

- **Where they are before Send.** The browser keeps them for a reload (IndexedDB, for each address of a hub), like the text of the note. When its storage is full, the note says so; the text is never lost because of an image. A sent answer leaves no image in the browser.
- **Copy instead** copies text only, and both the page and the copied text say how many images are missing. The hub makes the files at Send, so before Send there is no path to name.
- **Not on the swipe page.** Its one text field is a note on the whole answer, not on an element, and it shares no code with the notes of the options page.

After an update of the plugin, stop and start a running hub once (`ui-hub.sh stop`, then `ui-hub.sh start`): a hub that runs keeps its old code. Old pages still open and send; `ui-options.sh upgrade <page>` gives a page the images.

## Requirements

`bash` 3.2 or later (the macOS default works; WSL on Windows), `jq`, `git`, `socat` for the hub (else `node` or `python3` for the fallback server), and Chrome or Chromium for the accessibility gate (`ui-gate.sh` runs it headless; on WSL the Windows `chrome.exe` works). No Python, except the inline fallback server in `ui-hub.sh` when socat and node are both missing.

## Files it writes in your repository

| Path | Tracked? |
| --- | --- |
| `docs/ui-options/<design-id>.html` | Yes: the options page, with its `design-meta` record. |
| `.claude/ui-hub/` | No: hub state. Add it to `.gitignore`. Its `images/` folder keeps the images of the notes, also after `answers --consume`; no script deletes them, so delete old ones by hand. |
| `.claude/ITERATIVE_UI_OFF` | No: the local off switch. Add it to `.gitignore`. |

## Tests

```bash
bash plugins/ui-design/tests/run-tests.sh
shellcheck -x plugins/ui-design/scripts/*.sh plugins/ui-design/scripts/src/*.sh plugins/ui-design/tests/*.sh plugins/ui-design/tests/fixtures/stub-socat/socat plugins/ui-design/tests/fixtures/stub-server/server plugins/ui-design/tests/fixtures/stub-chrome/chrome plugins/ui-design/tests/fixtures/stub-wsl/wslpath
```

Hermetic: the hub's request handler is driven with raw HTTP on stdin, and a stub `socat` stands in for the listener (a stub `server` for the node and python3 fallback), so no port is bound and no network is used.

`run-tests.sh <section>...` runs only the named sections (`run-tests.sh ui-hub gate`). `section-audit.sh` runs the template's own audit in a real headless Chrome through `ui-gate.sh --file`: each folder under `tests/fixtures/audit/` is one page, each file one option with one seeded violation and the rule ids it must yield (`<!-- expect: ... -->`), plus a clean option that must yield nothing in both themes. `section-flow.sh` uses the pages as a person does, in the same Chrome: it answers a design, sends it, waits for the next round and works through the index (`tests/fixtures/flow/`; a stand-in replaces the servers). Without Chrome, or with `UI_DESIGN_AUDIT_SKIP=1`, both print SKIP and pass.

## Troubleshooting

| Symptom | Cause | Fix |
| --- | --- | --- |
| `ui-gate.sh` exits 2: `no Chrome found` | No Chrome or Chromium on PATH or at the usual app paths | Install one, or set `UI_GATE_CHROME` to its binary (on WSL the Windows `chrome.exe` works). `ui-hub.sh doctor` shows what is found. |
| `ui-gate.sh` exits 2: `hangs also on an empty page` | The browser does not exit, so the page was not checked. After a time limit the gate loads an empty page (limit `UI_GATE_PROBE_TIMEOUT`, default 15 s) and tries each other installed browser that it knows | Repair or update the browser, or set `UI_GATE_CHROME` to one that works. |
| `ui-gate.sh` exits 2: `the page is too slow or never finishes` | The browser exits on an empty page, but not on this page | Find what keeps the page busy, or raise `--timeout`. |
| `ui-gate.sh` exits 2: `the hub is not running` | The gate loads `/decision/<id>` from the hub | `ui-hub.sh start`, then gate again; or gate the file with `--file`. |
| `ui-gate.sh` exits 2: `the page's audit did not finish` | The audit stopped before it wrote its result: it ran out of virtual time, or the URL is not an options page | Raise `UI_GATE_BUDGET` (ms, default 30000) for a large page; check the id or URL. An audit that throws is a gate issue `audit-error` instead. |
| `ui-gate.sh` exits 2: `answers as another hub` / `another program` | The hub port is held by a stale or foreign hub | `ui-hub.sh doctor`, then `ui-hub.sh stop` and `ui-hub.sh start --port auto`. |
| `ask` or `publish` exits 3 | The hub is stopped, or its port answers as another hub (another state dir) | `ui-hub.sh doctor`, then `ui-hub.sh start` or `ui-hub.sh start --port auto`. |
| `publish` says `no passing gate` | The page changed after the gate, or the gate failed | Run `ui-gate.sh <id>`, fix what it prints, publish again. |
| `wait` exits 4 (`HUB GONE`) | The hub stopped while the agent waited | `ui-hub.sh start`, then `wait` again. |
| `wait` prints `SUPERSEDED <id> by <new id>` | A newer round of the design opened, or was answered, before this one got an answer | Wait for the new id. |
| An old round still waits after an update of the plugin | It opened before rounds replaced each other | `ui-hub.sh supersede --id <last round id>`; the next round, or the answer to the last one, does it too. |
| `answers --consume` exits 2 | A bare `--consume` would archive every agent's answers | Pass `--id <round id>`. |
| Gate issue `axe-not-run` or `axe-error` | axe-core did not load, threw, or had no source (`--url` outside the hub) | Check that the hub serves `/vendor/axe.min.js`, or add `?axe=<url of axe.min.js>` to a `--url` page; the gate never passes without an axe run. |
| Gate issue `scaffold-empty` | A mockup or chip slot from `ui-options.sh new` is still empty | Fill it with the real mockup or chips. |
| Gate warning `template-outdated` | The page carries an older audit | `ui-options.sh upgrade <page>`, then gate again. |
| A card opens with "This design was asleep" | Its hub had stopped (computer restart, or no index for a time); the index starts it again | Wait a few seconds. If the page then says that it cannot start, run `ui-hub.sh doctor` in that repository. |
| The page says `the hub of this page is older, and it takes no images` | The hub was started before the update of the plugin | `ui-hub.sh stop`, then `ui-hub.sh start` in that repository, and press Send again. The notes stay on the page. |
| The human sees an old version of the card | The page was asked again but not published | `ask --draft` hides the card until `publish`; publish after the gate. |
