// What one input costs, as counts: the contexts built, the standup screens laid out, the graph tab's
// lines made. A key on another screen never lays out the standup screen, and the store, the render and
// the hit test share one context and one set of detail lines.
import assert from 'node:assert/strict';
import {test} from 'node:test';
import {render} from 'ink-testing-library';
import {graphLines} from '../src/model/detail-lines.js';
import {createRowsCache} from '../src/model/rows-cache.js';
import {parseStandupSummary} from '../src/model/standup-summary.js';
import {standupScreen} from '../src/model/standup-summary-cells.js';
import type {StandupSummary, ViewSnapshot} from '../src/model/types.js';
import {MockSource} from '../src/source/view-source.js';
import {contextBuilds, contextFor, createContextCache, type Inputs} from '../src/state/context.js';
import {INITIAL, update, type PanelState} from '../src/state/hit.js';
import {laneKey} from '../src/model/derive.js';
import {App} from '../src/ui/App.js';
import {lanesOf, LANES, ROOT, SNAP as GARDEN} from './epics-fixture.js';
import {OK} from './ok.js';

const wait = (ms: number): Promise<void> => new Promise((r) => setTimeout(r, ms));
const SUMMARY = parseStandupSummary(JSON.stringify({
  view_version: 1, since: '2026-03-18', today: '2026-03-20',
  still_going: [{key: 'a', name: 'Paint the fence', name_from: 'title', status: 'in_progress', started: '2026-03-20', age_days: 0, now: 'first coat', pr: null, lanes: [{lane: 'paint-fence', where: 'open'}]}],
  days: [{day: '2026-03-19', done: [{key: 'b', name: 'Dig the pond', name_from: 'title', pr: null, lanes: [{lane: 'dig-pond', where: 'open'}], at: '2026-03-19T10:00:00Z'}]}],
}), ROOT) as StandupSummary;
const SNAP: ViewSnapshot = {...GARDEN, standup: SUMMARY};
const inputs = (columns = 160): Inputs => ({snap: SNAP, lanes: lanesOf(SNAP.lanes), columns, paneRows: 45, listWidth: 70, rowsFor: createRowsCache()});

async function mounted(initial: Partial<PanelState>, f: (send: (s: string) => Promise<void>) => Promise<void>): Promise<void> {
  const app = render(<App source={new MockSource(SNAP)} effects={{run: async () => OK}} size={{columns: 160, rows: 45}} mouse={false} initial={initial} />);
  try {
    await wait(60);
    await f(async (s) => { app.stdin.write(s); await wait(60); });
  } finally { app.unmount(); }
}

for (const screen of ['control', 'epics'] as const) {
  test(`a key on the ${screen} screen lays out no standup screen and builds one context`, async () => {
    await mounted({screen}, async (send) => {
      const screens = standupScreen.runs();
      const built = contextBuilds();
      await send('j');
      assert.equal(standupScreen.runs() - screens, 0, 'no standup screen');
      assert.ok(contextBuilds() - built <= 1, `${contextBuilds() - built} contexts for one key`);
    });
  });
}

test('a key on the standup screen lays it out once', async () => {
  await mounted({screen: 'standup'}, async (send) => {
    const screens = standupScreen.runs();
    await send('j');
    assert.equal(standupScreen.runs() - screens, 1, 'the context and the view share the lines');
  });
});

test('the context still gives the whole standup part when it is asked for, on any screen', () => {
  const ctx = contextFor({...INITIAL, screen: 'control'}, inputs());
  assert.equal(ctx.standup?.ready, true);
  assert.deepEqual(ctx.standup?.roots, [ROOT]);
  assert.equal(ctx.standup?.items.length, 6);
  assert.equal(ctx.standup?.itemLines.length, 6);
});

test('the details of one lane: the context, the view and the hit test make the graph lines once', () => {
  const state: PanelState = {...INITIAL, screen: 'epics', inPlace: {key: laneKey(LANES[0]!), back: {tab: 'graph', detailScroll: 0, station: 0, fileCursor: 0, graphNode: null, zoom: false}}, tab: 'graph'};
  const before = graphLines.runs();
  const ctx = contextFor(state, inputs());
  const d = ctx.layout.detail;
  assert.ok(d, 'the details are on the screen');
  for (let i = 0; i < 5; i++) update(state, {type: 'hover', line: d.top + 8 + i, col: d.left + 4}, ctx);
  assert.equal(graphLines.runs() - before, 1);
});

test('the context cache: the same state and inputs give the same context; any other input builds one', () => {
  const get = createContextCache();
  const inp = inputs();
  const one = get(INITIAL, inp);
  assert.equal(get(INITIAL, {...inp}), one, 'a new object with the same inputs');
  assert.notEqual(get(INITIAL, {...inp, paneRows: 30}), one, 'another height');
  assert.notEqual(get(INITIAL, {...inp, snap: {...SNAP}}), one, 'another snapshot');
  assert.notEqual(get({...INITIAL}, inp), one, 'another state');
  assert.notEqual(get(INITIAL, {...inp, report: null}), one, 'an input more');
});
