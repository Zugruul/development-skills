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
import {readBounded, type Bounded} from '../src/source/bounded-read.js';
import {FileSource, VIEW_MAX} from '../src/source/file-source.js';
import {JumpReader} from '../src/source/jump.js';
import {LiveSource} from '../src/source/live-source.js';
import {ReportReader} from '../src/source/report-reader.js';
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
      put(join(root, 'sessions', 'a.yaml'), JSON.stringify({needs: [{id: 1, person: 'access', text: 'pick one'}]}));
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

// the full record of `old` says in its first recent line which file it came from; its summary keeps the last line only
const LONG = 'a long idea '.repeat(40);
const OLD = {idea: LONG, state: 'closed', prs: [{number: 7, url: 'http://127.0.0.1:9/7', state: 'MERGED', mergedAt: '2026-11-01T09:00:00Z', checks: []}], nodes: [{node: 'impl', status: 'done', runs_total: 1}]};
const record = (from: string, extra: object = {}): object => closed('old', {...OLD, recent: [from, 'last'], ...extra});
const summary = (extra: object = {}): object => closed('old', {...OLD, slim: true, idea: LONG.slice(0, 200), recent: ['last'], ...extra});
const from = (s: ViewSnapshot): string | undefined => s.lanes.find((l) => l.lane === 'old')?.recent[0];

/** A lane folder with a summary, its view.d file and a view.json that says something else. */
function closedFolder(viewJson: string): string {
  const dir = folder();
  mkdirSync(join(dir, 'view.d'));
  put(join(dir, 'view.json'), viewJson);
  put(join(dir, 'view-panel.json'), JSON.stringify([open('one'), summary()]));
  return dir;
}
const index = (lanes: readonly object[]): string => JSON.stringify({view_version: 1, seq: 1, lanes});
const ENTRY = {file: 'old~2.json', lane: 'old', lane_file: '/r/closed/old.yaml', root: '/r', section: 'closed'};

test('an opened CLOSED lane reads its own file of view.d, found by the index; without it, view.json', async () => {
  const dir = closedFolder(JSON.stringify([open('one'), record('from view.json')]));
  try {
    put(join(dir, 'view.d', 'old.json'), JSON.stringify(closed('Old', {...OLD, recent: ['another lane', 'last']})));
    put(join(dir, 'view.d', 'old~2.json'), JSON.stringify(record('from view.d')));
    put(join(dir, 'view.d', 'index.json'), index([{...ENTRY, file: 'old.json', lane: 'Old', lane_file: '/r/closed/Old.yaml'}, ENTRY]));
    const source = new FileSource([dir], NO_WATCH);
    await source.want(['/r#old']);
    assert.equal(from(source.current()), 'from view.d');
    await source.want([]);
    assert.equal(from(source.current()), 'last', 'closed again: the summary');
    put(join(dir, 'view.d', 'index.json'), index([{...ENTRY, file: '../view.json'}]));
    await source.want(['/r#old']);
    assert.equal(from(source.current()), 'from view.json', 'a name that is no file of view.d is not followed');
  } finally { rmSync(dir, {recursive: true, force: true}); }
});

test('an old file of view.d beside a newer summary is not used: view.json is, and a corrected file is found again', async () => {
  const changes: readonly object[] = [{state: 'merged'}, {closed: '2026-10-01T10:00:00Z'}, {idea: 'another idea'}, {epic: 'beds'}, {recent: ['from view.d', 'another last line']},
    {prs: []}, {prs: [{...OLD.prs[0], state: 'OPEN', mergedAt: null}]}, {nodes: [{node: 'impl', status: 'failed', runs_total: 1}]}, {costs: {schema: 1, total: {cost: 1}}}];
  for (const old of changes) {
    const dir = closedFolder(JSON.stringify([open('one'), record('from view.json')]));
    try {
      put(join(dir, 'view.d', 'old~2.json'), JSON.stringify(record('from view.d', old)));
      put(join(dir, 'view.d', 'index.json'), index([ENTRY]));
      const source = new FileSource([dir], NO_WATCH);
      await source.want(['/r#old']);
      assert.equal(from(source.current()), 'from view.json', `old in view.d: ${JSON.stringify(old)}`);
    } finally { rmSync(dir, {recursive: true, force: true}); }
  }
});

/** Runs `f` while each open of `path` fails (a disk that gives up); the number of tries. */
async function broken(path: string, f: () => Promise<void>): Promise<number> {
  let tries = 0;
  const was = fs.promises.open;
  (fs.promises as {open: unknown}).open = async (p: string, ...rest: unknown[]) => {
    if (p === path) { tries += 1; throw Object.assign(new Error('EIO: i/o error'), {code: 'EIO'}); }
    return (was as (...a: unknown[]) => unknown)(p, ...rest);
  };
  syncBuiltinESMExports();
  try { await f(); } finally { (fs.promises as {open: unknown}).open = was; syncBuiltinESMExports(); }
  return tries;
}

test('a view file that cannot be read keeps what was shown, and the next poll reads it again', async () => {
  let off = (): void => undefined;
  const dir = closedFolder(JSON.stringify([open('one'), record('from view.json')]));
  try {
    put(join(dir, 'view-repos.json'), JSON.stringify({view_version: 1, keeps: [{root: '/r', value: '3', from: 'default'}], orchestrators: []}));
    put(join(dir, 'view-standup.error'), 'first reason\n');
    const source = new FileSource([dir], NO_WATCH);
    const keeps = source.current().repos?.keeps.length;
    let emits = 0;
    off = source.subscribe(() => { emits += 1; });
    put(join(dir, 'view-standup.error'), 'second reason\n');
    await broken(join(dir, 'view-standup.error'), async () => { await source.refresh(); await source.refresh(); });
    assert.equal(source.current().standupError, 'first reason', 'the last one stays');
    await source.refresh();
    assert.equal(source.current().standupError, 'second reason');
    put(join(dir, 'view-panel.json'), JSON.stringify([open('one'), open('two')]));
    await broken(join(dir, 'view-repos.json'), () => source.refresh());
    assert.equal(source.current().lanes.length, 2);
    assert.equal(source.current().repos?.keeps.length, keeps, 'the repository facts stay');
    await source.refresh();
    put(join(dir, 'view-panel.json'), JSON.stringify([open('one'), open('two'), open('three')]));
    emits = 0;
    const tries = await broken(join(dir, 'view-panel.json'), async () => { for (let i = 0; i < 3; i++) await source.refresh(); });
    assert.equal(tries, 3, 'each poll tries again');
    assert.equal(emits, 1, 'and says it once');
    assert.equal(source.current().lanes.length, 2, 'the last good lanes stay');
    assert.match((source.current().problems ?? []).join(), /view-panel\.json EIO/);
    await source.refresh();
    assert.equal(source.current().lanes.length, 3);
    assert.deepEqual(source.current().problems, []);
  } finally { off(); rmSync(dir, {recursive: true, force: true}); }
});

test('the full record of an opened CLOSED lane that cannot be read is read again on the next poll', async () => {
  const dir = closedFolder(JSON.stringify([open('one'), record('from view.json')]));
  try {
    const source = new FileSource([dir], NO_WATCH);
    await broken(join(dir, 'view.json'), () => source.want(['/r#old']));
    assert.equal(from(source.current()), 'last');
    await source.refresh();
    assert.equal(from(source.current()), 'from view.json');
  } finally { rmSync(dir, {recursive: true, force: true}); }
});

test('panel-ui.json, status.json and a session file that cannot be read keep their last content, and the next poll reads them again', async () => {
  const root = folder();
  const [ui, gh, sessions] = [join(root, 'panel-ui.json'), join(root, 'status.json'), join(root, 'sessions')];
  mkdirSync(sessions);
  const SINCE = '2026-12-01T02:00:00Z';
  const stale = (since: string): string => JSON.stringify({ok_at: '2026-12-01T01:00:00Z', stale_since: since, error: 'no network', backoff_until: null});
  const dismissed = (extra: object = {}): string => JSON.stringify({dismissed_alerts: {'gh-facts': SINCE}, ...extra});
  put(ui, dismissed());
  put(gh, stale(SINCE));
  put(join(sessions, 'a.yaml'), JSON.stringify({needs: [{id: 1, person: 'access', text: 'one'}]}));
  const source = new LiveSource({laneDirs: [], sessionDir: sessions, ghStatusPath: gh, uiStatePath: ui, sessionToJson: async (t) => t, pollMs: 20, debounceMs: 5, watch: false, clockMs: 60_000});
  const until = async (ok: () => boolean, why: string): Promise<void> => { for (let i = 0; i < 250; i++) { if (ok()) return; await sleep(20); } assert.fail(why); };
  const alerts = (): number => source.current().needs.filter((n) => n.alert).length;
  const asks = (): number => source.current().needs.filter((n) => !n.alert).length;
  /** At least two polls see the file fail. */
  const fails = (path: string, write: () => void): Promise<number> => broken(path, async () => {
    write();
    let polls = 0;
    const off = source.onPoll(() => { polls += 1; });
    await until(() => polls >= 4, 'the polls go on');
    off();
  });
  try {
    await until(() => asks() === 1, 'the first read');
    assert.equal(alerts(), 0, 'dismissed');
    assert.ok(await fails(ui, () => put(ui, dismissed({needs_open: true}))) >= 2, 'each poll tries again');
    assert.equal(alerts(), 0, 'a failed read brings no dismissed alert back');
    assert.ok(await fails(gh, () => put(gh, stale('2026-12-02T02:00:00Z'))) >= 2);
    assert.equal(alerts(), 0, 'the last status stays');
    await until(() => alerts() === 1, 'the new status is read on a later poll');
    const b = join(sessions, 'a.yaml');
    assert.ok(await fails(b, () => put(b, JSON.stringify({needs: [{id: 1, person: 'access', text: 'one'}, {id: 2, person: 'access', text: 'two'}]}))) >= 2);
    assert.equal(asks(), 1, 'the last needs stay');
    await until(() => asks() === 2, 'the new needs are read on a later poll');
    rmSync(ui);
    put(gh, stale(SINCE));
    await until(() => source.current().needs.some((n) => n.alert?.of === SINCE), 'a missing file dismisses nothing');
  } finally { source.close(); rmSync(root, {recursive: true, force: true}); }
});

test('a report that cannot be read is read again on the next check', async () => {
  const root = folder();
  const path = join(root, 'r.md');
  put(path, '# one');
  const reader = new ReportReader();
  let emits = 0;
  reader.subscribe(() => { emits += 1; });
  try {
    await broken(path, async () => {
      reader.want(path);
      await reader.settled();
      emits = 0;
      reader.check();
      await reader.settled();
    });
    assert.equal(reader.current()?.state, 'error');
    assert.equal(emits, 0, 'the same reason is not drawn again');
    reader.check();
    await reader.settled();
    assert.equal(reader.current()?.state, 'ok');
  } finally { rmSync(root, {recursive: true, force: true}); }
});

/** A folder with two reports and a reader whose reads end only when the test says so; `reads` are the started ones. */
function gated(): {root: string; a: string; b: string; reader: ReportReader; reads: {path: string; end: (r?: Bounded) => void}[]; poll: (reads: number) => Promise<void>; shown: (text: string) => Promise<void>} {
  const root = folder();
  const [a, b] = [join(root, 'a.md'), join(root, 'b.md')];
  put(a, 'a one');
  put(b, 'b one');
  const reads: {path: string; end: (r?: Bounded) => void}[] = [];
  const reader = new ReportReader({read: async (path, max) => {
    const r = await readBounded(path, max);
    return new Promise((resolve) => { reads.push({path, end: (other) => resolve(other ?? r)}); });
  }});
  /** Polls until `n` reads have started, then some more times. */
  const poll = async (n: number): Promise<void> => {
    for (let i = 0; i < 250 && reads.length < n; i++) { reader.check(); await sleep(10); }
    for (let i = 0; i < 5; i++) { reader.check(); await sleep(10); }
    assert.equal(reads.length, n, 'one change starts one read');
  };
  const shown = async (text: string): Promise<void> => {
    const now = (): string | undefined => { const d = reader.current(); return d?.state === 'ok' ? d.text : undefined; };
    for (let i = 0; i < 250 && now() !== text; i++) await sleep(10);
    assert.equal(now(), text);
  };
  return {root, a, b, reader, reads, poll, shown};
}

test('a changed report that takes longer to read than the time between two polls: one read, and its text shows', async () => {
  const {root, a, reader, reads, poll, shown} = gated();
  try {
    reader.want(a);
    await poll(1);
    reads[0]?.end();
    await shown('a one');
    put(a, 'a second');
    await poll(2);
    reads[1]?.end();
    await shown('a second');
    await poll(2);
  } finally { rmSync(root, {recursive: true, force: true}); }
});

test('another report while a slow read runs: the old read neither shows nor stops the reads of the new one', async () => {
  const {root, a, b, reader, reads, poll, shown} = gated();
  try {
    reader.want(a);
    await poll(1);
    reads[0]?.end();
    await shown('a one');
    put(a, 'a second');
    await poll(2);
    reader.want(b);
    await poll(3);
    reads[1]?.end();
    await poll(3);
    assert.deepEqual(reader.current(), {path: b, state: 'reading'});
    reads[2]?.end();
    await shown('b one');
    put(b, 'b second');
    await poll(4);
    reader.want(null);
    reader.want(a);
    await poll(5);
    reads[4]?.end();
    await shown('a second');
    put(a, 'a number three');
    await poll(6);
    reads[5]?.end();
    await shown('a number three');
  } finally { rmSync(root, {recursive: true, force: true}); }
});

test('a slow read that fails: the next poll starts one new read, and its text shows', async () => {
  const {root, a, reader, reads, poll, shown} = gated();
  try {
    reader.want(a);
    await poll(1);
    reads[0]?.end({ok: false, reason: 'EIO'});
    await poll(2);
    assert.equal(reader.current()?.state, 'error');
    reads[1]?.end({ok: false, reason: 'EIO'});
    await poll(3);
    reads[2]?.end();
    await shown('a one');
  } finally { rmSync(root, {recursive: true, force: true}); }
});

test('view.json over the limit: each of 440 CLOSED lanes still opens with its full record, from its own file', async () => {
  const dir = folder();
  try {
    const names = Array.from({length: 440}, (_, i) => `old-${i}`);
    mkdirSync(join(dir, 'view.d'));
    for (const n of names) put(join(dir, 'view.d', `${n}.json`), JSON.stringify(closed(n, {recent: [`full ${n}`, 'last']})));
    put(join(dir, 'view.d', 'index.json'), index(names.map((n) => ({file: `${n}.json`, lane: n, lane_file: `/r/closed/${n}.yaml`, root: '/r', section: 'closed'}))));
    put(join(dir, 'view.json'), 'x'.repeat(VIEW_MAX + 1));
    put(join(dir, 'view-panel.json'), JSON.stringify(names.map((n) => closed(n, {slim: true, recent: ['last']}))));
    const source = new FileSource([dir], NO_WATCH);
    await source.want(names.map((n) => `/r#${n}`));
    assert.deepEqual(source.current().lanes.map((l) => l.recent[0]), names.map((n) => `full ${n}`));
    assert.deepEqual(source.current().problems, []);
  } finally { rmSync(dir, {recursive: true, force: true}); }
});

test('view.json over the limit and an old view-panel.json: the lanes of the small file show, and one line says so until a new one comes', async () => {
  const dir = folder();
  try {
    put(join(dir, 'view.json'), 'x'.repeat(VIEW_MAX + 1));
    put(join(dir, 'view-panel.json'), JSON.stringify([open('one')]));
    age(join(dir, 'view-panel.json'), 95);
    const source = new FileSource([dir], NO_WATCH);
    assert.deepEqual(source.current().lanes.map((l) => l.lane), ['one']);
    assert.deepEqual(source.current().problems, [`view.json over 8 MiB: the older view-panel.json is shown: ${join(dir, 'view-panel.json')}`]);
    put(join(dir, 'view-panel.json'), JSON.stringify([open('one'), open('two')]));
    await source.refresh();
    assert.deepEqual(source.current().lanes.map((l) => l.lane), ['one', 'two']);
    assert.deepEqual(source.current().problems, [], 'the line goes with the new file');
  } finally { rmSync(dir, {recursive: true, force: true}); }
});

test('no file of view.d and a view.json over the limit: one line says the record is too large', async () => {
  const dir = closedFolder(`[${JSON.stringify(record('from view.json', {pad: 'x'.repeat(VIEW_MAX)}))}]`);
  try {
    const source = new FileSource([dir], NO_WATCH);
    await source.want(['/r#old']);
    const said = (source.current().problems ?? []).filter((p) => /too large/.test(p));
    assert.deepEqual(said, [`the full record of old is too large to show (view.json over 8 MiB): its summary is shown: ${join(dir, 'view.json')}`]);
    assert.equal(from(source.current()), 'last');
    await source.want([]);
    assert.deepEqual(source.current().problems, [], 'the line goes with the lane');
  } finally { rmSync(dir, {recursive: true, force: true}); }
});
