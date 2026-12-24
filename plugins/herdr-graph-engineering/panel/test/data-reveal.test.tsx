// The data rules, phase 5 (references/data-rules.md, "Monitor marks"): a stream of a marked lane has a
// class (class.json in its folder). The data pane locks a protected stream: its card and its zoom show
// only the lock line, until r reveals the focused one for 5 minutes. While a reveal is on, the pane
// writes the reveal file ($XDG_STATE_HOME/herdr-graph/data-reveal/<pid>.json), so no monitor's panel:
// probe reads the screen. A released stream and a stream of an unmarked lane show as before.
import assert from 'node:assert/strict';
import {mkdirSync, mkdtempSync, readFileSync, renameSync, rmSync, writeFileSync, existsSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {test} from 'node:test';
import {render} from 'ink-testing-library';
import {historyFrom, type StreamHistory} from '../src/model/stream-history.js';
import {DATA_KEYS, REVEAL_MS} from '../src/model/data-view.js';
import type {DataFeed, DataSnapshot, LaneData} from '../src/source/repo-streams.js';
import {RepoStreams} from '../src/source/repo-streams.js';
import {LaneStreams} from '../src/source/lane-streams.js';
import {StreamReader} from '../src/source/stream-reader.js';
import {writeReveal} from '../src/source/data-reveal.js';
import {DataApp, type Reveal} from '../src/ui/DataApp.js';
import {settle as sleep} from './budget.js';

const strip = (s: string | undefined): string => (s ?? '').replace(/\x1b\[[0-9;]*m/g, '');
const T0 = Date.UTC(2026, 11, 4, 15, 0, 0);

class FakeFeed implements DataFeed {
  constructor(private snap: DataSnapshot) {}
  current(): DataSnapshot { return this.snap; }
  subscribe(): () => void { return () => {}; }
  start(): void {}
  stop(): void {}
  setOrder(): void {}
}

const withClass = (h: StreamHistory, cls: 'protected' | 'released' | null): StreamHistory => (cls ? {...h, protection: {cls, tags: ['baa']}} : h);
const logOf = (id: string, msg: string, cls: 'protected' | 'released' | null): StreamHistory =>
  withClass(historyFrom(id, {kind: 'log', title: `${id} log`, created: T0}, null, [{t: 'log', ts: T0, level: 'info', msg}]), cls);
const lane = (name: string, streams: readonly StreamHistory[]): LaneData => ({lane: name, closed: false, gone: false, streams, dropped: 0, updated: T0});

function app(snap: DataSnapshot, onReveal?: (r: Reveal | null) => void) {
  return render(<DataApp repo="/r/a/.git" feedFor={() => new FakeFeed(snap)} select={null} initialLane="mon"
    size={{columns: 120, rows: 40}} onClose={() => {}} onReveal={onReveal} />);
}

test('data reveal: the reader takes the class of a stream from class.json', async () => {
  const d = mkdtempSync(join(tmpdir(), 'dr-reveal-'));
  try {
    writeFileSync(join(d, 'meta.json'), JSON.stringify({kind: 'log', title: 'owners', created: T0}));
    writeFileSync(join(d, 'active.jsonl'), `${JSON.stringify({t: 'log', ts: T0, level: 'info', msg: 'owner [email]'})}\n`);
    writeFileSync(join(d, 'class.json'), JSON.stringify({class: 'protected', tags: ['baa']}));
    const r = new StreamReader(d, 'owners');
    await r.open();
    assert.deepEqual(r.history.protection, {cls: 'protected', tags: ['baa']});
    writeFileSync(join(d, 'class.json'), JSON.stringify({class: 'released', tags: ['baa']}));
    await r.refresh();
    assert.equal(r.history.protection?.cls, 'released');
    const plain = new StreamReader(d + '-none', 'x');
    await plain.open();
    assert.equal(plain.history.protection ?? null, null);
  } finally {
    rmSync(d, {recursive: true, force: true});
  }
});

test('data reveal: a protected stream is locked, r reveals it for 5 minutes and r again locks it', async () => {
  const reveals: (Reveal | null)[] = [];
  const snap: DataSnapshot = {lanes: [lane('mon', [logOf('owners', 'owner [email] paged', 'protected'), logOf('slo', 'slo 42', 'released'), logOf('plain', 'plain line', null)])]};
  const r = app(snap, (x) => reveals.push(x));
  await sleep(50);
  let f = strip(r.lastFrame());
  assert.match(f, /protected \(baa\)/, 'the lock line names the tags');
  assert.match(f, /r reveals/, 'the lock line names the key');
  assert.doesNotMatch(f, /owner \[email\] paged/, 'a locked stream shows no record');
  assert.match(f, /slo 42/, 'a released stream shows its records');
  assert.match(f, /released/, 'a released stream says so');
  assert.match(f, /plain line/, 'an unmarked stream shows as before');
  r.stdin.write('r');
  await sleep(50);
  f = strip(r.lastFrame());
  assert.match(f, /owner \[email\] paged/, 'r shows the focused protected stream');
  assert.match(f, /revealed/, 'the card says it is revealed');
  assert.equal(reveals.length, 1);
  assert.equal(reveals[0]?.lane, 'mon');
  assert.equal(reveals[0]?.stream, 'owners');
  assert.ok((reveals[0]?.until ?? 0) - Date.now() > REVEAL_MS - 5000, 'the reveal lasts 5 minutes');
  r.stdin.write('\r');
  await sleep(50);
  assert.match(strip(r.lastFrame()), /owner \[email\] paged/, 'the zoom of a revealed stream shows it');
  r.stdin.write('\x1b');
  await sleep(50);
  r.stdin.write('r');
  await sleep(50);
  f = strip(r.lastFrame());
  assert.doesNotMatch(f, /owner \[email\] paged/, 'r again locks it');
  assert.equal(reveals[1], null, 'the end of a reveal is told');
  r.unmount();
});

test('data reveal: the zoom of a locked stream shows only the lock line', async () => {
  const r = app({lanes: [lane('mon', [logOf('owners', 'owner [email] paged', 'protected')])]});
  await sleep(50);
  r.stdin.write('\r');
  await sleep(50);
  const f = strip(r.lastFrame());
  assert.match(f, /protected \(baa\)/);
  assert.doesNotMatch(f, /owner \[email\] paged/);
  r.unmount();
});

test('data reveal: r on a stream that is not protected does nothing', async () => {
  const reveals: (Reveal | null)[] = [];
  const r = app({lanes: [lane('mon', [logOf('plain', 'plain line', null)])]}, (x) => reveals.push(x));
  await sleep(50);
  r.stdin.write('r');
  await sleep(50);
  assert.equal(reveals.length, 0);
  r.unmount();
});

test('data reveal: the help names r', () => {
  assert.ok(DATA_KEYS.some(([k, what]) => k === 'r' && /reveal/.test(what)));
});

test('data reveal: writeReveal writes the reveal file and removes it at the end', () => {
  const d = mkdtempSync(join(tmpdir(), 'dr-reveal-state-'));
  try {
    const until = Date.now() + REVEAL_MS;
    const p = writeReveal(d, 4242, {lane: 'mon', stream: 'owners', until});
    assert.equal(p, join(d, 'herdr-graph', 'data-reveal', '4242.json'));
    assert.equal(JSON.parse(readFileSync(p, 'utf8')).until, until);
    writeReveal(d, 4242, null);
    assert.equal(existsSync(p), false);
    mkdirSync(join(d, 'herdr-graph', 'data-reveal'), {recursive: true});
    writeReveal(d, 4242, null); // nothing to remove: no error
  } finally {
    rmSync(d, {recursive: true, force: true});
  }
});

// A repository with one lane "mon" and one stream "owners" that has a record and no class.json: what a
// push that stopped before its class left. `data` is the lane's mark in the view file.
function stoppedPush(data: object | null, file = 'view-panel.json'): {common: string; dir: string; view: (d: object | null) => void} {
  const common = mkdtempSync(join(tmpdir(), 'dr-lock-'));
  const graph = join(common, 'herdr-graph');
  const dir = join(graph, 'streams', 'lanes', 'mon', 's', 'owners');
  mkdirSync(dir, {recursive: true});
  const view = (d: object | null): void => {
    writeFileSync(join(graph, `${file}.tmp`), JSON.stringify([{view_version: 1, lane: 'other', data: null}, {view_version: 1, lane: 'mon', data: d}]));
    renameSync(join(graph, `${file}.tmp`), join(graph, file));
  };
  view(data);
  writeFileSync(join(dir, 'meta.json'), JSON.stringify({kind: 'log', title: 'owners', created: T0}));
  writeFileSync(join(dir, 'active.jsonl'), `${JSON.stringify({t: 'log', ts: T0, level: 'info', msg: 'owner [email] paged'})}\n`);
  return {common, dir, view};
}
async function frameOf(common: string, keys = ''): Promise<string> {
  const feed = new RepoStreams(common, {watch: false, pollMs: 30, gapMs: 10});
  const r = render(<DataApp repo={common} feedFor={() => feed} select={null} initialLane="mon" size={{columns: 120, rows: 40}} onClose={() => {}} />);
  try {
    await sleep(200);
    if (keys) { r.stdin.write(keys); await sleep(50); }
    return strip(r.lastFrame());
  } finally {
    r.unmount();
    feed.stop();
  }
}

for (const file of ['view-panel.json', 'view.json']) {
  test(`data lock: a stream with no class of a marked lane is locked (the mark from ${file})`, async () => {
    const {common} = stoppedPush({tags: ['baa']}, file);
    try {
      const f = await frameOf(common);
      assert.match(f, /protected \(baa\)/, 'the lock line, with the tags of the lane');
      assert.match(f, /locked/);
      assert.doesNotMatch(f, /owner \[email\] paged/, 'no record shows');
      assert.match(await frameOf(common, 'r'), /owner \[email\] paged/, 'r reveals it, as any protected stream');
    } finally {
      rmSync(common, {recursive: true, force: true});
    }
  });
}

test('data lock: a stream with no class of a lane with no mark shows as before', async () => {
  const {common} = stoppedPush(null);
  try {
    const f = await frameOf(common);
    assert.match(f, /owner \[email\] paged/);
    assert.doesNotMatch(f, /protected|locked/);
  } finally {
    rmSync(common, {recursive: true, force: true});
  }
});

test('data lock: a class that cannot be read locks the stream, also when the view names no mark', async () => {
  for (const text of ['{"class": "prot', '[]', '{}', '{"class":"other","tags":["baa"]}', '', `{"class":"released","pad":"${'x'.repeat(9000)}"}`]) {
    const {common, dir} = stoppedPush(null);
    try {
      writeFileSync(join(dir, 'class.json'), text);
      const f = await frameOf(common);
      assert.match(f, /protected( \(baa\))? · r reveals/, `locked, with the tags when the file names them: ${text.slice(0, 40)}`);
      assert.doesNotMatch(f, /owner \[email\] paged/, text.slice(0, 40));
    } finally {
      rmSync(common, {recursive: true, force: true});
    }
  }
});

test('data lock: a released stream of a marked lane stays open, and locks when its class goes', async () => {
  const {common, dir} = stoppedPush({tags: ['baa']});
  try {
    writeFileSync(join(dir, 'class.json'), JSON.stringify({class: 'released', tags: ['baa']}));
    assert.match(await frameOf(common), /owner \[email\] paged/);
    rmSync(join(dir, 'class.json'));
    assert.doesNotMatch(await frameOf(common), /owner \[email\] paged/);
  } finally {
    rmSync(common, {recursive: true, force: true});
  }
});

test('data lock: a mark that comes while the pane is open locks the stream; a lane that leaves the view keeps it', async () => {
  const {common, view} = stoppedPush(null);
  const feed = new RepoStreams(common, {watch: false, pollMs: 30, gapMs: 10});
  feed.start();
  const marked = (): readonly string[] | null | undefined => feed.current().lanes[0]?.marked;
  try {
    await sleep(100);
    assert.equal(marked() ?? null, null);
    view({tags: ['phi']});
    await sleep(200);
    assert.deepEqual(marked(), ['phi']);
    writeFileSync(join(common, 'herdr-graph', 'view-panel.json'), '[]');
    await sleep(200);
    assert.deepEqual(marked(), ['phi'], 'a view without the lane says nothing of its mark');
  } finally {
    feed.stop();
    rmSync(common, {recursive: true, force: true});
  }
});

test('data lock: the data tab of a monitor has the mark of its lane too', async () => {
  const {common} = stoppedPush({tags: ['baa']});
  const s = new LaneStreams({watch: false, pollMs: 30, restMs: 5, gapMs: 10});
  try {
    s.want({lane: 'mon', root: common, lane_file: join(common, 'herdr-graph', 'mon.yaml')} as never);
    await sleep(200);
    assert.deepEqual(s.current()?.data.marked, ['baa']);
  } finally {
    s.want(null);
    rmSync(common, {recursive: true, force: true});
  }
});

test('data lock: a class and no records is a locked stream with no error', async () => {
  const d = mkdtempSync(join(tmpdir(), 'dr-class-'));
  try {
    writeFileSync(join(d, 'class.json'), JSON.stringify({class: 'protected', tags: ['baa']}));
    const r = new StreamReader(d, 'owners');
    await r.open();
    assert.deepEqual(r.history.protection, {cls: 'protected', tags: ['baa']});
    assert.equal(r.history.logTotal, 0);
    assert.equal(r.history.skipped, 0);
    assert.equal(r.history.deleted, null);
    assert.equal(r.history.loading, false);
    writeFileSync(join(d, 'active.jsonl'), `${JSON.stringify({t: 'log', ts: T0, level: 'info', msg: 'first'})}\n`);
    await r.refresh();
    assert.equal(r.history.logTotal, 1);
    assert.equal(r.history.deleted, null);
  } finally {
    rmSync(d, {recursive: true, force: true});
  }
});
