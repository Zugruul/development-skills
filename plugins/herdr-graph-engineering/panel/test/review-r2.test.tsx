// Review round 2 of PR 1 (panel-ux-impl-review-r2.md): after an answered question is hidden, the
// panel shows and starts the live request, never the answered text; the action bar fits its width
// with every action and mark.
import assert from 'node:assert/strict';
import {test} from 'node:test';
import {applyAddressed, type Addressed} from '../src/model/addressed.js';
import {laneKey} from '../src/model/derive.js';
import {detailLines} from '../src/model/detail-lines.js';
import {FIXTURE} from '../src/model/fixture.js';
import {lineText} from '../src/model/lines.js';
import {panelLayout} from '../src/model/layout.js';
import {buildRows} from '../src/model/rows.js';
import {actionButtons} from '../src/model/targets-cells.js';
import type {Lane, LiveAsk, Question, ViewSnapshot} from '../src/model/types.js';
import {INITIAL, NO_EXTENT, update, type Context} from '../src/state/hit.js';

const base = FIXTURE.lanes.find((l) => l.lane === 'checkout-retry') as Lane;
const NOW = Date.parse(FIXTURE.now);
const q = (id: number, text: string, node = 'impl'): Question => ({id, node, kind: 'decision', asked_at: '2026-11-30T21:31:00Z', title: text, text});
const ask = (node: string, text: string): LiveAsk => ({node, agent: `claude-${node}`, text});
const lane = (questions: Question[], asks: LiveAsk[]): Lane => ({...base, base_section: 'working', questions, asks, question_live: false,
  question: questions.map((x) => x.text).join(' | '), nodes: base.nodes.map((n) => (n.node === 'impl' ? {...n, status: 'blocked', live: ''} : n))});
const sent = (l: Lane, ...ids: number[]): Addressed => new Map(ids.map((id) => [`lane-question:${laneKey(l)}:${id}`, {at: NOW - 3000, how: 'answered'}]));

function shownSnap(l: Lane, map: Addressed): ViewSnapshot {
  return applyAddressed({...FIXTURE, needs: [], lanes: [l]}, map, NOW);
}
function texts(snap: ViewSnapshot): string[] {
  return buildRows(snap, {flipped: new Set(), allClosed: false, filter: '', width: 118}).map((r) => ('text' in r ? r.text : 'title' in r ? r.title : ''));
}
/** [start] on the n-th request title of the lane (round 3: each request starts itself, never the lane head). */
function startText(snap: ViewSnapshot, n = 0): string {
  const rows = buildRows(snap, {flipped: new Set(), allClosed: false, filter: '', width: 118});
  const ctx: Context = {rows, lanes: new Map(snap.lanes.map((l) => [laneKey(l), l])), listHeight: 40, detail: NO_EXTENT, popup: NO_EXTENT,
    layout: panelLayout(120, 40, 'list'), needs: snap.needs, now: snap.now};
  const title = rows.filter((r) => r.kind === 'title')[n];
  const [, e] = update({...INITIAL, cursorId: title?.id ?? null}, {type: 'start'}, ctx);
  assert.equal(e?.type, 'startItem');
  return e?.type === 'startItem' ? `${e.item.kind}\n${e.message}` : '';
}

for (const node of ['impl', 'tests']) {
  test(`one answered question, a live ask on ${node === 'impl' ? 'the same' : 'another'} node: the live ask shows and starts, not the answer`, () => {
    const l = lane([q(7, 'Retry?')], [ask(node, 'Which port?')]);
    const snap = shownSnap(l, sent(l, 7));
    const s = snap.lanes[0];
    assert.equal(s?.question, `${node} (claude-${node}) asks: Which port?`);
    assert.equal(s?.question_live, true);
    const rows = texts(snap);
    assert.ok(rows.some((t) => t.includes('Which port?')), rows.join('\n'));
    assert.ok(!rows.some((t) => t.includes('Retry?')), 'the answered text is gone');
    const detail = detailLines(s as Lane, 'graph', FIXTURE.now, 60).map(lineText).join('\n');
    assert.match(detail, /Which port\?/);
    assert.doesNotMatch(detail, /Retry\?/);
    const start = startText(snap);
    assert.match(start, /^live-ask\n/);
    assert.match(start, /<<<\n.*Which port\?\n>>>/s);
    assert.doesNotMatch(start, /Retry\?/);
  });
}

test('two recorded questions, one answered, and a live ask: the remaining question shows, never the answered one', () => {
  const l = lane([q(7, 'Retry?'), q(8, 'Staging or production?')], [ask('tests', 'Which port?')]);
  const s = shownSnap(l, sent(l, 7)).lanes[0];
  assert.equal(s?.question, 'Staging or production?');
  assert.equal(s?.question_live, false);
  assert.ok(!texts(shownSnap(l, sent(l, 7))).some((t) => t.includes('Retry?')));
});

test('two live asks: each shows on its own row, and each starts with only its own text', () => {
  const l = lane([q(7, 'Retry?')], [ask('impl', 'Which port?'), ask('tests', 'Which env?')]);
  const snap = shownSnap(l, sent(l, 7));
  const rows = texts(snap);
  assert.ok(rows.some((t) => t.includes('impl (claude-impl) asks: Which port?') && !t.includes('Which env?')), rows.join('\n'));
  assert.ok(rows.some((t) => t.includes('tests (claude-tests) asks: Which env?') && !t.includes('Which port?')), rows.join('\n'));
  const [first, second] = [startText(snap, 0), startText(snap, 1)];
  assert.match(first, /Which port\?/);
  assert.doesNotMatch(first, /Which env\?/);
  assert.match(second, /Which env\?/);
  assert.doesNotMatch(second, /Which port\?/);
});

test('a view from the engine with live asks and no recorded question shows each ask on its own row', () => {
  const l: Lane = {...lane([], [ask('impl', 'Which port?'), ask('tests', 'Which env?')]), question_live: true, question: 'impl (claude-impl) asks: Which port?; tests (claude-tests) asks: Which env?'};
  const rows = texts({...FIXTURE, needs: [], lanes: [l]});
  assert.equal(rows.filter((t) => t.includes(' asks: ')).length, 2, rows.join('\n'));
});

test('the action bar fits at every width from 14 columns with every mark, key and word; whole buttons drop from the right', () => {
  const l: Lane = {...base, section: 'done', questions: [q(7, 'Retry?')], prs: FIXTURE.lanes.flatMap((x) => x.prs).slice(0, 1)};
  const k = laneKey(l);
  const marks: [Map<string, string>, Map<string, {ok: boolean; message: string}>][] = [
    [new Map(), new Map()],
    [new Map([[`answer:${k}:7`, 'sendAnswer'], [`focus:${k}`, 'focusAgent']]), new Map([[`open:${l.prs[0]?.url ?? ''}`, {ok: false, message: 'x'}], [`close:${k}`, {ok: true, message: 'y'}]])],
  ];
  const all = actionButtons(l, true, new Map(), new Map()).map((b) => b.intent.type);
  assert.deepEqual(all, ['answer', 'goTo', 'openPr', 'close', 'zoom']);
  for (const [pending, outcomes] of marks) {
    for (let width = 14; width <= 70; width += 1) {
      const buttons = actionButtons(l, true, pending, outcomes, width);
      const cells = buttons.reduce((n, b) => n + b.text.length, 0) + Math.max(0, buttons.length - 1);
      assert.ok(cells <= width, `at ${width}: "${buttons.map((b) => b.text).join(' ')}" is ${cells} cells`);
      assert.deepEqual(buttons.map((b) => b.intent.type), all.slice(0, buttons.length), `whole buttons drop from the right at ${width}`);
      for (const b of buttons) assert.match(b.text, /^\[\S+ \S/, `key and word at ${width}: ${b.text}`);
      if (pending.size) assert.ok(buttons.some((b) => b.text.includes('…')), `marks show at ${width}`);
      if (width === 70 && !pending.size) assert.deepEqual(buttons.map((b) => b.intent.type), all, 'every action at 70');
    }
  }
});
