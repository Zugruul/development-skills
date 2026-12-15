// The data pane's stream reader (plan section 3, "History in memory" and "Live updates"): a stream
// folder s/<id>/ with meta.json, state.json, old.jsonl and active.jsonl, as monitor.sh push writes it.
import assert from 'node:assert/strict';
import {appendFileSync, mkdirSync, mkdtempSync, renameSync, rmSync, truncateSync, unlinkSync, writeFileSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {test} from 'node:test';
import {deletedLabel, LOG_MAX, logLabel, pointLabel, RAW_MAX, stateLabel} from '../src/model/stream-history.js';
import {StreamReader} from '../src/source/stream-reader.js';
import {budget} from './budget.js';

const T0 = Date.UTC(2026, 11, 4, 15, 0, 0);
const log = (i: number, msg = `line ${i}`): string => JSON.stringify({t: 'log', ts: T0 + i, level: 'info', msg});
const lines = (from: number, to: number): string => Array.from({length: to - from}, (_, k) => log(from + k)).join('\n') + '\n';

function streamDir(): {root: string; dir: string} {
  const root = mkdtempSync(join(tmpdir(), 'stream-reader-'));
  const dir = join(root, 's', 'api');
  mkdirSync(dir, {recursive: true});
  return {root, dir};
}
const meta = (dir: string, m: object): void => writeFileSync(join(dir, 'meta.json'), JSON.stringify({t: 'meta', v: 1, ...m}));
/** Writes state.json as the writer does: a temporary file, then a rename. */
function state(dir: string, s: object): void {
  writeFileSync(join(dir, 'state.json.1.tmp'), JSON.stringify(s));
  renameSync(join(dir, 'state.json.1.tmp'), join(dir, 'state.json'));
}
/** The writer's rotation: delete old.jsonl, rename active.jsonl to old.jsonl. */
function rotate(dir: string): void {
  rmSync(join(dir, 'old.jsonl'), {force: true});
  renameSync(join(dir, 'active.jsonl'), join(dir, 'old.jsonl'));
}
const msgs = (r: StreamReader): string[] => r.history.logs.map((l) => l.msg);

test('reopen rebuilds a stream from meta.json, state.json, old.jsonl and active.jsonl', async () => {
  const {root, dir} = streamDir();
  try {
    meta(dir, {kind: 'log', title: 'API log', created: T0});
    writeFileSync(join(dir, 'old.jsonl'), lines(0, 3));
    writeFileSync(join(dir, 'active.jsonl'), lines(3, 5));
    const r = new StreamReader(dir, 'api');
    await r.open();
    assert.equal(r.history.kind, 'log');
    assert.equal(r.history.title, 'API log');
    assert.deepEqual(msgs(r), ['line 0', 'line 1', 'line 2', 'line 3', 'line 4'], 'old.jsonl first, then active.jsonl');
    const t = mkdtempSync(join(tmpdir(), 'stream-reader-'));
    const kv = join(t, 's', 'kv');
    mkdirSync(kv, {recursive: true});
    state(kv, {t: 'kv', ts: T0, items: {version: '1.4.2', replicas: '3/3'}});
    const k = new StreamReader(kv, 'kv');
    await k.open();
    assert.equal(k.history.kind, 'kv', 'a folder without meta.json: the kind comes from state.json');
    assert.deepEqual(k.history.state?.['items'], {version: '1.4.2', replicas: '3/3'});
    assert.equal(stateLabel(k.history), `as of ${new Date(T0).toTimeString().slice(0, 5)}`);
    rmSync(t, {recursive: true, force: true});
  } finally { rmSync(root, {recursive: true, force: true}); }
});

test('a folder without meta.json and without state.json: the kind comes from the first appended record', async () => {
  const {root, dir} = streamDir();
  try {
    writeFileSync(join(dir, 'active.jsonl'), `${JSON.stringify({t: 'pt', ts: T0, y: 4})}\n`);
    const r = new StreamReader(dir, 'api');
    await r.open();
    assert.equal(r.history.kind, 'line');
    assert.equal(r.history.title, 'api', 'no title: the stream id');
  } finally { rmSync(root, {recursive: true, force: true}); }
});

test('history beyond 256 KiB stays in memory, up to 2,000 lines; the label names what is in memory', async () => {
  const {root, dir} = streamDir();
  try {
    meta(dir, {kind: 'log'});
    const pad = 'x'.repeat(120);
    writeFileSync(join(dir, 'old.jsonl'), Array.from({length: 2000}, (_, i) => log(i, `${i} ${pad}`)).join('\n') + '\n');
    writeFileSync(join(dir, 'active.jsonl'), Array.from({length: 1000}, (_, i) => log(2000 + i, `${2000 + i} ${pad}`)).join('\n') + '\n');
    const r = new StreamReader(dir, 'api');
    await r.open();
    assert.equal(r.history.logs.length, LOG_MAX);
    assert.equal(r.history.logTotal, 3000);
    assert.match(msgs(r)[0] ?? '', /^1000 /, 'the newest 2,000 lines');
    assert.match(msgs(r).at(-1) ?? '', /^2999 /);
    assert.equal(logLabel(r.history), '2,000 of 3,000 lines in memory · older: monitor.sh streams --show');
  } finally { rmSync(root, {recursive: true, force: true}); }
});

test('a rotation while open loses no line and repeats none', async () => {
  const {root, dir} = streamDir();
  try {
    meta(dir, {kind: 'log'});
    writeFileSync(join(dir, 'active.jsonl'), lines(0, 3));
    const r = new StreamReader(dir, 'api');
    await r.open();
    appendFileSync(join(dir, 'active.jsonl'), lines(3, 5)); // written before the rotation, not read yet
    rotate(dir);
    appendFileSync(join(dir, 'active.jsonl'), lines(5, 7));
    assert.equal(await r.refresh(), true);
    assert.deepEqual(msgs(r), ['line 0', 'line 1', 'line 2', 'line 3', 'line 4', 'line 5', 'line 6']);
    assert.equal(await r.refresh(), false, 'nothing new: no change');
    rotate(dir);
    assert.equal(await r.refresh(), false, 'a rotation with no new line: nothing repeats');
    assert.equal(r.history.logs.length, 7);
  } finally { rmSync(root, {recursive: true, force: true}); }
});

test('truncation and deletion keep the history in memory, label it, and read the new file from 0', async () => {
  const {root, dir} = streamDir();
  try {
    meta(dir, {kind: 'log'});
    writeFileSync(join(dir, 'active.jsonl'), lines(0, 4));
    const r = new StreamReader(dir, 'api');
    await r.open();
    truncateSync(join(dir, 'active.jsonl'), 0);
    appendFileSync(join(dir, 'active.jsonl'), lines(10, 11));
    await r.refresh();
    assert.deepEqual(msgs(r), ['line 0', 'line 1', 'line 2', 'line 3', 'line 10']);
    assert.equal(r.history.deleted, 'deleted');
    unlinkSync(join(dir, 'active.jsonl'));
    await r.refresh();
    assert.equal(r.history.logs.length, 5, 'a deleted file: the history stays');
    writeFileSync(join(dir, 'active.jsonl'), lines(20, 21));
    await r.refresh();
    assert.equal(msgs(r).at(-1), 'line 20', 'a new file is read from 0');
    assert.equal(deletedLabel(r.history, {evicted: 1}), 'older data deleted (lane cap)');
    assert.equal(deletedLabel(r.history, {deleted_by_age: 2}), 'older data deleted (age)');
    assert.equal(deletedLabel(r.history, {}), 'older data deleted');
  } finally { rmSync(root, {recursive: true, force: true}); }
});

test('a partial last line waits for its newline; an oversize line and bad JSON are skipped and counted', async () => {
  const {root, dir} = streamDir();
  try {
    meta(dir, {kind: 'log'});
    const half = log(1);
    writeFileSync(join(dir, 'active.jsonl'), `${log(0)}\n${'{"t":"log","msg":"' + 'y'.repeat(5000) + '"}'}\nnot json\n${half.slice(0, 10)}`);
    const r = new StreamReader(dir, 'api');
    await r.open();
    assert.deepEqual(msgs(r), ['line 0']);
    assert.equal(r.history.skipped, 2, 'the line over 4 KiB and the bad line');
    appendFileSync(join(dir, 'active.jsonl'), `${half.slice(10)}\n`);
    await r.refresh();
    assert.deepEqual(msgs(r), ['line 0', 'line 1'], 'the partial line is read once it is whole');
  } finally { rmSync(root, {recursive: true, force: true}); }
});

test('the latest state is state.json itself: a replace is read whole; meta changes too', async () => {
  const {root, dir} = streamDir();
  try {
    meta(dir, {kind: 'table', title: 'Pods'});
    state(dir, {t: 'table', ts: T0, cols: ['pod'], rows: [['a']]});
    const r = new StreamReader(dir, 'api');
    await r.open();
    state(dir, {t: 'table', ts: T0 + 60_000, cols: ['pod'], rows: [['b']]});
    meta(dir, {kind: 'table', title: 'Pods (prod)'});
    assert.equal(await r.refresh(), true);
    assert.deepEqual(r.history.state?.['rows'], [['b']]);
    assert.equal(r.history.title, 'Pods (prod)');
  } finally { rmSync(root, {recursive: true, force: true}); }
});

test('points: 2,000 raw a series and a 1-minute summary; the window label names the real cover', async () => {
  const {root, dir} = streamDir();
  try {
    meta(dir, {kind: 'line'});
    // 3,000 points a second apart: 50 minutes; raw keeps the last 2,000 (33 min 20 s)
    writeFileSync(join(dir, 'active.jsonl'), Array.from({length: 3000}, (_, i) => JSON.stringify({t: 'pt', ts: T0 + i * 1000, s: 'p95', y: i})).join('\n') + '\n');
    const r = new StreamReader(dir, 'api');
    await r.open();
    const raw = r.history.points.get('p95') ?? [];
    assert.equal(raw.length, RAW_MAX);
    assert.equal(raw[0]?.y, 1000);
    const now = T0 + 3000 * 1000;
    assert.equal(pointLabel(r.history, 5 * 60_000, now), '5m · raw');
    assert.equal(pointLabel(r.history, 60 * 60_000, now), `1h · 1-min summary from ${new Date(T0).toTimeString().slice(0, 5)}`);
    const sum = r.history.summary.get('p95') ?? [];
    assert.equal(sum.length, 50, 'one bucket a minute');
    assert.deepEqual([sum[0]?.min, sum[0]?.max, sum[0]?.last], [0, 59, 59]);
  } finally { rmSync(root, {recursive: true, force: true}); }
});

test('a 16 MiB lane opens in 1 s or less, and the event loop keeps running during the scan', async () => {
  const root = mkdtempSync(join(tmpdir(), 'stream-reader-big-'));
  try {
    const line = JSON.stringify({t: 'log', ts: T0, level: 'info', msg: 'z'.repeat(80)});
    const mib = (Array.from({length: Math.ceil((1 << 20) / (line.length + 1))}, () => line).join('\n') + '\n');
    const readers: StreamReader[] = [];
    for (let i = 0; i < 8; i++) {
      const dir = join(root, 's', `s${i}`);
      mkdirSync(dir, {recursive: true});
      meta(dir, {kind: 'log'});
      writeFileSync(join(dir, 'old.jsonl'), mib);
      writeFileSync(join(dir, 'active.jsonl'), mib);
      readers.push(new StreamReader(dir, `s${i}`));
    }
    let ticks = 0;
    const tick = setInterval(() => { ticks++; }, 5);
    const t0 = Date.now();
    for (const r of readers) await r.open();
    const ms = Date.now() - t0;
    clearInterval(tick);
    assert.ok(ms <= budget(1000), `opened in ${ms} ms`);
    assert.ok(ticks >= 2, `the event loop ran ${ticks} times during the scan`);
    assert.equal(readers[0]?.history.logs.length, LOG_MAX);
  } finally { rmSync(root, {recursive: true, force: true}); }
});

test('a file that is not a regular file is never read', async () => {
  const {root, dir} = streamDir();
  try {
    mkdirSync(join(dir, 'active.jsonl'));
    const r = new StreamReader(dir, 'api');
    await r.open();
    assert.equal(r.history.logs.length, 0);
  } finally { rmSync(root, {recursive: true, force: true}); }
});
