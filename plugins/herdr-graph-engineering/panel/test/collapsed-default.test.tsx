// The panel opens with everything collapsed: every lane row in every section shows ▸, and the
// NEEDS YOU card is one header line (its count and the first lane name), not the full card with
// its Reason and buttons. A click opens and folds the card; n still steps it while it is folded.
import assert from 'node:assert/strict';
import {test} from 'node:test';
import {laneKey} from '../src/model/derive.js';
import {FIXTURE} from '../src/model/fixture.js';
import {createRowsCache} from '../src/model/rows-cache.js';
import {splitWidth} from '../src/model/layout.js';
import type {Lane, Question, ViewSnapshot} from '../src/model/types.js';
import {contextFor} from '../src/state/context.js';
import {INITIAL, update, type PanelState} from '../src/state/hit.js';
import type {Intent} from '../src/state/intent.js';

const base = FIXTURE.lanes.find((l) => l.lane === 'rate-limit') as Lane;
const mk = (name: string, section: Lane['section'], extra: Partial<Lane> = {}): Lane => ({
  ...base, lane: name, section, branch: `feat/${name}`, questions: [], asks: [], question: '', question_live: false, attention: [], recent: [],
  prs: [], goal: null, state_since: '2026-11-30T12:00:00Z', closed: null, ...extra,
});
const q = (id: number): Question => ({id, node: 'plan', kind: 'decision', asked_at: '2026-12-11T09:50:00Z', title: `Question ${id}`, text: `Question ${id} text`});

const LANES: Lane[] = [
  mk('ask-lane', 'needs', {questions: [q(7)]}),
  mk('busy-lane', 'working'),
  mk('queued-one', 'queued'),
  mk('queued-two', 'queued'),
  mk('ready-lane', 'landable'),
  mk('done-lane', 'done'),
];
const SNAP: ViewSnapshot = {...FIXTURE, needs: [], lanes: LANES};
const COLS = 100;
const ROWS = 40;
const ctxFor = (state: PanelState) => contextFor(state, {snap: SNAP, lanes: new Map(SNAP.lanes.map((l) => [laneKey(l), l])), columns: COLS, paneRows: ROWS,
  listWidth: splitWidth(COLS).list, rowsFor: createRowsCache()});
const cardText = (state: PanelState): string[] => ctxFor(state).card.lines.map((l) => l.map((s) => s.text).join(''));
const act = (state: PanelState, intent: Intent): PanelState => update(state, intent, ctxFor(state))[0];

test('every lane row of every section starts folded, queued lanes too', () => {
  const lanes = ctxFor(INITIAL).rows.flatMap((r) => (r.kind === 'lane' ? [[r.lane.lane, r.folded] as const] : []));
  assert.ok(lanes.some(([name]) => name === 'queued-one'), 'the queued lanes are listed');
  assert.deepEqual(lanes.filter(([, folded]) => !folded).map(([name]) => name), [], 'no lane row is open by default');
});

test('the NEEDS YOU card starts as one header line with its count and the first lane name, and a click opens it', () => {
  const ctx = ctxFor(INITIAL);
  assert.equal(ctx.card.rows, 1, 'the folded card takes one row');
  const [line] = cardText(INITIAL);
  assert.match(line ?? '', /▸ NEEDS YOU \(1\) · ask-lane/);
  assert.doesNotMatch(line ?? '', /\[answer\]|\[focus\]|\[dismiss\]|Question 7 text/, 'no Reason and no buttons while folded');
  const open = ctx.card.lines[0]?.find((s) => s.intent);
  assert.deepEqual(open?.intent, {type: 'cardFold', open: true}, 'the header line opens the card');
  const opened = act(INITIAL, {type: 'cardFold', open: true});
  assert.ok(ctxFor(opened).card.rows > 1, 'the open card shows its Reason and buttons');
  assert.match(cardText(opened).join('\n'), /NEEDS YOU/);
  const head = ctxFor(opened).card.lines[0]?.find((s) => s.intent?.type === 'cardFold');
  assert.deepEqual(head?.intent, {type: 'cardFold', open: false}, 'the open card folds again from its head');
  assert.equal(ctxFor(act(opened, {type: 'cardFold', open: false})).card.rows, 1);
});

test('a new NEEDS YOU item does not open the card by itself, and n keeps working while it is folded', () => {
  const more: ViewSnapshot = {...SNAP, needs: [{session: 'graph', id: 1, title: 'Bump the version', text: 'Bump the version now', prompts: []}]};
  const ctx = contextFor(INITIAL, {snap: more, lanes: new Map(more.lanes.map((l) => [laneKey(l), l])), columns: COLS, paneRows: ROWS,
    listWidth: splitWidth(COLS).list, rowsFor: createRowsCache()});
  assert.equal(ctx.card.rows, 1);
  const stepped = update(INITIAL, {type: 'nextKind', kind: 'needs', delta: 1}, ctx)[0];
  assert.equal(stepped.cardOpen, false, 'n steps the card without opening it');
});
