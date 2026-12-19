// The monitors above the table of the epics screen: the group of the control screen, with its rows, keys
// and clicks; the details open on this screen. Golden files at 48 and 110 columns (UPDATE_GOLDENS=1
// writes them again). Every name is invented.
import assert from 'node:assert/strict';
import {mkdirSync, readFileSync, writeFileSync} from 'node:fs';
import {fileURLToPath} from 'node:url';
import {test} from 'node:test';
import {render} from 'ink-testing-library';
import {epicCursorIndex} from '../src/model/epics.js';
import {lineText} from '../src/model/lines.js';
import {createRowsCache} from '../src/model/rows-cache.js';
import type {Row} from '../src/model/rows.js';
import type {Lane, ViewSnapshot} from '../src/model/types.js';
import {mockEffects} from '../src/source/effects.js';
import {MockSource} from '../src/source/view-source.js';
import {contextFor, type FullContext} from '../src/state/context.js';
import {INITIAL as START, update, type Effect, type PanelState} from '../src/state/hit.js';
// the card starts folded (collapsed-default.test.tsx); these tests read it open
const INITIAL = {...START};
import type {Intent} from '../src/state/intent.js';
import {App} from '../src/ui/App.js';
import {epic, GARDEN, LANES, lanesOf, monitor, MONITORS, question, ref, ROOT, snapOf} from './epics-fixture.js';

process.env['TZ'] = 'UTC'; // the time of a check is local
const WITH = snapOf(GARDEN, [...LANES, ...MONITORS]);
const NONE = snapOf(GARDEN);
const ON: PanelState = {...INITIAL, screen: 'epics'};
const ctxOf = (state: PanelState, snap: ViewSnapshot = WITH, columns = 110, rows = 50): FullContext =>
  contextFor(state, {snap, lanes: lanesOf(snap.lanes), columns, paneRows: rows, listWidth: columns - 2, rowsFor: createRowsCache()});
const act = (state: PanelState, intent: Intent, snap = WITH, columns = 110, rows = 50): [PanelState, Effect | null] => update(state, intent, ctxOf(state, snap, columns, rows));
const at = (state: PanelState, snap = WITH): string | undefined => { const i = ctxOf(state, snap).epics?.items ?? []; return i[epicCursorIndex(i, state.epicsCursor)]?.id; };
const rowId = (name: string): string => `L${ROOT}#${name}`;
const SOIL = `m:${rowId('watch-soil')}`;
const RAIN = `m:${rowId('watch-rain')}`;
/** The cursor on a monitor, by the keys. */
const onMonitor = (name = 'watch-soil', snap = WITH): PanelState => {
  let s = act(ON, {type: 'edge', to: 'first'}, snap)[0];
  for (let i = 0; i < 9 && at(s, snap) !== `m:${rowId(name)}`; i += 1) s = act(s, {type: 'move', delta: 1}, snap)[0];
  assert.equal(at(s, snap), `m:${rowId(name)}`);
  return s;
};
const groupOfControl = (state: PanelState, snap: ViewSnapshot, columns: number): readonly Row[] => {
  const {rows} = ctxOf({...state, screen: 'control'}, snap, columns);
  const from = rows.findIndex((r) => r.kind === 'header' && r.section === 'monitoring');
  return from < 0 ? [] : rows.slice(from, rows.findIndex((r, i) => i > from && r.kind === 'gap'));
};

test('the rows are the rows of control: heading, order, texts and folds; then one empty line', () => {
  for (const columns of [48, 100]) {
    for (const flipped of [new Set<string>(), new Set([`${ROOT}#watch-soil`])]) {
      const c = ctxOf({...ON, flipped}, WITH, columns);
      assert.deepEqual(c.epics?.monitors, groupOfControl({...ON, flipped}, WITH, columns));
      const n = c.epics?.monitors.length ?? 0;
      assert.equal(n, flipped.size ? 6 : 4);
      assert.equal(c.epicsDrawn?.[n]?.length, 0);
      assert.match(lineText(c.epicsDrawn?.[n + 1] ?? []), /\[configure\]$/, 'the line of the filter and [configure] first');
      assert.match(lineText(c.epicsDrawn?.[n + 2] ?? []), columns === 48 ? /A GREEN GARDEN/ : /^EPIC +STATE/);
    }
  }
});

test('no monitor: the screen of before, with no heading and no empty line', () => {
  assert.deepEqual(ctxOf(ON, NONE).epics?.monitors, []);
  assert.match(lineText(ctxOf(ON, NONE).epicsDrawn?.[0] ?? []), /\[configure\]$/);
  assert.match(lineText(ctxOf(ON, NONE).epicsDrawn?.[1] ?? []), /^EPIC/);
});

test('a monitor of an epic is one monitor and one task: the counts of the epic stay, b e d find it once', () => {
  const failed = monitor('watch-soil', 1, {nodes: LANES.flatMap((l) => l.nodes).slice(0, 1).map((n) => ({...n, status: 'failed'}))});
  const snap = snapOf({epics: [epic('beds', 'Raised beds', [ref('watch-soil', 'monitoring'), ref('fill-beds', 'reviewing')])]}, [...LANES, failed]);
  assert.match((ctxOf(ON, snap).epicsDrawn ?? []).map(lineText).join('\n'), /Raised beds.* 0\/2/);
  const header = ctxOf(ON, snap).epics?.monitors[0];
  assert.ok(header?.kind === 'header' && header.count === 1);
  assert.match(act(ON, {type: 'nextKind', kind: 'failed', delta: 1}, snap)[0].message, /1 of 1/);
});

test('the cursor starts on the first epic; up and g reach the monitors, down the epics again', () => {
  assert.equal(at(ON), 'e:beds');
  const up = act(ON, {type: 'move', delta: -1})[0];
  assert.equal(at(up), RAIN);
  assert.equal(at(act(up, {type: 'move', delta: 1})[0]), 'e:beds');
  assert.equal(at(act(ON, {type: 'edge', to: 'first'})[0]), SOIL);
});

test('Enter, Space and ← → fold as on control, S x D act on the monitor, - and + on the group', () => {
  const s = onMonitor();
  const open = act(s, {type: 'activate'})[0];
  assert.ok(open.flipped.has(`${ROOT}#watch-soil`));
  assert.equal(open.screen, 'epics');
  assert.equal(at(open), SOIL);
  assert.equal(act(open, {type: 'activate'})[0].flipped.size, 0);
  assert.equal(act(open, {type: 'fold', open: false})[0].flipped.size, 0);
  assert.equal(act(s, {type: 'fold', open: true})[0].flipped.size, 1);
  assert.equal(act(s, {type: 'foldGroup', section: null, open: true})[0].flipped.size, 2);
  assert.equal(act(s, {type: 'stopMonitor'})[1]?.type, 'stopMonitor');
  assert.equal(act(s, {type: 'dataPane'})[1]?.type, 'dataToggle');
  assert.deepEqual(act(s, {type: 'close'})[0].popup, {kind: 'confirm', key: `${ROOT}#watch-soil`, verb: 'close-monitor', questions: 0});
  assert.equal(ctxOf(s).cursorLane?.lane, 'watch-soil', 'the data pane follows it');
});

test('1-7 open the details on this screen at that tab; the list moves them to the next lane; Esc closes them; control stays', () => {
  const base: PanelState = {...onMonitor(), tab: 'info', detailScroll: 3};
  const open = act(base, {type: 'tabTo', tab: 'data'})[0];
  assert.equal(open.screen, 'epics');
  assert.equal(open.inPlace?.key, `${ROOT}#watch-soil`);
  assert.equal(open.tab, 'data');
  assert.equal(ctxOf(open).dataLane?.lane, 'watch-soil');
  const c = ctxOf(open, WITH, 48);
  const line = c.layout.listTop - (c.epics?.top ?? 0) + 3;
  const next = act(open, {type: 'click', line, col: 8}, WITH, 48)[0];
  assert.equal(next.inPlace?.key, `${ROOT}#watch-rain`);
  assert.equal(next.tab, 'data');
  const closed = act(next, {type: 'back'})[0];
  assert.equal(closed.inPlace, null);
  assert.deepEqual([closed.tab, closed.detailScroll, closed.cursorId, closed.mode], ['info', 3, null, 'list']);
  assert.equal(at(closed), RAIN);
});

test('clicks: a row, its second click, its caret, [stop], x, the fold of the group; the rows of the table below', () => {
  for (const columns of [48, 110]) {
    const c = ctxOf(ON, WITH, columns);
    const top = c.layout.listTop;
    const click = (s: PanelState, line: number, col: number): [PanelState, Effect | null] => act(s, {type: 'click', line, col}, WITH, columns);
    const width = columns - 2;
    const one = click(ON, top + 2, 8)[0];
    assert.equal(at(one), SOIL);
    assert.equal(one.flipped.size, 0);
    assert.equal(click(one, top + 2, 8)[0].flipped.size, 1, 'the second click unfolds');
    assert.equal(click(ON, top + 3, 0)[0].flipped.size, 1, 'the caret');
    assert.equal(click(ON, top + 2, width - 7)[1]?.type, 'stopMonitor');
    assert.equal(click(ON, top + 2, width - 1)[0].popup?.kind, 'confirm');
    assert.equal(click(ON, top, width - 3)[0].flipped.size, 2, '[expand]');
    for (const dead of [1, 4]) assert.equal(click(ON, top + dead, 3)[0].epicsCursor, null, 'the column titles and the empty line are no rows');
    const unfolded = {...ON, flipped: new Set([`${ROOT}#watch-soil`])};
    const drawn = ctxOf(unfolded, WITH, columns).epicsDrawn ?? [];
    const pond = drawn.findIndex((l) => lineText(l).includes('● sweep-yard'));
    assert.equal(at(click(unfolded, top + pond, 8)[0]), `t:${ROOT}#sweep-yard`);
  }
});

test('a short pane scrolls the monitors and the table as one list; the top shows the heading', () => {
  let s = act(ON, {type: 'edge', to: 'last'}, WITH, 48, 24)[0];
  assert.ok(s.epicsScroll > 4);
  const c = ctxOf(s, WITH, 48, 24);
  const i = (c.epicsDrawn ?? []).findIndex((l) => lineText(l).includes('● sweep-yard'));
  assert.equal(at(act(s, {type: 'click', line: c.layout.listTop + i - (c.epics?.top ?? 0), col: 8}, WITH, 48, 24)[0]), `t:${ROOT}#sweep-yard`);
  s = act(s, {type: 'edge', to: 'first'}, WITH, 48, 24)[0];
  assert.equal(s.epicsScroll, 0);
});

test('a question of an unfolded monitor: Enter answers it; folded again, its monitor is selected', () => {
  const asks = monitor('watch-soil', 1, {questions: [question(7)]});
  const snap = snapOf(GARDEN, [...LANES, asks]);
  const open = act(onMonitor('watch-soil', snap), {type: 'activate'}, snap)[0];
  const q = act(open, {type: 'move', delta: 1}, snap)[0];
  assert.equal(act(q, {type: 'activate'}, snap)[0].popup?.kind, 'answer');
  assert.equal(at(act(q, {type: 'fold', open: false}, snap)[0], snap), SOIL);
});

test('an item of the card with no row here: the first epic, so a key acts on the card and not on a monitor', () => {
  const snap = {...WITH, needs: [{session: 'head', id: 1, title: 'Buy seeds', text: 'Buy seeds', prompts: []}]};
  const lane = act(onMonitor(), {type: 'nextKind', kind: 'needs', delta: 1}, snap)[0];
  assert.equal(at(lane, snap), `t:${ROOT}#paint-fence`);
  assert.equal(at(act(lane, {type: 'nextKind', kind: 'needs', delta: -1}, snap)[0], snap), 'e:beds');
});

const GOLDEN_DIR = fileURLToPath(new URL('../test/goldens/epics/', import.meta.url));
const plain = (s: string | undefined): string => (s ?? '').replace(/\x1b\[[0-9;]*m/g, '').replace(/\x1b\]8;;[^\x07\x1b]*(\x07|\x1b\\)/g, '');
const tick = (): Promise<void> => new Promise((r) => setTimeout(r, 30));
const CASES: Record<string, {lanes: readonly Lane[]; keys: readonly string[]}> = {
  monitors: {lanes: [...LANES, ...MONITORS], keys: ['g', '\r']},
  'no-monitors': {lanes: LANES, keys: []},
  'monitors-details': {lanes: [...LANES, ...MONITORS], keys: ['g', '4']},
};
for (const columns of [48, 110]) {
  for (const [what, c] of Object.entries(CASES)) {
    test(`golden: ${what} at ${columns} columns`, async () => {
      const app = render(<App source={new MockSource(snapOf(GARDEN, c.lanes))} effects={mockEffects} size={{columns, rows: 44}} initial={ON} mouse={false} />);
      await tick();
      for (const k of c.keys) { app.stdin.write(k); await tick(); }
      // the footer has the local time
      const got = `${plain(app.lastFrame()).split('\n').slice(0, -1).map((l) => l.trimEnd()).join('\n')}\n`;
      app.unmount();
      for (const l of got.split('\n')) assert.ok(l.length <= columns, l);
      const file = `${GOLDEN_DIR}${what}-${columns}.txt`;
      if (process.env['UPDATE_GOLDENS']) { mkdirSync(GOLDEN_DIR, {recursive: true}); writeFileSync(file, got); }
      assert.equal(got, readFileSync(file, 'utf8'));
    });
  }
}
