// [N address all] and the message it sends read one list (model/address-all.ts): the items that [start]
// hands to an orchestrator. The header's button, the card's count and the sends agree for every kind of
// NEEDS YOU item. A grouped need (a lane's action items) has prompts and [start]: it is on the list.
import assert from 'node:assert/strict';
import {test} from 'node:test';
import {laneKey} from '../src/model/derive.js';
import {FIXTURE} from '../src/model/fixture.js';
import {splitWidth} from '../src/model/layout.js';
import {moves, moveTitleRow} from '../src/model/next-move.js';
import {addressAllButton, type Row} from '../src/model/rows.js';
import {createRowsCache} from '../src/model/rows-cache.js';
import {itemButtons} from '../src/model/targets.js';
import type {Block, Lane, OrchestratorNeed, ViewSnapshot} from '../src/model/types.js';
import {sessionNeeds} from '../src/source/live-source.js';
import {contextFor} from '../src/state/context.js';
import {INITIAL as FOLDED, update, type Effect, type PanelState} from '../src/state/hit.js';
import {addressAllOf, startOf} from '../src/state/update.js';

const INITIAL: PanelState = {...FOLDED, needsOpen: true};
const COLS = 120;
const base = FIXTURE.lanes.find((l) => l.lane === 'rate-limit') as Lane;
const laneOf = (lane: string, extra: Partial<Lane> = {}): Lane => ({...base, lane, section: 'needs', base_section: 'working', owner: 'graph', questions: [], asks: [], blocks: [], ui_asks: [],
  question: '', question_live: false, attention: [], recent: [], prs: [], goal: null, closed: null, ...extra});
// as session.sh writes them, through the reader of the live panel
const [GROUP, SEND, PLAIN, TERMINAL] = sessionNeeds('graph', JSON.stringify({orchestrator: 'graph', needs: [
  {id: 1280, person: 'access', title: '4 action items from lane arc-rivals-init', text: 'The report of the lane', group: true, lane: 'arc-rivals-init', prompts: ['Create the project', 'Add the key', 'Invite the team', 'Pick a region']},
  {id: 2, person: 'access', title: 'Reload the plugins', text: 'Run /reload-plugins', prompts: ['/reload-plugins']},
  {id: 3, person: 'decision', title: 'Pick a release day', text: 'Pick a release day'},
  {id: 4, title: 'Your turn: sign in', text: 'Sign in', terminal: 7},
]})) as [OrchestratorNeed, OrchestratorNeed, OrchestratorNeed, OrchestratorNeed];
const ALERT: OrchestratorNeed = {session: 'graph', id: -1, title: 'GitHub facts are stale', text: 'stale', prompts: [], alert: {key: 'gh-facts', of: 'x'}};
const BLOCK: Block = {node: 'impl', agent: 'claude-a-impl', kind: 'permission', action: 'npm publish', reason: '', at: '2026-12-25T14:02:00', count: 1, judged: true, gen: 'p1'};
const ASK = {asks: [{node: 'impl', agent: 'claude-a-impl', text: 'Which port?', gen: 'g1'}], question_live: true};
const QUESTION = {questions: [{id: 1, node: 'impl', title: 'Retry or fail?', text: 'Retry or fail?', person: 'decision'}] as unknown as Lane['questions']};
const UI = {ui_asks: [{id: 'd1', title: 'Card layout', url: 'http://127.0.0.1:1', created: 1}] as unknown as NonNullable<Lane['ui_asks']>};

const ctxFor = (snap: ViewSnapshot, state: PanelState = INITIAL) => contextFor(state, {snap, lanes: new Map(snap.lanes.map((l) => [laneKey(l), l])), columns: COLS, paneRows: 40,
  listWidth: splitWidth(COLS).list, rowsFor: createRowsCache()});
const snapOf = (needs: OrchestratorNeed[], lanes: Lane[] = []): ViewSnapshot => ({...FIXTURE, needs, lanes});
type AddressAll = Extract<Effect, {type: 'addressAll'}>;
const sendsOf = (snap: ViewSnapshot) => (addressAllOf(INITIAL, ctxFor(snap))[1] as AddressAll | null)?.sends ?? [];
const countOf = (snap: ViewSnapshot): number => sendsOf(snap).reduce((n, s) => n + s.count, 0);
const headerShows = (snap: ViewSnapshot): boolean => {
  const h = ctxFor(snap).rows.find((r): r is Extract<Row, {kind: 'header'}> => r.kind === 'header' && r.section === 'needs');
  return h !== undefined && addressAllButton(h, splitWidth(COLS).list) !== null;
};
const cardButton = (snap: ViewSnapshot): string | undefined => ctxFor(snap).card.lines.flat().find((s) => s.text.startsWith('[N address all'))?.text;

test('a grouped need is sent: the same block as its [start], to the same orchestrator', () => {
  const snap = snapOf([GROUP]);
  const ctx = ctxFor(snap);
  const row = ctx.rows.find((r) => r.kind === 'title');
  const [, start] = startOf(INITIAL, row, null, ctx);
  const [state, all] = update(INITIAL, {type: 'addressAll'}, ctx);
  assert.equal(state.message, '');
  assert.ok(start?.type === 'startItem' && all?.type === 'addressAll');
  assert.deepEqual(all.sends.map((s) => [s.owner, s.count]), [['graph', 1]]);
  assert.equal(start.owner, 'graph');
  assert.ok(all.sends[0]?.message.includes(start.message), 'the block of [start]');
  assert.match(all.sends[0]?.message ?? '', /items: #1280 4 action items from lane arc-rivals-init \(orchestrator\)\n/);
  assert.equal(headerShows(snap), true);
});

test('the reported panel: a grouped need and one more item, 2 need you: both are counted and sent', () => {
  const snap = snapOf([GROUP], [laneOf('a', QUESTION)]);
  assert.equal(countOf(snap), 2);
  assert.equal(cardButton(snap), '[N address all (2)]');
  assert.equal(headerShows(snap), true);
});

const LEFT_OUT: readonly (readonly [string, ViewSnapshot])[] = [
  ['a [send] prompt', snapOf([SEND, {...SEND, id: 12}])],
  ['a panel alert', snapOf([ALERT, {...ALERT, id: -2}])],
  ['a prepared terminal', snapOf([TERMINAL, {...TERMINAL, id: 14}])],
  ['a grouped entry of a prepared terminal', snapOf([{...GROUP, terminal: 7}])],
  ['a ui-design hub decision', snapOf([], [laneOf('a', UI), laneOf('b', UI)])],
  ['an agent that waits in its own pane', snapOf([], [laneOf('a', {blocks: [BLOCK]}), laneOf('b', {blocks: [BLOCK]})])],
  ['a lane with no orchestrator', snapOf([], [laneOf('a', {...QUESTION, owner: ''}), laneOf('b', {...ASK, owner: ''})])],
];
for (const [name, snap] of LEFT_OUT) {
  test(`left for the user: ${name}: no send, no button on the header or the card, and N says why`, () => {
    assert.equal(countOf(snap), 0);
    assert.equal(headerShows(snap), false);
    assert.equal(cardButton(snap), undefined);
    assert.match(addressAllOf(INITIAL, ctxFor(snap))[0].message, /NEEDS YOU item/);
  });
}

test('parity: for each pair of item kinds, the header, the count on the card and the sends agree', () => {
  const needs: readonly (readonly [string, OrchestratorNeed])[] = [['group', GROUP], ['send', SEND], ['plain', PLAIN], ['terminal', TERMINAL], ['alert', ALERT]];
  const lanes: readonly (readonly [string, Lane])[] = [['question', laneOf('q', QUESTION)], ['live ask', laneOf('l', ASK)], ['ui', laneOf('u', UI)], ['block', laneOf('b', {blocks: [BLOCK]})],
    ['lane needs', laneOf('n', {question: 'impl is blocked', attention: ['stuck']})], ['old line', laneOf('o', {asks: undefined as never, question: 'Which port?', question_live: true})],
    ['paused, asks', laneOf('p', {...ASK, section: 'paused', base_section: 'paused'})], ['landable, question', laneOf('d', {...QUESTION, section: 'landable'})], ['no owner', laneOf('x', {...QUESTION, owner: ''})]];
  const all: readonly (readonly [string, {need?: OrchestratorNeed; lane?: Lane}])[] = [...needs.map(([n, need]) => [n, {need}] as const), ...lanes.map(([n, lane]) => [n, {lane}] as const)];
  for (const [an, a] of all) for (const [bn, b] of all) {
    if (an >= bn) continue;
    const at = `${an} + ${bn}`;
    const snap = snapOf([a.need, b.need].filter((x) => x !== undefined), [a.lane, b.lane].filter((x) => x !== undefined));
    const n = countOf(snap);
    const ctx = ctxFor(snap);
    if (ctx.rows.some((r) => r.kind === 'header' && r.section === 'needs')) assert.equal(headerShows(snap), n > 0, `header: ${at}`);
    if (ctx.card.lines.some((l) => l.some((s) => s.text === 'also: '))) assert.equal(cardButton(snap), n ? `[N address all (${n})]` : undefined, `card: ${at}`);
  }
});

test('parity with [start]: every item of the card that shows [start] and has an owner is sent, and no other', () => {
  const snap = snapOf([GROUP, SEND, PLAIN, TERMINAL, ALERT], [laneOf('q', QUESTION), laneOf('l', ASK), laneOf('u', UI), laneOf('b', {blocks: [BLOCK]}), laneOf('p', {...ASK, section: 'paused', base_section: 'paused'})]);
  const ctx = ctxFor(snap);
  const started = moves(snap, '').flatMap((m) => {
    const row = moveTitleRow(m);
    if (!row || !itemButtons(row, new Map(), new Map()).some((b) => b.text === '[start]')) return [];
    const [, e] = startOf(INITIAL, row, m.lane, ctx);
    return e?.type === 'startItem' ? [e.message] : [];
  });
  const sent = sendsOf(snap);
  assert.equal(started.length, 5);
  assert.equal(countOf(snap), started.length);
  for (const s of started) assert.ok(sent.some((x) => x.message.includes(s)), s.split('\n').slice(0, 4).join(' · '));
});

test('the count on the card is of what is sent, not of every item that waits', () => {
  assert.equal(cardButton(snapOf([SEND, GROUP, PLAIN])), '[N address all (2)]');
  assert.equal(cardButton(snapOf([SEND, GROUP])), '[N address all (1)]');
});
