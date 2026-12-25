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
import {historyFrom, markFor, type LaneMark, type StreamHistory} from '../src/model/stream-history.js';
import {DATA_KEYS, REVEAL_MS} from '../src/model/data-view.js';
import {dataTabLines} from '../src/model/data-tab.js';
import {laneKey} from '../src/model/derive.js';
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

/** The lane that made the streams: its creation time, which a released class names. */
const MADE = '2026-12-04T10:00:00Z';
const marks = (tags: readonly string[] | null): LaneMark => ({lanes: [{rank: 2, created: MADE, tags}]});
const withClass = (h: StreamHistory, cls: 'protected' | 'released' | null): StreamHistory => (cls ? {...h, protection: {cls, tags: ['baa'], lane: MADE}} : h);
const logOf = (id: string, msg: string, cls: 'protected' | 'released' | null): StreamHistory =>
  withClass(historyFrom(id, {kind: 'log', title: `${id} log`, created: T0}, null, [{t: 'log', ts: T0, level: 'info', msg}]), cls);
const lane = (name: string, streams: readonly StreamHistory[]): LaneData => ({lane: name, closed: false, gone: false, streams, dropped: 0, updated: T0, marked: marks(null)});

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
    writeFileSync(join(graph, `${file}.tmp`), JSON.stringify([{view_version: 1, lane: 'other', data: null}, {view_version: 1, lane: 'mon', section: 'monitoring', created: MADE, data: d}]));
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
    writeFileSync(join(dir, 'class.json'), JSON.stringify({class: 'released', tags: ['baa'], lane: MADE}));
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
  const marked = () => markFor(feed.current().lanes[0]?.marked, T0);
  try {
    await sleep(100);
    assert.equal(marked(), null);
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
    assert.deepEqual(markFor(s.current()?.data.marked, T0), ['baa']);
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

// ---- a locked stream shows only its lock line ----

/** A lane with a mark and streams that have no class: a log, and a chart with its unit in the title or at the bottom. */
const markedLane = (): LaneData => ({...lane('mon', [
  historyFrom('owners', {kind: 'log', title: 'Secret owners', created: T0}, null, [{t: 'log', ts: T0, level: 'info', msg: 'owner paged'}]),
  historyFrom('load', {kind: 'line', title: 'Secret load', unit: 'zlotys', created: T0 + 1, style: {unit_pos: 'title'}}, null, [{t: 'pt', ts: T0, s: 'secret-series', y: 4242}]),
  historyFrom('low', {kind: 'bar', title: 'Secret low', unit: 'zlotys', created: T0 + 2, style: {title_pos: 'bottom', unit_pos: 'title'}}, {t: 'bar', ts: T0, cats: {hidden: 3}}, []),
]), marked: marks(['baa'])});
const TEXT = /Secret|zlotys|secret-series|4242|hidden|owner paged|see all/;

test('data lock: a locked card shows only the lock line: no title, no unit (grid and zoom)', async () => {
  const r = app({lanes: [markedLane()]});
  try {
    await sleep(50);
    let f = strip(r.lastFrame());
    assert.equal(f.match(/protected \(baa\) · r reveals it for 5 minutes/g)?.length, 3, 'one lock line a stream');
    assert.doesNotMatch(f, TEXT);
    for (const n of ['1', '2', '3']) {
      r.stdin.write(n); await sleep(30);
      r.stdin.write('\r'); await sleep(50);
      f = strip(r.lastFrame());
      assert.match(f, /protected \(baa\)/, `the zoom of stream ${n}`);
      assert.doesNotMatch(f, TEXT, `the zoom of stream ${n}`);
      r.stdin.write('\x1b'); await sleep(50);
    }
  } finally { r.unmount(); }
});

test('data lock: the details tab shows only the lock line of a locked stream', () => {
  const l = {lane: 'mon', root: '/r/a', lane_file: '/r/a/.git/herdr-graph/mon.yaml'} as never;
  const text = dataTabLines(l, {key: laneKey(l), data: markedLane(), at: T0}, Number.POSITIVE_INFINITY, new Date(T0).toISOString(), 120, 40)
    .map((x) => x.map((y) => y.text).join('')).join('\n');
  assert.equal(text.match(/protected \(baa\) · locked here/g)?.length, 3);
  assert.doesNotMatch(text, TEXT);
});

// ---- whose mark it is ----

const LANES = (common: string, entries: readonly object[]): void =>
  writeFileSync(join(common, 'herdr-graph', 'view-panel.json'), JSON.stringify(entries.map((e) => ({view_version: 1, lane: 'mon', ...e}))));
const at = (h: number): string => new Date(T0 + h * 3600_000).toISOString();
const PLAIN = /owner \[email\] paged/;

test('data lock: a cleared lane keeps its mark, and one with no mark shows as before', async () => {
  const yaml = (data: string): string => `lane: mon\nidea: |-\n  data: baa in a text is no mark\n${data}state: closed\n`;
  const cases: [string, Record<string, string>, boolean][] = [
    ['a mark', {'mon.yaml': yaml('data:\n  tags:\n    - baa\n  from:\n    - the phi source\n')}, true],
    ['the second cleared lane of that name', {'mon.yaml': yaml(''), 'mon.2.yaml': yaml('data:\n  tags: [baa]\n  from: []\n')}, true],
    ['no mark', {'mon.yaml': yaml(''), 'monitor.yaml': yaml('data:\n  tags:\n    - baa\n')}, false],
  ];
  for (const [what, files, locked] of cases) {
    const {common} = stoppedPush(null);
    try {
      writeFileSync(join(common, 'herdr-graph', 'view-panel.json'), '[]');
      const dir = join(common, 'herdr-graph', 'closed', 'cleared');
      mkdirSync(dir, {recursive: true});
      for (const [n, t] of Object.entries(files)) writeFileSync(join(dir, n), t);
      const f = await frameOf(common);
      if (locked) { assert.match(f, /protected \(baa\) · r reveals/, what); assert.doesNotMatch(f, PLAIN, what); } else assert.match(f, PLAIN, what);
    } finally { rmSync(common, {recursive: true, force: true}); }
  }
});

test('data lock: a cleared lane file that cannot be read locks the streams of that lane', async () => {
  const {common} = stoppedPush(null);
  try {
    writeFileSync(join(common, 'herdr-graph', 'view-panel.json'), '[]');
    mkdirSync(join(common, 'herdr-graph', 'closed', 'cleared', 'mon.yaml'), {recursive: true}); // a folder: not a regular file
    assert.doesNotMatch(await frameOf(common), PLAIN);
  } finally { rmSync(common, {recursive: true, force: true}); }
});

test('data lock: an open lane decides for its own streams; an older stream keeps the mark of the lane it came from', async () => {
  // the stream of stoppedPush was made at T0
  const cases: [string, object[], boolean][] = [
    ['a closed marked lane, a newer stream of an open plain one', [{section: 'monitoring', created: at(-1), data: null}, {section: 'closed', slim: true, created: at(-9), data: {tags: ['baa']}}], false],
    ['the same, the closed one first', [{section: 'closed', slim: true, created: at(-9), data: {tags: ['baa']}}, {section: 'monitoring', created: at(-1), data: null}], false],
    ['a stream from before the open plain lane, the closed one marked', [{section: 'monitoring', created: at(1), data: null}, {section: 'closed', slim: true, created: at(-9), data: {tags: ['baa']}}], true],
    ['an open marked lane, a closed plain one last', [{section: 'monitoring', created: at(-1), data: {tags: ['baa']}}, {section: 'closed', slim: true, created: at(-9), data: null}], true],
    ['an open marked lane, a closed plain summary last', [{section: 'monitoring', created: at(-1), data: {tags: ['baa']}}, {section: 'closed', slim: true, created: at(-9)}], true],
  ];
  for (const [what, entries, locked] of cases) {
    const {common} = stoppedPush(null);
    try {
      LANES(common, entries);
      const f = await frameOf(common);
      if (locked) assert.doesNotMatch(f, PLAIN, what); else assert.match(f, PLAIN, what);
    } finally { rmSync(common, {recursive: true, force: true}); }
  }
});

test('data lock: an open plain lane with the name of a cleared marked one: its own streams show, the older ones lock', async () => {
  for (const [created, locked] of [[at(-1), false], [at(1), true]] as const) {
    const {common} = stoppedPush(null);
    try {
      LANES(common, [{section: 'monitoring', created, data: null}]);
      mkdirSync(join(common, 'herdr-graph', 'closed', 'cleared'), {recursive: true});
      writeFileSync(join(common, 'herdr-graph', 'closed', 'cleared', 'mon.yaml'), 'lane: mon\ndata:\n  tags:\n    - baa\n');
      const f = await frameOf(common);
      if (locked) assert.doesNotMatch(f, PLAIN); else assert.match(f, PLAIN);
    } finally { rmSync(common, {recursive: true, force: true}); }
  }
});

// ---- pause ----

test('data lock: a mark or a class that comes in pause locks at once; the data stays frozen, also after the lane goes', async () => {
  for (const how of ['mark', 'class'] as const) {
    let lanes: LaneData[] = [lane('mon', [logOf('owners', 'before the pause', null), logOf('plain', 'plain line', null)])];
    let tell = (): void => {};
    const feed: DataFeed = {current: () => ({lanes}), subscribe: (cb) => { tell = cb; return () => {}; }, start() {}, stop() {}, setOrder() {}};
    const r = render(<DataApp repo="/r/a/.git" feedFor={() => feed} select={null} initialLane="mon" size={{columns: 120, rows: 40}} onClose={() => {}} />);
    try {
      await sleep(50);
      r.stdin.write('p');
      await sleep(50);
      assert.match(strip(r.lastFrame()), /before the pause/);
      const next = lane('mon', [logOf('owners', 'after the pause', how === 'class' ? 'protected' : null), logOf('plain', 'plain later', null)]);
      lanes = [how === 'mark' ? {...next, marked: marks(['baa'])} : next];
      tell();
      await sleep(50);
      let f = strip(r.lastFrame());
      assert.match(f, /protected \(baa\)/, how);
      assert.doesNotMatch(f, /before the pause|after the pause|plain later/, how);
      if (how === 'class') assert.match(f, /plain line/, 'a stream with no lock stays as it was');
      lanes = [];
      tell();
      await sleep(50);
      f = strip(r.lastFrame());
      assert.doesNotMatch(f, /before the pause/, `${how}: the lock stays when the lane goes`);
    } finally { r.unmount(); }
  }
});

// ---- a protected push during a refresh ----

test('data lock: a class and records that come during a refresh: the records never show without the lock', async () => {
  const d = mkdtempSync(join(tmpdir(), 'dr-race-'));
  try {
    writeFileSync(join(d, 'meta.json'), JSON.stringify({kind: 'log', title: 'owners', created: T0}));
    writeFileSync(join(d, 'active.jsonl'), `${JSON.stringify({t: 'log', ts: T0, msg: 'first'})}\n`);
    const r = new StreamReader(d, 'owners');
    await r.open();
    assert.equal(r.history.protection ?? null, null);
    writeFileSync(join(d, 'active.jsonl'), `${JSON.stringify({t: 'log', ts: T0 + 1, msg: 'second'})}\n`, {flag: 'a'});
    // the push writes its class and one more record after the refresh looked for the class
    const inner = r as unknown as {readFrom: (...a: unknown[]) => Promise<void>};
    const read = inner.readFrom.bind(r);
    let open = 0;
    inner.readFrom = async (...a) => {
      writeFileSync(join(d, 'class.json'), JSON.stringify({class: 'protected', tags: ['baa']}));
      writeFileSync(join(d, 'active.jsonl'), `${JSON.stringify({t: 'log', ts: T0 + 2, msg: 'protected text'})}\n`, {flag: 'a'});
      await read(...a);
      if (r.history.logs.some((l) => l.msg === 'protected text') && r.history.protection?.cls !== 'protected') open++;
    };
    await r.refresh();
    assert.equal(r.history.logTotal, 3);
    assert.equal(r.history.protection?.cls, 'protected', 'the same refresh locks it');
    assert.equal(open, 0, 'the lock is there before the records');
  } finally { rmSync(d, {recursive: true, force: true}); }
});
