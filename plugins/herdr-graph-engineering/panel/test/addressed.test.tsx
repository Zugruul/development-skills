// PR 1: an addressed NEEDS YOU item leaves at once. Addressed = its command exited 0 (the outcome
// rule); the panel hides it before the engine agrees, reconciles on each snapshot, and brings it
// back with an amber line after 10 minutes, so an item never vanishes without a trace.
import assert from 'node:assert/strict';
import {test} from 'node:test';
import {render} from 'ink-testing-library';
import {ADDRESSED_TIMEOUT_MS, addressedKey, applyAddressed, reconcile, type Addressed} from '../src/model/addressed.js';
import {laneKey} from '../src/model/derive.js';
import {FIXTURE} from '../src/model/fixture.js';
import type {Lane, ViewSnapshot} from '../src/model/types.js';
import {parseView} from '../src/source/parse-view.js';
import type {Effects, Outcome} from '../src/source/effects.js';
import type {ViewSource} from '../src/source/view-source.js';
import {INITIAL as INITIAL_FOLDED, settle, type Effect} from '../src/state/update.js';
// the NEEDS YOU list open, as these tests read its rows (test/card-needs.test.tsx: the folded default)
const INITIAL: PanelStateOpen = {...INITIAL_FOLDED, needsOpen: true};
type PanelStateOpen = typeof INITIAL_FOLDED;
import {App} from '../src/ui/App.js';

const strip = (s: string | undefined): string => (s ?? '').replace(/\x1b\[[0-9;]*m/g, '');
const sleep = (ms: number): Promise<void> => new Promise((r) => setTimeout(r, ms));
const base = FIXTURE.lanes.find((l) => l.lane === 'checkout-retry') as Lane;
// impl is blocked by its recorded question; its agent is not blocked on screen (that would be a live request)
const CR: Lane = {...base, base_section: 'working', question_live: false,
  nodes: base.nodes.map((n) => (n.node === 'impl' ? {...n, status: 'blocked', live: ''} : n)),
  questions: [{id: 7, node: 'impl', kind: 'decision', asked_at: '2026-11-30T21:31:00Z', title: 'Retry or fail?', text: 'Retry the capture, or fail the order?'}]};
const TWO: Lane = {...CR, questions: [...CR.questions, {id: 8, node: 'tests', kind: 'decision', asked_at: '2026-11-30T21:32:00Z', title: 'Which env?', text: 'Staging or production?'}]};
const SNAP: ViewSnapshot = {...FIXTURE, lanes: FIXTURE.lanes.map((l) => (l.lane === 'checkout-retry' ? CR : l))};
const K = laneKey(CR);
const NOW = Date.parse(FIXTURE.now);
const qKey = (id: number): string => `lane-question:${K}:${id}`;
const sent = (key: string, at: number, how = 'answered'): Addressed => new Map([[key, {at, how}]]);
const lane = (snap: ViewSnapshot, name: string): Lane | undefined => snap.lanes.find((l) => l.lane === name);

test('the key of what an effect addresses: an answer, a question [x], a need [x]; [start] addresses nothing', () => {
  assert.equal(addressedKey({type: 'sendAnswer', lane: CR, ref: {kind: 'question', id: 7}, title: 't', text: 'retry'}), qKey(7));
  assert.equal(addressedKey({type: 'dismiss', target: {kind: 'question', key: K, id: 7}, lane: CR, title: 't'}), qKey(7));
  assert.equal(addressedKey({type: 'dismiss', target: {kind: 'orch', session: 'graph', id: 1}, title: 't'}), 'session-need:graph:1');
  assert.equal(addressedKey({type: 'startItem', item: {kind: 'session-need', id: 1, session: 'graph', title: 't', text: 't', since: null}, owner: 'o', message: 'm'}), null);
  assert.equal(addressedKey({type: 'sendAnswer', lane: CR, ref: {kind: 'line'}, title: 't', text: 'x'}), null, 'an old view without question ids');
});

test('settle adds an entry only when the command exited 0', () => {
  const e: Effect = {type: 'sendAnswer', lane: CR, ref: {kind: 'question', id: 7}, title: 'Retry or fail?', text: 'retry'};
  assert.ok(settle(INITIAL, e, {ok: true, message: 'sent'}, NOW).addressed.has(qKey(7)));
  assert.equal(settle(INITIAL, e, {ok: false, message: 'could not reach graph (exit 1)'}, NOW).addressed.size, 0);
  const start: Effect = {type: 'startItem', item: {kind: 'lane-question', id: 7, lane: CR, title: 't', text: 't', since: null}, owner: 'graph', message: 'm'};
  assert.equal(settle(INITIAL, start, {ok: true, message: 'started'}, NOW).addressed.size, 0, '[start] starts work, it does not address');
});

test('an answered question is hidden; its lane moves to base_section with "answer sent 12s ago"', () => {
  const shown = applyAddressed(SNAP, sent(qKey(7), NOW - 12_000), NOW);
  const l = lane(shown, 'checkout-retry');
  assert.deepEqual(l?.questions, []);
  assert.equal(l?.section, 'working');
  assert.equal(l?.addressedNote, 'answer sent 12s ago');
  assert.equal(shown.lanes.filter((x) => x.section === 'needs').length, SNAP.lanes.filter((x) => x.section === 'needs').length - 1, 'the count drops by one');
});

test('two questions, one answered: only that one is hidden, the lane stays in NEEDS YOU', () => {
  const snap = {...SNAP, lanes: SNAP.lanes.map((l) => (l.lane === 'checkout-retry' ? TWO : l))};
  const l = lane(applyAddressed(snap, sent(qKey(7), NOW - 1000), NOW), 'checkout-retry');
  assert.deepEqual(l?.questions.map((q) => q.id), [8]);
  assert.equal(l?.section, 'needs');
});

test('a dismissed need is hidden', () => {
  assert.equal(applyAddressed(SNAP, sent('session-need:graph:1', NOW, 'dismissed'), NOW).needs.length, 0);
});

test('still open after 10 minutes: the item comes back with an amber line', () => {
  const l = lane(applyAddressed(SNAP, sent(qKey(7), NOW - ADDRESSED_TIMEOUT_MS - 1000), NOW), 'checkout-retry');
  assert.equal(ADDRESSED_TIMEOUT_MS, 10 * 60_000);
  assert.deepEqual(l?.questions.map((q) => q.id), [7]);
  assert.equal(l?.section, 'needs');
  assert.ok(l?.attention.includes('answer sent 10m ago; still open (the orchestrator has not recorded it)'), JSON.stringify(l?.attention));
});

test('reconcile drops an entry whose item is no longer open; a new question with a new id shows', () => {
  const map: Addressed = new Map([[qKey(7), {at: NOW, how: 'answered'}], ['session-need:graph:1', {at: NOW, how: 'dismissed'}]]);
  const gone = {...SNAP, needs: [], lanes: SNAP.lanes.map((l) => (l.lane === 'checkout-retry' ? {...CR, questions: [{...CR.questions[0]!, id: 9}]} : l))};
  const kept = reconcile(map, gone);
  assert.equal(kept.size, 0);
  assert.deepEqual(lane(applyAddressed(gone, kept, NOW), 'checkout-retry')?.questions.map((q) => q.id), [9]);
  assert.equal(reconcile(map, SNAP).size, 2, 'both still open: both kept');
});

test('view.json: base_section is parsed', () => {
  const raw = JSON.stringify([{lane: 'x', repo: '/r', root: '/r', section: 'needs', base_section: 'working'}]);
  assert.equal(parseView(raw).lanes[0]?.base_section, 'working');
});

class PushSource implements ViewSource {
  private listener: ((s: ViewSnapshot) => void) | null = null;
  constructor(private snap: ViewSnapshot) {}
  current(): ViewSnapshot { return this.snap; }
  subscribe(fn: (s: ViewSnapshot) => void): () => void { this.listener = fn; return () => { this.listener = null; }; }
  push(s: ViewSnapshot): void { this.snap = s; this.listener?.(s); }
}

test('mounted: an answer that exits 0 hides the item at once; one that exits 1 keeps it', async () => {
  for (const ok of [true, false]) {
    let release: (o: Outcome) => void = () => undefined;
    const effects: Effects = {run: () => new Promise<Outcome>((r) => { release = r; })};
    const app = render(<App initial={{needsOpen: true}} source={new PushSource(SNAP)} effects={effects} size={{columns: 80, rows: 40}} mouse={false} />);
    // Esc hides the sending popup; the list shows under it
    for (const k of ['n', 'a', 'r', 'e', 't', 'r', 'y', '\r', '\x1b']) { app.stdin.write(k); await sleep(3); }
    await sleep(30);
    assert.match(strip(app.lastFrame()), /\? Retry or fail\?/, 'while it runs the item stays');
    assert.match(strip(app.lastFrame()), /3 need you/);
    release(ok ? {ok: true, message: 'answer sent to graph for checkout-retry'} : {ok: false, message: 'could not reach graph (exit 1)'});
    await sleep(10);
    const frame = strip(app.lastFrame());
    if (ok) {
      assert.doesNotMatch(frame, /\? Retry or fail\?/, 'hidden after exit 0');
      assert.match(frame, /2 need you/);
      assert.match(frame, /answer sent/);
    } else {
      assert.match(frame, /3 need you/, 'kept after exit 1: still counted');
      assert.match(frame, /could not reach graph/, 'the popup comes back with the error');
    }
    app.unmount();
  }
});
