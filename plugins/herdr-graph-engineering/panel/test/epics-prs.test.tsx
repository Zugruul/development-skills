// The pull requests of a task on the epics screen (its marker, its lines, the link), and the details
// that open on this screen: the keys, the clicks, Esc, the list beside or above them; with golden files
// at 48 and 110 columns (UPDATE_GOLDENS=1 writes them again). Every name is invented.
import assert from 'node:assert/strict';
import {mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {fileURLToPath} from 'node:url';
import {after, test} from 'node:test';
import {render} from 'ink-testing-library';
import {prLabel} from '../src/model/derive.js';
import {epicCursorIndex, groupOf, type EpicItem} from '../src/model/epics.js';
import {lineText} from '../src/model/lines.js';
import {createRowsCache} from '../src/model/rows-cache.js';
import type {Lane, ViewSnapshot} from '../src/model/types.js';
import {mockEffects} from '../src/source/effects.js';
import {readEpicsFolds, writeEpicsFolds} from '../src/source/ui-state.js';
import {MockSource} from '../src/source/view-source.js';
import {contextFor, type FullContext} from '../src/state/context.js';
import {INITIAL as START, interactiveAt, update, type Effect, type PanelState} from '../src/state/hit.js';
// the card starts folded (collapsed-default.test.tsx); these tests read it open
const INITIAL = {...START};
import type {Intent} from '../src/state/intent.js';
import {createStore} from '../src/state/store.js';
import {App} from '../src/ui/App.js';
import {epic, GARDEN, lane, LANES, lanesOf, ref, ROOT, SNAP, snapOf} from './epics-fixture.js';

type Pr = Lane['prs'][number];
const pr = (number: number, extra: Partial<Pr> = {}, repo = 'acme/garden'): Pr =>
  ({number, url: `https://github.com/${repo}/pull/${number}`, state: 'OPEN', isDraft: false, reviewDecision: '', mergedAt: null, checks: null, headRefOid: 'abc', ...extra});
const PRS = [pr(712, {isDraft: true, checks: 'pending'}), pr(715, {state: 'MERGED'})];
const withPrs = (prs: readonly Pr[], name = 'paint-fence'): ViewSnapshot => snapOf(GARDEN, LANES.map((l) => (l.lane === name ? {...l, prs} : l)));
const RICH = withPrs(PRS);
const ctxOf = (state: PanelState, snap = RICH, columns = 110, rows = 50): FullContext =>
  contextFor(state, {snap, lanes: lanesOf(snap.lanes), columns, paneRows: rows, listWidth: columns - 2, rowsFor: createRowsCache()});
const act = (state: PanelState, intent: Intent, snap = RICH, columns = 110, rows = 50): [PanelState, Effect | null] => update(state, intent, ctxOf(state, snap, columns, rows));
const ON: PanelState = {...INITIAL, screen: 'epics'};
const itemsOf = (state: PanelState, snap = RICH): readonly EpicItem[] => ctxOf(state, snap).epics?.items ?? [];
const at = (state: PanelState, snap = RICH): string | undefined => itemsOf(state, snap)[epicCursorIndex(itemsOf(state, snap), state.epicsCursor)]?.id;
const FENCE = `t:${ROOT}#paint-fence`;
const YARD = `t:${ROOT}#sweep-yard`;
const prId = (p: Pr): string => `p:${ROOT}#paint-fence:${p.url}`;
function on(id: string, base: PanelState = ON, snap = RICH): PanelState {
  const items = itemsOf(base, snap);
  const i = items.findIndex((x) => x.id === id);
  assert.ok(i >= 0, `no row ${id}`);
  const item = items[i] as EpicItem;
  return {...base, epicsCursor: {id, group: groupOf(item), at: i, ...(item.kind === 'pr' ? {task: item.task.id} : {})}};
}
const UNFOLDED: PanelState = {...ON, epicsFolds: new Set(['+t:garden#paint-fence'])};
const textOf = (state: PanelState, snap = RICH, columns = 110): string[] => (ctxOf(state, snap, columns).epicsDrawn ?? []).map((l) => lineText(l).trimEnd());
/** The pane line and column of a text of the list. */
function place(state: PanelState, text: string, part = text, snap = RICH, columns = 110, rows = 50): {line: number; col: number} {
  const ctx = ctxOf(state, snap, columns, rows);
  const i = (ctx.epicsDrawn ?? []).findIndex((l) => lineText(l).includes(text));
  assert.ok(i >= 0, `no ${text}`);
  return {line: ctx.layout.listTop - (ctx.epics?.top ?? 0) + i, col: lineText(ctx.epicsDrawn?.[i] ?? []).indexOf(part)};
}
const click = (state: PanelState, text: string, part = text, snap = RICH, columns = 110, rows = 50): [PanelState, Effect | null] =>
  act(state, {type: 'click', ...place(state, text, part, snap, columns, rows)}, snap, columns, rows);
const OPEN_URL = {type: 'openUrl', url: PRS[0]?.url};

// ---- the lines ----

test('a task with pull requests has a marker and is closed; one with none has no marker and the same column', () => {
  for (const columns of [48, 110]) {
    const lines = textOf(ON, RICH, columns);
    const fence = lines.find((l) => l.includes('! paint-fence')) ?? '';
    const yard = lines.find((l) => l.includes('● sweep-yard')) ?? '';
    assert.match(fence, /^ {2}▸ ! paint-fence/);
    assert.match(yard, /^ {4}● sweep-yard/);
    assert.equal(fence.indexOf('paint-fence'), yard.indexOf('sweep-yard'));
    assert.ok(!lines.some((l) => l.includes('● #712')), 'no line of a pull request while folded');
    assert.match(fence, /#712 #715/, 'the PRs column names them');
  }
});

test('open: one line for each pull request, in the order of the lane, with the label of control', () => {
  for (const columns of [48, 110]) {
    const lines = textOf(UNFOLDED, RICH, columns);
    const i = lines.findIndex((l) => l.includes('▾ ! paint-fence'));
    assert.deepEqual(lines.slice(i + 1, i + 3), PRS.map((p) => `      ● ${prLabel(p)}`));
  }
});

test('the repository shows only for another repository than the one of the lane, or for two equal numbers', () => {
  const labels = (prs: readonly Pr[]): string[] => itemsOf(UNFOLDED, withPrs(prs)).flatMap((i) => (i.kind === 'pr' ? [i.label.split(' ')[0] ?? ''] : []));
  const mentioned = (n: number, repo: string): Pr => { const {headRefOid: _oid, ...rest} = pr(n, {}, repo); return rest; };
  assert.deepEqual(labels([pr(1), pr(2)]), ['#1', '#2']);
  assert.deepEqual(labels([pr(1, {}, 'acme/other-name')]), ['#1'], 'the folder has another name than the repository');
  assert.deepEqual(labels([pr(1), mentioned(2, 'acme/shed')]), ['#1', 'shed#2']);
  assert.deepEqual(labels([pr(1), mentioned(1, 'acme/shed')]), ['garden#1', 'shed#1']);
  assert.deepEqual(labels([pr(1), mentioned(2, 'zen/garden')]), ['#1', 'zen/garden#2']);
  assert.deepEqual(labels([mentioned(3, 'acme/shed')]), ['shed#3'], 'a review of another repository');
  assert.deepEqual(labels([mentioned(3, 'acme/garden')]), ['#3']);
});

// ---- the fold ----

test('→ ← Space and a click on the marker open and close; ← on a closed task goes to its epic; the fold is saved', () => {
  const start = on(FENCE);
  for (const intent of [{type: 'fold', open: true}, {type: 'fold', open: null}] as const) {
    const [next, effect] = act(start, intent);
    assert.deepEqual(effect, {type: 'saveEpicsFold', folds: ['+t:garden#paint-fence']});
    assert.equal(at(next), FENCE);
    const [shut, saved] = act(next, {type: 'fold', open: intent.open === true ? false : null});
    assert.deepEqual([saved, at(shut)], [{type: 'saveEpicsFold', folds: []}, FENCE]);
  }
  assert.deepEqual(act(start, {type: 'fold', open: false})[1], {type: 'saveEpicsFold', folds: ['-e:fence']});
  const [clicked] = click(ON, '▸ ! paint-fence', '▸');
  assert.deepEqual([[...clicked.epicsFolds], at(clicked), clicked.inPlace], [['+t:garden#paint-fence'], FENCE, null]);
  assert.equal(act(on(prId(PRS[1] as Pr), UNFOLDED), {type: 'fold', open: false})[0].epicsFolds.size, 0, '← on a pull request closes its task');
});

test('the fold stays after a restart and a refresh; the cursor stays on its row, then goes to the task', () => {
  const dir = mkdtempSync(join(tmpdir(), 'panel-epics-prs-'));
  after(() => rmSync(dir, {recursive: true, force: true}));
  writeEpicsFolds(join(dir, 'ui.json'), [...UNFOLDED.epicsFolds]);
  assert.deepEqual(readEpicsFolds(join(dir, 'ui.json')), UNFOLDED.epicsFolds);
  const state = on(prId(PRS[1] as Pr), UNFOLDED);
  assert.equal(at(state, withPrs([pr(700), ...PRS])), prId(PRS[1] as Pr));
  assert.equal(at(state, withPrs([pr(700)])), FENCE);
});

test('a fold of a task that is gone does not stay in the saved folds; under a filter nothing is dropped', () => {
  const state: PanelState = {...on('e:beds'), epicsFolds: new Set(['+t:garden#gone', '+t:garden#paint-fence'])};
  assert.deepEqual([...act(state, {type: 'activate'})[0].epicsFolds], ['+t:garden#paint-fence', '-e:beds']);
  const filtered: PanelState = {...state, filter: 'raised', epicsCursor: null};
  assert.ok(act(filtered, {type: 'fold', open: false})[0].epicsFolds.has('+t:garden#gone'));
});

test('- and + leave the pull requests as they are; the cursor of a pull request goes to its epic', () => {
  const [shut] = act(on(prId(PRS[0] as Pr), UNFOLDED), {type: 'foldGroup', section: null, open: false});
  assert.equal(at(shut), 'e:fence');
  assert.ok(shut.epicsFolds.has('+t:garden#paint-fence'));
  assert.equal(at(act(on(prId(PRS[0] as Pr), UNFOLDED), {type: 'foldGroup', section: null, open: true})[0]), prId(PRS[0] as Pr));
});

// ---- the link ----

test('Enter, o and a click on the number open the pull request; a move, a hover and a click beside it open nothing', () => {
  const state = on(prId(PRS[0] as Pr), UNFOLDED);
  for (const type of ['activate', 'openPr'] as const) assert.deepEqual(act(state, {type})[1], OPEN_URL);
  const [picked, effect] = click(UNFOLDED, '● #712', '#712');
  assert.deepEqual([effect, at(picked), picked.inPlace, picked.screen], [OPEN_URL, prId(PRS[0] as Pr), null, 'epics']);
  const [beside, none] = click(UNFOLDED, '● #712', 'draft');
  assert.deepEqual([none, at(beside)], [null, prId(PRS[0] as Pr)]);
  assert.equal(act(on(FENCE, UNFOLDED), {type: 'move', delta: 1})[1], null);
  const p = place(UNFOLDED, '● #712', '#712');
  const [over, nothing] = act(UNFOLDED, {type: 'hover', ...p});
  assert.deepEqual([over.hoverLink, over.pointer, nothing], [PRS[0]?.url, 'pointer', null]);
});

test('the keys of a task act from its pull request line too', () => {
  const state = on(prId(PRS[1] as Pr), UNFOLDED);
  const [, focus] = act(state, {type: 'goTo'});
  assert.equal(focus?.type === 'focusAgent' ? focus.lane.lane : '', 'paint-fence');
  assert.equal(act(state, {type: 'answer'})[0].popup?.kind, 'answer');
  assert.deepEqual(act(state, {type: 'openPr'})[1], {type: 'openUrl', url: PRS[1]?.url});
});

// ---- the second click ----

test('a click on the marker or on a number is never the first click of a second click', () => {
  const [marker] = click(ON, '▸ ! paint-fence', '▸');
  const [first] = click(marker, '! paint-fence', 'paint-fence');
  assert.deepEqual([first.inPlace, at(first)], [null, FENCE], 'it only selects');
  assert.equal(click(first, '! paint-fence', 'paint-fence')[0].inPlace?.key, `${ROOT}#paint-fence`, 'the second click opens');
  const [number] = click(UNFOLDED, '● #712', '#712');
  const [beside, none] = click(number, '● #712', 'draft');
  assert.equal(none, null);
  assert.deepEqual(click(beside, '● #712', 'draft')[1], OPEN_URL);
  // also the marker of an epic
  const [epicShut] = click(ON, '▾ New fence', '▾');
  assert.deepEqual([...click(epicShut, '▸ New fence', 'New')[0].epicsFolds], ['-e:fence']);
});

// ---- the details ----

const CONTROL: PanelState = {...ON, mode: 'detail', cursorId: `L${ROOT}#sweep-yard`, tab: 'report', detailScroll: 4, station: 2, fileCursor: 1, scroll: 3};

test('the details open beside the list (wide) or under it (narrow); the selected row stays in view; Esc gives all back', () => {
  for (const [columns, rows] of [[110, 50], [110, 24], [48, 50], [48, 30]] as const) {
    const start = act(on(YARD, CONTROL), {type: 'move', delta: 0}, RICH, columns, rows)[0];
    const [open, effect] = act(start, {type: 'activate'}, RICH, columns, rows);
    assert.deepEqual([effect, open.screen, open.tab, open.detailScroll, open.station, open.cursorId], [null, 'epics', 'graph', 0, 0, CONTROL.cursorId]);
    const ctx = ctxOf(open, RICH, columns, rows);
    const e = ctx.epics;
    assert.ok(ctx.layout.detail && e);
    assert.equal(ctx.layout.detail.left > 0, columns === 110);
    const i = epicCursorIndex(e.items, open.epicsCursor);
    assert.ok((e.itemLines[i] ?? -1) >= e.top && (e.itemLast[i] ?? 99) < e.top + e.rows, `${columns}x${rows}: the row is in view`);
    for (const l of ctx.epicsDrawn ?? []) assert.ok(lineText(l).length <= ctx.layout.listWidth);
    const [shut, none] = act(open, {type: 'back'}, RICH, columns, rows);
    assert.deepEqual([shut, none], [start, null], 'the same row, scroll and folds, and the details of control as before');
  }
});

test('the keys of the details act as on control: tabs, scroll, the answer, zoom; the list and the screen stay', () => {
  const open = act(on(FENCE, CONTROL), {type: 'activate'})[0];
  const [tab] = act(open, {type: 'tabTo', tab: 'info'});
  assert.deepEqual([tab.tab, tab.screen, at(tab)], ['info', 'epics', FENCE]);
  assert.ok((act(tab, {type: 'edge', to: 'last'}, RICH, 110, 24)[0]).detailScroll > 0, 'the detail scrolls');
  assert.equal(at(act(tab, {type: 'move', delta: 1})[0]), FENCE, 'the cursor of the list does not move');
  assert.equal(act(open, {type: 'answer'})[0].popup?.kind, 'answer');
  assert.deepEqual(act(open, {type: 'openPr'})[1], OPEN_URL);
  const [zoomed] = act(open, {type: 'zoom'}, RICH, 48);
  assert.deepEqual([zoomed.zoom, ctxOf(zoomed, RICH, 48).layout.listRows], [true, 0]);
  const [back] = act(zoomed, {type: 'back'}, RICH, 48);
  assert.deepEqual([back.zoom, back.inPlace?.key], [false, `${ROOT}#paint-fence`]);
});

test('clicks: a tab of the details; another task; a marker and an epic leave the details', () => {
  for (const columns of [110, 48]) {
    const open = act(on(FENCE), {type: 'activate'}, RICH, columns)[0];
    const d = ctxOf(open, RICH, columns).layout.detail;
    assert.ok(d);
    const tabs = Array.from({length: d.width}, (_, x) => act(open, {type: 'click', line: d.top + 1, col: d.left + x}, RICH, columns)[0].tab);
    assert.ok(new Set(tabs).size > 2, 'the tabs take clicks');
    assert.equal(click(open, 'New fence', 'New fence', RICH, columns)[0].inPlace?.key, open.inPlace?.key);
    const [marker] = click(open, '! paint-fence', '▸', RICH, columns);
    assert.deepEqual([marker.epicsFolds.size, marker.inPlace], [1, open.inPlace]);
  }
  const open = act(on(FENCE), {type: 'activate'})[0];
  const [other] = click(open, '● sweep-yard', 'sweep-yard');
  assert.deepEqual([other.inPlace?.key, at(other)], [`${ROOT}#sweep-yard`, YARD]);
  assert.equal(act(other, {type: 'back'})[0].inPlace, null);
});

test('s in the details: the hand-over asks twice, then it is sent', () => {
  const snap = snapOf({epics: [epic('a', 'Apples', [ref('pick', 'landable')])]}, [lane('pick', 'landable', {prs: [pr(7)], next_step: {station: 'merge', kind: 'post', waits_for: 'you: auto-merge is off'}})]);
  const open = act(on(`t:${ROOT}#pick`, ON, snap), {type: 'activate'}, snap)[0];
  const [armed, none] = act(open, {type: 'start'}, snap);
  assert.deepEqual([none, armed.cardArmed?.act], [null, 'approve']);
  assert.equal(act(armed, {type: 'back'}, snap)[0].inPlace?.key, `${ROOT}#pick`, 'Esc only disarms');
  assert.equal(act(armed, {type: 'start'}, snap)[1]?.type, 'startItem');
});

test('a task that is in the closed list opens its details; one with no data says why; a lane that goes away closes them', () => {
  const closed = withPrs([]).lanes.map((l) => (l.lane === 'sweep-yard' ? lane('sweep-yard', 'closed', {closed: '2026-03-20T00:00:00Z', prs: PRS}) : l));
  const snap = {...RICH, lanes: closed};
  const [open] = act(on(YARD, ON, snap), {type: 'activate'}, snap);
  assert.equal(ctxOf(open, snap).detailLane?.section, 'closed');
  assert.equal(act(on(YARD, ON, snap), {type: 'fold', open: true}, snap)[0].epicsFolds.size, 1, 'and its pull requests');
  const gone = {...RICH, lanes: LANES.filter((l) => l.lane !== 'sweep-yard')};
  const [same] = act(on(YARD, ON, gone), {type: 'activate'}, gone);
  assert.deepEqual([same.inPlace, same.message], [null, 'sweep-yard: the panel has no data of this task yet']);
  const store = createStore(open, (s) => ctxOf(s, gone), mockEffects, undefined, {update});
  store.reconcile(gone);
  assert.deepEqual([store.getState().inPlace, store.getState().message], [null, 'sweep-yard was cleared: its details closed']);
});

test('another top tab closes the details and control is as it was', () => {
  const open = act(on(FENCE, CONTROL), {type: 'activate'})[0];
  const [control] = act(open, {type: 'screen', screen: 'control'});
  assert.deepEqual([control.screen, control.mode, control.tab, control.detailScroll, control.inPlace, control.cursorId], ['control', 'detail', 'report', 4, null, CONTROL.cursorId]);
  const {epics: _epics, ...none} = RICH;
  const [left] = act(open, {type: 'help'}, none);
  assert.deepEqual([left.screen, left.inPlace?.key], ['epics', open.inPlace?.key], 'the last epic went away: the details stay');
});

test('the pointer is a hand on the marker, the number and the tabs of the details', () => {
  const open = act(on(FENCE, UNFOLDED), {type: 'activate'})[0];
  const ctx = ctxOf(open);
  for (const p of [place(open, '▾ ! paint-fence', '▾'), place(open, '● #712', '#712'), {line: (ctx.layout.detail?.top ?? 0) + 1, col: (ctx.layout.detail?.left ?? 0) + 14}]) assert.equal(interactiveAt(open, p.line, p.col, ctx), true);
});

// ---- the empty line between two epics ----

test('each line under the mouse is the line on screen, scrolled and with the details open; an empty line takes no click', () => {
  for (const [columns, rows] of [[110, 24], [48, 30]] as const) {
    const top = ctxOf(UNFOLDED, RICH, columns, rows).epics;
    assert.ok(top && top.total > top.rows, 'the list scrolls');
    const scrolled = [0, 1, 5, top.total - top.rows].map((epicsScroll): PanelState => ({...on(YARD, UNFOLDED), epicsScroll}));
    const open = [FENCE, YARD, `t:${ROOT}#dig-pond`].map((id) => act(on(id, UNFOLDED), {type: 'activate'}, RICH, columns, rows)[0]);
    let gaps = 0;
    for (const state of [...scrolled, ...open]) {
      const ctx = ctxOf(state, RICH, columns, rows);
      const e = ctx.epics;
      assert.ok(e);
      // a list that scrolls keeps its last line for its position
      for (let r = 0; r < e.rows - 1; r += 1) {
        const drawn = lineText(ctx.epicsDrawn?.[e.top + r] ?? []);
        const i = e.itemLines.findIndex((l, n) => l <= e.top + r && e.top + r <= (e.itemLast[n] ?? -1));
        const [next, effect] = act(state, {type: 'click', line: ctx.layout.listTop + r, col: 12}, RICH, columns, rows);
        if (drawn.trim() === '') {
          gaps += 1;
          assert.equal(i, -1);
          assert.deepEqual([next, effect], [state, null], 'nothing changes');
        } else if (i >= 0 && e.items[i]?.id !== at(state) && e.items[i]?.kind !== 'pr') assert.equal(at(next), e.items[i]?.id, drawn);
      }
    }
    assert.ok(gaps > 0);
  }
});

test('↑ ↓ go from the last row of an epic to the next epic, over the empty line', () => {
  const [down] = act(on(`t:${ROOT}#fill-beds`), {type: 'move', delta: 1});
  assert.equal(at(down), 'e:fence');
  assert.equal(at(act(down, {type: 'move', delta: -1})[0]), `t:${ROOT}#fill-beds`);
});

// ---- the golden files: the App at 48 and 110 columns ----

const GOLDEN_DIR = fileURLToPath(new URL('../test/goldens/epics/', import.meta.url));
const plain = (s: string | undefined): string => (s ?? '').replace(/\x1b\[[0-9;]*m/g, '').replace(/\x1b\]8;;[^\x07\x1b]*(\x07|\x1b\\)/g, '');
const tick = (): Promise<void> => new Promise((r) => setTimeout(r, 30));
for (const columns of [48, 110]) {
  for (const what of ['prs', 'details'] as const) {
    test(`golden: ${what} at ${columns} columns`, async () => {
      const app = render(<App source={new MockSource(RICH)} effects={mockEffects} size={{columns, rows: 44}} initial={on(FENCE, UNFOLDED)} mouse={false} />);
      await tick();
      if (what === 'details') { app.stdin.write('\r'); await tick(); app.stdin.write('4'); await tick(); }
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
