// The NEEDS YOU section folds to one line under the next move card (option C of the decision hub):
// the card holds one item at a time; n, [‹][›] and Shift+← → step it while the section is folded, the
// cursor on the folded header; Space, Enter, ← → - + and a click fold and unfold the section; a, s and x
// act on the card's item from the header. The fold is kept in panel-ui.json.
import {typed} from './typed.js';
import assert from 'node:assert/strict';
import {mkdtempSync, readFileSync, rmSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {test} from 'node:test';
import type {Key} from 'ink';
import {laneKey} from '../src/model/derive.js';
import {FIXTURE} from '../src/model/fixture.js';
import {createRowsCache} from '../src/model/rows-cache.js';
import {headerLeft, NEEDS_FOLDED_TEXT} from '../src/model/rows.js';
import {splitWidth} from '../src/model/layout.js';
import {titleRowId, type Row} from '../src/model/row-model.js';
import {currentMove, moveButtons, moves, type Move} from '../src/model/next-move.js';
import {cardRows} from '../src/model/next-move-cells.js';
import type {Lane, OrchestratorNeed, Question, ViewSnapshot} from '../src/model/types.js';
import {keyToIntent, KEY_HELP} from '../src/input/keys.js';
import {contextFor} from '../src/state/context.js';
import {cursorIndex, INITIAL as START, update, type PanelState} from '../src/state/hit.js';
// the card starts folded (collapsed-default.test.tsx); these tests read it open
const INITIAL = {...START};
import type {Intent} from '../src/state/intent.js';
import {readNeedsOpen, writeGraphView, writeNeedsOpen} from '../src/source/ui-state.js';

const base = FIXTURE.lanes.find((l) => l.lane === 'rate-limit') as Lane;
const mk = (name: string, section: Lane['section'], extra: Partial<Lane> = {}): Lane => ({
  ...base, lane: name, section, branch: `feat/${name}`, questions: [], asks: [], question: '', question_live: false, attention: [], recent: [],
  prs: [], nodes: [], goal: null, state_since: '2026-11-30T12:00:00Z', closed: null, ...extra,
});
const q = (id: number, extra: Partial<Question> = {}): Question => ({id, node: 'plan', kind: 'decision', asked_at: '2026-12-11T09:50:00Z', title: `Question ${id}`, text: `Question ${id} text`, ...extra});
const need = (id: number, title: string, prompts: string[] = []): OrchestratorNeed => ({session: 'graph', id, title, text: `${title} now`, prompts});

// three tier 1 moves: two orchestrator needs, one lane question; a working lane that is no move
const LANES: Lane[] = [mk('checkout-retry', 'needs', {questions: [q(7)]}), mk('busy', 'working')];
const SNAP: ViewSnapshot = {...FIXTURE, needs: [need(1, 'Plugins updated', ['/reload-plugins']), need(2, 'Bump the version')], lanes: LANES};
const key = (name: string): string => laneKey(LANES.find((l) => l.lane === name) as Lane);
const COLS = 100;
const ROWS = 40;
function ctxFor(state: PanelState, snap: ViewSnapshot = SNAP, rows = ROWS) {
  return contextFor(state, {snap, lanes: new Map(snap.lanes.map((l) => [laneKey(l), l])), columns: COLS, paneRows: rows,
    listWidth: splitWidth(COLS).list, rowsFor: createRowsCache()});
}
const act = (state: PanelState, intent: Intent, snap: ViewSnapshot = SNAP) => update(state, intent, ctxFor(state, snap));
const run = (state: PanelState, ...intents: Intent[]): PanelState => intents.reduce((s, i) => act(s, i)[0], state);
const rowOf = (state: PanelState): Row | undefined => {
  const ctx = ctxFor(state);
  return ctx.rows[cursorIndex(state, ctx.rows)];
};
/** The card's move: its place (1-based) among the moves. */
const cardAt = (state: PanelState, snap: ViewSnapshot = SNAP): number => {
  const ms = moves(snap, state.filter);
  return currentMove(ms, rowOf(state), state.cardMove) + 1;
};
const cardText = (state: PanelState, snap: ViewSnapshot = SNAP, rows = ROWS): string[] => ctxFor(state, snap, rows).card.lines.map((l) => l.map((s) => s.text).join(''));
const SHIFT_R: Intent = {type: 'cardStep', delta: 1};
const SHIFT_L: Intent = {type: 'cardStep', delta: -1};
const NO_KEY = {} as Key;

test('keys: Shift+← → step the card; plain ← → keep their fold', () => {
  assert.deepEqual(keyToIntent('', {...NO_KEY, leftArrow: true, shift: true}, 'list'), {type: 'cardStep', delta: -1});
  assert.deepEqual(keyToIntent('', {...NO_KEY, rightArrow: true, shift: true}, 'list'), {type: 'cardStep', delta: 1});
  assert.deepEqual(keyToIntent('', {...NO_KEY, leftArrow: true}, 'list'), {type: 'fold', open: false});
  assert.deepEqual(keyToIntent('', {...NO_KEY, rightArrow: true}, 'list'), {type: 'fold', open: true});
  assert.deepEqual(typed('\x1b[1;2C'), [{type: 'edit', op: 'right', count: 1}], 'a text field takes no card step');
  const help = new Map(KEY_HELP);
  assert.match(help.get('Shift+← →') ?? '', /step the NEXT card to the previous, next move \(as its \[‹\]\[›\]\); each wraps/);
  assert.match(help.get('n') ?? '', /while the section is folded, it puts the next waiting item on the card/);
  assert.match(help.get('b e d') ?? '', /they do not step the card \(Shift\+← → does\)/);
});

test('folded by default: NEEDS YOU is one header line under the card, with [N address all]', () => {
  const ctx = ctxFor(INITIAL);
  const needs = ctx.rows.filter((r) => r.kind === 'title' || (r.kind === 'lane' && r.lane.section === 'needs'));
  assert.deepEqual(needs, [], 'no title row and no NEEDS YOU lane row');
  const head = ctx.rows.find((r) => r.id === 'Hneeds');
  assert.ok(head?.kind === 'header' && head.needs === 'folded');
  assert.equal(INITIAL.needsOpen, false);
  const open = ctxFor({...INITIAL, needsOpen: true});
  assert.ok(open.rows.some((r) => r.kind === 'title'), 'open: the old rows');
  assert.ok(open.rows.find((r) => r.id === 'Hneeds')?.kind === 'header');
});

test('folded: [›] and Shift+→ step 1 → 2 → 3 → 1, Shift+← from 1 goes to 3; the cursor stays on the header; the also: line follows', () => {
  let s = INITIAL;
  const seen: number[] = [];
  for (let i = 0; i < 3; i++) { s = run(s, SHIFT_R); seen.push(cardAt(s)); assert.equal(s.cursorId, 'Hneeds'); }
  assert.deepEqual(seen, [2, 3, 1], 'Shift+→ wraps over the three moves');
  assert.equal(cardAt(run(INITIAL, SHIFT_L)), 3, 'Shift+← from move 1: move 3');
  const viaButton = run(INITIAL, {type: 'card', move: (moves(SNAP, '')[0] as Move).ref, act: 'step', delta: 1});
  assert.deepEqual([cardAt(viaButton), viaButton.cursorId], [2, 'Hneeds'], '[›] the same');
  const lines = cardText(INITIAL);
  assert.equal(lines.length, 5, 'two or more need you: the also: line, then the rule (the id stands beside the Reason)');
  assert.match(lines[3] ?? '', /^▌ also: ● Bump the version/);
  assert.match(lines[3] ?? '', /\[N address all \(2\)\]$/, '[N address all (2)] in the place of "then 1 more": the [send] item is not sent, so not counted');
  assert.match(cardText(run(INITIAL, SHIFT_R)).find((l) => l.startsWith('▌ also:')) ?? '', /^▌ also: checkout-retry/, 'it names the item after the card\'s');
  const two: ViewSnapshot = {...SNAP, needs: [need(2, 'Bump the version')]};
  assert.match(cardText(INITIAL, two)[3] ?? '', /^▌ also: checkout-retry/);
  assert.doesNotMatch(cardText(INITIAL, two)[3] ?? '', /more/, 'two items: no "then N more"');
});

const REPORT = '/work/example-app/.git/herdr-graph/reports/retry-limit-20261211T090000.md';
const STUCK = mk('retry-limit', 'needs', {attention: [
  `review-post finished: pass ${REPORT} (claude-retry-limit-review); check and record`,
  `stuck: 9 rounds, 86h 16m in flight; last cause: review done changes ${REPORT} - recorded by the engine: its agen; do: ask review for one full sweep (every instance of the class of each finding, and the classes found clean), then send impl back to fix each class`,
  '‼ needs manual intervention: review-post finished-pass unhandled after two reminders; the orchestrator acts']});

test('the Reason of a stuck lane: what happened and who must act, in plain words', () => {
  const snap: ViewSnapshot = {...SNAP, needs: [], lanes: [STUCK]};
  assert.deepEqual(cardText(INITIAL, snap).slice(0, 4).map((l) => l.trimEnd()).slice(1), [
    '▌ Reason: The review-post step passed, but its result is not recorded yet. Nobody works on it.',
    '▌ Press start to hand it to the orchestrator.',
    '▌ [start] [focus] [show] [dismiss]']);
});

test('the Reason of a live ask that is only a report path: no path and no agent name', () => {
  const snap: ViewSnapshot = {...SNAP, needs: [], lanes: [mk('price-table', 'needs', {asks: [{node: 'sheet', agent: 'claude-price-table-sheet', text: REPORT, gen: 'g1'}]})]};
  const card = cardText(INITIAL, snap).join(' ').replace(/ ▌ /g, ' ');
  assert.match(card, /Reason: The sheet step has a question, but gave only a file\. The orchestrator writes the question in words\./);
  assert.doesNotMatch(card, /\/work|\.md|claude-/);
});

test('cardStep: no card says so; no move says so', () => {
  assert.equal(act({...INITIAL, strip: false}, SHIFT_R)[0].message, 'Shift+← →: the next move card is hidden (m shows it)');
  const quiet: ViewSnapshot = {...SNAP, needs: [], lanes: [mk('busy', 'working')]};
  assert.equal(act(INITIAL, SHIFT_R, quiet)[0].message, 'nothing to step: nothing needs you');
});

test('folded with 8 items: the card shows the first and n steps it; with no card drawn the header shows the item, never "on the card above"', () => {
  const eight: ViewSnapshot = {...SNAP, needs: [1, 2, 3, 4, 5, 6, 7, 8].map((i) => need(i, `Need ${i}`)), lanes: [mk('busy', 'working')]};
  const n: Intent = {type: 'nextKind', kind: 'needs', delta: 1};
  const head = (state: PanelState, rows: number): string => {
    const r = ctxFor(state, eight, rows).rows.find((x) => x.id === 'Hneeds');
    assert.ok(r?.kind === 'header' && r.needs === 'folded');
    return headerLeft(r);
  };
  // the card drawn (a tall pane and a short one): its first item, and the header points at it
  for (const rows of [40, 12]) {
    assert.match(cardText(INITIAL, eight, rows)[0] ?? '', /Need 1/, `${rows} rows: the card holds the first item`);
    assert.equal(head(INITIAL, rows), `NEEDS YOU (8) ▸ ${NEEDS_FOLDED_TEXT}`);
  }
  // no card: m hid it, or the pane is too short; the header names the item n is on
  for (const [state, rows] of [[{...INITIAL, strip: false}, 40], [INITIAL, 8]] as const) {
    assert.equal(ctxFor(state, eight, rows).card.rows, 0);
    assert.equal(head(state, rows), 'NEEDS YOU (8) ▸ ● Need 1 · n next', `${rows} rows, strip ${state.strip}`);
    const next: PanelState = update(state, n, ctxFor(state, eight, rows))[0];
    assert.equal(next.message, 'waiting 2 of 8 · ● Need 2');
    assert.equal(head(next, rows), 'NEEDS YOU (8) ▸ ● Need 2 · n next', 'n shows the next item');
  }
});

test('folded: n steps the card and says waiting k of n · name; nothing waiting: nothing needs you', () => {
  const n: Intent = {type: 'nextKind', kind: 'needs', delta: 1};
  const s1 = run(INITIAL, n);
  assert.deepEqual([cardAt(s1), s1.cursorId, s1.message], [2, 'Hneeds', 'waiting 2 of 3 · ● Bump the version']);
  const s2 = run(s1, n);
  assert.deepEqual([cardAt(s2), s2.message], [3, 'waiting 3 of 3 · checkout-retry']);
  assert.equal(cardAt(run(s2, n)), 1, 'wraps');
  const quiet: ViewSnapshot = {...SNAP, needs: [], lanes: [mk('busy', 'working')]};
  assert.equal(act(INITIAL, n, quiet)[0].message, 'nothing needs you');
  // open: the cursor jumps to the next lane that waits, and the footer names it
  const open = run({...INITIAL, needsOpen: true}, n);
  assert.equal(open.cursorId, `L${key('checkout-retry')}`);
  assert.equal(open.message, 'waiting 1 of 1 · checkout-retry · needs you');
});

test('the section folds and unfolds: Space, Enter, → and ← on its header, - and +, a click; each is saved', () => {
  const onHead: PanelState = {...INITIAL, cursorId: 'Hneeds'};
  const [opened, e1] = act(onHead, {type: 'fold', open: null});
  assert.deepEqual([opened.needsOpen, e1], [true, {type: 'saveSectionFold', section: 'needs', open: true}]);
  assert.ok(ctxFor(opened).rows.some((r) => r.kind === 'title'), 'Space draws the old rows');
  assert.equal(act(opened, {type: 'fold', open: null})[0].needsOpen, false, 'Space again folds them');
  assert.equal(act(onHead, {type: 'activate'})[0].needsOpen, true, 'Enter opens it');
  assert.equal(act(onHead, {type: 'fold', open: true})[0].needsOpen, true, '→ opens it');
  assert.equal(act(opened, {type: 'fold', open: false})[0].needsOpen, false, '← folds it');
  assert.equal(act(onHead, {type: 'foldGroup', section: null, open: true})[0].needsOpen, true, '+ opens it');
  assert.equal(act(opened, {type: 'foldGroup', section: null, open: false})[0].needsOpen, false, '- folds it');
  // a click on the folded header (not on its [N address all]) toggles it
  const ctx = ctxFor(INITIAL);
  const at = ctx.rows.findIndex((r) => r.id === 'Hneeds');
  const [clicked, e2] = update(INITIAL, {type: 'click', line: ctx.layout.listTop + at, col: 3}, ctx);
  assert.deepEqual([clicked.needsOpen, clicked.cursorId, e2], [true, 'Hneeds', {type: 'saveSectionFold', section: 'needs', open: true}]);
  // the cursor reaches the folded header with the keys
  assert.equal(run(INITIAL, {type: 'edge', to: 'first'}).cursorId, 'Hneeds');
});

test('folded, cursor on the header: the card\'s item takes a, s and x; elsewhere its buttons show only words', () => {
  // the card on the lane question (move 3)
  const s0 = run(INITIAL, SHIFT_L);
  assert.equal(cardAt(s0), 3);
  const buttons = cardText(s0)[2] ?? '';
  assert.match(buttons, /\[a answer\] \[s start\] \[focus\] \[dismiss\]/, 'the header counts as the item\'s title row for a and s (f acts on a lane row)');
  const [answered] = act(s0, {type: 'answer'});
  assert.deepEqual(answered.popup?.kind === 'answer' ? [answered.popup.key, answered.popup.ref] : null, [key('checkout-retry'), {kind: 'question', id: 7}]);
  const [, started] = act(s0, {type: 'start'});
  assert.equal(started?.type === 'startItem' && started.item.kind === 'lane-question' ? started.item.id : null, 7);
  const [armed, e1] = act(s0, {type: 'close'});
  assert.deepEqual([armed.cardArmed?.act, e1], ['dismiss', null]);
  assert.match(cardText(armed)[2] ?? '', /\[confirm\?\]/);
  const [, e2] = act(armed, {type: 'close'});
  assert.equal(e2?.type === 'dismiss' && e2.target.kind === 'question' ? e2.target.id : null, 7, 'x again dismisses it');
  // the card on the orchestrator need with a prompt: [s send]
  assert.match(cardText(INITIAL.cursorId ? INITIAL : {...INITIAL, cursorId: 'Hneeds'})[2] ?? '', /\[s send\] \[dismiss\]/);
  // the cursor on a working lane: the card keeps its move, its buttons show words
  const onBusy: PanelState = {...s0, cursorId: `L${key('busy')}`};
  assert.equal(cardAt(onBusy), 3, 'the card keeps its own move');
  assert.match(cardText(onBusy)[2] ?? '', /\[answer\] \[start\] \[focus\] \[dismiss\]/);
});

test('open: the cursor on a NEEDS YOU title row makes it the card\'s move', () => {
  const s: PanelState = {...INITIAL, needsOpen: true, cardMove: (moves(SNAP, '')[0] as Move).ref.kind === 'need' ? 'need:graph:1' : null,
    cursorId: titleRowId(key('checkout-retry'), {kind: 'question', id: 7})};
  assert.equal(cardAt(s), 3);
  const t: PanelState = {...INITIAL, needsOpen: true, cursorId: 'Ograph:2'};
  assert.equal(cardAt(t), 2);
  assert.match(cardText(t)[2] ?? '', /\[s start\] \[dismiss\]/, 'on its own title row s starts it');
});

test('heights: 5 rows while two or more need you, else 4; 1 in a short pane', () => {
  assert.equal(cardRows(INITIAL, 40, true, true), 5);
  assert.equal(cardRows(INITIAL, 40, true, false), 4);
  assert.equal(cardRows(INITIAL, 21, true, true), 1);
  assert.equal(ctxFor(INITIAL).card.rows, 5, 'the id takes no row');
  const one: ViewSnapshot = {...SNAP, needs: [], lanes: LANES};
  assert.equal(ctxFor(INITIAL, one).card.rows, 4, 'the id takes no row');
});

test('the fold survives a restart (panel-ui.json); other writes keep it', () => {
  const dir = mkdtempSync(join(tmpdir(), 'panel-needs-fold-'));
  const file = join(dir, 'panel-ui.json');
  try {
    assert.equal(readNeedsOpen(file), false, 'no file: folded');
    writeNeedsOpen(file, true);
    assert.equal(readNeedsOpen(file), true);
    writeGraphView(file, 'time');
    assert.equal(readNeedsOpen(file), true, 'a later write keeps it');
    assert.match(readFileSync(file, 'utf8'), /"needs_open":true/);
    writeNeedsOpen(file, false);
    assert.equal(readNeedsOpen(file), false);
  } finally {
    rmSync(dir, {recursive: true, force: true});
  }
});
