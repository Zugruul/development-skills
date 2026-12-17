// The data tab of a monitor's details: the charts of the data pane for that monitor alone, its reader
// (nothing is read while the tab is closed), the window key and the tab of other lanes. Golden files at
// 48 and 110 columns (UPDATE_GOLDENS=1 writes them again). Every name is invented.
import assert from 'node:assert/strict';
import {appendFileSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {fileURLToPath} from 'node:url';
import {after, test} from 'node:test';
import {render} from 'ink-testing-library';
import {NO_DATA, type TabData} from '../src/model/data-tab.js';
import {gridLines} from '../src/model/data-view.js';
import {detailLines} from '../src/model/detail-lines.js';
import {laneKey} from '../src/model/derive.js';
import {lineText} from '../src/model/lines.js';
import {createRowsCache} from '../src/model/rows-cache.js';
import {tabSegments} from '../src/model/targets-cells.js';
import {historyFrom} from '../src/model/stream-history.js';
import type {Lane} from '../src/model/types.js';
import {mockEffects} from '../src/source/effects.js';
import {LaneStreams} from '../src/source/lane-streams.js';
import {mockStreamLanes} from '../src/source/mock-streams.js';
import {MockSource} from '../src/source/view-source.js';
import {contextFor} from '../src/state/context.js';
import {INITIAL as START, update, type PanelState} from '../src/state/hit.js';
// the card starts folded (collapsed-default.test.tsx); these tests read it open
const INITIAL = {...START, cardOpen: true};
import type {Intent} from '../src/state/intent.js';
import {App} from '../src/ui/App.js';
import {GARDEN, LANES, lanesOf, monitor, MONITORS, NOW, ROOT, snapOf} from './epics-fixture.js';

process.env['TZ'] = 'UTC'; // the charts name local times
const root = mkdtempSync(join(tmpdir(), 'data-tab-'));
after(() => rmSync(root, {recursive: true, force: true}));
const sleep = (ms: number): Promise<void> => new Promise((r) => setTimeout(r, ms));
const until = async (ok: () => boolean): Promise<void> => { for (let i = 0; i < 100 && !ok(); i += 1) await sleep(20); assert.ok(ok()); };
const T = Date.parse(NOW);
const SOIL = MONITORS[0] as Lane;
const SNAP = snapOf(GARDEN, [...LANES, ...MONITORS]);
const DATA = {...(mockStreamLanes(T)[0] as NonNullable<ReturnType<typeof mockStreamLanes>[0]>), lane: 'watch-soil'};
const FULL: TabData = {key: laneKey(SOIL), data: DATA, at: T};
const text = (streams: TabData | null | undefined, width = 108, extra = {}): string[] => detailLines(SOIL, 'data', NOW, width, 0, {height: 30, streams, ...extra}).map((l) => lineText(l).trimEnd());

test('the cards are those of the data pane on the tab of this monitor', () => {
  for (const width of [61, 130]) {
    const pane = gridLines([DATA, {...DATA, lane: 'other'}], {tab: 'watch-soil', focus: -1, zoom: false, windowMs: 3_600_000, filter: '', minLevel: 'debug', follow: true, rowScroll: 0}, T, width, 30);
    const mine = text(FULL, width, {dataWindowMs: 3_600_000});
    assert.match(mine[0] ?? '', /^watch-soil · 8 streams · updated 12:00/);
    assert.equal(mine[1], 'window 1h · w changes it');
    assert.deepEqual(mine.slice(3), pane.lines.slice(0, -1).map((l) => lineText(l).trimEnd().replace('  [see all]', '')));
  }
});

test('no data, not read yet, protected: one line each, and no key of the data pane is named', () => {
  assert.deepEqual(text(undefined), [NO_DATA]);
  assert.deepEqual(text({...FULL, data: {...DATA, streams: []}}), [NO_DATA]);
  assert.ok(NO_DATA.length <= 46);
  assert.deepEqual(text(null), ['reading its data streams …']);
  assert.deepEqual(text({...FULL, key: 'another'}), ['reading its data streams …']);
  const secret = {...historyFrom('keys', {t: 'meta', kind: 'kv', title: 'Keys', created: 1}, {t: 'kv', ts: T, items: {gate: 'open sesame'}}, []), protection: {cls: 'protected', tags: ['PII']}} as TabData['data']['streams'][number];
  const locked = text({...FULL, data: {...DATA, streams: [secret]}}).join('\n');
  assert.match(locked, /protected \(PII\) · locked here/);
  assert.doesNotMatch(locked, /sesame/);
  assert.doesNotMatch(text(FULL, 46).join('\n'), /Enter zooms|see all|pane narrow/);
});

const ctxOf = (state: PanelState, streams: TabData | null = FULL, columns = 110) =>
  contextFor(state, {snap: SNAP, lanes: lanesOf(SNAP.lanes), columns, paneRows: 44, listWidth: columns - 2, rowsFor: createRowsCache(), streams});
const act = (state: PanelState, intent: Intent, columns = 110): PanelState => update(state, intent, ctxOf(state, FULL, columns))[0];
const OPEN: PanelState = {...INITIAL, cursorId: `L${laneKey(SOIL)}`, mode: 'detail', tab: 'data'};

test('7 and Tab reach the tab of a monitor; another lane has no such tab and shows its graph', () => {
  assert.equal(act({...OPEN, mode: 'list', tab: 'graph'}, {type: 'tabTo', tab: 'data'}).tab, 'data');
  assert.equal(act({...OPEN, tab: 'standup'}, {type: 'tab', delta: 1}).tab, 'data');
  assert.equal(act(OPEN, {type: 'tab', delta: 1}).tab, 'graph');
  const yard: PanelState = {...OPEN, cursorId: `L${ROOT}#sweep-yard`};
  assert.match(act({...yard, tab: 'info'}, {type: 'tabTo', tab: 'data'}).message, /only a monitor/);
  assert.equal(act({...yard, tab: 'standup'}, {type: 'tab', delta: 1}).tab, 'graph');
  assert.equal(ctxOf(yard).detailState.tab, 'graph', 'the cursor came from a monitor');
  assert.equal(ctxOf(yard).dataLane, null);
});

test('w steps the window; the keys of the detail scroll; only a tab on screen wants the streams', () => {
  const windows = [];
  let s = OPEN;
  for (let i = 0; i < 4; i += 1) { s = act(s, {type: 'why'}); windows.push(s.dataWindowMs); }
  assert.deepEqual(windows, [300_000, 3_600_000, 86_400_000, Number.POSITIVE_INFINITY]);
  assert.equal(act(OPEN, {type: 'move', delta: 1}).detailScroll, 1);
  assert.ok(act(OPEN, {type: 'edge', to: 'last'}).detailScroll > 10);
  assert.equal(ctxOf(OPEN).dataLane?.lane, 'watch-soil');
  assert.equal(ctxOf({...OPEN, tab: 'info'}).dataLane, null);
  assert.equal(ctxOf({...OPEN, mode: 'list'}, FULL, 48).dataLane, null, 'a narrow list has no preview');
  assert.equal(ctxOf({...OPEN, screen: 'epics'}).dataLane, null, 'the hidden detail of control');
});

test('on the epics screen: w, Tab, a click on the name; a task selected after it shows its graph', () => {
  const list = act({...INITIAL, screen: 'epics'}, {type: 'edge', to: 'first'});
  const open = act(list, {type: 'tabTo', tab: 'data'});
  assert.equal(ctxOf(open).dataLane?.lane, 'watch-soil');
  assert.equal(act(open, {type: 'why'}).dataWindowMs, 300_000);
  assert.equal(act(open, {type: 'edge', to: 'last'}).detailScroll > 10, true);
  const graph = act(open, {type: 'tab', delta: 1});
  assert.deepEqual([graph.tab, graph.screen, ctxOf(graph).dataLane], ['graph', 'epics', null]);
  const d = ctxOf(graph).layout.detail!;
  const tabs = tabSegments(SOIL, 'graph', d.width).map((x) => x.text).join('');
  assert.equal(act(graph, {type: 'click', line: d.top + 1, col: d.left + tabs.indexOf('dat')}).tab, 'data');
  const c = ctxOf(open);
  const y = (c.epicsDrawn ?? []).findIndex((l) => lineText(l).includes('● fill-beds'));
  const task = act(open, {type: 'click', line: c.layout.listTop + y, col: 8});
  assert.equal(ctxOf(task).detailLane?.lane, 'fill-beds');
  assert.equal(ctxOf(task).detailState.tab, 'graph');
  assert.equal(ctxOf(task).dataLane, null);
  assert.equal(act(task, {type: 'tab', delta: 1}).tab, 'report');
});

test('a click on the [report] of a log line opens its file', () => {
  const log = historyFrom('notes', {t: 'meta', kind: 'log', title: 'Notes', created: 1}, null, [{t: 'log', ts: T, level: 'info', src: '', msg: 'dry soil · report: /tmp/garden/soil.md'}]);
  const streams = {...FULL, data: {...DATA, streams: [log]}};
  const c = ctxOf(OPEN, streams);
  const d = c.layout.detail!;
  const lines = detailLines(SOIL, 'data', NOW, d.width, 0, {height: d.height - 4, streams}).map(lineText);
  const y = lines.findIndex((l) => l.includes('[report]'));
  const [, effect] = update(OPEN, {type: 'click', line: d.top + 3 + y, col: d.left + (lines[y] ?? '').indexOf('[report]')}, c);
  assert.deepEqual(effect, {type: 'openUrl', url: '/tmp/garden/soil.md'});
});

test('the reader: that monitor only, after a rest, with new records, and nothing once the tab is closed', async () => {
  const mine = monitor('watch-soil', 0, {lane_file: `${root}/herdr-graph/watch-soil.yaml`});
  const put = (name: string, msg: string): void => {
    const dir = join(root, 'herdr-graph', 'streams', 'lanes', name, 's', 'notes');
    mkdirSync(dir, {recursive: true});
    appendFileSync(join(dir, 'active.jsonl'), `${JSON.stringify({t: 'log', ts: T, level: 'info', msg})}\n`);
  };
  put('watch-soil', 'dry');
  put('watch-rain', 'wet');
  const s = new LaneStreams({watch: false, pollMs: 30, restMs: 20, gapMs: 10});
  const logs = (): string[] => (s.current()?.data.streams ?? []).flatMap((h) => h.logs.map((e) => e.msg));
  let calls = 0;
  s.subscribe(() => { calls += 1; });
  await sleep(60);
  assert.equal(s.current(), null);
  s.want(mine);
  s.want(null);
  await sleep(60);
  assert.equal(calls, 0, 'a monitor that the cursor passed is not read');
  s.want(mine);
  await until(() => logs().join() === 'dry');
  put('watch-soil', 'drier');
  await until(() => logs().join() === 'dry,drier');
  s.want(null);
  const before = calls;
  put('watch-soil', 'dust');
  await sleep(120);
  assert.equal(calls, before);
  assert.equal(s.current(), null);
  s.want({...mine, lane: '../watch-rain'});
  await sleep(60);
  assert.equal(s.current(), null, 'a name that is no lane name is no folder');
});

const GOLDEN_DIR = fileURLToPath(new URL('../test/goldens/data-tab/', import.meta.url));
const plain = (s: string | undefined): string => (s ?? '').replace(/\x1b\[[0-9;]*m/g, '').replace(/\x1b\]8;;[^\x07\x1b]*(\x07|\x1b\\)/g, '');
const FEW = {...FULL, data: {...DATA, streams: DATA.streams.filter((h) => ['latency', 'codes', 'events'].includes(h.id))}};
for (const columns of [48, 110]) {
  for (const [what, streams, screen] of [['data', FEW, 'control'], ['none', {...FULL, data: {...DATA, streams: []}}, 'control'], ['epics', FEW, 'epics']] as const) {
    test(`golden: ${what} at ${columns} columns`, async () => {
      const wanted: (string | undefined)[] = [];
      const feed = {want: (l: Lane | null) => { wanted.push(l?.lane); }, subscribe: () => () => {}, current: () => streams as TabData};
      const app = render(<App source={new MockSource(SNAP)} effects={mockEffects} size={{columns, rows: 50}} initial={{screen, cursorId: `L${laneKey(SOIL)}`}} mouse={false} streams={feed} />);
      await sleep(40);
      assert.deepEqual(wanted, [undefined], 'closed: no stream is wanted');
      for (const k of screen === 'epics' ? ['g', '7'] : ['7']) { app.stdin.write(k); await sleep(40); }
      assert.equal(wanted.at(-1), 'watch-soil');
      const got = `${plain(app.lastFrame()).split('\n').slice(0, -1).map((l) => l.trimEnd()).join('\n')}\n`;
      app.stdin.write('4');
      await sleep(40);
      assert.equal(wanted.at(-1), undefined, 'another tab: closed again');
      app.unmount();
      for (const l of got.split('\n')) assert.ok(l.length <= columns, l);
      const file = `${GOLDEN_DIR}${what}-${columns}.txt`;
      if (process.env['UPDATE_GOLDENS']) { mkdirSync(GOLDEN_DIR, {recursive: true}); writeFileSync(file, got); }
      assert.equal(got, readFileSync(file, 'utf8'));
    });
  }
}
