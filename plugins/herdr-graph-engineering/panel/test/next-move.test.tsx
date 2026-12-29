// The next move card (control screen): the moves come from the snapshot, never from the drawn rows;
// the card's buttons act on the card's move, never on the cursor row; [‹] [›] step through the moves.
import assert from 'node:assert/strict';
import {test} from 'node:test';
import {render} from 'ink-testing-library';
import {laneKey} from '../src/model/derive.js';
import {FIXTURE} from '../src/model/fixture.js';
import {createRowsCache} from '../src/model/rows-cache.js';
import {splitWidth} from '../src/model/layout.js';
import {titleRowId, type Row} from '../src/model/row-model.js';
import {currentMove, keyActsOnMove, moveButtons, moves, unfolded, type CardButton, type Move} from '../src/model/next-move.js';
import {cardLines, cardRows, cardTargetAt, fitButtons, type CardSeg} from '../src/model/next-move-cells.js';
import type {GraphNode, Lane, OrchestratorNeed, PullRequest, Question, ViewSnapshot} from '../src/model/types.js';
import {MockSource} from '../src/source/view-source.js';
import {parseView} from '../src/source/parse-view.js';
import {reasonOf} from '../src/model/reason.js';
import {contextFor} from '../src/state/context.js';
import {cursorIndex, INITIAL as INITIAL_FOLDED, update, type PanelState} from '../src/state/hit.js';
import type {Intent} from '../src/state/intent.js';
import {applyAddressed} from '../src/model/addressed.js';
import {settle} from '../src/state/update.js';
import {App} from '../src/ui/App.js';
import {OK} from './ok.js';

// this file tests the card with the NEEDS YOU list open (Space on its header); test/card-needs.test.tsx the folded default
const INITIAL: PanelState = {...INITIAL_FOLDED, needsOpen: true};
const base = FIXTURE.lanes.find((l) => l.lane === 'rate-limit') as Lane;
const mk = (name: string, section: Lane['section'], extra: Partial<Lane> = {}): Lane => ({
  ...base, lane: name, section, branch: `feat/${name}`, questions: [], asks: [], question: '', question_live: false, attention: [], recent: [],
  prs: [], nodes: [], goal: null, state_since: '2026-11-30T12:00:00Z', closed: null, ...extra,
});
const q = (id: number, extra: Partial<Question> = {}): Question => ({id, node: 'plan', kind: 'decision', asked_at: '2026-12-11T09:50:00Z', title: `Question ${id}`, text: `Question ${id} text`, ...extra});
const pr = (number: number, extra: Partial<PullRequest> = {}): PullRequest => ({number, url: `https://github.com/example/app/pull/${number}`, state: 'OPEN', isDraft: false, reviewDecision: '', mergedAt: null, checks: null, ...extra});
const failedNode = {...(base.nodes[0] as GraphNode), node: 'tests', status: 'failed'} as GraphNode;
const NEED: OrchestratorNeed = {session: 'graph', id: 1, title: 'Plugins updated', text: 'Reload the plugins', prompts: ['/reload-plugins']};

const LANES: Lane[] = [
  mk('term-graphics-plan', 'working'),
  mk('next-move-card', 'needs', {questions: [q(4, {purpose: 'plan-approval', approval_ok: true, options: ['Approve', 'Request changes'], ref: '/r/plan.md', title: 'Approve the plan?'})]}),
  mk('checkout-retry', 'needs', {questions: [q(7), q(8)], nodes: [{...(base.nodes[0] as GraphNode), agent: 'claude-a-impl', live: 'idle'}]}),
  mk('cache-bundle', 'working', {nodes: [failedNode], prs: [pr(901, {checks: 'fail'})]}),
  mk('i18n-dates', 'landable', {prs: [pr(902)]}),
  mk('upload-limits', 'merged', {prs: [pr(903, {state: 'MERGED', checks: 'fail'})]}),
];
const SNAP: ViewSnapshot = {...FIXTURE, needs: [NEED], lanes: LANES};
const key = (name: string): string => laneKey(LANES.find((l) => l.lane === name) as Lane);

const COLS = 100;
const ROWS = 40;
function ctxFor(state: PanelState, snap: ViewSnapshot = SNAP, rows = ROWS) {
  return contextFor(state, {snap, lanes: new Map(snap.lanes.map((l) => [laneKey(l), l])), columns: COLS, paneRows: rows,
    listWidth: splitWidth(COLS).list, rowsFor: createRowsCache()});
}
function act(state: PanelState, intent: Intent, snap: ViewSnapshot = SNAP) {
  return update(state, intent, ctxFor(state, snap));
}
const rowOf = (state: PanelState, snap: ViewSnapshot = SNAP): Row | undefined => {
  const ctx = ctxFor(state, snap);
  return ctx.rows[cursorIndex(state, ctx.rows)];
};
const onLane = (name: string): PanelState => ({...INITIAL, cursorId: `L${key(name)}`});
const ids = (ms: readonly Move[]): string[] => ms.map((m) => `${m.tier}:${m.kind}:${m.lane?.lane ?? m.need?.title}`);
/** The card's move (the current move of the state). */
const current = (state: PanelState, snap: ViewSnapshot = SNAP): Move => {
  const ms = moves(snap, state.filter);
  return ms[currentMove(ms, rowOf(state, snap))] as Move;
};

test('moves: tier 1 needs then requests, tier 2 failed, 3 landable, 4 done; a merged PR never makes a lane failed', () => {
  assert.deepEqual(ids(moves(SNAP, '')), [
    '1:need-prompt:Plugins updated', '1:approval:next-move-card', '1:question:checkout-retry', '1:question:checkout-retry',
    '2:failed:cache-bundle', '3:landable:i18n-dates', '4:merged:upload-limits',
  ]);
});

test('moves: a filter keeps matching lanes and leaves the orchestrator needs out, as the list does', () => {
  assert.deepEqual(ids(moves(SNAP, 'checkout')), ['1:question:checkout-retry', '1:question:checkout-retry']);
  assert.deepEqual(moves(SNAP, 'nothing-matches'), []);
});

test('moves are built from data: a folded NEEDS YOU lane still gives its moves', () => {
  const folded: PanelState = {...INITIAL, flipped: new Set([key('checkout-retry')])};
  const ctx = ctxFor(folded);
  assert.ok(!ctx.rows.some((r) => r.kind === 'title' && r.key === key('checkout-retry')), 'its title rows are not drawn');
  assert.equal(moves(SNAP, '').filter((m) => m.lane?.lane === 'checkout-retry').length, 2);
});

test('currentMove: title row, any row of a NEEDS YOU lane, a tier 2-4 lane, else the first move', () => {
  const ms = moves(SNAP, '');
  const at = (s: PanelState): string => ids([ms[currentMove(ms, rowOf(s))] as Move])[0] as string;
  assert.equal(at(INITIAL), '1:need-prompt:Plugins updated', 'no cursor: the first move');
  assert.equal(at(onLane('term-graphics-plan')), '1:need-prompt:Plugins updated', 'a lane that is no move');
  const t8 = {...INITIAL, cursorId: titleRowId(key('checkout-retry'), {kind: 'question', id: 8})};
  assert.equal(currentMove(ms, rowOf(t8)), 3, 'the title row of question 8');
  assert.equal(currentMove(ms, rowOf(onLane('checkout-retry'))), 2, 'the head row of a NEEDS YOU lane: its first request');
  const folded = {...onLane('checkout-retry'), flipped: new Set([key('checkout-retry')])};
  assert.equal(currentMove(ms, rowOf(folded)), 2, 'also folded');
  assert.equal(at(onLane('cache-bundle')), '2:failed:cache-bundle');
  assert.equal(at(onLane('upload-limits')), '4:merged:upload-limits');
});

test('unfolded: deletes the key of a folded NEEDS YOU lane; never folds an open one', () => {
  const l = LANES.find((x) => x.lane === 'checkout-retry') as Lane;
  assert.deepEqual([...unfolded(new Set([laneKey(l), 'other']), l)], ['other']);
  const open = new Set(['other']);
  assert.equal(unfolded(open, l), open, 'an open lane: the same set');
});

test('keyActsOnMove: a on the head row only with one request; s only on the title row; f on any row of the lane', () => {
  const ms = moves(SNAP, '');
  const approval = ms[1] as Move;
  const q7 = ms[2] as Move;
  const head = (name: string): Row => rowOf(onLane(name)) as Row;
  const title = (name: string, id: number): Row => rowOf({...INITIAL, cursorId: titleRowId(key(name), {kind: 'question', id})}) as Row;
  assert.equal(keyActsOnMove('a', head('next-move-card'), approval), true, 'one request: a answers it');
  assert.equal(keyActsOnMove('a', head('checkout-retry'), q7), false, 'two requests: a opens a picker');
  assert.equal(keyActsOnMove('a', title('checkout-retry', 7), q7), true);
  assert.equal(keyActsOnMove('s', head('next-move-card'), approval), false);
  assert.equal(keyActsOnMove('s', title('next-move-card', 4), approval), true);
  assert.equal(keyActsOnMove('f', head('checkout-retry'), q7), true);
  assert.equal(keyActsOnMove('f', head('cache-bundle'), q7), false, 'another lane');
  assert.equal(keyActsOnMove('a', head('term-graphics-plan'), approval), false);
});

test('buttons by kind: the table of the plan', () => {
  const ms = moves(SNAP, '');
  const texts = (m: Move, row?: Row): string[] => moveButtons(m, {row, pending: new Map(), outcomes: new Map(), real: new Map()}).map((b) => b.text);
  assert.deepEqual(texts(ms[0] as Move), ['[send]', '[dismiss]']);
  assert.deepEqual(texts(ms[1] as Move), ['[Approve]', '[Request changes]', '[answer]', '[start]', '[dismiss]'], 'no [open HTML] without a listed report file');
  assert.deepEqual(texts(ms[2] as Move), ['[answer]', '[start]', '[focus]', '[dismiss]']);
  assert.deepEqual(texts(ms[4] as Move), ['[fix]', '[focus]', '[open PR #901]', '[show]', '[dismiss]']);
  assert.deepEqual(texts(ms[5] as Move), ['[fix]', '[open PR #902]', '[show]', '[dismiss]']);
  assert.deepEqual(texts(ms[6] as Move), ['[move to DONE]', '[open PR #903]', '[show]', '[dismiss]'], 'a merged lane: [move to DONE], no key');
  assert.deepEqual(texts(ms[2] as Move, rowOf(onLane('checkout-retry'))), ['[answer]', '[start]', '[f focus]', '[dismiss]'], 'key letters only where the key does the same');
  const live = moves({...SNAP, needs: [], lanes: [mk('ask', 'needs', {asks: [{node: 'impl', agent: 'claude-a-impl', text: 'Which port?'}] as never})]}, '');
  assert.deepEqual(texts(live[0] as Move), ['[answer]', '[focus]', '[start]', '[dismiss]'], 'a live ask too');
  const plain = moves({...SNAP, needs: [{...NEED, prompts: []}], lanes: []}, '');
  assert.deepEqual(texts(plain[0] as Move), ['[start]', '[dismiss]']);
  const group = moves({...SNAP, needs: [{...NEED, group: true}], lanes: []}, '');
  assert.deepEqual([group[0]?.kind, ...texts(group[0] as Move)], ['need-group', '[start]', '[dismiss]']);
});

const NO_MARKS = {row: undefined, pending: new Map(), outcomes: new Map(), real: new Map()};
/** A landable lane with these PRs that waits for your approval, its snapshot and its move. */
function prLane(prs: PullRequest[]) {
  const lane = mk('multi', 'landable', {prs, next_step: {station: 'merge', kind: 'post', waits_for: 'you: auto-merge is off'}});
  const snap: ViewSnapshot = {...SNAP, needs: [], lanes: [lane]};
  const m = moves(snap, '')[0] as Move;
  return {lane, snap, m, buttons: moveButtons(m, NO_MARKS)};
}
const line3Of = (x: ReturnType<typeof prLane>, width = COLS) => cardLines({moves: [x.m], index: 0, buttons: x.buttons, now: x.snap.now, filter: '', working: []}, width, 4)[2] ?? [];
const lineText = (l: readonly {readonly text: string}[]): string => l.map((s) => s.text).join('');

test('PR buttons: one PR [open PR #n]; three: the first full, the rest only the number; five: [+2 more] opens the lane view', () => {
  assert.deepEqual(prLane([pr(943)]).buttons.map((b) => b.text), ['[approve merge]', '[open PR #943]', '[show]', '[dismiss]']);
  const three = prLane([pr(943), pr(944), pr(945)]);
  assert.deepEqual(three.buttons.map((b) => b.text), ['[approve merge]', '[open PR #943]', '[#944]', '[#945]', '[show]', '[dismiss]']);
  const five = prLane([pr(943), pr(944), pr(945), pr(946), pr(947)]);
  assert.deepEqual(five.buttons.map((b) => b.text), ['[approve merge]', '[open PR #943]', '[#944]', '[#945]', '[+2 more]', '[show]', '[dismiss]']);
  const more = five.buttons.find((b) => b.more !== undefined) as CardButton;
  const s: PanelState = {...INITIAL, cursorId: `L${laneKey(five.lane)}`};
  const [shown] = update(s, {type: 'card', move: five.m.ref, act: more.act}, ctxFor(s, five.snap));
  assert.equal(shown.mode, 'detail', '[+2 more] opens the lane view');
  const merged = prLane([pr(943, {state: 'MERGED'}), pr(944)]);
  assert.deepEqual(merged.buttons.map((b) => b.text), ['[approve merge]', '[open PR #944]', '[#943]', '[show]', '[dismiss]'], 'the first is the PR the key opened before: the first open one');
});

test('PR buttons: each number in the colour of its PR state; the brackets and "open PR" keep the button colour', () => {
  const x = prLane([pr(943, {merge_status: 'ready'}), pr(944, {isDraft: true}), pr(945, {state: 'MERGED'})]);
  const line = line3Of(x);
  assert.deepEqual(line.filter((s) => s.text.startsWith('#')).map((s) => `${s.text}:${s.color ?? s.tone}`), ['#943:green', '#944:grey', '#945:purple']);
  assert.deepEqual(line3Of(prLane([pr(946)])).filter((s) => s.text.startsWith('#')).map((s) => s.color ?? s.tone), ['on'], 'not known: the colour of the button');
  const rest = line.filter((s) => s.intent && s.tone !== 'start' && !s.text.startsWith('#'));
  assert.deepEqual(rest.map((s) => s.text), ['[open PR ', ']', '[', ']', '[', ']', '[show]', '[dismiss]']);
  assert.ok(rest.every((s) => s.tone === 'on'), 'the words and brackets of the PR buttons keep the button colour');
  assert.deepEqual(line3Of(prLane([pr(950, {state: 'CLOSED'})])).filter((s) => s.text.startsWith('#')).map((s) => s.color), ['red']);
});

test('PR buttons: a click on the second button opens the second PR; the key still opens the first; a foreign URL opens nothing', () => {
  const x = prLane([pr(943), pr(944), pr(945)]);
  const line = line3Of(x);
  let col = 0;
  let target: Intent | null = null;
  for (const seg of line) { if (seg.text === '#944') { target = cardTargetAt([line], 0, col); break; } col += seg.text.length; }
  const s: PanelState = {...INITIAL, cursorId: `L${laneKey(x.lane)}`};
  const [, opened] = update(s, target as Intent, ctxFor(s, x.snap));
  assert.equal(opened?.type === 'openUrl' ? opened.url : '', 'https://github.com/example/app/pull/944');
  const [, keyed] = update(s, {type: 'openPr'}, ctxFor(s, x.snap));
  assert.equal(keyed?.type === 'openUrl' ? keyed.url : '', 'https://github.com/example/app/pull/943');
  assert.equal(x.buttons.filter((b) => b.text.startsWith('[o ')).length <= 1, true, 'the key letter on one button at most');
  const [refused] = update(s, {type: 'card', move: x.m.ref, act: 'openPr', url: 'https://example.com/other'}, ctxFor(s, x.snap));
  assert.equal(refused.message, 'no pull request here');
});

test('PR buttons on a narrow card: [show] drops, then the PRs after the first go into [+N more]', () => {
  const x = prLane([pr(943), pr(944), pr(945), pr(946), pr(947)]);
  assert.deepEqual(fitButtons(x.buttons, 200).map((y) => y.text), ['[approve merge]', '[open PR #943]', '[#944]', '[#945]', '[+2 more]', '[show]', '[dismiss]']);
  assert.deepEqual(fitButtons(x.buttons, 56).map((y) => y.text), ['[approve merge]', '[open PR #943]', '[#944]', '[#945]', '[+2 more]']);
  assert.deepEqual(fitButtons(x.buttons, 49).map((y) => y.text), ['[approve merge]', '[open PR #943]', '[#944]', '[+3 more]']);
  assert.deepEqual(fitButtons(x.buttons, 42).map((y) => y.text), ['[approve merge]', '[open PR #943]', '[+4 more]']);
  const three = prLane([pr(943), pr(944), pr(945)]);
  assert.deepEqual(fitButtons(three.buttons, 42).map((y) => y.text), ['[approve merge]', '[open PR #943]', '[+2 more]']);
  assert.deepEqual(fitButtons(x.buttons, 20).map((y) => y.text), ['[approve merge]'], 'the resolving button drops last');
  for (const w of [30, 40, 60]) assert.ok(lineText(line3Of(x, w)).length <= w, `fits ${w} columns`);
});

test('card buttons act on the card\'s move, never on the cursor row', () => {
  const s = onLane('term-graphics-plan');
  const card = (m: Move, a: string, extra: object = {}): Intent => ({type: 'card', move: m.ref, act: a, ...extra}) as Intent;
  const ms = moves(SNAP, '');
  const q7 = ms[2] as Move;
  const [answered] = act(s, card(q7, 'answer'));
  assert.deepEqual(answered.popup?.kind === 'answer' ? [answered.popup.key, answered.popup.ref] : null, [key('checkout-retry'), {kind: 'question', id: 7}]);
  const [, started] = act(s, card(q7, 'start'));
  assert.equal(started?.type === 'startItem' && started.item.kind === 'lane-question' ? `${started.item.lane.lane}:${started.item.id}` : '', 'checkout-retry:7');
  const [, focused] = act(s, card(q7, 'focus'));
  assert.equal(focused?.type === 'focusAgent' ? focused.lane.lane : '', 'checkout-retry');
  const [, sent] = act(s, card(ms[0] as Move, 'start'));
  assert.deepEqual(sent?.type === 'typePrompt' ? [sent.session, sent.entry, sent.text] : null, ['graph', 1, '/reload-plugins']);
  const [, opened] = act(s, card(ms[5] as Move, 'openPr'));
  assert.equal(opened?.type === 'openUrl' ? opened.url : '', 'https://github.com/example/app/pull/902');
  const [, chosen] = act(s, card(ms[1] as Move, 'choose', {label: 'Approve'}));
  assert.deepEqual(chosen?.type === 'sendAnswer' ? [chosen.lane.lane, chosen.text] : null, ['next-move-card', 'Approve']);
  const [gone, none] = act(s, {type: 'card', move: {kind: 'lane', key: 'nope#x'}, act: 'focus'});
  assert.deepEqual([gone.message, none], ['that item is gone', null]);
});

test('[›] steps 1 → 2 → 3 → 4, each from the card\'s current move (review round 3)', () => {
  let s = onLane('term-graphics-plan');
  const step = (st: PanelState): PanelState => act(st, {type: 'card', move: current(st).ref, act: 'step', delta: 1})[0];
  const order: number[] = [];
  for (let i = 0; i < 3; i++) {
    s = step(s);
    order.push(currentMove(moves(SNAP, ''), rowOf(s)) + 1);
  }
  assert.deepEqual(order, [2, 3, 4]);
  assert.equal(s.cursorId, titleRowId(key('checkout-retry'), {kind: 'question', id: 8}), 'on the title row of move 4');
  const back = act(s, {type: 'card', move: current(s).ref, act: 'step', delta: -1})[0];
  assert.equal(currentMove(moves(SNAP, ''), rowOf(back)) + 1, 3, '[‹] goes back one');
});

test('[›] to a folded NEEDS YOU lane unfolds it, lands on its title row, and the next [›] goes on', () => {
  // the lane folded with Space, and the whole group folded with -
  for (const folded of [new Set([key('checkout-retry')]), new Set([key('checkout-retry'), key('next-move-card')])]) {
    const s0: PanelState = {...INITIAL, flipped: folded, cursorId: titleRowId(key('next-move-card'), {kind: 'question', id: 4})};
    const s1 = act(s0.flipped.has(key('next-move-card')) ? {...s0, cursorId: `L${key('next-move-card')}`} : s0, {type: 'card', move: (moves(SNAP, '')[1] as Move).ref, act: 'step', delta: 1})[0];
    assert.equal(s1.flipped.has(key('checkout-retry')), false, 'its key left flipped');
    assert.equal(s1.cursorId, titleRowId(key('checkout-retry'), {kind: 'question', id: 7}));
    assert.equal(ctxFor(s1).rows.findIndex((r) => r.id === s1.cursorId) >= 0, true, 'the title row is drawn');
    const s2 = act(s1, {type: 'card', move: current(s1).ref, act: 'step', delta: 1})[0];
    assert.equal(s2.cursorId, titleRowId(key('checkout-retry'), {kind: 'question', id: 8}), 'never back to move 1');
  }
});

test('[show] puts the cursor on the move\'s row and opens its lane on the graph tab', () => {
  const [s] = act(onLane('term-graphics-plan'), {type: 'card', move: (moves(SNAP, '')[4] as Move).ref, act: 'show'});
  assert.deepEqual([s.cursorId, s.mode, s.tab], [`L${key('cache-bundle')}`, 'detail', 'graph']);
});

test('[dismiss] on the card: the first press arms it, the second sends; another key disarms', () => {
  const m = (moves(SNAP, '')[2] as Move).ref;
  const [armed, e1] = act(INITIAL, {type: 'card', move: m, act: 'dismiss'});
  assert.equal(e1, null);
  assert.ok(armed.cardArmed, 'armed');
  const [, e2] = act(armed, {type: 'card', move: m, act: 'dismiss'});
  assert.equal(e2?.type === 'dismiss' && e2.target.kind === 'question' ? e2.target.id : null, 7);
  const [off] = act(armed, {type: 'move', delta: 1});
  assert.equal(off.cardArmed, null);
  const [esc] = act(armed, {type: 'back'});
  assert.equal(esc.cardArmed, null);
  const [timer] = act(armed, {type: 'disarm', seq: armed.cardArmed?.seq ?? -1});
  assert.equal(timer.cardArmed, null, 'the 5 s timer');
  // a click on a list row disarms it, as a key does
  const ctx = ctxFor(armed);
  const row = ctx.rows.findIndex((r) => r.id === `L${key('cache-bundle')}`);
  assert.ok(row >= 0);
  const [clicked] = update(armed, {type: 'click', line: ctx.layout.listTop + row, col: 5}, ctx);
  assert.equal(clicked.cardArmed, null, 'a list click');
  const [hover] = update(armed, {type: 'hover', line: ctx.layout.listTop + row, col: 5}, ctx);
  assert.ok(hover.cardArmed, 'the mouse moving keeps it');
  // [confirm?] shows only on the armed move: the card on another move shows [dismiss]
  const other: PanelState = {...onLane('term-graphics-plan'), cardArmed: armed.cardArmed};
  const line3 = (ctxFor(other).card.lines[2] ?? []).map((x) => x.text).join("");
  assert.match(line3, /\[dismiss\]/, 'another move: [dismiss]');
  assert.doesNotMatch(line3, /\[confirm\?\]/, 'another move');
  const same: PanelState = {...INITIAL, cursorId: titleRowId(key('checkout-retry'), {kind: 'question', id: 7}), cardArmed: armed.cardArmed};
  assert.match((ctxFor(same).card.lines[2] ?? []).map((x) => x.text).join(""), /\[confirm\?\]/, 'the armed move');
});

test('a live ask card: [dismiss], then [confirm?], then that ask is gone; a new gen shows again', () => {
  const ask = (gen: string): ViewSnapshot => ({...SNAP, needs: [], lanes: [mk('ask', 'needs', {base_section: 'working', question: '', asks: [{node: 'impl', agent: 'claude-a-impl', text: 'Which port?', gen}],
    nodes: [{node: 'impl', status: 'running', live: 'blocked', agent: 'claude-a-impl'}]} as never)]});
  const snap = ask('a1');
  const m = moves(snap, '')[0] as Move;
  const texts = (armed?: 'dismiss'): string[] => moveButtons(m, {...NO_MARKS, armed}).map((b) => b.text);
  assert.deepEqual(texts(), ['[answer]', '[focus]', '[start]', '[dismiss]']);
  assert.deepEqual(texts('dismiss'), ['[answer]', '[focus]', '[start]', '[confirm?]']);
  // the longer [confirm?] stays on a card that just held [dismiss]: another button drops
  assert.deepEqual(fitButtons(moveButtons(m, {...NO_MARKS, armed: 'dismiss'}), texts().join(' ').length).map((b) => b.text), ['[answer]', '[focus]', '[confirm?]']);
  const ctx = contextFor(INITIAL, {snap, lanes: new Map(snap.lanes.map((l) => [laneKey(l), l])), columns: COLS, paneRows: ROWS, listWidth: splitWidth(COLS).list, rowsFor: createRowsCache()});
  const press = {type: 'card', move: m.ref, act: 'dismiss'} as const;
  const [armed, none] = update(INITIAL, press, ctx);
  assert.equal(none, null, 'the first press sends nothing');
  assert.equal(armed.cardArmed?.act, 'dismiss');
  const [after, e] = update(armed, press, ctx);
  assert.deepEqual(e?.type === 'dismiss' ? e.target : null, {kind: 'live', key: laneKey(snap.lanes[0] as Lane), node: 'impl', agent: 'claude-a-impl', gen: 'a1'});
  const now = Date.parse(SNAP.now);
  const done = settle(after, e as NonNullable<typeof e>, {ok: true, message: ''}, now);
  const shown = applyAddressed(snap, done.addressed, now);
  assert.deepEqual([moves(shown, '').length, shown.lanes[0]?.section], [0, 'working'], 'the card, the list and the count, also while its agent waits on its screen');
  assert.equal(moves(applyAddressed(ask('a2'), done.addressed, now), '')[0]?.kind, 'live', 'the next ask of the same agent');
});

test('heights: the full card at 22 rows or more, one line from 10, none under 10; m hides it', () => {
  assert.equal(cardRows(INITIAL, 40, true), 4);
  assert.equal(cardRows(INITIAL, 22, true), 4);
  assert.equal(cardRows(INITIAL, 21, true), 1);
  assert.equal(cardRows(INITIAL, 10, true), 1);
  assert.equal(cardRows(INITIAL, 9, true), 0);
  assert.equal(cardRows({...INITIAL, strip: false}, 40, true), 0);
  assert.equal(cardRows({...INITIAL, screen: 'standup'}, 40, true), 0);
  assert.equal(cardRows(INITIAL, 40, false), 1, 'nothing waits: one line');
  const ctx = ctxFor(INITIAL);
  assert.equal(ctx.layout.listTop, 1 + 1 + 5, 'the list starts under the tabs, the strip and the card (with its also: line: 4 items need you; the id stands beside the Reason)');
});

const text = (lines: ReturnType<typeof cardLines>): string[] => lines.map((l) => l.map((s) => s.text).join(''));

test('drawing: NEXT, the lane, the kind, the counter and [‹][›]; then the question, the buttons and a rule', () => {
  const ctx = ctxFor(onLane('term-graphics-plan'));
  const lines = text(ctx.card.lines);
  assert.equal(lines.length, 5, 'four items need you: the also: line; the id stands beside the Reason');
  assert.match(lines[0] as string, /^▌ NEEDS YOU +● Plugins updated · orchestrator/, 'a NEEDS YOU move: its word is NEEDS YOU');
  assert.match(lines[0] as string, /1 of 7 \[‹\]\[›\]$/);
  assert.match(lines[1] as string, /^▌ Reason: Reload the plugins.* +#1$/, 'the Reason, and the need\'s number under the pager');
  assert.match(lines[2] as string, /^▌ \[send\] \[dismiss\]/);
  assert.match(lines[3] as string, /^▌ also: next-move-card · plan approval|^▌ also: next-move-card/, 'also: the next NEEDS YOU item');
  assert.match(lines[4] as string, /^╌+$/, 'a thin dashed rule, never the list and detail divider');
  for (const l of lines) assert.ok(l.length <= COLS - 2, `fits: ${l}`);
});

test('short line: a plan approval shows [answer], never an option and never [dismiss]', () => {
  const s = {...INITIAL, cursorId: titleRowId(key('next-move-card'), {kind: 'question', id: 4})};
  const lines = text(ctxFor(s, SNAP, 15).card.lines);
  assert.equal(lines.length, 1);
  assert.match(lines[0] as string, /^▶ needs you: next-move-card/, 'a NEEDS YOU move: "needs you:"');
  assert.match(lines[0] as string, /\[a answer\] \[›\]$/);
  assert.doesNotMatch(lines[0] as string, /Approve|\[dismiss\]/);
});

test('narrow: option buttons never drop; keyless buttons drop first', () => {
  const s = {...INITIAL, cursorId: titleRowId(key('next-move-card'), {kind: 'question', id: 4})};
  const narrow = contextFor(s, {snap: SNAP, lanes: new Map(SNAP.lanes.map((l) => [laneKey(l), l])), columns: 44, paneRows: ROWS, listWidth: splitWidth(44).list, rowsFor: createRowsCache()});
  const buttons = text(narrow.card.lines)[2] as string;
  assert.match(buttons, /\[Approve\] \[Request changes\]/);
  assert.doesNotMatch(buttons, /\[dismiss\]/);
  // no label turns into a bare key letter: at 44 and 30 columns never, [dismiss] either
  for (const cols of [44, 30]) {
    for (const cursor of [titleRowId(key('checkout-retry'), {kind: 'question', id: 7}), `L${key('cache-bundle')}`]) {
      const st = {...INITIAL, cursorId: cursor};
      const c = contextFor(st, {snap: SNAP, lanes: new Map(SNAP.lanes.map((l) => [laneKey(l), l])), columns: cols, paneRows: ROWS, listWidth: splitWidth(cols).list, rowsFor: createRowsCache()});
      const segs = c.card.lines.slice(1).flat().filter((x) => x.intent).map((x) => x.text);
      assert.ok(!segs.some((t) => /^\[[a-zA-Z]\]$/.test(t)), `${cols} columns: ${segs.join(' ')}`);
    }
  }
});

test('narrow: a button that does not fit drops whole; [a answer] stays whole', () => {
  const q7 = moves(SNAP, '')[2] as Move;
  const row = rowOf({...INITIAL, cursorId: titleRowId(key('checkout-retry'), {kind: 'question', id: 7})});
  const b = moveButtons(q7, {...NO_MARKS, row});
  assert.deepEqual(b.map((x) => x.text), ['[a answer]', '[s start]', '[f focus]', '[dismiss]']);
  assert.deepEqual(fitButtons(b, 200).map((x) => x.text), ['[a answer]', '[s start]', '[f focus]', '[dismiss]']);
  assert.deepEqual(fitButtons(b, '[a answer] [s start]'.length).map((x) => x.text), ['[a answer]', '[s start]'], '[dismiss] then [f focus] drop');
  assert.deepEqual(fitButtons(b, '[a answer] [s start]'.length - 1).map((x) => x.text), ['[a answer]'], '[s start] drops whole, never [s]');
  assert.deepEqual(fitButtons(b, 5).map((x) => x.text), [], 'nothing fits: no button, never [a]');
});

test('narrow: an armed [confirm?] never drops, also beside the 4 options of a waiting plan', () => {
  const snap: ViewSnapshot = {...SNAP, needs: [], lanes: [mk('plan', 'needs', {questions: [q(4, {purpose: 'plan-approval', approval_ok: true, options: ['approve', 'decline', 'steer', 'fix']})]}), mk('ask', 'needs', {questions: [q(5)]})]};
  const [plan, ask] = moves(snap, '') as [Move, Move];
  for (const width of [60, 42, 24, 16]) {
    for (const m of [plan, ask]) {
      const line = cardLines({moves: [m], index: 0, buttons: moveButtons(m, {...NO_MARKS, armed: 'dismiss'}), now: SNAP.now, filter: '', working: []}, width, 4)[2] ?? [];
      const shown = line.map((x) => x.text).join('').slice(0, width);
      assert.ok(shown.includes('[confirm?]'), `${m.name} at ${width}: ${shown}`);
    }
  }
  assert.deepEqual(fitButtons(moveButtons(plan, {...NO_MARKS, armed: 'dismiss'}), 40).map((x) => x.text), ['[confirm?]', '[approve]', '[decline]', '[steer]', '[fix]'], 'no option drops');
});

/** The segment of a card line whose text is `t` (or starts with it). */
const segOf = (line: readonly CardSeg[] | undefined, t: string): CardSeg => (line ?? []).find((x) => x.text === t || x.text.startsWith(t)) ?? {text: `(no ${t})`, tone: 'dim'};

test('colours: the bar and the words take the colours of the move\'s section; a button has the one button style', () => {
  // tier 1: the NEEDS YOU colours of the list (red bar, red bold word, amber text, filled green [send], red [dismiss])
  const need = ctxFor(onLane('term-graphics-plan')).card.lines;
  assert.deepEqual([segOf(need[0], '▌').tone, segOf(need[0], '▌').color], ['move', 'red']);
  assert.deepEqual([segOf(need[0], 'NEEDS YOU').tone, segOf(need[0], 'NEEDS YOU').color, segOf(need[0], 'NEEDS YOU').bold], ['move', 'red', true]);
  assert.deepEqual([segOf(need[1], 'Reload').tone, segOf(need[1], 'Reload').color], ['text', 'amber']);
  assert.equal(segOf(need[2], '[send]').tone, 'start', 'the filled green [send]');
  assert.equal(segOf(need[2], '[dismiss]').tone, 'on');
  assert.equal(segOf(need[0], '[‹]').tone, 'on', 'the step buttons');
  // a plan approval: its options bold; [s start] filled green; [a answer] works too
  const appr = ctxFor({...INITIAL, cursorId: titleRowId(key('next-move-card'), {kind: 'question', id: 4})}).card.lines;
  assert.deepEqual([segOf(appr[2], '[Approve]').tone, segOf(appr[2], '[Approve]').bold], ['on', true]);
  assert.equal(segOf(appr[2], '[s start]').tone, 'start');
  assert.equal(segOf(appr[2], '[a answer]').tone, 'on');
  // tier 2 failed: red; line 2 in the plain text colour; [fix] filled green; [focus] grey, as no agent of the lane runs; the others work
  const failed = ctxFor(onLane('cache-bundle')).card.lines;
  assert.deepEqual([segOf(failed[0], '▌').color, segOf(failed[0], 'NEXT').color], ['red', 'red']);
  assert.deepEqual([segOf(failed[1], "The tests").tone, segOf(failed[1], "The tests").color], ['text', 'fg']);
  assert.equal(segOf(failed[2], '[s fix]').tone, 'start');
  assert.equal(segOf(failed[2], '[f focus]').tone, 'off');
  assert.equal(segOf(failed[2], '[dismiss]').tone, 'on');
  assert.equal(segOf(failed[2], '[show]').tone, 'on');
  // tier 3 landable: green; tier 4 merged: purple; done: green
  assert.equal(segOf(ctxFor(onLane('i18n-dates')).card.lines[0], '▌').color, 'green');
  assert.equal(segOf(ctxFor(onLane('upload-limits')).card.lines[0], '▌').color, 'purple');
  const doneSnap: ViewSnapshot = {...SNAP, needs: [], lanes: [mk('finished', 'done', {prs: [pr(904, {state: 'MERGED'})]})]};
  assert.equal(segOf(ctxFor(INITIAL, doneSnap).card.lines[0], '▌').color, 'green');
  // no segment of these cards is blue (a PR number keeps the colour of its PR state)
  for (const lines of [need, appr, failed]) for (const l of lines) for (const x of l) if (!x.text.startsWith('#')) assert.notEqual(x.color, 'blue', x.text);
});

test('colours: an armed button is a filled red [confirm?]; the one-line lead in the move colour', () => {
  const m = (moves(SNAP, '')[2] as Move).ref;
  const [armed] = act(INITIAL, {type: 'card', move: m, act: 'dismiss'});
  const st: PanelState = {...armed, cursorId: titleRowId(key('checkout-retry'), {kind: 'question', id: 7})};
  assert.equal(segOf(ctxFor(st).card.lines[2], '[confirm?]').tone, 'confirm');
  const one = ctxFor(onLane('cache-bundle'), SNAP, 15).card.lines[0];
  assert.deepEqual([segOf(one, '▶ next:').tone, segOf(one, '▶ next:').color], ['move', 'red']);
  const oneNeed = ctxFor(onLane('term-graphics-plan'), SNAP, 15).card.lines[0];
  assert.deepEqual([segOf(oneNeed, '▶ needs you:').tone, segOf(oneNeed, '▶ needs you:').color], ['move', 'red']);
  assert.equal(segOf(ctxFor(onLane('i18n-dates'), SNAP, 15).card.lines[0], '▶ next:').color, 'green');
});


test('nothing waits: one line, with how many lanes work; under a filter it names the filter', () => {
  const quiet: ViewSnapshot = {...SNAP, needs: [], lanes: [mk('a', 'working'), mk('b', 'working')]};
  assert.deepEqual(text(ctxFor(INITIAL, quiet).card.lines), ['✓ nothing needs you · 2 lanes go on: a, b']);
  assert.deepEqual(text(ctxFor({...INITIAL, filter: 'zzz'}, SNAP).card.lines), ['✓ nothing needs you in filter "zzz"']);
});

test('clicks: a card button acts; a click under the card still hits its list row', () => {
  const s = onLane('term-graphics-plan');
  const ctx = ctxFor(s);
  const btn = ctx.card.lines[0]?.find((x) => x.text === '[›]');
  assert.ok(btn);
  const col = (ctx.card.lines[0] ?? []).slice(0, (ctx.card.lines[0] ?? []).indexOf(btn)).reduce((n, x) => n + x.text.length, 0);
  const [stepped] = update(s, {type: 'click', line: ctx.card.top, col}, ctx);
  assert.equal(stepped.cursorId, titleRowId(key('next-move-card'), {kind: 'question', id: 4}));
  const first = ctx.rows.findIndex((r) => r.kind === 'header');
  const [clicked] = update(INITIAL, {type: 'click', line: ctx.layout.listTop + first + 1, col: 5}, ctxFor(INITIAL));
  assert.equal(clicked.cursorId, ctx.rows[first + 1]?.id, 'the row under the card');
});

test('mounted: the card shows under the strip and [›] steps', async () => {
  const app = render(<App source={new MockSource(SNAP)} effects={{run: async () => OK}} size={{columns: COLS, rows: ROWS}} mouse={false} initial={{}} />);
  const frame = (app.lastFrame() ?? '').replace(/\x1b\[[0-9;]*m/g, '');
  const lines = frame.split('\n');
  assert.match(lines[2] ?? '', /▌ NEEDS YOU/, 'line 3: under the top tabs and the strip');
  app.unmount();
});

// ---- [move to DONE] and [move to CLOSED] ----

const DONE_LANE = mk('finished', 'done', {finished: true, prs: [pr(904, {state: 'MERGED'})]});
const MERGED_LANE = mk('shipped', 'merged', {prs: [pr(905, {state: 'MERGED'})]});
const FIN: ViewSnapshot = {...SNAP, lanes: [...LANES, MERGED_LANE, DONE_LANE]};
const finMove = (name: string): Move => moves(FIN, '').find((m) => m.lane?.lane === name) as Move;
const finState = (name: string): PanelState => ({...INITIAL, cursorId: `L${laneKey(FIN.lanes.find((l) => l.lane === name) as Lane)}`});
const finCtx = (st: PanelState) => ctxFor(st, FIN);
const finAct = (st: PanelState, intent: Intent) => update(st, intent, finCtx(st));

test('[move to DONE] on a merged lane, [move to CLOSED] on a done lane; x is its key only where x closes', () => {
  assert.deepEqual([finMove('shipped').kind, finMove('finished').kind], ['merged', 'done']);
  const texts = (m: Move, row?: Row): string[] => moveButtons(m, {row, pending: new Map(), outcomes: new Map(), real: new Map()}).map((b) => b.text);
  assert.deepEqual(texts(finMove('shipped')), ['[move to DONE]', '[open PR #905]', '[show]', '[dismiss]']);
  const headRow = (name: string): Row => finCtx(finState(name)).rows.find((r) => r.id === finState(name).cursorId) as Row;
  assert.deepEqual(texts(finMove('finished'), headRow('finished')), ['[x move to CLOSED]', '[o open PR #904]', '[show]', '[dismiss]'], 'the cursor on the done lane: x moves it to CLOSED');
  const title = finCtx(INITIAL).rows.find((r) => r.kind === 'title' && r.key === key('checkout-retry')) as Row;
  assert.deepEqual(texts(finMove('finished'), title), ['[move to CLOSED]', '[open PR #904]', '[show]', '[dismiss]'], 'on another lane\'s title row x dismisses that title');
  assert.equal(keyActsOnMove('x', headRow('finished'), finMove('finished')), true);
  assert.equal(keyActsOnMove('x', headRow('shipped'), finMove('shipped')), false, 'x never moves a merged lane');
  assert.equal(keyActsOnMove('x', title, finMove('finished')), false);
  const bold = moveButtons(finMove('finished'), NO_MARKS).filter((b) => b.bold).map((b) => b.text);
  assert.deepEqual(bold, ['[move to CLOSED]'], 'the move button is the bold one');
  // a narrow card drops [show] and the PR button before the move button
  const fit = fitButtons(moveButtons(finMove('finished'), NO_MARKS), '[move to CLOSED]'.length + 2).map((x) => x.text);
  assert.deepEqual(fit, ['[move to CLOSED]']);
});

test('[move to DONE]: the first press arms only that button, the second asks the owner; Esc cancels; a lane that moved on is gone', () => {
  const m = finMove('shipped');
  const press = (st: PanelState) => finAct(st, {type: 'card', move: m.ref, act: 'toDone'});
  const [armed, e1] = press(finState('shipped'));
  assert.equal(e1, null);
  assert.deepEqual([armed.cardArmed?.act, armed.message], ['toDone', 'a second click on [confirm?] moves shipped to DONE; Esc cancels']);
  const line3 = (finCtx(armed).card.lines[2] ?? []).map((x) => x.text).join('');
  assert.match(line3, /\[confirm\?\] \[o open PR #905\] \[show\] \[dismiss\]/, 'only the move button reads [confirm?]');
  const [, e2] = press(armed);
  assert.equal(e2?.type === 'doneLane' ? e2.lane.lane : '', 'shipped');
  const [esc] = finAct(armed, {type: 'back'});
  assert.equal(esc.cardArmed, null);
  // the same lane, now DONE: the merged move is gone
  const moved: ViewSnapshot = {...FIN, lanes: FIN.lanes.map((l) => (l.lane === 'shipped' ? {...l, section: 'done' as const} : l))};
  const [gone, none] = update(armed, {type: 'card', move: m.ref, act: 'toDone'}, ctxFor(armed, moved));
  assert.deepEqual([gone.message, none], ['that item is gone', null]);
});

test('[move to CLOSED]: arm, then closeLane; the [x] arm of another move never arms it', () => {
  const m = finMove('finished');
  const [armed] = finAct(finState('finished'), {type: 'card', move: m.ref, act: 'toClosed'});
  assert.deepEqual([armed.cardArmed?.act, armed.message], ['toClosed', 'a second click on [confirm?] moves finished to CLOSED; Esc cancels']);
  const [, e2] = finAct(armed, {type: 'card', move: m.ref, act: 'toClosed'});
  assert.equal(e2?.type === 'closeLane' ? e2.lane.lane : '', 'finished');
  // [x] armed on a NEEDS YOU move: [move to CLOSED] of the done lane shows no [confirm?], and a press arms it fresh
  const q7 = moves(FIN, '').find((x) => x.kind === 'question') as Move;
  const [xArmed] = finAct(INITIAL, {type: 'card', move: q7.ref, act: 'dismiss'});
  assert.equal(xArmed.cardArmed?.act, 'dismiss');
  const onDone = {...finState('finished'), cardArmed: xArmed.cardArmed};
  assert.doesNotMatch((finCtx(onDone).card.lines[2] ?? []).map((x) => x.text).join(''), /confirm/);
  const [fresh, e3] = finAct(onDone, {type: 'card', move: m.ref, act: 'toClosed'});
  assert.deepEqual([fresh.cardArmed?.act, e3], ['toClosed', null], 'a press after another arm arms, never sends');
  // the same move: an armed [move to CLOSED] does not make [x] send (different act)
  const gone = {...FIN, lanes: FIN.lanes.filter((l) => l.lane !== 'finished')};
  const [g] = update(armed, {type: 'card', move: m.ref, act: 'toClosed'}, ctxFor(armed, gone));
  assert.equal(g.message, 'that item is gone');
  // a done monitor lane closes the same way (closeLane runs monitor.sh close)
  const mon = mk('watch', 'done', {pattern_name: 'monitor', monitor: {targets: 'ci', last_check: null, findings_open: 0, stopped: true, until: {text: 'merged-or-closed', ends_at: null, left_s: null}}} as Partial<Lane>);
  const monSnap: ViewSnapshot = {...SNAP, needs: [], lanes: [mon]};
  const mm = moves(monSnap, '')[0] as Move;
  assert.deepEqual(moveButtons(mm, NO_MARKS).map((b) => b.text), ['[move to CLOSED]', '[show]', '[dismiss]']);
});

test('hit: a click on [confirm?] of [move to CLOSED] sends; a click elsewhere disarms', () => {
  const m = finMove('finished');
  const [armed] = finAct(finState('finished'), {type: 'card', move: m.ref, act: 'toClosed'});
  const ctx = finCtx(armed);
  const line = ctx.card.lines[2] ?? [];
  let col = 0;
  for (const seg of line) { if (seg.text === '[confirm?]') break; col += seg.text.length; }
  const [, sent] = update(armed, {type: 'click', line: ctx.card.top + 2, col}, ctx);
  assert.equal(sent?.type, 'closeLane');
  const [off] = update(armed, {type: 'click', line: ctx.layout.listTop + 1, col: 5}, ctx);
  assert.equal(off.cardArmed, null);
});

// ---- hide auto moves: the view's finish field (src/afk.sh finish_owner) ----

test('a merged or done lane the engine finishes by itself is no move; the user\'s and an older view\'s stay', () => {
  const fin = (by: 'engine' | 'user', why: string) => ({finish: {by, why}}) as Partial<Lane>;
  const snap: ViewSnapshot = {...SNAP, needs: [], lanes: [
    mk('auto-merged', 'merged', fin('engine', 'close-on-merge (default)')),
    mk('auto-done', 'done', fin('engine', 'auto-close (session)')),
    mk('mine', 'merged', fin('user', 'auto-done off')),
    mk('old-view', 'done'),
    mk('stopped', 'merged', fin('user', 'auto-done (lane), but agent entries not confirmed')),
  ]};
  assert.deepEqual(ids(moves(snap, '')), ['4:merged:mine', '4:merged:stopped', '4:done:old-view']);
  const stopped = moves(snap, '').find((m) => m.lane?.lane === 'stopped') as Move;
  assert.equal(stopped.text, 'merged · auto-done (lane), but agent entries not confirmed', 'line 2 says why it came back to the user');
  const mine = moves(snap, '').find((m) => m.lane?.lane === 'mine') as Move;
  assert.equal(mine.text, 'merged', 'a lane the settings give to the user: line 2 as before');
});

test('view.json finish reaches the lane: a merged lane with auto-done on, all nodes done, is no move', () => {
  const entry = (lane: string, section: string, finish: object) => ({view_version: 1, lane, repo: '/r/app', root: '/r/app', pattern_name: 'hotfix', section, branch: `fix/${lane}`, idea: 'x', nodes: [], finish});
  const lanes = parseView(JSON.stringify([
    entry('auto-done', 'merged', {by: 'engine', why: 'auto-done (repo)'}),
    entry('auto-close', 'done', {by: 'engine', why: 'auto-close (repo)'}),
    entry('mine', 'merged', {by: 'user', why: 'auto-done off'}),
  ])).lanes;
  assert.deepEqual(lanes.map((l) => l.finish), [{by: 'engine', why: 'auto-done (repo)'}, {by: 'engine', why: 'auto-close (repo)'}, {by: 'user', why: 'auto-done off'}]);
  assert.deepEqual(ids(moves({...SNAP, needs: [], lanes}, '')), ['4:merged:mine']);
});

test('a merged lane whose after-merge step lost its agent: the card says so, never [move to DONE]', () => {
  const assertNode = {...(base.nodes[0] as GraphNode), node: 'assert', status: 'running'} as GraphNode;
  const held = mk('held', 'merged', {finish: {by: 'engine', why: 'after-merge work'}, nodes: [assertNode],
    attention: ['PR #1 merged; the engine releases its agents, then the lane is done', 'assert: agent claude-assert is gone']});
  const snap: ViewSnapshot = {...SNAP, needs: [], lanes: [held, mk('runs', 'merged', {finish: {by: 'engine', why: 'after-merge work'}, nodes: [assertNode]})]};
  const ms = moves(snap, '');
  assert.deepEqual(ids(ms), ['4:needs-lane:held'], 'a running after-merge step with a live agent stays no move');
  const reason = reasonOf(ms[0] as Move).text;
  assert.match(reason, /The assert step has no running agent\./);
  assert.doesNotMatch(reason, /move it to DONE/);
  assert.ok(!moveButtons(ms[0] as Move, NO_MARKS).some((b) => /move to DONE/.test(b.text)), 'no [move to DONE] button');
});
