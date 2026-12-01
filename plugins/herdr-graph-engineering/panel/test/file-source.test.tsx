// FileSource on a temporary folder: first read, watch, poll, a bad file.
import assert from 'node:assert/strict';
import {mkdtempSync, renameSync, rmSync, unlinkSync, writeFileSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {test} from 'node:test';
import {FIXTURE} from '../src/model/fixture.js';
import type {ViewSnapshot} from '../src/model/types.js';
import {FileSource} from '../src/source/file-source.js';
import {parseView} from '../src/source/parse-view.js';

function folder(): string {
  return mkdtempSync(join(tmpdir(), 'panel-ink-test-'));
}

/** Writes view.json as the engine does: a temporary file, then mv. */
function writeView(dir: string, lanes: unknown): void {
  writeFileSync(join(dir, 'view.json.tmp'), JSON.stringify(lanes));
  renameSync(join(dir, 'view.json.tmp'), join(dir, 'view.json'));
}

function next(source: FileSource, ms: number): Promise<ViewSnapshot> {
  return new Promise((resolve, reject) => {
    const stop = source.subscribe((s) => { clearTimeout(t); stop(); resolve(s); });
    const t = setTimeout(() => { stop(); reject(new Error(`no change within ${ms} ms`)); }, ms);
  });
}

test('parseView skips entries without a lane name or a known section', () => {
  const r = parseView(JSON.stringify([{lane: 'a', section: 'working'}, {section: 'working'}, {lane: 'b', section: 'nope'}]));
  assert.deepEqual([r.lanes.map((l) => l.lane), r.skipped], [['a'], 2]);
});

test('first read gives the lanes; a missing file is a problem, not a crash', () => {
  const dir = folder();
  try {
    assert.match((new FileSource([dir]).current().problems ?? [])[0] ?? '', /no view yet/);
    writeView(dir, FIXTURE.lanes);
    assert.equal(new FileSource([dir]).current().lanes.length, FIXTURE.lanes.length);
  } finally { rmSync(dir, {recursive: true, force: true}); }
});

test('watch: an mv of view.json arrives within 200 ms', async () => {
  const dir = folder();
  try {
    writeView(dir, FIXTURE.lanes);
    const source = new FileSource([dir], {debounceMs: 20, pollMs: 60_000, watch: true});
    const changed = next(source, 200);
    writeView(dir, FIXTURE.lanes.slice(0, 3));
    assert.equal((await changed).lanes.length, 3);
  } finally { rmSync(dir, {recursive: true, force: true}); }
});

test('poll alone: the change arrives within one poll period plus 150 ms', async () => {
  const dir = folder();
  try {
    writeView(dir, FIXTURE.lanes);
    const source = new FileSource([dir], {debounceMs: 20, pollMs: 300, watch: false});
    const changed = next(source, 450);
    writeView(dir, FIXTURE.lanes.slice(0, 2));
    assert.equal((await changed).lanes.length, 2);
  } finally { rmSync(dir, {recursive: true, force: true}); }
});

test('a bad view.json keeps the last good lanes and says why', async () => {
  const dir = folder();
  try {
    writeView(dir, FIXTURE.lanes);
    const source = new FileSource([dir], {debounceMs: 20, pollMs: 60_000, watch: true});
    const changed = next(source, 300);
    writeFileSync(join(dir, 'view.json.tmp'), '{not json');
    renameSync(join(dir, 'view.json.tmp'), join(dir, 'view.json'));
    const snap = await changed;
    assert.equal(snap.lanes.length, FIXTURE.lanes.length, 'the last good lanes stay');
    assert.match((snap.problems ?? [])[0] ?? '', /last good view kept/);
  } finally { rmSync(dir, {recursive: true, force: true}); }
});

test('a removed view.json keeps its last good lanes and says so until a valid file returns', async () => {
  const dir = folder();
  try {
    writeView(dir, FIXTURE.lanes);
    const source = new FileSource([dir], {debounceMs: 20, pollMs: 100, watch: true});
    const gone = next(source, 400);
    unlinkSync(join(dir, 'view.json'));
    const missing = await gone;
    assert.equal(missing.lanes.length, FIXTURE.lanes.length, 'the lanes stay visible while the file is missing');
    assert.match((missing.problems ?? [])[0] ?? '', /missing \(last good view kept\)/);
    const back = next(source, 400);
    writeView(dir, FIXTURE.lanes.slice(0, 4));
    const restored = await back;
    assert.equal(restored.lanes.length, 4, 'the new valid file is read');
    assert.deepEqual(restored.problems, [], 'the error clears once a valid file returns');
  } finally { rmSync(dir, {recursive: true, force: true}); }
});
