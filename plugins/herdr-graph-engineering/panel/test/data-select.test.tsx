// The data pane's selection (plan section 1, "Selection: each data pane follows its own graph panel"):
// each graph panel writes data-select/<its pane id>.json; each data pane follows only its own file.
import assert from 'node:assert/strict';
import {existsSync, mkdtempSync, readFileSync, rmSync, statSync, writeFileSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {test} from 'node:test';
import {dataCloseMode, readSelection, selectDir, selectionKey, SelectionWriter, SelectSource, writeSelection, type Selection} from '../src/source/select-source.js';
import {render} from 'ink-testing-library';
import {parseView} from '../src/source/parse-view.js';
import {mockEffects} from '../src/source/effects.js';
import {MockSource} from '../src/source/view-source.js';
import {App} from '../src/ui/App.js';
import {uiStatePath, writeGraphView, writeMapLayout} from '../src/source/ui-state.js';
import {EVENT_LIMIT} from './budget.js';

const sleep = (ms: number): Promise<void> => new Promise((r) => setTimeout(r, ms));
const scratch = (): string => mkdtempSync(join(tmpdir(), 'data-select-'));

async function until<T>(get: () => T, ok: (v: T) => boolean, ms: number): Promise<T> {
  const t0 = Date.now();
  for (;;) {
    const v = get();
    if (ok(v)) return v;
    if (Date.now() - t0 > ms) throw new Error(`not within ${ms} ms: ${JSON.stringify(v)}`);
    await sleep(20);
  }
}

test('the selection folder is under the state folder; a file holds repository, lane, time and the lane order', () => {
  const base = scratch();
  try {
    const dir = selectDir({XDG_STATE_HOME: base});
    assert.equal(dir, join(base, 'herdr-graph', 'data-select'));
    writeSelection(dir, 'w1:p2', {repo: '/r/a/.git', lane: 'mon', lanes: ['mon', 'mon-b']});
    const s = readSelection(join(dir, 'w1:p2.json'));
    assert.equal(s?.repo, '/r/a/.git');
    assert.equal(s?.lane, 'mon');
    assert.deepEqual(s?.lanes, ['mon', 'mon-b']);
    assert.match(s?.at ?? '', /^\d{4}-\d\d-\d\dT/);
    assert.equal(readSelection(join(dir, 'missing.json')), null, 'a missing file: no selection');
    writeFileSync(join(dir, 'bad.json'), '{"repo": 1');
    assert.equal(readSelection(join(dir, 'bad.json')), null, 'a broken file: no selection');
    writeFileSync(join(dir, 'big.json'), JSON.stringify({repo: '/r', lane: 'x'.repeat(5000)}));
    assert.equal(readSelection(join(dir, 'big.json')), null, 'over 4 KiB: no selection');
  } finally { rmSync(base, {recursive: true, force: true}); }
});

for (const watch of [true, false]) {
  test(`two graph panels in two tabs write two files; each data pane follows only its own (${watch ? 'watching' : 'poll only'})`, async () => {
    const dir = join(scratch(), 'data-select');
    const a = new SelectSource(dir, 'w1:p2', {watch, pollMs: 200});
    const b = new SelectSource(dir, 'w2:p2', {watch, pollMs: 200});
    const seenA: Selection[] = [];
    const seenB: Selection[] = [];
    a.start((s) => { if (s) seenA.push(s); });
    b.start((s) => { if (s) seenB.push(s); });
    try {
      writeSelection(dir, 'w1:p2', {repo: '/r/a/.git', lane: 'mon-a'});
      await until(() => seenA.length, (n) => n === 1, EVENT_LIMIT);
      assert.equal(seenB.length, 0, 'the other data pane does not move');
      writeSelection(dir, 'w2:p2', {repo: '/r/b/.git', lane: 'mon-a'});
      await until(() => seenB.length, (n) => n === 1, EVENT_LIMIT);
      assert.equal(seenA.length, 1);
      assert.deepEqual([seenA[0]?.repo, seenB[0]?.repo], ['/r/a/.git', '/r/b/.git'], 'two repositories with the same lane name stay apart');
      writeSelection(dir, 'w1:p2', {repo: '/r/a/.git', lane: 'mon-c'});
      await until(() => a.current()?.lane, (l) => l === 'mon-c', EVENT_LIMIT);
      assert.equal(b.current()?.lane, 'mon-a');
    } finally {
      a.stop();
      b.stop();
      rmSync(join(dir, '..'), {recursive: true, force: true});
    }
  });
}

test('the graph panel writes only when the selected row changes to a monitor lane, at most once in 200 ms', async () => {
  const dir = join(scratch(), 'data-select');
  const w = new SelectionWriter(dir, 'w1:p2', 200);
  const file = join(dir, 'w1:p2.json');
  try {
    w.select(null);
    assert.equal(existsSync(file), false, 'no monitor lane: no file');
    w.select({repo: '/r/a/.git', lane: 'mon'});
    assert.equal(readSelection(file)?.lane, 'mon', 'the first change is written at once');
    const first = statSync(file).mtimeMs;
    w.select({repo: '/r/a/.git', lane: 'mon'});
    w.select(null);
    assert.equal(statSync(file).mtimeMs, first, 'the same lane, or a row that is no monitor: no write');
    w.select({repo: '/r/a/.git', lane: 'mon-b'});
    w.select({repo: '/r/a/.git', lane: 'mon-c'});
    assert.equal(readSelection(file)?.lane, 'mon', 'two changes within 200 ms: not written yet');
    await sleep(300);
    assert.equal(readSelection(file)?.lane, 'mon-c', 'then the last one is written once');
  } finally {
    w.stop();
    rmSync(join(dir, '..'), {recursive: true, force: true});
  }
});

test('no monitor selected: the default selection (repository, no lane) is written only while there is no file', () => {
  const dir = join(scratch(), 'data-select');
  const file = join(dir, 'w1:p2.json');
  try {
    const w = new SelectionWriter(dir, 'w1:p2', 0);
    w.selectDefault({repo: '/r/a/.git', lane: '', lanes: ['mon', 'mon-b']});
    assert.deepEqual([readSelection(file)?.repo, readSelection(file)?.lane], ['/r/a/.git', ''], 'no file yet: written');
    w.select({repo: '/r/a/.git', lane: 'mon-b'});
    w.selectDefault({repo: '/r/b/.git', lane: ''});
    assert.equal(readSelection(file)?.lane, 'mon-b', 'after a monitor selection the default writes nothing');
    const w2 = new SelectionWriter(dir, 'w1:p2', 0);
    w2.selectDefault({repo: '/r/b/.git', lane: ''});
    assert.equal(readSelection(file)?.lane, 'mon-b', 'a file that exists (a panel restart) is kept');
  } finally { rmSync(join(dir, '..'), {recursive: true, force: true}); }
});

test('the graph panel with no monitor selected writes its monitors\' repository, so a data pane opened now has data', async () => {
  const dir = join(scratch(), 'data-select');
  const mon = (lane: string) => ({view_version: 1, lane, repo: '/r/app', root: '/r/app', lane_file: `/r/app/.git/herdr-graph/lanes/${lane}.yaml`,
    pattern_name: 'monitor', section: 'monitoring', base_section: 'monitoring', state: 'monitoring', nodes: [{node: 'monitor', status: 'running'}],
    monitor: {targets: 'ci', last_check: '2026-12-04T00:12:00Z', findings_open: 0, stopped: false, until: {text: 'merged-or-closed', ends_at: null, left_s: null}}});
  const work = {view_version: 1, lane: 'engine-hardening', repo: '/r/app', root: '/r/app', pattern_name: 'pair', section: 'working', nodes: [{node: 'impl', status: 'running'}]};
  const {lanes} = parseView(JSON.stringify([work, mon('mon'), mon('mon-b')]));
  const w = new SelectionWriter(dir, 'w1:p2', 0);
  const app = render(<App source={new MockSource({lanes, needs: [], writtenAt: '', now: '2026-12-04T00:20:00Z'})} effects={mockEffects}
    size={{columns: 90, rows: 30}} mouse={false} selection={w} />);
  try {
    const s = await until(() => readSelection(join(dir, 'w1:p2.json')), (v) => v !== null, EVENT_LIMIT);
    assert.equal(s?.repo, '/r/app/.git', 'the monitors\' git common dir');
    assert.equal(s?.lane, '', 'no lane: the data pane shows All');
    assert.deepEqual([...(s?.lanes ?? [])].sort(), ['mon', 'mon-b']);
  } finally {
    app.unmount();
    w.stop();
    rmSync(join(dir, '..'), {recursive: true, force: true});
  }
});

test('a graph panel without a pane id writes no selection file', () => {
  const dir = join(scratch(), 'data-select');
  try {
    const w = new SelectionWriter(dir, '', 200);
    w.select({repo: '/r/a/.git', lane: 'mon'});
    assert.equal(existsSync(dir), false);
    w.stop();
  } finally { rmSync(join(dir, '..'), {recursive: true, force: true}); }
});

test('the graph view (t) and the map layout leave the selection as it was; the selection never touches panel-ui.json', () => {
  const base = scratch();
  try {
    const env = {XDG_STATE_HOME: base};
    const dir = selectDir(env);
    const ui = uiStatePath(env);
    writeSelection(dir, 'w1:p2', {repo: '/r/a/.git', lane: 'mon'});
    assert.equal(existsSync(ui), false, 'a selection write creates no panel-ui.json');
    const sel = readFileSync(join(dir, 'w1:p2.json'), 'utf8');
    writeGraphView(ui, 'time');
    writeMapLayout(ui, 'wide');
    assert.equal(readFileSync(join(dir, 'w1:p2.json'), 'utf8'), sel, 'the selection file is unchanged');
    const before = readFileSync(ui, 'utf8');
    writeSelection(dir, 'w1:p2', {repo: '/r/a/.git', lane: 'mon-b'});
    assert.equal(readFileSync(ui, 'utf8'), before, 'panel-ui.json is unchanged');
  } finally { rmSync(base, {recursive: true, force: true}); }
});

// ---- review round 1 ----

test('a changed lane order of the same selected monitor is written (a new monitor in the list)', async () => {
  const dir = join(scratch(), 'data-select');
  const w = new SelectionWriter(dir, 'w1:p2', 0);
  const file = join(dir, 'w1:p2.json');
  try {
    w.select({repo: '/r/a/.git', lane: 'mon', lanes: ['mon']});
    w.select({repo: '/r/a/.git', lane: 'mon', lanes: ['mon', 'mon-new']});
    await until(() => readSelection(file)?.lanes, (l) => l?.length === 2, 1000);
  } finally {
    w.stop();
    rmSync(join(dir, '..'), {recursive: true, force: true});
  }
});

test('the selection key: the pane id, else the tab id (Herdr sets HERDR_TAB_ID in a plugin pane), else none', () => {
  assert.equal(selectionKey({HERDR_PANE_ID: 'w1:p2', HERDR_TAB_ID: 'w1:t1'}), 'w1:p2');
  assert.equal(selectionKey({HERDR_TAB_ID: 'w1:t1'}), 'tab-w1:t1');
  assert.equal(selectionKey({HERDR_PANE_ID: '../x', HERDR_TAB_ID: 'w1:t1'}), 'tab-w1:t1');
  assert.equal(selectionKey({}), '');
});

test('the data pane follows its graph panel\'s pane file, else its tab file', async () => {
  const dir = join(scratch(), 'data-select');
  try {
    writeSelection(dir, 'tab-w1:t1', {repo: '/r/a/.git', lane: 'from-tab'});
    const src = new SelectSource(dir, ['w1:p2', 'tab-w1:t1'], {watch: false, pollMs: 50});
    assert.equal(src.current()?.lane, 'from-tab', 'no pane file: the tab file');
    const seen: string[] = [];
    src.start((s) => { if (s) seen.push(s.lane); });
    writeSelection(dir, 'w1:p2', {repo: '/r/a/.git', lane: 'from-pane'});
    await until(() => seen, (s) => s.includes('from-pane'), 1000);
    assert.equal(src.current()?.lane, 'from-pane', 'the pane file wins');
    src.stop();
  } finally { rmSync(join(dir, '..'), {recursive: true, force: true}); }
});

test('the data pane in a popup closes by ending itself (Herdr gives a popup no pane id); the split by data-toggle', () => {
  assert.equal(dataCloseMode({HERDR_PLUGIN_ENTRYPOINT_ID: 'data-popup'}), 'exit');
  assert.equal(dataCloseMode({HERDR_PLUGIN_ENTRYPOINT_ID: 'data'}), 'toggle');
  assert.equal(dataCloseMode({}), 'toggle');
});
