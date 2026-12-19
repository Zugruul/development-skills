// A red footer alert that asks something of the user also stands under NEEDS YOU and on the next
// move card, as one item with a dismiss (source/live-source.ts): stale GitHub facts, a view newer
// than the panel, no lane folder. It is information: no [start]; its card adds [why] and [fix] (test/alert-why.test.tsx).
import assert from 'node:assert/strict';
import {mkdirSync, mkdtempSync, renameSync, rmSync, writeFileSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {test} from 'node:test';
import {alertsFor} from '../src/model/alerts.js';
import {FIXTURE} from '../src/model/fixture.js';
import {moveButtons, moveKey, moves, moveTitleRow} from '../src/model/next-move.js';
import {cardLines} from '../src/model/next-move-cells.js';
import {reasonOf} from '../src/model/reason.js';
import {buildRows} from '../src/model/rows.js';
import {itemButtons} from '../src/model/targets.js';
import type {ViewSnapshot} from '../src/model/types.js';
import {realEffects} from '../src/source/effects.js';
import {LiveSource} from '../src/source/live-source.js';
import {readDismissedAlerts, readNeedsOpen, uiStatePath, writeNeedsOpen} from '../src/source/ui-state.js';
import {addressAllOf, INITIAL, startOf, update, type Context, type Effect, type PanelState} from '../src/state/update.js';

const OPT = {flipped: new Set<string>(), allClosed: false, filter: '', width: 70};
const SINCE = '2026-12-01T01:13:00Z';
// a backoff that is still ahead: one whose time passed reads "the next fetch" (test/alert-why.test.tsx)
const NEXT = '2999-12-01T02:02:00Z';
const hm = (iso: string): string => { const d = new Date(iso); return `${String(d.getHours()).padStart(2, '0')}:${String(d.getMinutes()).padStart(2, '0')}`; };
const stale = (since: string, next = NEXT): object => ({stale_since: since, backoff_until: next, kind: 'error', error: 'check your internet connection'});

function put(path: string, text: string): void {
  writeFileSync(`${path}.tmp`, text);
  renameSync(`${path}.tmp`, path);
}

/** A state folder with two lane folders whose lanes are stale, and the panel's own source on it. */
function setup(view: object = {}) {
  const root = mkdtempSync(join(tmpdir(), 'panel-alert-needs-'));
  const dirs = ['a', 'b'].map((n) => join(root, n));
  for (const d of [...dirs, join(root, 'gh'), join(root, 'sessions')]) mkdirSync(d);
  for (const d of dirs) put(join(d, 'view.json'), JSON.stringify([{...(FIXTURE.lanes[0] as object), questions: [], asks: [], question: '', ...view, section: 'working', lane: `l-${d.slice(-1)}`}]));
  const ui = uiStatePath({XDG_STATE_HOME: root});
  const status = (s: object): void => put(join(root, 'gh', 'status.json'), JSON.stringify(s));
  const sources: LiveSource[] = [];
  const open = (extra: object = {}): LiveSource => {
    const source = new LiveSource({laneDirs: dirs, sessionDir: join(root, 'sessions'), ghStatusPath: join(root, 'gh', 'status.json'),
    uiStatePath: ui, sessionToJson: async (t) => t, pollMs: 30, debounceMs: 5, watch: false, clockMs: 60_000, ...extra});
    sources.push(source);
    return source;
  };
  return {root, ui, status, open, end: () => { for (const x of sources) x.close(); rmSync(root, {recursive: true, force: true}); }};
}

async function until(source: LiveSource, ok: (s: ViewSnapshot) => boolean, why: string): Promise<ViewSnapshot> {
  for (let i = 0; i < 100; i++) {
    if (ok(source.current())) return source.current();
    await new Promise((r) => setTimeout(r, 20));
  }
  throw new Error(`${why}: ${JSON.stringify({needs: source.current().needs, ghStale: source.current().ghStale, problems: source.current().problems})}`);
}

const ctxOf = (snap: ViewSnapshot): Context => ({rows: buildRows(snap, OPT), lanes: new Map(), needs: snap.needs, moves: moves(snap, ''), now: snap.now} as unknown as Context);
const dismissEffect = (snap: ViewSnapshot): Effect => {
  // the card's dismiss with its confirm step, as every other item
  const m = moves(snap, '')[0]!;
  const ctx = ctxOf(snap);
  const [armed, none] = update(INITIAL as PanelState, {type: 'card', move: m.ref, act: 'dismiss'}, ctx);
  assert.equal(none, null, 'the first press only asks');
  assert.equal(armed.cardArmed?.move, moveKey(m.ref));
  const [, effect] = update(armed, {type: 'card', move: m.ref, act: 'dismiss'}, ctx);
  assert.equal(effect?.type, 'dismiss');
  return effect!;
};
const runDismiss = async (home: string, effect: Effect) => realEffects({scriptsDir: '/nonexistent/', sessionDir: '/nonexistent', env: {XDG_STATE_HOME: home}}).run(effect);

test('stale GitHub facts stand once under NEEDS YOU and on the card, with the reason, the effect and the next try', () => {
  const s = setup();
  try {
    s.status(stale(SINCE));
    const source = s.open();
    const snap = source.current();
    source.close();
    assert.equal(snap.needs.length, 1, 'one item for the problem, not one per repository');
    const text = snap.needs[0]!.text;
    for (const part of [`since ${hm(SINCE)}`, 'check your internet connection', 'No lane merges on stale facts', `next try is at ${hm(NEXT)}`]) assert.ok(text.includes(part), `${part}: ${text}`);
    assert.ok(buildRows(snap, OPT).some((r) => r.kind === 'header' && r.section === 'needs' && r.count === 1));
    const m = moves(snap, '')[0]!;
    assert.equal(m.name, '● GitHub facts are stale');
    assert.equal(m.since, SINCE);
    assert.deepEqual(moveButtons(m, {row: undefined, pending: new Map(), outcomes: new Map(), real: new Map()}).map((b) => b.act), ['why', 'fix', 'dismiss']);
    const buttons = moveButtons(m, {row: undefined, pending: new Map(), outcomes: new Map(), real: new Map()});
    const short = cardLines({moves: [m], index: 0, buttons, now: snap.now, filter: '', working: []}, 90, 1);
    assert.ok(short[0]!.some((x) => x.text === '[dismiss]' && x.intent?.type === 'card' && x.intent.act === 'dismiss'), 'the one-line card can dismiss it too');
    assert.equal(reasonOf(m).text, text, 'the card gives the same Reason');
    assert.equal(text.split(/(?<=\.) /).length, 3, 'three sentences');
    assert.match(cardLines({moves: [m], index: 0, buttons, now: snap.now, filter: '', working: []}, 90, 5).map((l) => l.map((x) => x.text).join('')).join('\n'), /Reason: GitHub could not be read.*No lane.*stale facts.*next try/s);
    assert.deepEqual(itemButtons(moveTitleRow(m)!, new Map(), new Map()).map((b) => b.text), ['[x]']);
    assert.ok(alertsFor(snap, buildRows(snap, OPT)).some((a) => a.startsWith('GitHub facts stale since')), 'the red line stays until it is dismissed');
  } finally { s.end(); }
});

test('on the card an alert comes after every item that waits for an answer', () => {
  const need = {session: 'graph', id: 7, title: 'Pick a name', text: 'Pick a name', prompts: []};
  const alert = {session: '(panel)', id: 1, title: 'GitHub facts are stale', text: 'x', prompts: [], alert: {key: 'gh-facts', of: SINCE}};
  const tier1 = moves({...FIXTURE, needs: [alert, need]}, '').filter((m) => m.tier === 1);
  assert.ok(tier1.length > 2, 'the fixture has lanes with a question');
  assert.equal(tier1[0]!.name, '● Pick a name');
  assert.equal(tier1.at(-1)!.kind, 'alert');
});

test('an alert item is not in [address all]; s on it sends only its [fix], which needs a live orchestrator', () => {
  const s = setup();
  try {
    s.status(stale(SINCE));
    const source = s.open();
    const snap = source.current();
    source.close();
    const row = buildRows(snap, OPT).find((r) => r.kind === 'title');
    assert.ok(row);
    const [st, effect] = startOf(INITIAL as PanelState, row, null, ctxOf(snap));
    assert.equal(effect, null);
    assert.match(st.message, /no live orchestrator/);
    assert.equal(addressAllOf(INITIAL as PanelState, ctxOf(snap))[1], null);
  } finally { s.end(); }
});

test('dismissed: the item and the red line stay away over a new try and a panel restart, and come back when fresh facts go stale again', async () => {
  const s = setup();
  try {
    s.status(stale(SINCE));
    const source = s.open();
    const out = await runDismiss(s.root, dismissEffect(source.current()));
    assert.ok(out.ok, out.message);
    const gone = (x: ViewSnapshot): boolean => x.needs.length === 0 && !x.ghStale;
    const snap = await until(source, gone, 'dismissed');
    assert.ok(snap.lanes.length === 2, 'the lanes and their stale facts status stay');
    s.status(stale(SINCE, '2026-12-01T02:12:00Z'));
    await new Promise((r) => setTimeout(r, 120));
    assert.ok(gone(source.current()), 'the next failed try does not bring it back');
    source.close();
    writeNeedsOpen(s.ui, true);
    const again = s.open();
    assert.ok(gone(again.current()), 'a restart and another saved setting keep the dismissal');
    s.status({ok_at: NEXT, stale_since: null});
    await until(again, gone, 'fresh');
    s.status(stale('2026-12-01T05:00:00Z'));
    const back = await until(again, (x) => x.needs.length === 1, 'stale again');
    assert.ok(back.ghStale);
    s.status({ok_at: NEXT, stale_since: null});
    await until(again, gone, 'the item leaves by itself when the facts are fresh');
    again.close();
  } finally { s.end(); }
});

test('a view newer than the panel: one item for every folder; the dismissal holds for that version', async () => {
  const s = setup({view_version: 3});
  try {
    const source = s.open();
    const snap = source.current();
    assert.equal(snap.needs.length, 1);
    assert.match(snap.needs[0]!.text, /version 3.*Update the plugin/s);
    assert.equal(snap.problems?.length, 2);
    assert.ok((await runDismiss(s.root, dismissEffect(snap))).ok);
    await until(source, (x) => x.needs.length === 0 && x.problems?.length === 0, 'dismissed');
    source.close();
    assert.equal(readDismissedAlerts(s.ui)['view-newer'], '3');
    for (const d of ['a', 'b']) put(join(s.root, d, 'view.json'), JSON.stringify([{...(FIXTURE.lanes[0] as object), view_version: 4, section: 'working'}]));
    const later = s.open();
    assert.equal(later.current().needs.length, 1, 'a newer version asks again');
    later.close();
  } finally { s.end(); }
});

test('no lane folder: an item until a folder is found; the dismissal holds until the registry changes', async () => {
  const s = setup();
  try {
    const registry = join(s.root, 'repos');
    put(registry, '');
    const none = {laneDirs: undefined, registryPath: registry, discover: async () => [] as string[]};
    const source = s.open(none);
    const snap = await until(source, (x) => x.needs.length === 1, 'no lane folder');
    assert.match(snap.needs[0]!.text, /[Ss]tart a lane/);
    assert.ok((await runDismiss(s.root, dismissEffect(snap))).ok);
    await until(source, (x) => x.needs.length === 0 && x.problems?.length === 0, 'dismissed');
    put(registry, '/gone\n');
    await until(source, (x) => x.needs.length === 1, 'a changed registry with no folder asks again');
    source.close();
  } finally { s.end(); }
});

test('a failed write keeps the item and says so; the other saved settings stay', async () => {
  const s = setup();
  try {
    s.status(stale(SINCE));
    const source = s.open();
    const effect = dismissEffect(source.current());
    source.close();
    const bad = await runDismiss(join(s.root, 'gh', 'status.json'), effect);
    assert.equal(bad.ok, false);
    assert.match(bad.message, /could not dismiss/);
    writeNeedsOpen(s.ui, true);
    assert.ok((await runDismiss(s.root, effect)).ok);
    assert.equal(readNeedsOpen(s.ui), true);
  } finally { s.end(); }
});
