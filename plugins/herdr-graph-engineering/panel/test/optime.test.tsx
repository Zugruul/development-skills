// The operation time log of the panel (source/optime.ts): one line per refresh of the view that read
// a changed file, kind panel-refresh, in the shape of scripts/src/optime.sh, in the same file.
import assert from 'node:assert/strict';
import {existsSync, mkdirSync, mkdtempSync, readFileSync, renameSync, rmSync, writeFileSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {test} from 'node:test';
import {FIXTURE} from '../src/model/fixture.js';
import {FileSource} from '../src/source/file-source.js';
import {opTimeLine, opTimePath, opTimeRecorder} from '../src/source/optime.js';

const folder = (): string => mkdtempSync(join(tmpdir(), 'panel-optime-'));
const sleep = (ms: number): Promise<void> => new Promise((r) => setTimeout(r, ms));

function writeView(dir: string, lanes: unknown): void {
  writeFileSync(join(dir, 'view.json.tmp'), JSON.stringify(lanes));
  renameSync(join(dir, 'view.json.tmp'), join(dir, 'view.json'));
}

test('opTimePath: XDG_STATE_HOME, else ~/.local/state, then herdr-graph/optime.jsonl', () => {
  assert.equal(opTimePath({XDG_STATE_HOME: '/s'}, '/h'), '/s/herdr-graph/optime.jsonl');
  assert.equal(opTimePath({}, '/h'), '/h/.local/state/herdr-graph/optime.jsonl');
});

test('opTimeLine: the shape of optime.sh, with the start', () => {
  assert.deepEqual(JSON.parse(opTimeLine('panel-refresh', 1797612957452, 1797612957701)),
    {ts: 1797612957, start: 1797612957.452, op: 'panel-refresh', ms: 249, dir: null});
});

test('opTimeRecorder: one line per call; off with HERDR_GRAPH_TICKTIME=0; no state folder, no file', () => {
  const root = folder();
  try {
    const path = opTimePath({XDG_STATE_HOME: root});
    opTimeRecorder('panel-refresh', {XDG_STATE_HOME: root})?.(1000, 1500);
    assert.equal(existsSync(path), false, 'no state folder: nothing written');
    mkdirSync(join(root, 'herdr-graph'));
    assert.equal(opTimeRecorder('panel-refresh', {XDG_STATE_HOME: root, HERDR_GRAPH_TICKTIME: '0'}), undefined);
    opTimeRecorder('panel-refresh', {XDG_STATE_HOME: root})?.(1000, 1500);
    assert.deepEqual(readFileSync(path, 'utf8').trim().split('\n').map((l) => JSON.parse(l).ms), [500]);
  } finally { rmSync(root, {recursive: true, force: true}); }
});

test('FileSource: onRefresh runs once per refresh that read a changed view, not on a poll with no change', async () => {
  const dir = folder();
  try {
    writeView(dir, FIXTURE.lanes);
    const calls: Array<[number, number]> = [];
    const source = new FileSource([dir], {debounceMs: 20, pollMs: 100, watch: false, onRefresh: (a, b) => calls.push([a, b])});
    const stop = source.subscribe(() => undefined);
    try {
      await sleep(350);
      assert.equal(calls.length, 0, 'polls with no change write no line');
      writeView(dir, FIXTURE.lanes.slice(0, 2));
      const end = Date.now() + 2000;
      while (calls.length === 0 && Date.now() < end) await sleep(20);
      assert.equal(source.current().lanes.length, 2);
      assert.equal(calls.length, 1);
      const [a, b] = calls[0] as [number, number];
      assert.ok(a > 0 && b >= a, `start ${a} before end ${b}`);
    } finally { stop(); }
  } finally { rmSync(dir, {recursive: true, force: true}); }
});
