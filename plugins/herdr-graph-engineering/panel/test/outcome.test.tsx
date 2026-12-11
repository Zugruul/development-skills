// Fix G, the outcome rule: pending (…) until the command exits; done only on exit 0;
// failed keeps the item, the error and a popup's draft. A second press while pending does nothing.
import assert from 'node:assert/strict';
import {test} from 'node:test';
import {render} from 'ink-testing-library';
import {laneKey} from '../src/model/derive.js';
import {FIXTURE} from '../src/model/fixture.js';
import {buildRows} from '../src/model/rows.js';
import {panelLayout} from '../src/model/layout.js';
import type {Lane} from '../src/model/types.js';
import type {Effects, Outcome} from '../src/source/effects.js';
import {MockSource} from '../src/source/view-source.js';
import {createStore} from '../src/state/store.js';
import {effectTarget, INITIAL as INITIAL_FOLDED, NO_EXTENT, type Context, type Effect, type PanelState} from '../src/state/hit.js';
// the NEEDS YOU list open, as these tests read its rows (test/card-needs.test.tsx: the folded default)
const INITIAL: PanelStateOpen = {...INITIAL_FOLDED, needsOpen: true};
type PanelStateOpen = typeof INITIAL_FOLDED;
import {App} from '../src/ui/App.js';

const strip = (s: string | undefined): string => (s ?? '').replace(/\x1b\[[0-9;]*m/g, '');
const sleep = (ms: number): Promise<void> => new Promise((r) => setTimeout(r, ms));

function ctxFor(state: PanelState): Context {
  const rows = buildRows(FIXTURE, {flipped: state.flipped, allClosed: state.allClosed, filter: state.filter, width: 60});
  return {rows, lanes: new Map<string, Lane>(FIXTURE.lanes.map((l) => [laneKey(l), l])), listHeight: 30, detail: NO_EXTENT, popup: NO_EXTENT,
    layout: panelLayout(62, 30, state.mode)};
}

/** Effects whose run waits for release(outcome); every started effect is in `started`. */
function gated() {
  const started: Effect[] = [];
  const waiting: ((o: Outcome) => void)[] = [];
  const effects: Effects = {run: (e) => { started.push(e); return new Promise<Outcome>((r) => waiting.push(r)); }};
  return {effects, started, release: (o: Outcome) => waiting.shift()?.(o)};
}

const DISMISS_Q = 'L/work/example-app#checkout-retry\u001ft1';

test('effectTarget names the one thing an effect acts on', () => {
  const l = FIXTURE.lanes[0] as Lane;
  assert.equal(effectTarget({type: 'dismiss', target: {kind: 'question', key: laneKey(l), id: 1}, lane: l, title: 't'}), `question:${laneKey(l)}:1`);
  assert.equal(effectTarget({type: 'dismiss', target: {kind: 'orch', session: 'graph', id: 1}, title: 't'}), 'need:graph:1');
  assert.equal(effectTarget({type: 'refresh'}), 'refresh');
});

test('dismiss: pending while it runs, a second press does nothing, then failed keeps the error', async () => {
  const g = gated();
  const store = createStore({...INITIAL, cursorId: DISMISS_Q}, ctxFor, g.effects);
  store.dispatch({type: 'close'});
  const key = `question:${laneKey(FIXTURE.lanes[0] as Lane)}:1`;
  assert.ok(store.getState().pending.has(key), 'pending while the command runs');
  store.dispatch({type: 'close'});
  assert.equal(g.started.length, 1, 'the second press started nothing');
  assert.equal(store.getState().message, 'already running');
  g.release({ok: false, message: 'could not withdraw question 1 (exit 1): no'});
  await store.settled();
  const s = store.getState();
  assert.equal(s.pending.has(key), false);
  assert.deepEqual(s.outcomes.get(key), {ok: false, message: 'could not withdraw question 1 (exit 1): no'});
  assert.equal(s.message, 'could not withdraw question 1 (exit 1): no');
});

test('a done mark lasts about 2 s; a failure stays until the next action on it', async () => {
  const g = gated();
  const store = createStore(INITIAL, ctxFor, g.effects, undefined, {markMs: 40});
  store.dispatch({type: 'refresh'});
  g.release({ok: true, message: 'refresh requested'});
  await store.settled();
  assert.deepEqual(store.getState().outcomes.get('refresh'), {ok: true, message: 'refresh requested'});
  await sleep(80);
  assert.equal(store.getState().outcomes.has('refresh'), false, 'the ✓ mark went');
  store.dispatch({type: 'refresh'});
  g.release({ok: false, message: 'could not request a refresh (exit 1): x'});
  await store.settled();
  await sleep(80);
  assert.equal(store.getState().outcomes.get('refresh')?.ok, false, 'the ✗ stays');
  store.dispatch({type: 'refresh'});
  assert.equal(store.getState().outcomes.has('refresh'), false, 'a new press clears it');
});

test('answer popup: stays open while sending, keys locked but Esc; closes only on exit 0', async () => {
  const g = gated();
  const store = createStore(INITIAL, ctxFor, g.effects);
  for (const i of [{type: 'nextKind', kind: 'needs', delta: 1}, {type: 'answer'}, {type: 'text', text: 'retry'}, {type: 'submit'}] as const) store.dispatch(i);
  assert.equal(store.getState().popup?.kind, 'answer', 'still open while sending');
  const sending = store.getState().popup;
  assert.equal(sending?.kind === 'answer' && sending.sending, true);
  store.dispatch({type: 'text', text: 'x'});
  store.dispatch({type: 'submit'});
  assert.equal(g.started.length, 1, 'locked: no second send');
  g.release({ok: false, message: 'could not reach graph (exit 1); answer in its chat'});
  await store.settled();
  const failed = store.getState().popup;
  assert.equal(failed?.kind, 'answer', 'a failed send keeps the popup');
  assert.equal(failed?.kind === 'answer' ? failed.draft : '', 'retry', 'and its draft');
  assert.match(failed?.kind === 'answer' ? failed.error ?? '' : '', /could not reach graph/);
  store.dispatch({type: 'submit'});
  g.release({ok: true, message: 'answer sent to graph for checkout-retry'});
  await store.settled();
  assert.equal(store.getState().popup, null, 'exit 0 closes it');
});

test('answer popup: Esc while sending closes it; a failure then reopens it with the draft', async () => {
  const g = gated();
  const store = createStore(INITIAL, ctxFor, g.effects);
  for (const i of [{type: 'nextKind', kind: 'needs', delta: 1}, {type: 'answer'}, {type: 'text', text: 'fail it'}, {type: 'submit'}, {type: 'back'}] as const) store.dispatch(i);
  assert.equal(store.getState().popup, null);
  g.release({ok: false, message: 'could not reach graph (exit 1); answer in its chat'});
  await store.settled();
  const p = store.getState().popup;
  assert.equal(p?.kind === 'answer' ? p.draft : null, 'fail it');
});

test('the [x] of a pending question shows "[x …]", and a failure shows its error on the row', async () => {
  const g = gated();
  const app = render(<App source={new MockSource(FIXTURE)} effects={g.effects} size={{columns: 70, rows: 30}} mouse={false}
    initial={{needsOpen: true, cursorId: DISMISS_Q}} />);
  app.stdin.write('x');
  await sleep(10);
  assert.match(strip(app.lastFrame()), /\[x …\]/);
  assert.match(strip(app.lastFrame()), /NEEDS YOU \(3\)/, 'still counted while pending');
  g.release({ok: false, message: 'could not withdraw question 1 (exit 1): no'});
  await sleep(20);
  const f = strip(app.lastFrame());
  assert.match(f, /\[x ✗\]/);
  assert.match(f, /could not withdraw question 1 \(exit 1\): no/);
  assert.match(f, /NEEDS YOU \(3\)/, 'the count is unchanged');
  app.unmount();
});

// Audit of the panel-ux plan (Fix G table rows r and the opener): the footer never says a refresh
// was requested, or a file opened, before the command exits 0.
test('r and the opener: the footer says … while the command runs, then its outcome', async () => {
  const g = gated();
  const store = createStore(INITIAL, ctxFor, g.effects);
  store.dispatch({type: 'refresh'});
  assert.equal(store.getState().message, 'refreshing …', 'r: pending text, no success yet');
  g.release({ok: false, message: 'could not request a refresh (exit 1): x'});
  await store.settled();
  assert.equal(store.getState().message, 'could not request a refresh (exit 1): x');
  const g2 = gated();
  const s2 = createStore({...INITIAL, cursorId: (ctxFor(INITIAL).rows.find((r) => r.kind === 'pr') as {id: string} | undefined)?.id ?? null}, ctxFor, g2.effects);
  s2.dispatch({type: 'openPr'});
  assert.equal(g2.started.length, 1, 'the opener started');
  assert.match(s2.getState().message, /^opening /, 'the opener: pending text');
  g2.release({ok: true, message: 'opened https://x'});
  await s2.settled();
  assert.equal(s2.getState().message, 'opened https://x');
});
