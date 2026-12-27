// LiveSource: the real data path. The lane folders (found once, again when the
// repository registry changes), the orchestrator needs from the session files,
// the GitHub facts stale line from the per-user status.json, and a clock for
// the durations. Every test runs on temporary folders; a session file is turned
// into JSON by an injected reader, so no yq runs here.
import assert from 'node:assert/strict';
import {mkdirSync, mkdtempSync, readFileSync, renameSync, rmSync, unlinkSync, writeFileSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {test} from 'node:test';
import {alertsFor} from '../src/model/alerts.js';
import {FIXTURE} from '../src/model/fixture.js';
import {buildRows} from '../src/model/rows.js';
import type {ViewSnapshot} from '../src/model/types.js';
import {FileSource} from '../src/source/file-source.js';
import {staleLine} from '../src/source/gh-stale.js';
import {LiveSource, type LiveSourceOptions} from '../src/source/live-source.js';
import {parseView} from '../src/source/parse-view.js';

const OPT = {flipped: new Set<string>(), allClosed: false, filter: '', width: 60};
const sleep = (ms: number): Promise<void> => new Promise((r) => setTimeout(r, ms));

function folder(): string {
  return mkdtempSync(join(tmpdir(), 'panel-live-test-'));
}

/** Writes a file as the engine does: a temporary file, then mv. */
function put(path: string, text: string): void {
  writeFileSync(`${path}.tmp`, text);
  renameSync(`${path}.tmp`, path);
}

function lanes(names: readonly string[]): unknown[] {
  return names.map((n, i) => ({...(FIXTURE.lanes[i % FIXTURE.lanes.length] as object), lane: n}));
}

/** The local HH:MM of an ISO time, as ghfacts.sh stale-line prints it. */
function hm(iso: string): string {
  const d = new Date(iso);
  return `${String(d.getHours()).padStart(2, '0')}:${String(d.getMinutes()).padStart(2, '0')}`;
}

/** Waits until `ok(snapshot)` holds; fails after `ms` with `why`. */
async function until(source: LiveSource, ok: (s: ViewSnapshot) => boolean, ms: number, why: string): Promise<ViewSnapshot> {
  if (ok(source.current())) return source.current();
  return new Promise((resolve, reject) => {
    const stop = source.subscribe((s) => { if (ok(s)) { clearTimeout(t); stop(); resolve(s); } });
    const t = setTimeout(() => { stop(); reject(new Error(`${why}; last snapshot: ${JSON.stringify({lanes: source.current().lanes.map((l) => l.lane), needs: source.current().needs, ghStale: source.current().ghStale, problems: source.current().problems})}`)); }, ms);
  });
}

function options(root: string, extra: Partial<LiveSourceOptions>): LiveSourceOptions {
  return {
    sessionDir: join(root, 'sessions'),
    ghStatusPath: join(root, 'gh', 'status.json'),
    sessionToJson: async (text) => text, // the test's session files are JSON already
    pollMs: 100,
    debounceMs: 20,
    watch: true,
    clockMs: 30_000,
    ...extra,
  };
}

test('staleLine: nothing while the facts are fresh, the ghfacts.sh line while stale', () => {
  assert.equal(staleLine({ok_at: '2026-12-01T01:00:00Z', stale_since: null}), '', 'fresh facts give no line');
  assert.equal(staleLine({}), '', 'no status yet gives no line');
  assert.equal(staleLine('not an object'), '', 'a bad status gives no line');
  const since = '2026-12-01T01:02:00Z';
  const next = '2026-12-01T01:17:00Z';
  assert.equal(staleLine({stale_since: since, backoff_until: next, kind: 'ratelimit', error: 'HTTP 403'}),
    `GitHub facts stale since ${hm(since)} (rate limited; next try ${hm(next)})`, 'a rate limit is named');
  assert.equal(staleLine({stale_since: since, backoff_until: next, kind: 'network', error: 'error connecting to api.github.com'}),
    `GitHub facts stale since ${hm(since)} (network error; next try ${hm(next)})`, 'a network error is not called a limit');
  assert.equal(staleLine({stale_since: since, backoff_until: null, error: 'gh: not logged in'}),
    `GitHub facts stale since ${hm(since)} (gh: not logged in; next try ?)`, 'another error shows its text');
});

test('alertsFor: the GitHub stale line is an alert line, after the file problems', () => {
  const snap = {...FIXTURE, problems: ['bad view'], ghStale: 'GitHub facts stale since 01:02 (rate limited; next try 01:17)'};
  assert.deepEqual(alertsFor(snap, buildRows(snap, OPT)), ['bad view', 'GitHub facts stale since 01:02 (rate limited; next try 01:17)']);
});

test('parseView: a newer view_version major asks to update the plugin; version 1 and none are fine', () => {
  assert.equal(parseView(JSON.stringify([{view_version: 1, lane: 'a', section: 'working'}])).newer, null);
  assert.equal(parseView(JSON.stringify([{lane: 'a', section: 'working'}])).newer, null);
  assert.equal(parseView(JSON.stringify([{view_version: 2, lane: 'a', section: 'working'}])).newer, 2);
});

test('FileSource: a view.json of a newer version is read and the problem says to update the plugin', () => {
  const dir = folder();
  try {
    put(join(dir, 'view.json'), JSON.stringify([{view_version: 3, lane: 'a', section: 'working'}]));
    const snap = new FileSource([dir]).current();
    assert.equal(snap.lanes.length, 1, 'the lanes are still drawn');
    assert.match((snap.problems ?? []).join('\n'), /view\.json version 3 is newer than this panel: update the plugin/);
  } finally { rmSync(dir, {recursive: true, force: true}); }
});

test('FileSource.setDirs: a new lane folder is read and watched, a dropped one leaves', async () => {
  const a = folder();
  const b = folder();
  try {
    put(join(a, 'view.json'), JSON.stringify(lanes(['in-a'])));
    put(join(b, 'view.json'), JSON.stringify(lanes(['in-b'])));
    const source = new FileSource([a], {debounceMs: 20, pollMs: 60_000, watch: true});
    const seen: ViewSnapshot[] = [];
    const stop = source.subscribe((s) => seen.push(s));
    source.setDirs([a, b]);
    assert.deepEqual(source.current().lanes.map((l) => l.lane).sort(), ['in-a', 'in-b'], 'the new folder is read at once');
    assert.ok(seen.length >= 1, 'the subscriber hears of the new folder');
    put(join(b, 'view.json'), JSON.stringify(lanes(['in-b2'])));
    await sleep(200);
    assert.deepEqual(source.current().lanes.map((l) => l.lane).sort(), ['in-a', 'in-b2'], 'the new folder is watched');
    source.setDirs([b]);
    assert.deepEqual(source.current().lanes.map((l) => l.lane), ['in-b2'], 'a dropped folder takes its lanes away');
    stop();
  } finally {
    rmSync(a, {recursive: true, force: true});
    rmSync(b, {recursive: true, force: true});
  }
});

test('LiveSource: lane folders come from discovery; a registry change finds them again', async () => {
  const root = folder();
  const a = join(root, 'a');
  const b = join(root, 'b');
  const registry = join(root, 'repos');
  try {
    mkdirSync(a);
    mkdirSync(b);
    put(join(a, 'view.json'), JSON.stringify(lanes(['lane-a'])));
    put(join(b, 'view.json'), JSON.stringify(lanes(['lane-b'])));
    put(registry, 'a\n');
    let runs = 0;
    const discover = async (): Promise<string[]> => {
      runs += 1;
      return readFileSync(registry, 'utf8').split('\n').filter(Boolean).map((n) => join(root, n));
    };
    const source = new LiveSource(options(root, {discover, registryPath: registry}));
    await until(source, (s) => s.lanes.some((l) => l.lane === 'lane-a'), 1000, 'the discovered folder is read');
    put(registry, 'a\nb\n');
    const snap = await until(source, (s) => s.lanes.some((l) => l.lane === 'lane-b'), 1500, 'a registry change finds the new folder');
    assert.deepEqual(snap.lanes.map((l) => l.lane).sort(), ['lane-a', 'lane-b']);
    const before = runs;
    await sleep(400);
    assert.equal(runs, before, 'no discovery runs while the registry does not change');
    source.close();
  } finally { rmSync(root, {recursive: true, force: true}); }
});

test('LiveSource: discovery that finds no lane folder says so', async () => {
  const root = folder();
  try {
    const source = new LiveSource(options(root, {discover: async () => []}));
    const snap = await until(source, (s) => (s.problems ?? []).some((p) => /no lane folder found/.test(p)), 1000, 'an empty discovery is a problem line');
    assert.equal(snap.lanes.length, 0);
    source.close();
  } finally { rmSync(root, {recursive: true, force: true}); }
});

test('LiveSource: the orchestrator needs come from the session files and follow their changes', async () => {
  const root = folder();
  const lane = join(root, 'lane');
  const sessions = join(root, 'sessions');
  try {
    mkdirSync(lane);
    mkdirSync(sessions);
    put(join(lane, 'view.json'), JSON.stringify(lanes(['x'])));
    put(join(sessions, 'orch-1.yaml'), JSON.stringify({needs: [{id: 4, person: 'access', text: 'pick a name', prompts: ['use foo', 'use bar']}]}));
    put(join(sessions, 'orch-2.yaml'), JSON.stringify({needs: []}));
    let reads = 0;
    const source = new LiveSource(options(root, {
      laneDirs: [lane],
      sessionToJson: async (text) => { reads += 1; return text; },
    }));
    let snap = await until(source, (s) => s.needs.length === 1, 1000, 'the session need is read');
    assert.deepEqual(snap.needs, [{session: 'orch-1', id: 4, text: 'pick a name', prompts: ['use foo', 'use bar']}]);
    // both files read once (the bounded read comes first, so the second count can land later)
    for (let k = 0; k < 50 && reads < 2; k++) await sleep(20);
    const settled = reads;
    assert.equal(settled, 2);
    await sleep(350);
    assert.equal(reads, settled, 'an unchanged session file is not read again');
    put(join(sessions, 'orch-2.yaml'), JSON.stringify({needs: [{id: 1, person: 'access', text: 'approve the plan'}]}));
    snap = await until(source, (s) => s.needs.length === 2, 1000, 'a changed session file is read again');
    assert.deepEqual(snap.needs.map((n) => `${n.session}:${n.id}:${n.prompts.length}`).sort(), ['orch-1:4:2', 'orch-2:1:0']);
    unlinkSync(join(sessions, 'orch-1.yaml'));
    snap = await until(source, (s) => s.needs.length === 1, 1000, 'a removed session file takes its needs away');
    assert.equal(snap.needs[0]?.session, 'orch-2');
    put(join(sessions, 'orch-2.yaml'), 'not json at all');
    await sleep(300);
    assert.equal(source.current().needs.length, 1, 'a session file that cannot be read keeps its last needs');
    source.close();
  } finally { rmSync(root, {recursive: true, force: true}); }
});

test('LiveSource: a session need linked to a lane that works waits under the lane, not under NEEDS YOU', async () => {
  const root = folder();
  const lane = join(root, 'lane');
  const sessions = join(root, 'sessions');
  try {
    mkdirSync(lane);
    mkdirSync(sessions);
    const [busy] = lanes(['fix']) as Record<string, unknown>[];
    put(join(lane, 'view.json'), JSON.stringify([{...busy, waiting_needs: [{session: 'orch-1', id: 2, title: 'Merge the fix'}]}]));
    put(join(sessions, 'orch-1.yaml'), JSON.stringify({needs: [{id: 1, person: 'access', text: 'reload the plugins'}, {id: 2, person: 'access', title: 'Merge the fix', text: 'merge it', lane: 'fix', repo: '/r'}]}));
    const source = new LiveSource(options(root, {laneDirs: [lane]}));
    let snap = await until(source, (s) => s.needs.length === 1 && s.lanes.length === 1, 1000, 'the unlinked need is read, the held one is left out');
    assert.deepEqual(snap.needs.map((n) => n.id), [1], 'only the unlinked need is under NEEDS YOU');
    const text = buildRows(snap, {...OPT, width: 120}).flatMap((r) => ('text' in r && typeof r.text === 'string' ? [r.text] : []));
    assert.ok(text.includes('waiting for the lane: Merge the fix'), `the lane row names the held need: ${JSON.stringify(text)}`);
    // the lane settles: the engine writes waiting_needs empty, and the need is back with no write to the session file
    put(join(lane, 'view.json'), JSON.stringify([{...busy, waiting_needs: []}]));
    snap = await until(source, (s) => s.needs.length === 2, 1000, 'the settled lane gives the need back');
    assert.deepEqual(snap.needs.map((n) => n.id), [1, 2]);
    source.close();
  } finally { rmSync(root, {recursive: true, force: true}); }
});

test('LiveSource: the GitHub stale line follows status.json; it is never a lane problem', async () => {
  const root = folder();
  const lane = join(root, 'lane');
  try {
    mkdirSync(lane);
    mkdirSync(join(root, 'gh'));
    put(join(lane, 'view.json'), JSON.stringify(lanes(['x'])));
    const source = new LiveSource(options(root, {laneDirs: [lane]}));
    assert.equal(source.current().ghStale ?? '', '', 'no status file: no line');
    put(join(root, 'gh', 'status.json'), JSON.stringify({stale_since: '2026-12-01T01:02:00Z', backoff_until: '2026-12-01T01:17:00Z', kind: 'ratelimit'}));
    const snap = await until(source, (s) => (s.ghStale ?? '') !== '', 1000, 'a stale status shows the line');
    assert.match(snap.ghStale ?? '', /^GitHub facts stale since .* \(rate limited; next try .*\)$/);
    assert.ok(!(snap.problems ?? []).some((p) => p.includes('GitHub')), 'the stale line is not a file problem');
    put(join(root, 'gh', 'status.json'), JSON.stringify({ok_at: '2026-12-01T01:20:00Z', stale_since: null}));
    await until(source, (s) => (s.ghStale ?? '') === '', 1000, 'a fresh status clears the line');
    source.close();
  } finally { rmSync(root, {recursive: true, force: true}); }
});

test('LiveSource: the clock moves "now" for the durations without reading a file', async () => {
  const root = folder();
  const lane = join(root, 'lane');
  try {
    mkdirSync(lane);
    put(join(lane, 'view.json'), JSON.stringify(lanes(['x'])));
    const source = new LiveSource(options(root, {laneDirs: [lane], clockMs: 120, pollMs: 60_000, watch: false}));
    const first = source.current().now;
    await sleep(20);
    const snap = await until(source, (s) => s.now !== first, 1000, 'the clock gives a new now');
    assert.ok(Date.parse(snap.now) > Date.parse(first), 'now moves forward');
    source.close();
  } finally { rmSync(root, {recursive: true, force: true}); }
});
