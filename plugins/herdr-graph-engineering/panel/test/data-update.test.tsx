// The data update (state/update.ts) without a map: what a front end that draws no terminal cells runs.
// The Ink panel goes through state/hit.ts, which adds the map and the click and hover hit tests.
import assert from 'node:assert/strict';
import {test} from 'node:test';
import {laneKey} from '../src/model/derive.js';
import {FIXTURE} from '../src/model/fixture.js';
import {buildRows} from '../src/model/rows.js';
import {panelLayout} from '../src/model/layout.js';
import type {Lane} from '../src/model/types.js';
import {createStore} from '../src/state/store.js';
import {update as hitUpdate, listScroll} from '../src/state/hit.js';
import {INITIAL, NO_EXTENT, update, type Context, type PanelState} from '../src/state/update.js';

/** A context with no map, as the data front end gives it. */
function ctxFor(state: PanelState, height = 20): Context {
  const rows = buildRows(FIXTURE, {flipped: state.flipped, allClosed: state.allClosed, filter: state.filter, width: 60});
  return {rows, lanes: new Map<string, Lane>(FIXTURE.lanes.map((l) => [laneKey(l), l])), listHeight: height, detail: {total: 200, rows: 10}, popup: NO_EXTENT,
    layout: panelLayout(62, height, state.mode)};
}

const LANE = FIXTURE.lanes[0] as Lane;
const onMap: PanelState = {...INITIAL, mode: 'detail', tab: 'graph', graphView: 'map', cursorId: `L${laneKey(LANE)}`, station: 0, detailScroll: 7};

test('no map: a move on the graph tab map moves the station and keeps the detail scroll', () => {
  const [next, effect] = update(onMap, {type: 'move', delta: 1}, ctxFor(onMap));
  assert.equal(next.station, 1);
  assert.equal(next.detailScroll, 7, 'no map: no station line to scroll to');
  assert.equal(effect, null);
});

test('no map: the map counts as tall, so a fold does not move the station', () => {
  const [next] = update(onMap, {type: 'fold', open: true}, ctxFor(onMap));
  assert.equal(next.station, 0);
});

test('no map: a click or a hover at a line and a column does nothing', () => {
  for (const intent of [{type: 'click', line: 3, col: 2}, {type: 'hover', line: 3, col: 2}] as const) {
    const [next, effect] = update(INITIAL, intent, ctxFor(INITIAL));
    assert.equal(next, INITIAL, `${intent.type}: the same state`);
    assert.equal(effect, null, `${intent.type}: no effect`);
  }
});

test('a store without the update option runs the data update; with state/hit.ts update a click acts', () => {
  const effects = {run: async () => ({ok: true, message: 'ok'})};
  // a click on the row of another lane than the cursor's
  const ctx = ctxFor(INITIAL);
  const row = ctx.rows.findIndex((r) => r.kind === 'lane' && r.lane.lane === 'flaky-login-test');
  const line = ctx.layout.listTop + row - listScroll(INITIAL, ctx);
  assert.ok(row >= 0 && line >= ctx.layout.listTop && line < ctx.layout.listTop + ctx.layout.listRows, 'flaky-login-test is a visible list row');
  const click = {type: 'click', line, col: 2} as const;
  const data = createStore(INITIAL, ctxFor, effects);
  data.dispatch(click);
  assert.equal(data.getState().cursorId, INITIAL.cursorId, 'the data update leaves the cursor');
  const ink = createStore(INITIAL, ctxFor, effects, undefined, {update: hitUpdate});
  ink.dispatch(click);
  assert.notEqual(ink.getState().cursorId, INITIAL.cursorId, 'the hit update moves the cursor to the clicked row');
});
