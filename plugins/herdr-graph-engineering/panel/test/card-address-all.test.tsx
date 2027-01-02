// [N address all] on the next move card: at the right of the also: line, where "then N more" was, only with
// two or more NEEDS YOU items, with the count of what it sends while it fits. A press sends the same one message per
// orchestrator as the NEEDS YOU header's [N address all], with an items: line that names every item by its
// id, title and source; a second press while it runs sends nothing.
import assert from 'node:assert/strict';
import {test} from 'node:test';
import {laneKey} from '../src/model/derive.js';
import {FIXTURE} from '../src/model/fixture.js';
import {splitWidth} from '../src/model/layout.js';
import {createRowsCache} from '../src/model/rows-cache.js';
import {ADDRESS_ALL_MARK} from '../src/model/rows.js';
import {ADDRESS_ALL_TARGET} from '../src/model/next-move-cells.js';
import type {OrchestratorNeed, ViewSnapshot} from '../src/model/types.js';
import {contextFor} from '../src/state/context.js';
import {INITIAL, update, type Effect, type PanelState} from '../src/state/hit.js';
import {createStore} from '../src/state/store.js';
import {effectTarget} from '../src/state/update.js';

const need = (id: number, title: string): OrchestratorNeed => ({session: 'graph', id, title, text: `${title} now`, prompts: [], orchestrator: 'graph-main'});
const ONE: ViewSnapshot = {...FIXTURE, needs: [need(611, 'Google Ads: your steps')], lanes: []};
const THREE: ViewSnapshot = {...ONE, needs: [need(611, 'Google Ads: your steps'), need(615, 'Reload plugins'), need(616, 'Pick a release day')]};
const ctxFor = (state: PanelState, snap: ViewSnapshot, cols = 120) => contextFor(state, {snap, lanes: new Map(snap.lanes.map((l) => [laneKey(l), l])), columns: cols, paneRows: 40,
  listWidth: splitWidth(cols).list, rowsFor: createRowsCache()});
const text = (l: readonly {readonly text: string}[]): string => l.map((s) => s.text).join('');
const alsoRow = (snap: ViewSnapshot, cols = 120) => ctxFor(INITIAL, snap, cols).card.lines.find((l) => text(l).startsWith('▌ also: ')) ?? [];
const allSeg = (snap: ViewSnapshot, cols = 120) => alsoRow(snap, cols).find((s) => s.text.startsWith('[N address all'));
type AddressAll = Extract<Effect, {type: 'addressAll'}>;

test('card: [N address all (3)] ends the also: line in the place of "then N more"; none with 1 item', () => {
  const lines = ctxFor(INITIAL, THREE).card.lines.map(text);
  const also = text(alsoRow(THREE));
  assert.match(also, /^▌ also: ● Reload plugins +\[N address all \(3\)\]$/);
  assert.ok(!lines.some((l) => /then \d+ more/.test(l)), 'no "then N more"');
  assert.ok(!lines.some((l) => l.includes('[start]') && l.includes('address all')), 'the buttons row keeps [start] and [dismiss] only');
  assert.equal(also.length, 118, 'it ends at the card\'s right edge');
  assert.ok(ctxFor(INITIAL, ONE).card.lines.length, 'the one item has its card');
  assert.ok(!ctxFor(INITIAL, ONE).card.lines.map(text).some((l) => l.includes('address all')), 'one item: [start] is the same');
});

test('card: narrow, the count goes first, then the button', () => {
  const widths = [...Array(100).keys()].map((i) => 20 + i).filter((w) => alsoRow(THREE, w).length);
  const narrow = widths.map((w) => allSeg(THREE, w)?.text ?? '');
  assert.ok(narrow.includes(ADDRESS_ALL_MARK), 'a width with the button, no count');
  assert.ok(narrow.includes('[N address all (3)]'));
  assert.ok(narrow.includes(''), 'an also: line too narrow for the button');
  for (const w of widths) assert.ok(text(alsoRow(THREE, w)).length <= w - 2, `width ${w}: the line fits`);
});

test('press: one message that names every item with its id, title and source; no item changes', () => {
  const seg = allSeg(THREE);
  assert.ok(seg?.intent);
  const ctx = ctxFor(INITIAL, THREE);
  const [state, e] = update(INITIAL, seg.intent, ctx);
  const [, key] = update(INITIAL, {type: 'addressAll'}, ctx);
  assert.deepEqual(e, key, 'the button does what key N does');
  const sends = (e as AddressAll).sends;
  assert.equal(sends.length, 1, 'one orchestrator, one message');
  assert.match(sends[0]?.message ?? '', /^Address all NEEDS YOU items v1\ncount: 3\nitems: #611 Google Ads: your steps \(orchestrator\); #615 Reload plugins \(orchestrator\); #616 Pick a release day \(orchestrator\)\n/);
  assert.equal(state.addressed, INITIAL.addressed, 'nothing is marked addressed or dismissed');
  assert.equal(effectTarget(e as Effect), ADDRESS_ALL_TARGET, 'the card and the header share one pending key');
});

test('double press: the second press while the first runs sends nothing; the button shows it runs', async () => {
  const intent = allSeg(THREE)?.intent;
  assert.ok(intent);
  const sent: Effect[] = [];
  let release = (): void => {};
  const store = createStore(INITIAL, (st) => ctxFor(st, THREE), {run: async (e) => { sent.push(e); await new Promise<void>((r) => { release = r; }); return {ok: true, message: 'ok'}; }});
  store.dispatch(intent);
  assert.equal(allSeg(THREE) && ctxFor(store.getState(), THREE).card.lines.flat().find((s) => s.text.startsWith('[N address all'))?.text, '[N address all (3) …]');
  store.dispatch(intent);
  assert.equal(store.getState().message, 'already running');
  release();
  await store.settled();
  assert.equal(sent.length, 1);
});
