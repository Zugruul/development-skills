// NEEDS YOU entries: a short title line with [x] at its right end; a click on [x]
// dismisses the entry (an orchestrator entry is removed, a lane question withdrawn).
import assert from 'node:assert/strict';
import {test} from 'node:test';
import {render} from 'ink-testing-library';
import {laneKey, shortTitle} from '../src/model/derive.js';
import {FIXTURE} from '../src/model/fixture.js';
import {buildRows, isSelectable, type Row} from '../src/model/rows.js';
import type {Lane, ViewSnapshot} from '../src/model/types.js';
import {mouseIntents} from '../src/input/mouse.js';
import {mockEffects, scriptEffects, DISMISS_REASON} from '../src/source/effects.js';
import {sessionNeeds} from '../src/source/live-source.js';
import {MockSource} from '../src/source/view-source.js';
import {INITIAL, NO_EXTENT, update, type Context, type Effect} from '../src/state/update.js';
import {App, splitWidth} from '../src/ui/App.js';

const tick = (): Promise<void> => new Promise((r) => setTimeout(r, 5));
const strip = (s: string | undefined): string => (s ?? '').replace(/\x1b\[[0-9;]*m/g, '');

/** The fixture with titles: one orchestrator entry with a title, one without; lane questions with text. */
const TITLED: ViewSnapshot = {
  ...FIXTURE,
  needs: [
    {session: 'graph', id: 1, title: 'Reload the plugins', text: 'PR 671 and 674 merged. Run /reload-plugins so the new version runs in every pane.', prompts: ['/reload-plugins']},
    {session: 'graph', id: 2, text: 'An old entry written before titles existed, a long paragraph that goes on', prompts: []},
  ],
  lanes: FIXTURE.lanes.map((l) => (l.lane !== 'checkout-retry' ? l : {
    ...l,
    question_live: false,
    questions: [
      {id: 1, node: 'impl', kind: 'agent', asked_at: null, title: 'Retry or fail on 409?', text: l.question},
      {id: 2, node: '', kind: 'close', asked_at: null, title: 'Close lane?', text: 'Close lane checkout-retry?'},
    ],
  })),
};

const OPT = {flipped: new Set<string>(), allClosed: false, filter: '', width: 60};
const titles = (rows: readonly Row[]): Extract<Row, {kind: 'title'}>[] => rows.filter((r): r is Extract<Row, {kind: 'title'}> => r.kind === 'title');

test('shortTitle: the given title, else the first 5 words of the first line', () => {
  assert.equal(shortTitle('Reload the plugins', 'whatever'), 'Reload the plugins');
  assert.equal(shortTitle('', 'Retry the capture with the same key or fail\nmore'), 'Retry the capture with the…');
  assert.equal(shortTitle(undefined, 'Staging or production?'), 'Staging or production?');
});

test('each NEEDS YOU entry starts with a title row that can be dismissed', () => {
  const t = titles(buildRows(TITLED, OPT));
  assert.deepEqual(t.map((r) => r.title), ['Reload the plugins', 'An old entry written before…', 'Retry or fail on 409?']);
  assert.deepEqual(t.map((r) => r.dismiss), [
    {kind: 'orch', session: 'graph', id: 1},
    {kind: 'orch', session: 'graph', id: 2},
    {kind: 'question', key: laneKey(TITLED.lanes[0] as Lane), id: 1},
  ]);
  assert.ok(t.every(isSelectable), 'a title row is a cursor stop');
});

test('the detail stays below the title: the orchestrator text and the question text', () => {
  const rows = buildRows(TITLED, OPT);
  const at = rows.findIndex((r) => r.kind === 'title' && r.title === 'Reload the plugins');
  assert.match(JSON.stringify(rows[at + 1]), /PR 671 and 674 merged/);
  assert.ok(rows.some((r) => r.kind === 'question' && r.text.includes('payment gateway')));
});

test('old entries without a title still render, with a title from their text', () => {
  const t = titles(buildRows(FIXTURE, OPT));
  assert.deepEqual(t.map((r) => r.title), ['Reload the plugins so the…', 'The payment gateway returns 409…']);
});

for (const columns of [40, 70, 130]) {
  test(`at ${columns} columns the title line ends with [x] at the right edge of the list`, () => {
    const app = render(<App source={new MockSource(TITLED)} effects={mockEffects} size={{columns, rows: 40}} mouse={false} />);
    const lines = strip(app.lastFrame()).split('\n');
    const {list} = splitWidth(columns);
    for (const title of ['Reload the plugins', 'Retry or fail on 409?']) {
      const line = lines.find((l) => l.includes(title));
      assert.ok(line, `a line shows "${title}"`);
      assert.equal(line.indexOf('[x]'), 1 + list - 3, `"${line}": [x] ends at column ${1 + list}`);
    }
    app.unmount();
  });
}

test('a very narrow list cuts the title, never the [x]', () => {
  const rows = buildRows(TITLED, {...OPT, width: 16});
  const t = titles(rows)[0];
  assert.ok(t && t.text.length <= 16 - 4, `"${t?.text}" leaves room for " [x]"`);
  assert.match(t?.text ?? '', /…$/);
});

// update(): a click on the [x] cell of a title row dismisses that entry
function ctxFor(width = 60): Context {
  const rows = buildRows(TITLED, {...OPT, width});
  return {rows, lanes: new Map(TITLED.lanes.map((l) => [laneKey(l), l])), listHeight: 40, detail: NO_EXTENT, popup: NO_EXTENT, listWidth: width, listLeft: 2};
}
function clickOn(title: string, col: (width: number) => number, width = 60): Effect | null {
  const ctx = ctxFor(width);
  const line = ctx.rows.findIndex((r) => r.kind === 'title' && r.title === title);
  return update(INITIAL, {type: 'click', line, col: col(width)}, ctx)[1];
}

test('a click on [x] of an orchestrator entry asks to remove it', () => {
  const e = clickOn('Reload the plugins', (w) => 2 + w - 2);
  assert.deepEqual(e && e.type === 'dismiss' ? e.target : null, {kind: 'orch', session: 'graph', id: 1});
});

test('a click on [x] of a lane question asks to withdraw it', () => {
  const e = clickOn('Retry or fail on 409?', (w) => 2 + w - 3);
  assert.equal(e?.type, 'dismiss');
  assert.equal(e?.type === 'dismiss' && e.target.kind === 'question' ? e.target.id : 0, 1);
  assert.equal(e?.type === 'dismiss' ? e.lane?.lane : '', 'checkout-retry');
});

test('a click on the title text only selects it', () => {
  assert.equal(clickOn('Reload the plugins', () => 4), null);
});

test('x on a selected title row dismisses it too', () => {
  const ctx = ctxFor();
  const id = ctx.rows.find((r) => r.kind === 'title' && r.title === 'Reload the plugins')?.id ?? null;
  const [, e] = update({...INITIAL, cursorId: id}, {type: 'close'}, ctx);
  assert.equal(e?.type, 'dismiss');
});

test('the mouse report carries the column', () => {
  assert.deepEqual(mouseIntents('\x1b[<0;57;3M', 1), [{type: 'click', line: 2, col: 57}]);
});

// the real effects: the existing remove and withdraw paths, never a yes, never gh
test('scriptEffects removes an orchestrator entry with session.sh del', async () => {
  const calls: string[][] = [];
  const fx = scriptEffects('/plugin/scripts', async (_cmd, args) => { calls.push([...args]); return ''; });
  const msg = await fx.run({type: 'dismiss', target: {kind: 'orch', session: 'graph', id: 3}, title: 'Reload'});
  assert.deepEqual(calls, [['/plugin/scripts/session.sh', 'del', '--session', 'graph', '--list', 'needs', '--id', '3']]);
  assert.match(msg, /dismissed: Reload/);
});

test('scriptEffects withdraws a lane question with lane.sh withdraw and the recorded reason', async () => {
  const calls: string[][] = [];
  const fx = scriptEffects('/plugin/scripts', async (_cmd, args) => { calls.push([...args]); return ''; });
  const lane = TITLED.lanes[0] as Lane;
  await fx.run({type: 'dismiss', target: {kind: 'question', key: laneKey(lane), id: 1}, lane, title: 'Retry'});
  assert.deepEqual(calls, [['/plugin/scripts/lane.sh', 'withdraw', '--repo', lane.root, '--lane', lane.lane, '--id', '1', '--reason', DISMISS_REASON]]);
  assert.equal(DISMISS_REASON, 'dismissed by the user in the panel');
  assert.ok(!calls.flat().some((a) => /\bgh\b|answer/.test(a)), 'no gh call and no answer');
});

test('scriptEffects reports a failed command in the footer line', async () => {
  const fx = scriptEffects('/plugin/scripts', async () => { throw new Error('NO ITEM in needs'); });
  assert.match(await fx.run({type: 'dismiss', target: {kind: 'orch', session: 'graph', id: 9}, title: 'x'}), /could not dismiss.*NO ITEM/);
});

test('sessionNeeds keeps the title of an entry', () => {
  const needs = sessionNeeds('graph', JSON.stringify({needs: [{id: 1, title: 'Reload', text: 't'}, {id: 2, text: 'old'}]}));
  assert.deepEqual(needs.map((n) => n.title ?? null), ['Reload', null]);
});
