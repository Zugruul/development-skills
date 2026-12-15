// The data pane's change detection (plan section 3, "Change detection"; addendum: one StreamSource
// per monitor lane, and a watch and a poll on streams/lanes/). Each live change, with watching on and
// with the poll only, must be on screen within 1 s (watching) or 1.5 s (poll only).
import assert from 'node:assert/strict';
import {appendFileSync, mkdirSync, mkdtempSync, renameSync, rmSync, writeFileSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {test} from 'node:test';
import {RedrawGate} from '../src/source/redraw-gate.js';
import {RepoStreams, type DataSnapshot} from '../src/source/repo-streams.js';
import {StreamSource} from '../src/source/stream-source.js';
import {EVENT_LIMIT} from './budget.js';

const T0 = Date.UTC(2026, 11, 4, 15, 0, 0);
const sleep = (ms: number): Promise<void> => new Promise((r) => setTimeout(r, ms));

function repo(): {common: string; lanes: string} {
  const common = mkdtempSync(join(tmpdir(), 'repo-streams-'));
  const lanes = join(common, 'herdr-graph', 'streams', 'lanes');
  return {common, lanes};
}
function push(lanes: string, lane: string, stream: string, rec: object): void {
  const dir = join(lanes, lane, 's', stream);
  mkdirSync(dir, {recursive: true});
  appendFileSync(join(dir, 'active.jsonl'), `${JSON.stringify(rec)}\n`);
}
function state(lanes: string, lane: string, stream: string, rec: object): void {
  const dir = join(lanes, lane, 's', stream);
  mkdirSync(dir, {recursive: true});
  writeFileSync(join(dir, 'state.json.9.tmp'), JSON.stringify(rec));
  renameSync(join(dir, 'state.json.9.tmp'), join(dir, 'state.json'));
}
const msgsOf = (s: DataSnapshot, lane: string, stream: string): string[] =>
  s.lanes.find((l) => l.lane === lane)?.streams.find((x) => x.id === stream)?.logs.map((l) => l.msg) ?? [];

/** Resolves once `ok` holds for the feed's snapshot, else rejects after `ms`; gives the time taken. */
async function until(feed: RepoStreams, ok: (s: DataSnapshot) => boolean, ms: number): Promise<number> {
  const t0 = Date.now();
  while (Date.now() - t0 < ms) {
    if (ok(feed.current())) return Date.now() - t0;
    await sleep(20);
  }
  throw new Error(`not seen within ${ms} ms: ${JSON.stringify(feed.current().lanes.map((l) => [l.lane, l.streams.map((s) => s.id)]))}`);
}

for (const watch of [true, false]) {
  const mode = watch ? 'watching' : 'poll only';
  // watching: no poll comes within EVENT_LIMIT, so each change seen came from the watch
  const pollMs = watch ? 60_000 : 1000;
  test(`live changes (${mode}): append, state replace, rotation, a first push, a drop, an age deletion, a late s/ folder`, async () => {
    const {common, lanes} = repo();
    mkdirSync(join(lanes, 'mon'), {recursive: true}); // the lane folder, no s/ yet
    const feed = new RepoStreams(common, {watch, pollMs});
    feed.start();
    try {
      await until(feed, (s) => s.lanes.some((l) => l.lane === 'mon'), EVENT_LIMIT);
      // an s/ folder that appears after the pane opened, from a first push that stopped after its append
      push(lanes, 'mon', 'api', {t: 'log', ts: T0, msg: 'first'});
      await until(feed, (s) => msgsOf(s, 'mon', 'api').includes('first'), EVENT_LIMIT);
      // an append
      push(lanes, 'mon', 'api', {t: 'log', ts: T0 + 1, msg: 'second'});
      await until(feed, (s) => msgsOf(s, 'mon', 'api').includes('second'), EVENT_LIMIT);
      // a state.json replace
      state(lanes, 'mon', 'pods', {t: 'kv', ts: T0, items: {a: '1'}});
      await until(feed, (s) => s.lanes[0]?.streams.some((x) => x.id === 'pods') ?? false, EVENT_LIMIT);
      state(lanes, 'mon', 'pods', {t: 'kv', ts: T0 + 5, items: {a: '2'}});
      await until(feed, (s) => JSON.stringify(s.lanes[0]?.streams.find((x) => x.id === 'pods')?.state?.['items']) === '{"a":"2"}', EVENT_LIMIT);
      // a rotation, then an append to the new file
      const api = join(lanes, 'mon', 's', 'api');
      renameSync(join(api, 'active.jsonl'), join(api, 'old.jsonl'));
      push(lanes, 'mon', 'api', {t: 'log', ts: T0 + 2, msg: 'third'});
      await until(feed, (s) => msgsOf(s, 'mon', 'api').join(',') === 'first,second,third', EVENT_LIMIT);
      // an engine age deletion (old.jsonl removed): the history stays, labelled deleted
      rmSync(join(api, 'old.jsonl'));
      await until(feed, (s) => s.lanes[0]?.streams.find((x) => x.id === 'api')?.deleted !== null, EVENT_LIMIT);
      assert.deepEqual(msgsOf(feed.current(), 'mon', 'api'), ['first', 'second', 'third']);
      // a dropped stream (monitor.sh streams --drop deletes its folder)
      rmSync(join(lanes, 'mon', 's', 'pods'), {recursive: true});
      await until(feed, (s) => !(s.lanes[0]?.streams.some((x) => x.id === 'pods' && !x.gone) ?? true), EVENT_LIMIT);
    } finally {
      feed.stop();
      rmSync(common, {recursive: true, force: true});
    }
  });

  test(`monitor folders (${mode}): a lane folder that appears adds a tab, one that goes removes it`, async () => {
    const {common, lanes} = repo();
    const feed = new RepoStreams(common, {watch, pollMs});
    feed.start();
    try {
      assert.deepEqual(feed.current().lanes, [], 'no streams/ folder yet: no lane');
      push(lanes, 'mon-b', 'x', {t: 'log', ts: T0, msg: 'b'});
      push(lanes, 'mon-a', 'x', {t: 'log', ts: T0, msg: 'a'});
      await until(feed, (s) => s.lanes.length === 2, EVENT_LIMIT);
      assert.deepEqual(feed.current().lanes.map((l) => l.lane), ['mon-a', 'mon-b'], 'by name without an order');
      feed.setOrder(['mon-b', 'mon-a']);
      assert.deepEqual(feed.current().lanes.map((l) => l.lane), ['mon-b', 'mon-a'], 'the graph panel\'s lane order');
      writeFileSync(join(lanes, 'mon-b', '.closed'), String(Math.floor(T0 / 1000)));
      await until(feed, (s) => s.lanes.find((l) => l.lane === 'mon-b')?.closed === true, EVENT_LIMIT);
      rmSync(join(lanes, 'mon-a'), {recursive: true});
      await until(feed, (s) => s.lanes.map((l) => l.lane).join() === 'mon-b', EVENT_LIMIT);
      // stray entries never count: a file, a folder named like no lane
      writeFileSync(join(lanes, 'stray'), 'x');
      mkdirSync(join(lanes, '.x'));
      mkdirSync(join(lanes, 'Bad Name'));
      await sleep(watch ? 300 : 1200);
      assert.deepEqual(feed.current().lanes.map((l) => l.lane), ['mon-b']);
    } finally {
      feed.stop();
      rmSync(common, {recursive: true, force: true});
    }
  });
}

test('a failed watcher falls back to the poll', async () => {
  const {common, lanes} = repo();
  push(lanes, 'mon', 'api', {t: 'log', ts: T0, msg: 'one'});
  const feed = new RepoStreams(common, {watch: true, pollMs: 1000, watchFn: () => { throw new Error('ENOSPC'); }});
  feed.start();
  try {
    await until(feed, (s) => msgsOf(s, 'mon', 'api').includes('one'), EVENT_LIMIT);
    push(lanes, 'mon', 'api', {t: 'log', ts: T0 + 1, msg: 'two'});
    await until(feed, (s) => msgsOf(s, 'mon', 'api').includes('two'), EVENT_LIMIT);
  } finally {
    feed.stop();
    rmSync(common, {recursive: true, force: true});
  }
});

test('the redraw gate: at most 4 redraws a second, none when nothing changed, none while paused', async () => {
  let fired = 0;
  const gate = new RedrawGate(() => { fired++; }, 250);
  await sleep(600);
  assert.equal(fired, 0, 'no change: no redraw');
  const t0 = Date.now();
  while (Date.now() - t0 < 1000 || (fired < 3 && Date.now() - t0 < EVENT_LIMIT)) { gate.poke(); await sleep(10); }
  const most = Math.floor((Date.now() - t0) / 250) + 1;
  await sleep(300);
  assert.ok(fired >= 3 && fired <= most, `${fired} redraws, at most ${most} for the time of the changes`);
  const before = fired;
  gate.pause(true);
  gate.poke();
  await sleep(400);
  assert.equal(fired, before, 'paused: no redraw');
  gate.pause(false);
  for (const t1 = Date.now(); fired === before && Date.now() - t1 < EVENT_LIMIT;) await sleep(10);
  await sleep(400);
  assert.equal(fired, before + 1, 'unpaused: one redraw for what changed meanwhile');
  gate.stop();
});

test('the poll costs at most 129 stats a second for a lane of 32 streams (the time: under 20 ms here, the bench checks 5 ms)', async () => {
  const {common, lanes} = repo();
  for (let i = 0; i < 32; i++) push(lanes, 'mon', `s${i}`, {t: 'log', ts: T0, msg: 'x'});
  const feed = new RepoStreams(common, {watch: false, pollMs: 1000});
  feed.start();
  try {
    await until(feed, (s) => (s.lanes[0]?.streams.length ?? 0) === 32, 2000);
    const stats = feed.pollCost();
    // 129: readdir of s/ and 4 stamps of each of 32 streams; then the .closed marker, counts.json and the readdir of lanes/
    assert.ok(stats.stats <= 129 + 3, `${stats.stats} stats a poll`);
    assert.ok(stats.ms < 5 * 4, `${stats.ms.toFixed(1)} ms a poll`);
  } finally {
    feed.stop();
    rmSync(common, {recursive: true, force: true});
  }
});

// ---- review round 1 ----

test('the open scan shows a stream at once, marked loading, before its files are read', async () => {
  const {lanes} = repo();
  const dir = join(lanes, 'mon', 's', 'big');
  mkdirSync(dir, {recursive: true});
  const line = `${JSON.stringify({t: 'log', ts: T0, level: 'info', msg: 'x'.repeat(200)})}\n`;
  writeFileSync(join(dir, 'active.jsonl'), line.repeat(8000));
  const seen: boolean[] = [];
  const src = new StreamSource(join(lanes, 'mon'), 'mon', {watch: false, pollMs: 60_000}, () => {
    const s = src.data().streams.find((x) => x.id === 'big');
    if (s) seen.push(Boolean(s.loading));
  });
  try {
    src.start();
    for (let i = 0; i < 100 && !(seen.length && seen[seen.length - 1] === false); i++) await sleep(20);
    assert.equal(seen[0], true, `the first change shows the stream loading: ${JSON.stringify(seen)}`);
    assert.equal(seen[seen.length - 1], false, 'then it is read');
    assert.equal(src.data().streams[0]?.logTotal, 8000);
  } finally {
    src.stop();
    rmSync(join(lanes, '..', '..', '..'), {recursive: true, force: true});
  }
});

test('a lane the pane does not show polls every 2 s once its poll costs more than 5 ms (addendum: the bench at 8 monitors)', async () => {
  const {lanes} = repo();
  push(lanes, 'mon', 'api', {t: 'log', ts: T0, level: 'info', msg: 'a'});
  // slowPollMs 0: every poll counts as slow here (the bench measured 237 ms a lane poll on drvfs)
  const src = new StreamSource(join(lanes, 'mon'), 'mon', {watch: false, pollMs: 40, slowPollMs: 0}, () => {});
  try {
    src.start();
    await sleep(200);
    let p0 = src.polls;
    await sleep(800);
    const shown = src.polls - p0;
    src.setShown(false);
    p0 = src.polls;
    await sleep(800);
    const hidden = src.polls - p0;
    assert.ok(shown >= 10, `shown: one poll every 40 ms (${shown})`);
    assert.ok(hidden <= Math.ceil(shown * 0.6), `not shown and slow: every other poll (${hidden} vs ${shown})`);
    src.setShown(true);
    p0 = src.polls;
    await sleep(800);
    assert.ok(src.polls - p0 >= shown - 3, 'shown again: every poll');
  } finally {
    src.stop();
    rmSync(join(lanes, '..', '..', '..'), {recursive: true, force: true});
  }
});

test('RepoStreams.setShown reaches every lane source, also one that starts later', async () => {
  const {common, lanes} = repo();
  push(lanes, 'mon', 'api', {t: 'log', ts: T0, level: 'info', msg: 'a'});
  const feed = new RepoStreams(common, {watch: false, pollMs: 50});
  try {
    feed.setShown(['mon']);
    feed.start();
    await until(feed, (s) => s.lanes.length === 1, 2000);
    push(lanes, 'mon-b', 'api', {t: 'log', ts: T0, level: 'info', msg: 'b'});
    await until(feed, (s) => s.lanes.length === 2, 2000);
    assert.deepEqual(feed.shownLanes(), {mon: true, 'mon-b': false});
    feed.setShown(null);
    assert.deepEqual(feed.shownLanes(), {mon: true, 'mon-b': true});
  } finally {
    feed.stop();
    rmSync(common, {recursive: true, force: true});
  }
});
