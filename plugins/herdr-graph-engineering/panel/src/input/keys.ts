// Keys → intents. Pure: Ink's (input, key) pair in, one intent or null out.
// The mode says who takes the keys: the list, a popup without a field (confirm, help), or the Look
// popup (its rows and styles). A text box (the filter, the answer) reads its own: input/text-keys.ts.

export type KeyMode = 'list' | 'popup' | 'look' | 'epicsConfig';

import type {Key} from 'ink';
import type {Intent} from '../state/intent.js';

const MOUSE = /^\[<\d+;\d+;\d+[mM]/; // an SGR mouse report: input/mouse.ts reads it

export function keyToIntent(input: string, key: Key, mode: KeyMode): Intent | null {
  if (MOUSE.test(input)) return null;
  if (key.escape) return {type: 'back'};
  if (mode === 'look') return lookKey(input, key);
  if (mode === 'epicsConfig') return epicsConfigKey(input, key);
  // Enter confirms in a popup; in the list it acts on the row.
  if (key.return) return mode === 'list' ? {type: 'activate'} : {type: 'submit'};
  if (key.backspace || key.delete) return null;
  if (key.upArrow) return {type: 'move', delta: -1};
  if (key.downArrow) return {type: 'move', delta: 1};
  if (key.pageUp) return {type: 'page', direction: -1};
  if (key.pageDown) return {type: 'page', direction: 1};
  if (key.tab) return {type: 'tab', delta: key.shift ? -1 : 1};
  // Shift+← → step the next move card (Ink reads the shift of ESC [1;2D and of the rxvt codes); a terminal
  // that sends a plain arrow for them folds, as ← → do
  if (key.shift && key.leftArrow) return {type: 'cardStep', delta: -1};
  if (key.shift && key.rightArrow) return {type: 'cardStep', delta: 1};
  if (key.leftArrow) return {type: 'fold', open: false};
  if (key.rightArrow) return {type: 'fold', open: true};
  switch (input) {
    case 'j': return {type: 'move', delta: 1};
    case 'k': return {type: 'move', delta: -1};
    case 'g': return {type: 'edge', to: 'first'};
    case 'G': return {type: 'edge', to: 'last'};
    case 'n': return {type: 'nextKind', kind: 'needs', delta: 1};
    case 'b': return {type: 'nextKind', kind: 'blocked', delta: 1};
    case 'e': return {type: 'nextKind', kind: 'failed', delta: 1};
    case 'd': return {type: 'nextKind', kind: 'done', delta: 1};
    case ' ': return {type: 'fold', open: null};
    case '-': return {type: 'foldGroup', section: null, open: false};
    case '+': case '=': return {type: 'foldGroup', section: null, open: true};
    case 'a': return {type: 'answer'};
    case 'f': return {type: 'goTo'};
    case 'o': return {type: 'openPr'};
    case 'O': return {type: 'itemFiles'};
    case 'r': return {type: 'refresh'};
    case 'x': return {type: 'close'};
    case 'i': return {type: 'cardDismiss'};
    case 'z': return {type: 'zoom'};
    case 's': return {type: 'start'};
    case 'N': return {type: 'addressAll'};
    case 'u': return {type: 'afkOff'};
    case 'S': return {type: 'stopMonitor'};
    case 'D': return {type: 'dataPane'};
    case 't': return {type: 'timeView'};
    case 'v': return {type: 'boxes'};
    case 'w': return {type: 'why'};
    case 'l': return {type: 'rounds'};
    case '<': return {type: 'nodeStep', delta: -1};
    case '>': return {type: 'nodeStep', delta: 1};
    case 'm': return {type: 'strip'};
    case 'M': return {type: 'stats'};
    case 'V': return {type: 'look'};
    case 'W': return {type: 'closedButton', button: 'dispose'};
    case 'X': return {type: 'closedButton', button: 'all'};
    case 'K': return {type: 'closedButton', button: 'some'};
    case 'C': return {type: 'closedButton', button: 'configure'};
    case 'P': case 'H': case 'R': case 'J': case 'U': case 'F': case 'T': case 'L': return {type: 'nodeFile', key: input};
    case 'y': return {type: 'submit'};
    case '?': return {type: 'help'};
    case '`': return {type: 'screen', screen: 'toggle'};
    case 'c': return {type: 'standupNote'};
    case 'A': return {type: 'standupArchive'};
    case '!': return {type: 'alerts'};
    case '/': return {type: 'filterStart'};
    case '1': return {type: 'tabTo', tab: 'graph'};
    case '2': return {type: 'tabTo', tab: 'report'};
    case '3': return {type: 'tabTo', tab: 'activity'};
    case '4': return {type: 'tabTo', tab: 'info'};
    case '5': return {type: 'tabTo', tab: 'observe'};
    case '6': return {type: 'tabTo', tab: 'standup'};
    case '7': return {type: 'tabTo', tab: 'data'};
    case ',': return {type: 'reportFile', delta: -1};
    case '.': return {type: 'reportFile', delta: 1};
    case '{': return {type: 'heading', delta: -1};
    case '}': return {type: 'heading', delta: 1};
    case '[': return {type: 'tab', delta: -1};
    case ']': return {type: 'tab', delta: 1};
    default: return null;
  }
}

/** The Look popup's keys: ↑↓ j k move between kinds, ←→ h l Enter Space step the style, 0 every kind today, V closes. */
function lookKey(input: string, key: Key): Intent | null {
  if (key.upArrow) return {type: 'move', delta: -1};
  if (key.downArrow) return {type: 'move', delta: 1};
  if (key.leftArrow) return {type: 'lookStep', delta: -1};
  if (key.rightArrow || key.return) return {type: 'lookStep', delta: 1};
  if (key.pageUp || key.pageDown || key.tab || key.ctrl || key.meta) return null;
  switch (input) {
    case 'j': return {type: 'move', delta: 1};
    case 'k': return {type: 'move', delta: -1};
    case 'h': return {type: 'lookStep', delta: -1};
    case 'l': case ' ': return {type: 'lookStep', delta: 1};
    case '0': return {type: 'lookReset'};
    case 'V': return {type: 'look'};
    default: return null;
  }
}

/** The keys of the epics settings popup (model/epics-cells.ts EPICS_CONFIG_HINT). */
function epicsConfigKey(input: string, key: Key): Intent | null {
  if (key.upArrow) return {type: 'move', delta: -1};
  if (key.downArrow) return {type: 'move', delta: 1};
  if (key.return) return {type: 'epicsConfigSet', op: 'toggle'};
  if (key.pageUp || key.pageDown || key.tab || key.ctrl || key.meta) return null;
  switch (input) {
    case 'j': return {type: 'move', delta: 1};
    case 'k': return {type: 'move', delta: -1};
    case 'g': return {type: 'edge', to: 'first'};
    case 'G': return {type: 'edge', to: 'last'};
    case ' ': return {type: 'epicsConfigSet', op: 'toggle'};
    case 'o': return {type: 'epicsConfigSet', op: 'only'};
    case 'a': return {type: 'epicsConfigSet', op: 'all'};
    case 'C': return {type: 'epicsConfig'};
    default: return null;
  }
}

/** ESC [ digits and ; ending in ~ or a letter, the ESC optional; at least one digit, so "[" and "[a" stay keys. Mapped keys come with no input. */
const UNKNOWN_CSI = /\x1b?\[[0-9][0-9;]*[~A-Za-z]/g;

/** Control characters that can sit in a burst of plain keys, as the key Ink would report alone. */
const BURST_KEY: Readonly<Record<string, Key>> = {
  '\r': {return: true} as Key,
  '\t': {tab: true} as Key,
  '\x7f': {backspace: true} as Key,
};

/**
 * The keys in one input event. Ink hands a burst of plain keys that arrive in one stdin chunk ("jjj",
 * a fast typist, a paste) as one string: each character is its own key.
 */
export function splitKeys(raw: string, key: Key): readonly (readonly [string, Key])[] {
  // an escape sequence Ink does not map (an old plugin's ESC [99~ wake key) reaches here as
  // text, with or without its ESC: it is dropped, before the burst split
  const input = raw.replace(UNKNOWN_CSI, '');
  if (!input && raw) return [];
  const plain = !key.ctrl && !key.meta && !key.escape && !key.return && !key.tab;
  if (plain && input.length > 1 && !MOUSE.test(input)) return [...input].map((ch) => [ch, BURST_KEY[ch] ?? ({} as Key)]);
  return [[input, key]];
}

/** Every intent in one input event (splitKeys), in one mode. */
export function keysToIntents(raw: string, key: Key, mode: KeyMode): Intent[] {
  return splitKeys(raw, key).map(([input, k]) => keyToIntent(input, k, mode)).filter((i): i is Intent => i !== null);
}

/** The key help, one source for the footer and the help popup. */
export const KEY_HELP: readonly (readonly [string, string])[] = [
  ['`', 'the top tabs: control (the lanes), epics (the epics with their lanes) or standup (everything done since the start, what still goes); a click on a name too'],
  ['#12', 'a pull request, a click opens it; its colour: green can be merged now, amber is open but blocked (a conflict, checks, a review), grey is a draft, purple merged, red closed; one that is not known has the blue of a link'],
  ['#12*', 'the red * after a number: this pull request has a merge conflict (as far as GitHub said last); it goes when the conflict is solved'],
  ['epics screen', 'above the table the MONITORING group of control, with its keys and clicks (Enter or a second click unfolds a monitor, 1-7 open its details here) · ↑↓ j k PgUp PgDn g G select · Enter folds or opens an epic, opens the details of a task here (Esc closes them), opens a pull request in the browser, shows the "done when" of a closed epic · Space ← → fold, open an epic, or the pull requests of a task (← on a folded task: its epic) · - + fold, open all · f or [f focus] goes to the agent of the selected task or monitor (grey: no live agent there) · a o O s act on the selected task (o on a pull request: that one); on another row, and for s and O, on the item of the card · x moves a DONE task to closed · n b e d the next task of that kind · the PRs column: the pull requests of each epic and task, open ones first, in the colour of their state; a click on a number opens it · C or [configure] opens the settings: the states that show (Space toggles, o only this state, a all states), the columns, the order, fold or open every epic; kept in panel-ui.json · / filters by name · Esc clears the filter, then goes back to control · with no epic and no initiative: Enter on [set up epics], or a click, opens a text box; its text goes to the orchestrator, which proposes epics · with the details open, the keys of the detail act on them, as on control'],
  ['standup screen', '↑↓ j k PgUp PgDn g G select (a day, a repository or a change) · Enter opens the details of the lane here at its standup tab (Esc closes them), or folds a heading · Space ← → fold, unfold a day or a repository (← on a change: its repository) · - + collapse, expand every day · o its PR · s or [share] shares every update of it (a heading: every change under it) · c the note to paste into Slack (on a day heading, or [copy]: that day only) · A the archive of older updates · Esc back to control'],
  ['↑↓ j k', 'move'],
  ['PgUp PgDn g G', 'page, first, last'],
  ['Shift+← →', 'step the NEXT card to the previous, next move (as its [‹][›]); each wraps. A terminal that sends no Shift with the arrows: use the card\'s [‹][›]'],
  ['n', 'next NEEDS YOU item: while the section is folded, it puts the next waiting item on the card (the cursor on the NEEDS YOU header); unfolded, it jumps the cursor to the next lane that waits on you; each wraps'],
  ['b e d', 'jump the cursor to the next lane that is blocked (paused, a blocked node), failed (a failed node or a failed check of an open PR), or is done (landable, merged, done); each wraps. They move the list cursor; they do not step the card (Shift+← → does)'],
  ['Enter', 'detail · open PR · answer · type prompt · report tab: open the file · a MONITORING or INGESTION row, a note: unfold, fold'],
  ['← → Space', 'fold, unfold, toggle; on the NEEDS YOU or SERVERS header: the section (Enter opens it, a click on the header too; folded, the items of NEEDS YOU are on the next move card, and SERVERS keeps its counts). The next move card itself never folds: it always shows its title, Reason, buttons and pager'],
  ['- +', 'collapse, expand every lane of the group; NEEDS YOU and SERVERS: the whole section'],
  ['Tab [ ] 1-7', 'detail tabs: graph, report, act, info, observability, standup; a monitor has a 7th, data'],
  ['6', 'standup tab: In progress, then the entries; a click on [ ] marks it and every older entry shared, on [x] moves the marker back; [share all] shares every entry'],
  ['7 w', 'data tab of a monitor: the graphs of its data streams, as in the data pane, read only while the tab shows; w steps the time window (5m, 1h, 24h, all)'],
  ['← → , .', 'observability tab: previous, next sub-tab (metrics, timeline, audit, events, charts, costs); a click on its name too'],
  [', . { }', 'report tab: previous, next file; previous, next heading'],
  ['a', 'answer the question; a grey button does nothing now, and a press says why'],
  ['in a text box', '← → a character · Ctrl or Alt ← → a word · Home End the line · Backspace, Delete · Ctrl+Backspace, Ctrl+W the word before · Alt+D the word after · Ctrl+U K to the start, end of the line · Ctrl+J a new line · a click sets the cursor · Esc closes and keeps the answer text'],
  ['f', 'focus the lane agent'],
  ['o', 'open the pull request'],
  ['O', 'open the files a NEEDS YOU item is about: one at once; several in a list (↑↓, Enter opens, Esc closes); a click on its [open] buttons too'],
  ['r', 'refresh now'],
  ['N', '[N address all] (on the NEEDS YOU header, folded or open; left of [collapse] when open; and at the right of the next move card\'s also: line, with 2 or more NEEDS YOU items): every open NEEDS YOU item to its orchestrator, one message per orchestrator with a Start NEEDS YOU item block per item; a grouped entry (action items) is sent too; an entry with [send] stays for you; no item for an orchestrator: the button does not show'],
  ['s', '[start]: hand the NEEDS YOU item to its orchestrator, which checks it and asks you; [send]: type its prompt and submit it; a failed or landable lane: the first button of its card, [fix] (its orchestrator repairs it), [approve merge] or [mark ready] (press twice); an INGESTION row: start its proposal or next item now (ingest.sh start)'],
  ['u', '[turn off] of the AFK card (in the right column of the next move card while AFK is on): the orchestrator turns AFK off, as /herdr-graph-engineering:afk off, and shows what it decided; a click on it too'],
  ['x', 'dismiss a NEEDS YOU title · move a DONE lane to closed / clear a CLOSED lane · move a monitor to closed, an ingest lane too (MONITORING, INGESTION or DONE; its button [x move to closed]), after a yes · a note (NOTES): press twice (the first shows a red [confirm deletion?]) to delete it'],
  ['TERMINALS', 'a step that only you could do (terminal.sh): ● running, ✓ done, × failed with its exit code, – declined, ? lost · while it waits for you it is a NEEDS YOU item with [focus] · Enter or f opens or shows its pane below the chat · s or [restage] lets a failed or lost step wait for you again · x or [close] closes it, twice while it runs'],
  ['SERVERS', 'a server you can test (servers.sh add): ● up, × down, ? unknown, – ended, and its test list as 2/5 · - or a click on the header folds the section to one line with its counts, Space, Enter or a click opens it again; kept in panel-ui.json · a local server shows its ports: a click on one opens it, but not one with a protocol (:4000 udp), which is no web page: y or [copy] copies its host:port · o opens the first link · Enter or Tab opens its detail: beside the list, or on the whole narrow pane (Esc goes back) · in the detail ↑↓ select a link or an item, Space or a click on its box ticks it for this version, o or [open] opens the link, y or [copy] copies it · x twice deletes the server · r checks every server again'],
  ['i', '[dismiss] of the next move card: press twice (the first shows a red [confirm?]). The card of a lane stays away until its problem changes; the lane goes on as before'],
  ['D', 'a monitor row: open or close its data pane (the monitors\' data streams, beside this panel)'],
  ['X K C', 'CLOSED (bottom right): [remove all], [remove some], [configure]; press twice (the first shows a red [confirm?]): the request goes to a live orchestrator, which asks you how many or the keep limit'],
  ['W', 'CLOSED (bottom right): [dispose all worktrees], shown while a closed lane has a kept worktree; press twice (the first shows a red [confirm?]): removes the kept worktree of every closed lane, also of those the filter hides; one with unsaved or unpushed work, or with an agent in it, stays; every lane stays in CLOSED'],
  ['S', 'stop → done: a MONITORING lane writes its final report, then moves to DONE (open questions stay); an INGESTION lane moves to DONE, its files stay; a click on its [stop] or its [S stop → done] button too'],
  ['z', 'narrow pane: the detail takes the whole pane, or gives the list back'],
  ['t', 'graph tab: the lane flow map or the time view (run bars, lane states and post-PR steps on one axis, │ now), remembered · report tab: the outline · observability tab: the timeline sub-tab'],
  ['↑↓ ←→ Enter', 'graph tab map: move the station cursor (tall ↑↓, wide ←→); Enter opens the station: its report, the PR, a check'],
  ['w', 'graph tab: why the lane is where it is, what the merge waits for; on a panel alert: why it happened'],
  ['l', 'graph tab: the kept rounds of the station with their causes, and [open lane history]'],
  ['< >', 'graph tab: previous, next node of the boxes under the map; a click on a box selects it too · audit sub-tab: previous, next filter'],
  ['P H R J U F T L', 'graph tab: open a file of the selected node: plan md, plan html, report, result, summary, findings, posting, gate log (the Node box lists them; a click opens one too)'],
  ['v', 'report tab: mermaid diagrams drawn or as source'],
  ['m', 'the overview strip and the next move card above the list: on or off'],
  ['M', 'stats: the numbers of today over every lane, each with its source and coverage; one lane: tab 5'],
  ['V', "the Look popup: a drawing style per chart kind (line, bars, spark, heatmap, diagrams, motion); 0 in it = today's look"],
  ['/', 'filter by name'],
  ['Esc', 'back, clear the filter'],
  ['?', 'this help'],
  ['!', 'every problem and the last message, in full'],
  ['detail, popups', '↑↓ j k PgUp PgDn g G and the wheel scroll'],
  ['selected lane', 'a button at the right end of its row, by a click: MERGED [move to DONE], DONE [move to CLOSED], CLOSED [dispose of worktree] (each asks [confirm?]; a worktree with unsaved work stays), QUEUED [start] (at once)'],
  ['wheel, click', 'scroll, select; click again acts'],
];
