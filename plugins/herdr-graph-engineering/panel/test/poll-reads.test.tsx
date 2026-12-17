// What the panel reads and how, as counts: a poll makes no synchronous file call (they run on the
// thread that takes the keys, and the lane folders can be on a slow disk), one poll runs at a time, a
// new view.json with an older view-panel.json waits for the small file, and an opened CLOSED lane
// reads its own small file of view.d.
import assert from 'node:assert/strict';
import fs, {mkdirSync, mkdtempSync, renameSync, rmSync, utimesSync, writeFileSync} from 'node:fs';
import {syncBuiltinESMExports} from 'node:module';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {test} from 'node:test';
import {render} from 'ink-testing-library';
import type {ViewSnapshot} from '../src/model/types.js';
import {FileSource, VIEW_MAX} from '../src/source/file-source.js';
import {JumpReader} from '../src/source/jump.js';
import {LiveSource} from '../src/source/live-source.js';
import {App} from '../src/ui/App.js';
import {OK} from './ok.js';

const sleep = (ms: number): Promise<void> => new Promise((r) => setTimeout(r, ms));
const NO_WATCH = {debounceMs: 5, pollMs: 60_000, watch: false};
const put = (path: string, text: string): void => { writeFileSync(`${path}.tmp`, text); renameSync(`${path}.tmp`, path); };
const age = (path: string, seconds: number): void => { const t = Date.now() / 1000 - seconds; utimesSync(path, t, t); };
const open = (lane: string, extra: object = {}): object => ({view_version: 1, lane, repo: '/r', root: '/r', pattern_name: 'pair', section: 'working', nodes: [], ...extra});
const closed = (lane: string, extra: object = {}): object => ({...open(lane), section: 'closed', lane_file: `/r/closed/${lane}.yaml`, closed: '2026-11-01T10:00:00Z', ...extra});

/** Runs `f` with each synchronous file call under `root` counted; the calls by name and path. */
async function counted(root: string, f: () => Promise<void>): Promise<string[]> {
  const calls: string[] = [];
  const names = ['statSync', 'lstatSync', 'openSync', 'readdirSync', 'existsSync', 'realpathSync', 'readFileSync'] as const;
  const real = new Map(names.map((n) => [n, fs[n]] as const));
  for (const n of names) {
    const was = real.get(n) as (...a: unknown[]) => unknown;
    (fs as unknown as Record<string, unknown>)[n] = Object.assign((...a: unknown[]) => { if (String(a[0]).startsWith(root)) calls.push(`${n} ${String(a[0]).slice(root.length)}`); return was(...a); }, was);
  }
  syncBuiltinESMExports();
  try { await f(); } finally {
    for (const n of names) (fs as unknown as Record<string, unknown>)[n] = real.get(n);
    syncBuiltinESMExports();
  }
  return calls;
}

function folder(): string { return mkdtempSync(join(tmpdir(), 'panel-poll-')); }

test('a poll of the whole panel makes no synchronous file call, also when every file changed', async () => {
  const root = folder();
  const lanes = join(root, 'lanes');
  for (const d of ['lanes', 'sessions', 'gh', 'epics']) mkdirSync(join(root, d));
  put(join(lanes, 'view.json'), JSON.stringify([open('one')]));
  put(join(lanes, 'view-panel.json'), JSON.stringify([open('one')]));
  put(join(root, 'repos'), 'x\n');
  put(join(root, 'sessions', 'a.yaml'), JSON.stringify({needs: []}));
  const source = new LiveSource({laneDirs: [lanes], registryPath: join(root, 'repos'), sessionDir: join(root, 'sessions'), ghStatusPath: join(root, 'gh', 'status.json'), uiStatePath: join(root, 'panel-ui.json'),
    sessionToJson: async (t) => t, pollMs: 25, debounceMs: 5, watch: false, clockMs: 60_000, epics: {script: join(root, 'epic.sh'), epicsFile: join(root, 'epics', 'epics.json')}});
  const app = render(<App source={source} effects={{run: async () => OK}} size={{columns: 120, rows: 30}} mouse={false} jump={new JumpReader(join(root, 'panel-jump.json'), 'w1:t1')} eventsPath={join(root, 'events.jsonl')} initial={{tab: 'observe', obsTab: 'events', mode: 'detail'}} />);
  try {
    await sleep(200);
    let polls = 0;
    const off = source.onPoll(() => { polls += 1; });
    const calls = await counted(root, async () => {
      await sleep(100);
      put(join(lanes, 'view.json'), JSON.stringify([open('one'), open('two')]));
      put(join(lanes, 'view-panel.json'), JSON.stringify([open('one'), open('two')]));
      put(join(lanes, 'view-standup.error'), 'why\n');
      put(join(root, 'gh', 'status.json'), '{}');
      put(join(root, 'panel-ui.json'), '{}');
      put(join(root, 'sessions', 'a.yaml'), JSON.stringify({needs: [{id: 1, text: 'pick one'}]}));
      for (let i = 0; i < 100 && (source.current().lanes.length < 2 || source.current().needs.length < 1); i++) await sleep(20);
    });
    off();
    assert.equal(source.current().lanes.length, 2, 'the new view is shown');
    assert.equal(source.current().standupError, 'why');
    assert.ok(polls >= 2, `${polls} polls ran`);
    assert.deepEqual(calls, []);
  } finally { app.unmount(); source.close(); rmSync(root, {recursive: true, force: true}); }
});

test('a slow disk: one poll runs at a time, the next ones wait for it', async () => {
  const root = folder();
  const lanes = join(root, 'lanes');
  mkdirSync(lanes);
  put(join(lanes, 'view.json'), JSON.stringify([open('one')]));
  const now = new Map<string, number>();
  let most = 0;
  let calls = 0;
  const was = fs.promises.stat;
  (fs.promises as {stat: unknown}).stat = async (path: string) => {
    const n = (now.get(path) ?? 0) + 1;
    now.set(path, n);
    most = Math.max(most, n);
    calls += 1;
    await sleep(60);
    now.set(path, n - 1);
    return was(path);
  };
  syncBuiltinESMExports();
  const source = new LiveSource({laneDirs: [lanes], sessionDir: root, ghStatusPath: join(root, 'status.json'), sessionToJson: async (t) => t, pollMs: 5, debounceMs: 5, watch: false, clockMs: 60_000});
  try {
    await sleep(400);
    assert.ok(calls > 4, `${calls} stats`);
    assert.equal(most, 1);
  } finally {
    source.close();
    (fs.promises as {stat: unknown}).stat = was;
    syncBuiltinESMExports();
    await sleep(80);
    rmSync(root, {recursive: true, force: true});
  }
});

test('a new view.json with an older view-panel.json: no full read while the small file can still come', async () => {
  const dir = folder();
  try {
    put(join(dir, 'view.json'), JSON.stringify([open('one')]));
    put(join(dir, 'view-panel.json'), JSON.stringify([open('one')]));
    age(join(dir, 'view.json'), 100);
    age(join(dir, 'view-panel.json'), 95);
    const source = new FileSource([dir], {...NO_WATCH, slimWaitMs: 150});
    put(join(dir, 'view.json'), JSON.stringify([open('one'), open('two')]));
    await source.refresh();
    assert.equal(source.current().lanes.length, 1, 'view.json is not read yet');
    put(join(dir, 'view-panel.json'), JSON.stringify([open('one'), open('two'), open('from-the-small-file')]));
    await source.refresh();
    assert.equal(source.current().lanes.length, 3, 'the small file came: it is read');
    // the next one never comes: an engine that stopped writing it
    age(join(dir, 'view-panel.json'), 95);
    await source.refresh();
    put(join(dir, 'view.json'), JSON.stringify([open('one'), open('two')]));
    await source.refresh();
    assert.equal(source.current().lanes.length, 3, 'waiting again');
    await sleep(200);
    await source.refresh();
    assert.equal(source.current().lanes.length, 2, 'after the wait, view.json is read');
    put(join(dir, 'view.json'), JSON.stringify([open('one')]));
    await source.refresh();
    assert.equal(source.current().lanes.length, 1, 'and from then on at once');
  } finally { rmSync(dir, {recursive: true, force: true}); }
});

/** A lane folder with a summary, its view.d file and a view.json that says something else. */
function closedFolder(viewJson: string): string {
  const dir = folder();
  mkdirSync(join(dir, 'view.d'));
  put(join(dir, 'view.json'), viewJson);
  put(join(dir, 'view-panel.json'), JSON.stringify([open('one'), closed('old', {slim: true, idea: 'short'})]));
  return dir;
}
const index = (lanes: readonly object[]): string => JSON.stringify({view_version: 1, seq: 1, lanes});
const ENTRY = {file: 'old~2.json', lane: 'old', lane_file: '/r/closed/old.yaml', root: '/r', section: 'closed'};
const idea = (s: ViewSnapshot): string | undefined => s.lanes.find((l) => l.lane === 'old')?.idea;

test('an opened CLOSED lane reads its own file of view.d, found by the index; without it, view.json', async () => {
  const dir = closedFolder(JSON.stringify([open('one'), closed('old', {idea: 'from view.json'})]));
  try {
    put(join(dir, 'view.d', 'old.json'), JSON.stringify(closed('Old', {idea: 'another lane'})));
    put(join(dir, 'view.d', 'old~2.json'), JSON.stringify(closed('old', {idea: 'from view.d'})));
    put(join(dir, 'view.d', 'index.json'), index([{...ENTRY, file: 'old.json', lane: 'Old', lane_file: '/r/closed/Old.yaml'}, ENTRY]));
    const source = new FileSource([dir], NO_WATCH);
    await source.want(['/r#old']);
    assert.equal(idea(source.current()), 'from view.d');
    await source.want([]);
    assert.equal(idea(source.current()), 'short', 'closed again: the summary');
    put(join(dir, 'view.d', 'index.json'), index([{...ENTRY, file: '../view.json'}]));
    await source.want(['/r#old']);
    assert.equal(idea(source.current()), 'from view.json', 'a name that is no file of view.d is not followed');
  } finally { rmSync(dir, {recursive: true, force: true}); }
});

test('no file of view.d and a view.json over the limit: one line says the record is too large', async () => {
  const dir = closedFolder(`[${JSON.stringify(closed('old', {pad: 'x'.repeat(VIEW_MAX)}))}]`);
  try {
    const source = new FileSource([dir], NO_WATCH);
    await source.want(['/r#old']);
    const said = (source.current().problems ?? []).filter((p) => /too large/.test(p));
    assert.deepEqual(said, [`the full record of old is too large to show (view.json over 8 MiB): its summary is shown: ${join(dir, 'view.json')}`]);
    assert.equal(idea(source.current()), 'short');
    await source.want([]);
    assert.deepEqual(source.current().problems, [], 'the line goes with the lane');
  } finally { rmSync(dir, {recursive: true, force: true}); }
});
