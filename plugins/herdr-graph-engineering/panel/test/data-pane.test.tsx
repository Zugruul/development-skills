// The data pane (plan section 1, "Layout of several streams" and "Keys inside the pane"; addendum: an
// All tab, then one tab per monitor). Text kinds: kv, table, log, md, progress, alert.
import assert from 'node:assert/strict';
import {test} from 'node:test';
import {render} from 'ink-testing-library';
import {applyLine, historyFrom, type StreamHistory} from '../src/model/stream-history.js';
import type {DataFeed, DataSnapshot, LaneData} from '../src/source/repo-streams.js';
import type {Selection} from '../src/source/select-source.js';
import {tabBar, tabNames} from '../src/model/data-view.js';
import {DataApp} from '../src/ui/DataApp.js';
import {settle as sleep} from './budget.js';

const strip = (s: string | undefined): string => (s ?? '').replace(/\x1b\[[0-9;]*m/g, '');
const T0 = Date.UTC(2026, 11, 4, 15, 0, 0);

class FakeFeed implements DataFeed {
  private subs = new Set<() => void>();
  order: string[] = [];
  constructor(private snap: DataSnapshot) {}
  current(): DataSnapshot { return this.snap; }
  subscribe(cb: () => void): () => void { this.subs.add(cb); return () => this.subs.delete(cb); }
  start(): void {}
  stop(): void {}
  setOrder(lanes: readonly string[]): void { this.order = [...lanes]; }
  shown: (readonly string[] | null)[] = [];
  setShown(lanes: readonly string[] | null): void { this.shown.push(lanes); }
  set(snap: DataSnapshot): void { this.snap = snap; for (const s of this.subs) s(); }
}
class FakeSelect {
  private cb: ((s: Selection | null) => void) | null = null;
  constructor(private sel: Selection | null) {}
  current(): Selection | null { return this.sel; }
  start(cb: (s: Selection | null) => void): void { this.cb = cb; }
  stop(): void {}
  set(sel: Selection): void { this.sel = sel; this.cb?.(sel); }
}

const logStream = (id: string, n = 3, extra: readonly object[] = []): StreamHistory => historyFrom(id, {kind: 'log', title: `${id} log`, created: T0},
  null, [...Array.from({length: n}, (_, i) => ({t: 'log', ts: T0 + i * 1000, level: i === 1 ? 'warn' : 'info', msg: i === 1 ? 'upstream timeout' : `request ${i} ok`})), ...extra]);
const kvStream = (id: string, created = T0): StreamHistory => historyFrom(id, {kind: 'kv', title: `${id} facts`, created}, {t: 'kv', ts: T0, items: {version: '1.4.2', replicas: '3/3'}}, []);
const tableStream = historyFrom('pods', {kind: 'table', title: 'Pods', created: T0 + 1}, {t: 'table', ts: T0, cols: ['pod', 'cpu'], rows: [['api-1', '120m'], ['api-2', '90m']]}, []);
const mdStream = historyFrom('notes', {kind: 'md', title: 'Rollout', created: T0 + 2}, {t: 'md', ts: T0, text: '## Rollout\n3 of 3 pods ready'}, []);
const progStream = historyFrom('mig', {kind: 'progress', title: 'Migration', created: T0 + 3}, {t: 'progress', ts: T0, done: 42, total: 100, label: 'migration'}, []);
const alertStream = historyFrom('alarms', {kind: 'alert', title: 'Alarms', created: T0 + 4}, null, [{t: 'alert', ts: T0, tone: 'red', text: '5xx above 1% for 5m'}]);

const lane = (name: string, streams: readonly StreamHistory[], extra: Partial<LaneData> = {}): LaneData =>
  ({lane: name, closed: false, gone: false, streams, dropped: 0, updated: T0, ...extra});
const SNAP: DataSnapshot = {lanes: [
  lane('mon', [kvStream('facts'), tableStream, mdStream, progStream, alertStream, logStream('api')], {dropped: 2}),
  lane('mon-b', [kvStream('b-facts')]),
]};

function app(opt: {columns?: number; rows?: number; lane?: string | null; select?: FakeSelect | null; feeds?: Record<string, FakeFeed>; onClose?: () => void; onOpen?: (path: string) => Promise<string>} = {}) {
  const feeds = opt.feeds ?? {'/r/a/.git': new FakeFeed(SNAP)};
  return render(<DataApp repo="/r/a/.git" feedFor={(r) => feeds[r] ?? new FakeFeed({lanes: []})} select={opt.select ?? null}
    initialLane={opt.lane === undefined ? 'mon' : opt.lane} size={{columns: opt.columns ?? 130, rows: opt.rows ?? 60}} onClose={opt.onClose ?? (() => {})} onOpen={opt.onOpen} />);
}
const frame = (r: ReturnType<typeof app>): string[] => strip(r.lastFrame()).split('\n');
const titleRow = (lines: readonly string[], title: string): number => lines.findIndex((l) => l.includes(title));

test('the tab bar: All, then one tab per monitor; the pane opens on the selected monitor', async () => {
  const r = app();
  await sleep(50);
  const top = frame(r)[0] ?? '';
  assert.match(top, /All/);
  assert.match(top, /\[mon\]/, `the selected monitor's tab is active: ${top}`);
  assert.match(top, /mon-b/);
  r.unmount();
});

test('no selected monitor: the pane opens on All, one section per monitor in lane order', async () => {
  const r = app({lane: null});
  await sleep(50);
  const lines = frame(r);
  assert.match(lines[0] ?? '', /\[All\]/);
  const a = lines.findIndex((l) => /── mon ·/.test(l));
  const b = lines.findIndex((l) => /── mon-b ·/.test(l));
  assert.ok(a > 0 && b > a, `sections in lane order:\n${lines.join('\n')}`);
  assert.match(lines[a] ?? '', /6 streams/);
  assert.match(lines[a] ?? '', /2 dropped/);
  r.unmount();
});

test('a lane that is not a monitor with data opens on All; a closed monitor\'s tab says (closed)', async () => {
  const feeds = {'/r/a/.git': new FakeFeed({lanes: [SNAP.lanes[0] as LaneData, lane('mon-b', [kvStream('b')], {closed: true})]})};
  const r = app({lane: 'work', feeds});
  await sleep(50);
  assert.match(frame(r)[0] ?? '', /\[All\]/);
  assert.match(frame(r)[0] ?? '', /mon-b \(closed\)/);
  r.unmount();
});

test('two streams a row at 120 columns or more, one at 60 to 119, and the narrow line under 60', async () => {
  for (const [columns, sameRow, narrow] of [[130, true, false], [90, false, false], [50, false, true]] as const) {
    const r = app({columns});
    await sleep(50);
    const lines = frame(r);
    const kv = titleRow(lines, 'facts facts');
    const table = titleRow(lines, 'Pods');
    assert.ok(kv > 0 && table > 0, `${columns}: both titles:\n${lines.join('\n')}`);
    assert.equal(kv === table, sameRow, `${columns} columns: the first two streams ${sameRow ? 'share' : 'do not share'} a row`);
    assert.equal(lines.some((l) => l.includes('pane narrow: Enter zooms a stream')), narrow, `${columns}: the narrow line`);
    r.unmount();
  }
});

test('the text kinds: kv, table, md, progress, alert and log', async () => {
  const r = app({columns: 130, rows: 80});
  await sleep(50);
  const all = frame(r).join('\n');
  assert.match(all, /version\s+1\.4\.2/);
  assert.match(all, /pod\s+cpu/);
  assert.match(all, /api-1\s+120m/);
  assert.match(all, /3 of 3 pods ready/);
  assert.match(all, /migration\s+█+░+\s+42%/);
  assert.match(all, /5xx above 1% for 5m/);
  assert.match(all, /warn\s+upstream timeout/);
  r.unmount();
});

test('j and k focus the next and previous stream, 1-9 focus stream N; Enter zooms it, Esc gives the grid back', async () => {
  const r = app({columns: 90, rows: 80});
  await sleep(50);
  assert.match(frame(r)[titleRow(frame(r), 'facts facts')] ?? '', /▸/, 'the first stream has the focus');
  r.stdin.write('j');
  await sleep(50);
  assert.match(frame(r)[titleRow(frame(r), 'Pods')] ?? '', /▸/, 'j: the second');
  r.stdin.write('k');
  await sleep(50);
  assert.match(frame(r)[titleRow(frame(r), 'facts facts')] ?? '', /▸/, 'k: back to the first');
  r.stdin.write('6');
  await sleep(50);
  assert.match(frame(r)[titleRow(frame(r), 'api log')] ?? '', /▸/, '6: the sixth');
  r.stdin.write('\r');
  await sleep(50);
  let lines = frame(r);
  assert.ok(lines.some((l) => l.includes('api log')), 'zoomed: the focused stream');
  assert.ok(!lines.some((l) => l.includes('Pods')), `zoomed: no other stream:\n${lines.join('\n')}`);
  r.stdin.write('\x1b');
  await sleep(120);
  lines = frame(r);
  assert.ok(lines.some((l) => l.includes('Pods')), 'Esc: the grid');
  r.unmount();
});

test('Tab and Shift+Tab, [ and ] move between tabs; 0 selects All; in All the focus crosses sections', async () => {
  const r = app({columns: 90, rows: 80});
  await sleep(50);
  r.stdin.write('\t');
  await sleep(50);
  assert.match(frame(r)[0] ?? '', /\[mon-b\]/, 'Tab: the next tab');
  r.stdin.write('[');
  await sleep(50);
  assert.match(frame(r)[0] ?? '', /\[mon\]/, '[: the previous tab');
  r.stdin.write(']');
  await sleep(50);
  r.stdin.write('\x1b[Z');
  await sleep(50);
  assert.match(frame(r)[0] ?? '', /\[mon\]/, '] then Shift+Tab: back');
  r.stdin.write('0');
  await sleep(50);
  assert.match(frame(r)[0] ?? '', /\[All\]/, '0: All');
  r.stdin.write('7');
  await sleep(50);
  assert.match(frame(r)[titleRow(frame(r), 'b-facts facts')] ?? '', /▸/, 'in All, 7 focuses the first stream of the second monitor');
  r.unmount();
});

test('log: / filters the text, L sets the lowest level, F turns follow off and on', async () => {
  const r = app({columns: 90, rows: 40});
  await sleep(50);
  r.stdin.write('6');
  r.stdin.write('\r');
  await sleep(50);
  r.stdin.write('/');
  await sleep(30);
  r.stdin.write('timeout');
  await sleep(30);
  r.stdin.write('\r');
  await sleep(50);
  let body = frame(r).join('\n');
  assert.match(body, /upstream timeout/);
  assert.doesNotMatch(body, /request 0 ok/, 'the filter hides other lines');
  r.stdin.write('/');
  await sleep(30);
  r.stdin.write('\x1b');
  await sleep(120);
  r.stdin.write('L');
  await sleep(30);
  r.stdin.write('L');
  await sleep(50);
  body = frame(r).join('\n');
  assert.match(body, /level ≥ warn/);
  assert.match(body, /upstream timeout/);
  assert.doesNotMatch(body, /request 2 ok/, 'info lines are under warn');
  r.stdin.write('F');
  await sleep(50);
  assert.match(frame(r).join('\n'), /follow off/);
  r.stdin.write('F');
  await sleep(50);
  assert.match(frame(r).join('\n'), /follow on/);
  r.unmount();
});

test('p pauses redraws (records still arrive); w steps the time window', async () => {
  const feed = new FakeFeed(SNAP);
  const r = app({feeds: {'/r/a/.git': feed}, columns: 90, rows: 80});
  await sleep(50);
  r.stdin.write('p');
  await sleep(50);
  assert.match(frame(r).join('\n'), /paused/);
  feed.set({lanes: [lane('mon', [kvStream('facts'), logStream('api', 3, [{t: 'log', ts: T0 + 9000, level: 'info', msg: 'arrived while paused'}])]), SNAP.lanes[1] as LaneData]});
  await sleep(50);
  assert.doesNotMatch(frame(r).join('\n'), /arrived while paused/);
  r.stdin.write('p');
  await sleep(50);
  assert.match(frame(r).join('\n'), /arrived while paused/, 'unpaused: what arrived is drawn');
  const w0 = /window (\S+)/.exec(frame(r).join('\n'))?.[1];
  r.stdin.write('w');
  await sleep(50);
  const w1 = /window (\S+)/.exec(frame(r).join('\n'))?.[1];
  assert.ok(w0 && w1 && w0 !== w1, `w steps the window: ${w0} → ${w1}`);
  r.unmount();
});

test('a lane switch: the graph panel\'s selection moves the pane to that monitor\'s tab, also in another repository', async () => {
  const sel = new FakeSelect({repo: '/r/a/.git', lane: 'mon', at: '2026-12-04T15:00:00Z'});
  const feeds = {
    '/r/a/.git': new FakeFeed(SNAP),
    '/r/b/.git': new FakeFeed({lanes: [lane('mon', [kvStream('only-in-b')])]}),
  };
  const r = app({select: sel, feeds, columns: 90});
  await sleep(50);
  r.stdin.write('0');
  await sleep(30);
  sel.set({repo: '/r/a/.git', lane: 'mon-b', at: '2026-12-04T15:01:00Z'});
  await sleep(50);
  assert.match(frame(r)[0] ?? '', /\[mon-b\]/, 'the selection change moves the tab, also over a tab picked by hand');
  sel.set({repo: '/r/b/.git', lane: 'mon', at: '2026-12-04T15:02:00Z'});
  await sleep(50);
  const all = frame(r).join('\n');
  assert.match(all, /only-in-b/, 'the other repository\'s lane');
  assert.doesNotMatch(all, /facts facts|Pods/, 'two repositories with the same lane name never mix');
  r.unmount();
});

test('D and x close the pane; ? shows the keys', async () => {
  let closed = 0;
  const r = app({onClose: () => { closed++; }});
  await sleep(50);
  r.stdin.write('?');
  await sleep(50);
  const help = frame(r).join('\n');
  assert.match(help, /Tab/);
  assert.match(help, /Enter/);
  assert.match(help, /close the pane/);
  r.stdin.write('?');
  await sleep(30);
  r.stdin.write('D');
  await sleep(30);
  r.stdin.write('x');
  await sleep(30);
  assert.equal(closed, 2);
  r.unmount();
});

test('the header names the monitor, its streams, the last update and the dropped records; no data says so', async () => {
  const r = app({columns: 90});
  await sleep(50);
  assert.match(frame(r)[1] ?? '', /mon · 6 streams · updated \d\d:\d\d · 2 dropped/);
  r.unmount();
  const e = app({feeds: {'/r/a/.git': new FakeFeed({lanes: []})}, lane: null});
  await sleep(50);
  assert.match(frame(e).join('\n'), /no data yet: a monitor pushes with monitor\.sh push/);
  e.unmount();
});

// ---- review round 1 ----

test('the pane opens on the monitor in its graph panel\'s selection file (the Herdr action gives no lane)', async () => {
  const sel = new FakeSelect({repo: '/r/a/.git', lane: 'mon-b', at: '2026-12-04T15:00:00Z'});
  const r = app({lane: null, select: sel});
  await sleep(50);
  assert.match(frame(r)[0] ?? '', /\[mon-b\]/, `the selected monitor's tab: ${frame(r)[0]}`);
  r.unmount();
});

test('a selection with no lane (no monitor selected in the graph panel): the pane opens on All with every monitor\'s data', async () => {
  // the pane starts in another repository (the Herdr action's cwd); the selection names the monitors' one
  const sel = new FakeSelect({repo: '/r/b/.git', lane: '', at: '2026-12-04T15:00:00Z'});
  const feeds = {'/r/a/.git': new FakeFeed({lanes: []}), '/r/b/.git': new FakeFeed(SNAP)};
  const r = app({lane: null, select: sel, feeds});
  await sleep(50);
  const lines = frame(r);
  assert.match(lines[0] ?? '', /\[All\]/, `All is the tab: ${lines[0]}`);
  assert.match(lines[0] ?? '', /mon-b/, `every monitor has its tab: ${lines[0]}`);
  assert.ok(lines.some((l) => /── mon ·/.test(l)) && lines.some((l) => /── mon-b ·/.test(l)), 'All draws both monitors');
  assert.match(lines.join('\n'), /b-facts/, 'with their data');
  r.unmount();
});

test('a selection in another repository at open: the pane opens that repository\'s feed', async () => {
  const sel = new FakeSelect({repo: '/r/b/.git', lane: 'mon', at: '2026-12-04T15:00:00Z'});
  const feeds = {'/r/a/.git': new FakeFeed(SNAP), '/r/b/.git': new FakeFeed({lanes: [lane('mon', [kvStream('only-in-b')])]})};
  const r = app({lane: null, select: sel, feeds, columns: 90});
  await sleep(50);
  const all = frame(r).join('\n');
  assert.match(all, /only-in-b/);
  assert.doesNotMatch(all, /Pods/);
  r.unmount();
});

test('p freezes the view: records that change a history in place are not drawn on a key press while paused', async () => {
  const h = logStream('api', 2);
  const feed = new FakeFeed({lanes: [lane('mon', [kvStream('facts'), h])]});
  const r = app({feeds: {'/r/a/.git': feed}, columns: 90, rows: 60});
  await sleep(50);
  r.stdin.write('p');
  await sleep(50);
  // the reader changes its history objects in place (stream-reader.ts), the snapshot stays the same object
  applyLine(h, JSON.stringify({t: 'log', ts: T0 + 9000, level: 'info', msg: 'arrived while paused'}));
  r.stdin.write('j');
  await sleep(50);
  r.stdin.write('k');
  await sleep(50);
  assert.doesNotMatch(frame(r).join('\n'), /arrived while paused/, 'paused: a key press draws the frozen view');
  r.stdin.write('p');
  await sleep(50);
  assert.match(frame(r).join('\n'), /arrived while paused/, 'unpaused: it is drawn');
  r.unmount();
});

test('the grid scrolls by whole rows: the first body line is a card\'s first line', async () => {
  const items = Object.fromEntries(Array.from({length: 6}, (_, i) => [`item${i}`, `v${i}`]));
  const big = (id: string, k: number): StreamHistory => historyFrom(id, {kind: 'kv', title: `${id} facts`, created: T0 + k}, {t: 'kv', ts: T0, items}, []);
  const feed = new FakeFeed({lanes: [lane('mon', [big('s0', 0), big('s1', 1), big('s2', 2), big('s3', 3), big('s4', 4)])]});
  const r = app({feeds: {'/r/a/.git': feed}, columns: 90, rows: 20});
  await sleep(50);
  for (const k of ['j', 'j', 'j', 'j', 'k']) {
    r.stdin.write(k);
    await sleep(40);
    const first = frame(r)[2] ?? '';
    assert.match(first, /s\d facts/, `after ${k}: the body starts at a card's title, not inside a card: "${first}"`);
  }
  r.unmount();
});

test('a stream whose open scan has not finished says "loading <stream>…"', async () => {
  const h = kvStream('facts');
  h.loading = true;
  const r = app({feeds: {'/r/a/.git': new FakeFeed({lanes: [lane('mon', [h])]})}, columns: 90});
  await sleep(50);
  assert.match(frame(r).join('\n'), /loading facts…/);
  r.unmount();
});

test('the pane tells its feed which lanes it shows: a monitor tab its lane, All the sections in view', async () => {
  const feed = new FakeFeed(SNAP);
  const r = app({feeds: {'/r/a/.git': feed}, columns: 90, rows: 80});
  await sleep(50);
  assert.deepEqual(feed.shown.at(-1), ['mon'], 'the mon tab shows mon only');
  r.stdin.write('0');
  await sleep(50);
  assert.deepEqual(feed.shown.at(-1), ['mon', 'mon-b'], 'All, both sections in view');
  r.unmount();
  const feed2 = new FakeFeed(SNAP);
  const r2 = app({feeds: {'/r/a/.git': feed2}, columns: 90, rows: 12, lane: null});
  await sleep(50);
  assert.deepEqual(feed2.shown.at(-1), ['mon'], 'All on a short pane: only the section in view');
  r2.unmount();
});

test('the tab row wraps: 1, 10 and 40 monitors at 40 to 200 columns show every tab once, the active one marked', async () => {
  for (const n of [1, 10, 40]) {
    const lanes = Array.from({length: n}, (_, i) => lane(`mon-${String(i).padStart(2, '0')}`, [kvStream('f')], {closed: i === 0 && n > 1}));
    const tabs = tabNames(lanes);
    const active = tabs[tabs.length - 1] as string;
    for (const width of [40, 60, 90, 200]) {
      const rows = tabBar(tabs, active, lanes, width);
      const texts = rows.map((r) => r.map((s) => s.text).join(''));
      for (const t of texts) assert.ok(t.length <= width, `${n} monitors, ${width} columns: a row is ${t.length} wide: ${t}`);
      const names = texts.join(' ').split(/\s+/).filter((w) => w && w !== '(closed)').map((w) => w.replace(/^\[|\]$/g, ''));
      assert.deepEqual(names, tabs.map((t) => (t === 'all' ? 'All' : t)), `${n} monitors, ${width} columns: every tab once, in order`);
      const marked = rows.flat().filter((s) => s.text.startsWith('['));
      assert.equal(marked.length, 1);
      assert.equal(marked[0]?.text, `[${active}]`);
      assert.equal(marked[0]?.color, 'cyan');
      assert.equal(marked[0]?.bold, true);
      if (n > 1) assert.ok(rows.flat().some((s) => s.text === ' mon-00 (closed) ' && s.color === 'dim'), 'a closed tab stays dim with (closed)');
      if (n === 40 && width < 200) assert.ok(rows.length > 1, `40 monitors at ${width} columns take more than one row`);
      if (n === 1) assert.equal(rows.length, 1);
    }
  }
  const long = 'x'.repeat(50);
  const cut = tabBar(['all', long, 'b'], 'all', [lane(long, []), lane('b', [])], 40).map((r) => r.map((s) => s.text).join(''));
  assert.equal(cut.length, 3, `a tab wider than the width sits alone on its row: ${cut.join(' | ')}`);
  assert.equal(cut[1]?.length, 40);
  assert.ok(cut[1]?.endsWith('…'));
});

test('the pane draws every tab row and gives the grid the rows that are left', async () => {
  for (const width of [40, 60, 90]) {
    const lanes = Array.from({length: 40}, (_, i) => lane(`mon-${String(i).padStart(2, '0')}`, [logStream(`s${i}`, 30)]));
    const n = tabBar(tabNames(lanes), 'mon-39', lanes, width).length;
    const r = app({feeds: {'/r/a/.git': new FakeFeed({lanes})}, lane: 'mon-39', columns: width, rows: 20});
    await sleep(50);
    const lines = frame(r);
    assert.equal(lines.length, 20, `${width} columns: the pane keeps its 20 rows:\n${lines.join('\n')}`);
    const tabText = lines.slice(0, n).join(' ');
    for (const l of lanes) assert.match(tabText, new RegExp(`\\b${l.lane}\\b`), `${width} columns: tab ${l.lane} shows`);
    assert.match(tabText, /\[mon-39\]/);
    assert.match(lines[n] ?? '', /^mon-39 · 1 stream/, `${width} columns: the header follows the ${n} tab rows`);
    assert.match(lines[19] ?? '', /^window /, 'the footer is the last row');
    r.unmount();
  }
});

// the mouse (user 2026-12-06: "I can't switch tabs, clicking over other tabs do not change to that tab";
// "scrolling not working as well"): SGR reports, 1-based screen columns and lines
const click = (col: number, line: number): string => `\x1b[<0;${col};${line}M\x1b[<0;${col};${line}m`;
const wheel = (down: boolean, col = 5, line = 5): string => `\x1b[<${down ? 65 : 64};${col};${line}M`;
/** The 1-based screen column of the middle of a tab's name on a tab row. */
const tabCol = (row: string, name: string): number => {
  const m = new RegExp(`(^|[\\s\\[])(${name.replace(/[-]/g, '\\-')})(?=[\\s\\]]|$)`).exec(row);
  assert.ok(m, `tab ${name} on "${row}"`);
  return m.index + m[1]!.length + Math.ceil(name.length / 2);
};

test('a click on a tab name shows that tab: every tab, from every tab', async () => {
  const r = app({columns: 90, rows: 40});
  await sleep(50);
  for (const [name, active] of [['All', 'All'], ['mon-b', 'mon-b'], ['mon', 'mon'], ['All', 'All'], ['mon', 'mon']] as const) {
    r.stdin.write(click(tabCol(frame(r)[0] ?? '', name), 1));
    await sleep(50);
    assert.match(frame(r)[0] ?? '', new RegExp(`\\[${active}\\]`), `a click on ${name}: ${frame(r)[0]}`);
  }
  r.unmount();
});

test('a click on a tab of a wrapped tab row (40 monitors at 40 columns) shows that tab', async () => {
  const lanes = Array.from({length: 40}, (_, i) => lane(`mon-${String(i).padStart(2, '0')}`, [kvStream(`s${i}`)]));
  const r = app({feeds: {'/r/a/.git': new FakeFeed({lanes})}, lane: 'mon-00', columns: 40, rows: 30});
  await sleep(50);
  for (const name of ['mon-17', 'mon-39', 'mon-03']) {
    const lines = frame(r);
    const row = lines.findIndex((l) => new RegExp(`(^|[\\s\\[])${name}([\\s\\]]|$)`).test(l));
    assert.ok(row >= 0, `${name} on a tab row`);
    r.stdin.write(click(tabCol(lines[row] ?? '', name), row + 1));
    await sleep(50);
    assert.ok(frame(r).some((l) => l.includes(`[${name}]`)), `a click on ${name}:\n${frame(r).slice(0, 8).join('\n')}`);
  }
  r.unmount();
});

test('a click between tabs, on the header, the body or the footer changes no tab', async () => {
  const r = app({columns: 90, rows: 40});
  await sleep(50);
  const before = frame(r)[0] ?? '';
  for (const [col, line] of [[89, 1], [5, 2], [5, 10], [5, 40]] as const) {
    r.stdin.write(click(col, line));
    await sleep(40);
    assert.equal(frame(r)[0], before, `a click at ${col},${line}`);
  }
  r.unmount();
});

test('a click on a stream card focuses it; a click on the focused card zooms it', async () => {
  const r = app({columns: 90, rows: 80});
  await sleep(50);
  const lines = frame(r);
  const pods = titleRow(lines, 'Pods');
  r.stdin.write(click(10, pods + 1));
  await sleep(50);
  assert.match(frame(r)[titleRow(frame(r), 'Pods')] ?? '', /▸/, 'the click focused Pods');
  r.stdin.write(click(10, pods + 2));
  await sleep(50);
  assert.ok(!frame(r).some((l) => l.includes('facts facts')), `a second click zoomed Pods:\n${frame(r).join('\n')}`);
  r.unmount();
});

test('a click in the left column below a short card focuses and zooms no card (review #828)', async () => {
  const items = Object.fromEntries(Array.from({length: 6}, (_, i) => [`item${i}`, `v${i}`]));
  const short = historyFrom('short', {kind: 'kv', title: 'short facts', created: T0}, {t: 'kv', ts: T0, items: {a: '1', b: '2'}}, []);
  const tall = historyFrom('tall', {kind: 'kv', title: 'tall facts', created: T0 + 1}, {t: 'kv', ts: T0, items}, []);
  const feeds = {'/r/a/.git': new FakeFeed({lanes: [lane('mon', [short, tall])]})};
  const r = app({columns: 140, rows: 40, feeds});
  await sleep(50);
  const before = frame(r);
  const title = titleRow(before, 'short facts');
  assert.ok(title >= 0 && (before[title] ?? '').includes('tall facts'), `the two cards sit side by side:\n${before.join('\n')}`);
  const below = title + 5; // the short card has a title and 2 lines; the tall one 6
  assert.ok((before[below] ?? '').includes('item'), `line ${below} is in the tall card's span:\n${before.join('\n')}`);
  for (let n = 0; n < 2; n++) {
    r.stdin.write(click(5, below + 1));
    await sleep(50);
    const now = frame(r);
    assert.ok(now.some((l) => l.includes('short facts')), `click ${n + 1} zoomed no card:\n${now.join('\n')}`);
    assert.deepEqual(now, before, `click ${n + 1} changed nothing:\n${now.join('\n')}`);
  }
  r.unmount();
});

// user 2026-12-07: "clicking a log line should expand that specific line ... not show all log lines.
// instead add a small button beside the data panel title for that section for [see all]"
const LONG = `check 553: ok, engine loops 1, panel RSS 312 MB, load 4.1/24, 0 new findings; ${'detail '.repeat(20)}end-of-detail`;
const longLog = (): StreamHistory => logStream('perf', 3, [{t: 'log', ts: T0 + 5000, level: 'info', msg: LONG}]);

test('a click on a log line expands only that line, wrapped; a second click collapses it', async () => {
  const r = app({feeds: {'/r/a/.git': new FakeFeed({lanes: [lane('mon', [longLog()])]})}, columns: 90, rows: 30});
  await sleep(50);
  const before = frame(r);
  assert.ok(!before.some((l) => l.includes('end-of-detail')), `collapsed: the long line is cut:\n${before.join('\n')}`);
  const row = before.findIndex((l) => l.includes('check 553'));
  r.stdin.write(click(20, row + 1));
  await sleep(50);
  const open = frame(r);
  assert.ok(open.some((l) => l.includes('end-of-detail')), `expanded: the whole line shows:\n${open.join('\n')}`);
  assert.ok(open.filter((l) => l.includes('detail')).length >= 2, `expanded: wrapped over several rows:\n${open.join('\n')}`);
  assert.ok(open.some((l) => l.includes('request 0 ok')) && open.some((l) => l.includes('upstream timeout')), `the other lines stay:\n${open.join('\n')}`);
  assert.ok(!open.some((l) => l.includes('Esc back')), `no zoom:\n${open.join('\n')}`);
  const again = open.findIndex((l) => l.includes('check 553'));
  r.stdin.write(click(20, again + 1));
  await sleep(50);
  assert.ok(!frame(r).some((l) => l.includes('end-of-detail')), `collapsed again:\n${frame(r).join('\n')}`);
  r.unmount();
});

// user 2026-12-07: "when clicking a log line to extend it the others should go back to collapse. When clicking
// it it should not reduce number of logs shown"
const LONG_B = `check 554: ok, second long line; ${'more '.repeat(25)}endmore`;
const twoLongLogs = (n: number): StreamHistory => logStream('perf', n, [
  {t: 'log', ts: T0 + 50_000, level: 'info', msg: LONG}, {t: 'log', ts: T0 + 51_000, level: 'info', msg: LONG_B}]);

test('expanding a log line collapses the line expanded before', async () => {
  const r = app({feeds: {'/r/a/.git': new FakeFeed({lanes: [lane('mon', [twoLongLogs(3)])]})}, columns: 90, rows: 40});
  await sleep(50);
  r.stdin.write(click(20, frame(r).findIndex((l) => l.includes('check 553')) + 1));
  await sleep(50);
  assert.ok(frame(r).some((l) => l.includes('end-of-detail')), `the first line expands:\n${frame(r).join('\n')}`);
  r.stdin.write(click(20, frame(r).findIndex((l) => l.includes('check 554')) + 1));
  await sleep(50);
  const lines = frame(r);
  assert.ok(lines.join('').replace(/\s/g, '').includes('moreendmore'), `the second line expands:\n${lines.join('\n')}`);
  assert.ok(!lines.some((l) => l.includes('end-of-detail')), `the first line collapses:\n${lines.join('\n')}`);
  r.unmount();
});

test('expanding a log line keeps every log entry of the card in view', async () => {
  const r = app({feeds: {'/r/a/.git': new FakeFeed({lanes: [lane('mon', [twoLongLogs(20)])]})}, columns: 90, rows: 40});
  await sleep(50);
  const before = frame(r);
  const entries = (ls: readonly string[]): string[] => ls.flatMap((l) => /(\d\d:\d\d:\d\d) (info|warn)/.exec(l)?.[1] ?? []);
  const shown = entries(before);
  assert.ok(shown.length >= 5, `the card shows several entries:\n${before.join('\n')}`);
  r.stdin.write(click(20, before.findIndex((l) => l.includes('check 553')) + 1));
  await sleep(50);
  const after = frame(r);
  assert.ok(after.some((l) => l.includes('end-of-detail')), `the line expands:\n${after.join('\n')}`);
  assert.deepEqual(entries(after), shown, `the same entries show, none drop:\n${after.join('\n')}`);
  r.unmount();
});

test('[see all] beside a log card title zooms the log: every line', async () => {
  const r = app({feeds: {'/r/a/.git': new FakeFeed({lanes: [lane('mon', [logStream('api', 30)])]})}, columns: 90, rows: 30});
  await sleep(50);
  const lines = frame(r);
  const title = titleRow(lines, 'api log');
  const col = (lines[title] ?? '').indexOf('[see all]');
  assert.ok(col > 0, `the button beside the title:\n${lines.join('\n')}`);
  r.stdin.write(click(col + 3, title + 1));
  await sleep(50);
  assert.ok(frame(r).some((l) => /lines \d+–\d+ of 30/.test(l)), `zoomed: all lines:\n${frame(r).join('\n')}`);
  r.unmount();
});

test('a log line that names its report shows [report]; a click opens that file', async () => {
  const opened: string[] = [];
  const h = logStream('perf', 1, [{t: 'log', ts: T0 + 5000, level: 'info', msg: 'check 7: ok, load 1.2/8, 0 new findings · report: /r/a/reports/perf.md'}]);
  const r = app({feeds: {'/r/a/.git': new FakeFeed({lanes: [lane('mon', [h])]})}, columns: 90, rows: 30, onOpen: async (p) => { opened.push(p); return `opened ${p}`; }});
  await sleep(50);
  // the button is a terminal hyperlink (OSC 8): its escape codes take no column
  const lines = frame(r).map((l) => l.replace(/\x1b\]8;;[^\x07\x1b]*(\x07|\x1b\\)/g, ''));
  const row = lines.findIndex((l) => l.includes('[report]'));
  assert.ok(row >= 0, `the button:\n${lines.join('\n')}`);
  r.stdin.write(click((lines[row] ?? '').indexOf('[report]') + 3, row + 1));
  await sleep(50);
  assert.deepEqual(opened, ["/r/a/reports/perf.md"], frame(r).join("\n"));
  assert.ok(frame(r).some((l) => l.includes('opened /r/a/reports/perf.md')), `the footer says so:\n${frame(r).join('\n')}`);
  r.unmount();
});

test('the wheel scrolls the grid by whole rows, in a monitor tab and in All', async () => {
  const items = Object.fromEntries(Array.from({length: 6}, (_, i) => [`item${i}`, `v${i}`]));
  const big = (id: string, k: number): StreamHistory => historyFrom(id, {kind: 'kv', title: `${id} facts`, created: T0 + k}, {t: 'kv', ts: T0, items}, []);
  for (const tab of ['mon', 'all']) {
    const feed = new FakeFeed({lanes: [lane('mon', [big('s0', 0), big('s1', 1), big('s2', 2), big('s3', 3), big('s4', 4)])]});
    const r = app({feeds: {'/r/a/.git': feed}, lane: tab === 'all' ? null : 'mon', columns: 90, rows: 20});
    await sleep(50);
    const top = (): string => frame(r)[2] ?? '';
    const first = top();
    r.stdin.write(wheel(true));
    await sleep(50);
    const down = top();
    assert.notEqual(down, first, `${tab}: the wheel scrolled down`);
    assert.match(down, /s\d facts/, `${tab}: whole rows: "${down}"`);
    r.stdin.write(wheel(true) + wheel(true) + wheel(true) + wheel(true) + wheel(true));
    await sleep(50);
    assert.match(frame(r).join('\n'), /s4 facts/, `${tab}: scrolled to the last card`);
    for (let i = 0; i < 8; i++) r.stdin.write(wheel(false));
    await sleep(80);
    assert.equal(top(), first, `${tab}: the wheel up gives the top back`);
    r.unmount();
  }
});

test('the wheel scrolls a zoomed log and a zoomed table; up turns follow off', async () => {
  const feed = new FakeFeed({lanes: [lane('mon', [logStream('api', 60)])]});
  const r = app({feeds: {'/r/a/.git': feed}, columns: 90, rows: 20});
  await sleep(50);
  r.stdin.write('\r');
  await sleep(50);
  const range = (): string => frame(r).find((l) => /lines \d+–\d+ of 60/.test(l)) ?? '';
  const last = range();
  assert.match(last, /of 60/, `zoomed, follow on: the last lines:\n${frame(r).join('\n')}`);
  r.stdin.write(wheel(false) + wheel(false));
  await sleep(50);
  assert.notEqual(range(), last, 'the wheel up scrolled the log');
  assert.match(frame(r).at(-1) ?? '', /follow off/);
  r.stdin.write(wheel(true) + wheel(true));
  await sleep(50);
  assert.equal(range(), last, 'the wheel down gives the last lines back');
  r.unmount();
  const rows = Array.from({length: 50}, (_, i) => [`pod-${i}`, `${i}m`]);
  const table = historyFrom('pods', {kind: 'table', title: 'Pods', created: T0}, {t: 'table', ts: T0, cols: ['pod', 'cpu'], rows}, []);
  const t = app({feeds: {'/r/a/.git': new FakeFeed({lanes: [lane('mon', [table])]})}, columns: 90, rows: 20});
  await sleep(50);
  t.stdin.write('\r');
  await sleep(50);
  const tRange = (): string => frame(t).find((l) => /lines \d+–\d+ of/.test(l)) ?? '';
  assert.match(tRange(), /lines 1–/);
  t.stdin.write(wheel(true));
  await sleep(50);
  assert.doesNotMatch(tRange(), /lines 1–/, `the wheel down scrolled the table: ${tRange()}`);
  t.unmount();
});

test('a key after a wheel notch in the same write acts on the scrolled log', async () => {
  const r = app({feeds: {'/r/a/.git': new FakeFeed({lanes: [lane('mon', [logStream('api', 200)])]})}, columns: 90, rows: 20});
  await sleep(50);
  r.stdin.write('\r');
  await sleep(50);
  const range = (): string => /lines \d+–\d+ of 200/.exec(frame(r).join('\n'))?.[0] ?? '';
  const end = range();
  assert.match(end, /–200 of 200/);
  r.stdin.write(`${wheel(false)}g`);
  await sleep(50);
  assert.match(range(), /lines 1–/, 'wheel up, then g: the first lines');
  r.stdin.write(`${wheel(true)}G`);
  await sleep(50);
  assert.equal(range(), end, 'wheel down, then G: the last lines');
  r.unmount();
});

test('a mouse report is never typed into the filter, and never acts as a key', async () => {
  const r = app({columns: 90, rows: 40});
  await sleep(50);
  r.stdin.write('/');
  await sleep(40);
  r.stdin.write(wheel(true) + click(80, 30));
  await sleep(50);
  assert.match(frame(r).at(-1) ?? '', /^\/ ▏/, `the filter stays empty: ${frame(r).at(-1)}`);
  r.unmount();
});

test('with the mouse on, the arrow keys still focus the next and previous stream', async () => {
  const r = app({columns: 90, rows: 80});
  await sleep(50);
  r.stdin.write('\x1b[B');
  await sleep(50);
  assert.match(frame(r)[titleRow(frame(r), 'Pods')] ?? '', /▸/, 'down: the second stream');
  r.stdin.write('\x1b[A');
  await sleep(50);
  assert.match(frame(r)[titleRow(frame(r), 'facts facts')] ?? '', /▸/, 'up: the first stream');
  r.unmount();
});

test('Esc closes the pane, the same as D; it first leaves the filter input, a zoomed stream or the keys help', async () => {
  let closed = 0;
  const r = app({columns: 90, rows: 40, onClose: () => { closed++; }});
  await sleep(50);
  assert.match(frame(r).join('\n'), /Esc close/, 'the footer names Esc');
  assert.doesNotMatch(frame(r).join('\n'), /D close/);
  // the filter input: the first Esc leaves it, the next closes
  r.stdin.write('/');
  await sleep(30);
  r.stdin.write('x');
  await sleep(30);
  r.stdin.write('\x1b');
  await sleep(120);
  assert.equal(closed, 0, 'Esc in the filter input leaves the input, the pane stays');
  // a zoomed stream: the first Esc gives the grid back
  r.stdin.write('6');
  r.stdin.write('\r');
  await sleep(50);
  r.stdin.write('\x1b');
  await sleep(120);
  assert.equal(closed, 0, 'Esc on a zoomed stream gives the grid back, the pane stays');
  // the keys help: the first Esc closes the help
  r.stdin.write('?');
  await sleep(50);
  r.stdin.write('\x1b');
  await sleep(120);
  assert.equal(closed, 0, 'Esc on the keys help closes the help, the pane stays');
  r.stdin.write('\x1b');
  await sleep(120);
  assert.equal(closed, 1, 'Esc on the grid closes the pane');
  r.unmount();
});

test('the filter edits as each text box: the cursor moves, a word goes, two Backspaces in one read both count', async () => {
  const r = app({columns: 90, rows: 40});
  await sleep(50);
  r.stdin.write('6');
  r.stdin.write('\r');
  await sleep(50);
  for (const keys of ['/', 'upstream lost', '\x17', 'timeoutxx', '\x7f\x7f', '\x1b[H', '\x1b[3~']) { r.stdin.write(keys); await sleep(30); }
  assert.match(frame(r).at(-1) ?? '', /^\/ ▏?p\S* ?/, frame(r).at(-1));
  assert.match((frame(r).at(-1) ?? '').replace('▏', ''), /^\/ pstream timeout(?!x)/);
  r.unmount();
});
