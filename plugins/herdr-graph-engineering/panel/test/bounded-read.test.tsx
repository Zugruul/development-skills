// readBounded (PR 2 of the panel UX plan): every file the panel reads is read through one
// handle-based helper with a limit the operation enforces. It refuses what is not a regular
// file at once (a FIFO never blocks it), reads at most the limit plus one byte, cuts back to a
// whole UTF-8 character, and closes its handle on every path.
import assert from 'node:assert/strict';
import {spawnSync} from 'node:child_process';
import {mkdirSync, mkdtempSync, rmSync, symlinkSync, truncateSync, writeFileSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {test} from 'node:test';
import {cutUtf8, readBounded, readBoundedSync, REPORT_MAX} from '../src/source/bounded-read.js';
import {budget} from './budget.js';

const folder = (): string => mkdtempSync(join(tmpdir(), 'panel-bounded-'));
const hasMkfifo = spawnSync('mkfifo', ['--version']).status === 0;
const fileHandles = (): number => process.getActiveResourcesInfo().filter((r) => r === 'FileHandle').length;

test('a sparse 4 GiB file: reads 256 KiB + 1 bytes, marked cut, RSS grows under 2 MiB', async () => {
  const dir = folder();
  try {
    const path = join(dir, 'sparse.md');
    writeFileSync(path, '');
    truncateSync(path, 4 * 1024 ** 3);
    const before = process.memoryUsage().rss;
    const r = await readBounded(path, REPORT_MAX);
    const grew = process.memoryUsage().rss - before;
    assert.ok(r.ok, JSON.stringify(r));
    assert.equal(r.cut, true);
    assert.equal(r.size, 4 * 1024 ** 3);
    assert.equal(Buffer.byteLength(r.text), REPORT_MAX);
    assert.ok(grew < 2 * 1024 * 1024, `RSS grew ${grew} bytes`);
  } finally { rmSync(dir, {recursive: true, force: true}); }
});

test('a file of exactly 256 KiB is not cut; one byte more is', async () => {
  const dir = folder();
  try {
    const exact = join(dir, 'exact.md');
    writeFileSync(exact, 'a'.repeat(REPORT_MAX));
    const r = await readBounded(exact, REPORT_MAX);
    assert.ok(r.ok && !r.cut && r.text.length === REPORT_MAX, JSON.stringify({ok: r.ok, cut: r.ok && r.cut}));
    const more = join(dir, 'more.md');
    writeFileSync(more, 'a'.repeat(REPORT_MAX + 1));
    const m = await readBounded(more, REPORT_MAX);
    assert.ok(m.ok && m.cut && m.text.length === REPORT_MAX);
  } finally { rmSync(dir, {recursive: true, force: true}); }
});

test('a FIFO with no writer is refused at once (under 100 ms), also through a symbolic link', {skip: !hasMkfifo && 'needs mkfifo'}, async () => {
  const dir = folder();
  try {
    const fifo = join(dir, 'pipe.md');
    spawnSync('mkfifo', [fifo]);
    const link = join(dir, 'link.md');
    symlinkSync(fifo, link);
    for (const p of [fifo, link]) {
      const t0 = performance.now();
      const r = await readBounded(p, REPORT_MAX);
      assert.ok(performance.now() - t0 < budget(100), `${p} took ${performance.now() - t0} ms`);
      assert.deepEqual(r, {ok: false, reason: 'not a regular file'});
      const s = readBoundedSync(p, REPORT_MAX);
      assert.deepEqual(s, {ok: false, reason: 'not a regular file'});
    }
  } finally { rmSync(dir, {recursive: true, force: true}); }
});

test('a directory is refused; a missing file says so', async () => {
  const dir = folder();
  try {
    mkdirSync(join(dir, 'sub'));
    assert.deepEqual(await readBounded(join(dir, 'sub'), REPORT_MAX), {ok: false, reason: 'not a regular file'});
    const missing = await readBounded(join(dir, 'gone.md'), REPORT_MAX);
    assert.equal(missing.ok, false);
    assert.match(missing.ok ? '' : missing.reason, /no such file/);
  } finally { rmSync(dir, {recursive: true, force: true}); }
});

test('a symbolic link to a regular file is followed once', async () => {
  const dir = folder();
  try {
    writeFileSync(join(dir, 'real.md'), '# hi\n');
    symlinkSync(join(dir, 'real.md'), join(dir, 'link.md'));
    const r = await readBounded(join(dir, 'link.md'), REPORT_MAX);
    assert.ok(r.ok && r.text === '# hi\n');
  } finally { rmSync(dir, {recursive: true, force: true}); }
});

test('a cut in the middle of a multi-byte character drops the partial character', () => {
  const buf = Buffer.from('ab€', 'utf8'); // € is 3 bytes
  assert.equal(cutUtf8(buf, 4), 'ab');
  assert.equal(cutUtf8(buf, 5), 'ab€');
  assert.equal(cutUtf8(buf, 2), 'ab');
  assert.equal(cutUtf8(Buffer.from('a😀', 'utf8'), 4), 'a');
});

test('the handle is closed on every path: success, cut, refusal', async () => {
  const dir = folder();
  try {
    writeFileSync(join(dir, 'a.md'), 'x'.repeat(10));
    writeFileSync(join(dir, 'big.md'), 'x'.repeat(100));
    mkdirSync(join(dir, 'sub'));
    const before = fileHandles();
    await readBounded(join(dir, 'a.md'), 50);
    await readBounded(join(dir, 'big.md'), 50);
    await readBounded(join(dir, 'sub'), 50);
    await readBounded(join(dir, 'gone'), 50);
    readBoundedSync(join(dir, 'big.md'), 50);
    await new Promise((r) => setImmediate(r));
    assert.equal(fileHandles(), before);
  } finally { rmSync(dir, {recursive: true, force: true}); }
});

test('readBoundedSync: the same rules for the view and status files', () => {
  const dir = folder();
  try {
    writeFileSync(join(dir, 'v.json'), 'y'.repeat(20));
    const r = readBoundedSync(join(dir, 'v.json'), 10);
    assert.ok(r.ok && r.cut && r.text === 'y'.repeat(10) && r.size === 20);
    const all = readBoundedSync(join(dir, 'v.json'), 20);
    assert.ok(all.ok && !all.cut);
  } finally { rmSync(dir, {recursive: true, force: true}); }
});
