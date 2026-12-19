// The panel opens with every lane row in every section folded (▸). The NEEDS YOU / NEXT card never
// folds: it always shows its title line, Reason, buttons and pager, whatever the NEEDS YOU section's fold.
import assert from 'node:assert/strict';
import {test} from 'node:test';
import {laneKey} from '../src/model/derive.js';
import {NEEDS_HEADER_ID} from '../src/model/row-model.js';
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

const full = (state: PanelState, what: string): void => {
  const ctx = ctxFor(state);
  assert.ok(ctx.card.rows > 1, `${what}: the card shows in full, not one header line`);
  const text = cardText(state).join('\n');
  assert.match(text, /NEEDS YOU {2}ask-lane/, `${what}: the title line`);
  assert.match(text, /Reason: /, `${what}: the Reason line`);
  assert.match(text, /\[(a )?answer\]/, `${what}: the buttons`);
  assert.match(text, /1 of \d+ \[‹\]\[›\]/, `${what}: the pager`);
  assert.doesNotMatch(text, /▸ NEEDS YOU/, `${what}: no folded card`);
  assert.ok(!ctx.card.lines.flat().some((s) => (s.intent?.type as string) === 'cardFold'), `${what}: nothing on the card folds it`);
};

test('the NEEDS YOU card always shows in full: at start, under a folded or opened NEEDS YOU section, and after the fold key on that section', () => {
  assert.equal(INITIAL.needsOpen, false, 'the NEEDS YOU section starts folded');
  full(INITIAL, 'at start');
  const onHeader: PanelState = {...INITIAL, cursorId: NEEDS_HEADER_ID};
  const opened = act(onHeader, {type: 'fold', open: true});
  assert.equal(opened.needsOpen, true, 'the section opens');
  full(opened, 'NEEDS YOU section open');
  const folded = act(opened, {type: 'fold', open: false});
  assert.equal(folded.needsOpen, false, 'the fold key folds the section');
  full(folded, 'after the fold key on the NEEDS YOU section');
  full(act(onHeader, {type: 'fold', open: null}), 'after Space on the NEEDS YOU section');
  full({...INITIAL, screen: 'epics'}, 'on the epics screen');
  assert.ok(!('cardOpen' in INITIAL), 'the card has no fold state');
});

test('a new NEEDS YOU item keeps the card in full, and n steps it', () => {
  const more: ViewSnapshot = {...SNAP, needs: [{session: 'graph', id: 1, title: 'Bump the version', text: 'Bump the version now', prompts: []}]};
  const ctx = contextFor(INITIAL, {snap: more, lanes: new Map(more.lanes.map((l) => [laneKey(l), l])), columns: COLS, paneRows: ROWS,
    listWidth: splitWidth(COLS).list, rowsFor: createRowsCache()});
  assert.ok(ctx.card.rows > 1);
  const stepped = update(INITIAL, {type: 'nextKind', kind: 'needs', delta: 1}, ctx)[0];
  assert.notEqual(stepped.cardMove, INITIAL.cardMove, 'n steps the card');
});
