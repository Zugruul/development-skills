// f and [f focus] on the epics screen: the agent of the selected lane, and why not when there is none.
// The jump is a stub. Every name is invented (test/epics-fixture.ts).
import assert from 'node:assert/strict';
import {test} from 'node:test';
import {render} from 'ink-testing-library';
import {KEY_HELP} from '../src/input/keys.js';
import {focusTarget} from '../src/model/button-state.js';
import {epicCursorIndex, epicItemId, groupOf} from '../src/model/epics.js';
import {createRowsCache} from '../src/model/rows-cache.js';
import type {ViewSnapshot} from '../src/model/types.js';
import {mockEffects} from '../src/source/effects.js';
import {MockSource} from '../src/source/view-source.js';
import {contextFor, type FullContext} from '../src/state/context.js';
import {INITIAL as START, update, type Effect, type PanelState} from '../src/state/hit.js';
// the card starts folded (collapsed-default.test.tsx); these tests read it open
const INITIAL = {...START, cardOpen: true};
import type {Intent} from '../src/state/intent.js';
import {openInPlace} from '../src/state/in-place.js';
import {App} from '../src/ui/App.js';
import {epic, GARDEN, lane, LANES, lanesOf, MONITORS, ref, ROOT, SHED, SNAP, snapOf} from './epics-fixture.js';

const F: Intent = {type: 'goTo'};
const ON: PanelState = {...INITIAL, screen: 'epics'};
const FENCE = epicItemId('fence');
const task = (name: string, root = ROOT): string => `t:${root}#${name}`;
const ctxOf = (state: PanelState, snap: ViewSnapshot = SNAP, columns = 160): FullContext =>
  contextFor(state, {snap, lanes: lanesOf(snap.lanes), columns, paneRows: 50, listWidth: columns - 2, rowsFor: createRowsCache()});
const act = (state: PanelState, intent: Intent, snap: ViewSnapshot = SNAP, columns = 160): [PanelState, Effect | null] => update(state, intent, ctxOf(state, snap, columns));
/** The epics screen with the cursor on a row. */
function on(id: string, snap: ViewSnapshot = SNAP, base: PanelState = ON): PanelState {
  const items = ctxOf(base, snap).epics?.items ?? [];
  const at = items.findIndex((i) => i.id === id);
  const item = items[at];
  assert.ok(item, `no row ${id}`);
  return {...base, epicsCursor: {id, group: groupOf(item), at}};
}
const chip = (state: PanelState, snap: ViewSnapshot = SNAP, columns = 160) => ctxOf(state, snap, columns).chips?.find((c) => c.intent.type === 'goTo');
const isOff = (state: PanelState, snap: ViewSnapshot = SNAP): boolean => ctxOf(state, snap).chipsOff.split(' ').includes('focus');
/** The agent that the jump gets, for the key and for a click on the button. */
function jumps(state: PanelState, snap: ViewSnapshot = SNAP, columns = 160): (string | undefined)[] {
  const c = chip(state, snap, columns);
  assert.ok(c, 'the footer has the button');
  return [act(state, F, snap, columns)[1], act(state, {type: 'click', line: c.line, col: c.from}, snap, columns)[1]]
    .map((e) => (e?.type === 'focusAgent' ? focusTarget(e.lane) : undefined));
}
const tick = (ms = 30): Promise<void> => new Promise((r) => { setTimeout(r, ms); });
const plain = (s: string | undefined): string => (s ?? '').replace(/\x1b\][^\x07]*\x07/g, '').replace(/\x1b\[[0-9;]*m/g, '');

/** The panel with a stub for the jump: the agents it got, and the last frame. */
async function panel(state: PanelState, keys: readonly string[], columns = 160, snap = SNAP): Promise<{jumped: (string | undefined)[]; frame: string}> {
  const jumped: (string | undefined)[] = [];
  const effects: typeof mockEffects = {...mockEffects, run: async (e) => {
    if (e.type === 'focusAgent') jumped.push(focusTarget(e.lane));
    return {ok: true, message: ''};
  }};
  const app = render(<App source={new MockSource(snap)} effects={effects} size={{columns, rows: 50}} initial={state} mouse={false} />);
  await tick();
  for (const k of keys) { app.stdin.write(k); await tick(); }
  const frame = plain(app.lastFrame());
  app.unmount();
  return {jumped, frame};
}

test('1. a lane row: the footer has [f focus]; the key and a click go to its agent, also in another repository', async () => {
  assert.equal(chip(on(task('sweep-yard')))?.text, '[f focus]');
  assert.deepEqual(jumps(on(task('sweep-yard'))), ['claude-impl', 'claude-impl']);
  assert.deepEqual(jumps(on(task('post-holes', SHED))), ['claude-dig', 'claude-dig']);
  const {jumped, frame} = await panel(on(task('post-holes', SHED)), ['f']);
  assert.deepEqual(jumped, ['claude-dig']);
  assert.match(frame, /\[\? keys\].*\[f focus ✓\]/);
});

test('2. a row under a lane: f on a pull request line goes to the agent of its lane; a monitor row to its own', () => {
  const pr = {number: 7, url: 'https://example.com/pull/7', state: 'OPEN', isDraft: false, reviewDecision: '', mergedAt: null, checks: null} as (typeof LANES)[number]['prs'][number];
  const snap = snapOf(GARDEN, [...LANES.map((l) => (l.lane === 'sweep-yard' ? {...l, prs: [pr]} : l)), ...MONITORS]);
  const [open] = act(on(task('sweep-yard'), snap), {type: 'fold', open: true}, snap);
  const [line] = act(open, {type: 'move', delta: 1}, snap);
  const items = ctxOf(line, snap).epics?.items ?? [];
  assert.equal(items[epicCursorIndex(items, line.epicsCursor)]?.kind, 'pr');
  assert.deepEqual(jumps(line, snap), ['claude-impl', 'claude-impl']);
  const first = act(ON, {type: 'edge', to: 'first'}, snap)[0];
  assert.deepEqual(jumps(first, snap), ['claude-monitor', 'claude-monitor']);
});

test("3. an epic, No epic, Done or a lane with no live agent: the button is grey, and a press says why", () => {
  for (const [id, why] of [[FENCE, 'select a lane first'], ['none', 'select a lane first'], ['done', 'select a lane first'], [task('dig-pond'), 'no live agent in dig-pond to focus']] as const) {
    const state = on(id);
    assert.equal(isOff(state), true, id);
    assert.deepEqual(jumps(state), [undefined, undefined], id);
    assert.equal(act(state, F)[0].message, why);
  }
  assert.equal(isOff(on(task('sweep-yard'))), false);
  const ghost = snapOf({epics: [epic('a', 'Apples', [ref('ghost', 'working')])]}, []);
  assert.equal(isOff(on(task('ghost'), ghost), ghost), true, 'a lane with no data yet');
  assert.match(act(on(task('ghost'), ghost), F, ghost)[0].message, /ghost: the panel has no data/);
});

test('4. f acts on the selected row, not on the lane of the NEXT card', () => {
  const card = (state: PanelState): string => ctxOf(state).card.lines.map((l) => l.map((s) => s.text).join('')).join('\n');
  for (const id of [task('sweep-yard'), FENCE]) assert.match(card(on(id)), /paint-fence/, 'the card has another lane');
  assert.deepEqual(jumps(on(task('sweep-yard'))), ['claude-impl', 'claude-impl']);
  assert.equal(act(on(FENCE), F)[1], null);
  assert.match(card(on(FENCE)), /\[focus\]/, 'no key letter on the card: f is not its button there');
  assert.match(card(on(task('paint-fence'))), /\[f focus\]/);
});

test('5. with the details open, f and the button do the same', () => {
  const yard = LANES.find((l) => l.lane === 'sweep-yard') ?? lane('sweep-yard', 'working');
  for (const columns of [160, 100]) assert.deepEqual(jumps(openInPlace(on(task('sweep-yard')), yard, 'graph'), SNAP, columns), ['claude-impl', 'claude-impl']);
  const pond = LANES.find((l) => l.lane === 'dig-pond') ?? lane('dig-pond', 'queued');
  const none = openInPlace(on(task('dig-pond')), pond, 'graph');
  assert.equal(isOff(none), true);
  assert.equal(act(none, F)[0].message, 'no live agent in dig-pond to focus');
});

test('6. the keys help names f for the epics screen', () => {
  assert.match(KEY_HELP.find(([k]) => k === 'epics screen')?.[1] ?? '', /f or \[f focus\] goes to the agent/);
});

test('7. a narrow panel: [b] [e] [d] drop first, then [f focus] is [f], and [f] shows at each width; [? keys] and [/ filter] stay', () => {
  const state = on(task('sweep-yard'));
  for (const base of [state, {...state, filter: 'sweep-yard'}]) {
    const seen: string[] = [];
    for (let columns = 160; columns >= 16; columns -= 1) {
      const texts = (s: PanelState): (string | undefined)[] => (ctxOf(s, SNAP, columns).chips ?? []).map((c) => c.text);
      const now = texts(base);
      for (const t of texts({...base, screen: 'control'}).filter((x) => x === '[? keys]' || x === '[/ filter]')) assert.ok(now.includes(t), `${t} at ${columns}`);
      assert.ok(now.includes('[? keys]'), `[? keys] at ${columns}`);
      if (now.includes('[d]')) assert.ok(now.includes('[f focus]'), `the word stays while [d] shows, at ${columns}`);
      const text = chip(base, SNAP, columns)?.text ?? '';
      if (seen.at(-1) !== text) seen.push(text);
      assert.deepEqual(jumps(base, SNAP, columns), ['claude-impl', 'claude-impl'], `${columns}`);
    }
    assert.deepEqual(seen, ['[f focus]', '[f]']);
  }
  // a pane as narrow as 68 columns, nothing waiting: the word stays, and only [b] [e] [d] give way
  const calm = snapOf(GARDEN, LANES.filter((l) => l.section !== 'needs'));
  const texts = (ctxOf(on(task('sweep-yard'), calm), calm, 68).chips ?? []).map((c) => c.text);
  assert.deepEqual(texts, ['[? keys]', '[/ filter]', '[f focus]', '[n next]']);
});

test('7b. the footer draws the button where the click finds it', async () => {
  const state = on(task('sweep-yard'));
  for (const columns of [160, 70, 48, 30, 16]) {
    const c = chip(state, SNAP, columns);
    assert.ok(c);
    const row = (await panel(state, [], columns)).frame.split('\n').find((l) => l.includes('[? keys]')) ?? '';
    // the pane has one column of padding, which a click does not count
    assert.equal(row.slice(1 + c.from, 1 + c.to), c.text, row);
  }
  assert.equal(chip({...state, screen: 'control'}), undefined, 'only on the epics screen');
});

test('8. in the filter and in a text box f is a letter', async () => {
  const filter = await panel(on(task('sweep-yard')), ['/', 'f']);
  assert.deepEqual(filter.jumped, []);
  assert.match(filter.frame, /\n\s*\/ f/);
  const none = snapOf({none: [ref('sweep-yard', 'working')]}, LANES, {repos: {keeps: [], orchestrators: [{name: 'graph', session: 's1', status: 'idle', pane: 'p1', tab: 't1'}]}});
  const box = await panel(ON, ['\r', 'f', 'f'], 160, none);
  assert.deepEqual(box.jumped, []);
  assert.match(box.frame, /\bff/);
});
