// The Look in the data pane (chart-styles plan, step 7): it reads panel-ui.json's look at start and again
// when a folder watch (or the 1 s poll) sees the file change; it writes nothing of its own. A change
// redraws the line and heatmap cards in the new style.
process.env.TZ = 'UTC';
import assert from 'node:assert/strict';
import {mkdtempSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {test} from 'node:test';
import {render} from 'ink-testing-library';
import {setDrawLook} from '../src/model/look-cells.js';
import {TODAY, type Look} from '../src/model/look.js';
import {historyFrom} from '../src/model/stream-history.js';
import {LookSource} from '../src/source/look-source.js';
import type {LaneData} from '../src/source/repo-streams.js';
import {uiStatePath, writeLook} from '../src/source/ui-state.js';
import {DataApp} from '../src/ui/DataApp.js';

const T0 = Date.UTC(2026, 11, 4, 15, 0, 0);
const strip = (s: string | undefined): string => (s ?? '').replace(/\x1b\[[0-9;]*m/g, '');
const sleep = (ms: number): Promise<void> => new Promise((r) => setTimeout(r, ms));
const wave = (i: number): number => Math.round((50 + 40 * Math.sin(i / 5)) * 10) / 10;

async function until(what: string, ok: () => boolean, ms = 3000): Promise<void> {
  const end = Date.now() + ms;
  while (!ok()) {
    if (Date.now() > end) assert.fail(`timed out waiting for ${what}`);
    await sleep(20);
  }
}

test('look source: the saved look at start, then each change once, from the folder watch', async () => {
  const dir = mkdtempSync(join(tmpdir(), 'panel-look-src-'));
  const path = uiStatePath({XDG_STATE_HOME: dir});
  writeLook(path, {...TODAY, spark: 'marks'});
  const src = new LookSource(path, {watch: true, pollMs: 60_000});
  assert.deepEqual(src.current(), {...TODAY, spark: 'marks'});
  const seen: Look[] = [];
  src.start((l) => seen.push(l));
  try {
    writeLook(path, {...TODAY, line: 'area'});
    await until('the change', () => seen.length > 0);
    assert.deepEqual(seen.at(-1), {...TODAY, line: 'area'});
    assert.deepEqual(src.current(), {...TODAY, line: 'area'});
    const n = seen.length;
    writeLook(path, {...TODAY, line: 'area'});
    await sleep(150);
    assert.equal(seen.length, n, 'the same look again is no event');
  } finally {
    src.stop();
  }
});

test('look source: no file is today; the poll finds a file the watch could not see', async () => {
  const dir = mkdtempSync(join(tmpdir(), 'panel-look-src-'));
  const path = uiStatePath({XDG_STATE_HOME: dir});
  const src = new LookSource(path, {watch: false, pollMs: 40});
  assert.deepEqual(src.current(), TODAY);
  const seen: Look[] = [];
  src.start((l) => seen.push(l));
  try {
    writeLook(path, {...TODAY, heatmap: 'ramp'});
    await until('the poll', () => seen.length > 0);
    assert.deepEqual(seen.at(-1), {...TODAY, heatmap: 'ramp'});
  } finally {
    src.stop();
  }
});

test('look in the data pane: a change of the look redraws the line and heatmap cards in the new style', async () => {
  const line = historyFrom('lat', {t: 'meta', kind: 'line', title: 'API latency', unit: 'ms', created: T0, series: [{id: 'p95', color: 'cyan'}]}, null,
    Array.from({length: 120}, (_, i) => ({t: 'pts', ts: T0 + i * 5000, y: {p95: wave(i)}})));
  const heat = historyFrom('heat', {t: 'meta', kind: 'heatmap', title: 'CPU by pod', created: T0}, null,
    ['planning', 'review', 'tests'].flatMap((k, r) => Array.from({length: 12}, (_, c) => ({t: 'cell', ts: T0 + c * 60_000, x: `15:${String(c).padStart(2, '0')}`, yk: k, v: ((r + 1) * (c + 3)) % 10 / 10}))));
  const lane: LaneData = {lane: 'mon', closed: false, gone: false, streams: [line, heat], dropped: 0, updated: T0};
  const feed = {current: () => ({lanes: [lane]}), subscribe: () => () => {}, start() {}, stop() {}, setOrder() {}};
  let look: Look = TODAY;
  let cb: ((l: Look) => void) | null = null;
  const source = {current: () => look, start: (f: (l: Look) => void) => { cb = f; }, stop: () => { cb = null; }};
  const r = render(<DataApp repo="/r" feedFor={() => feed} select={null} initialLane="mon" size={{columns: 120, rows: 50}} onClose={() => {}} look={source} level={3} />);
  try {
    await sleep(50);
    const before = strip(r.lastFrame());
    assert.doesNotMatch(before, /pla\/rev/, 'today\'s heatmap: one key a line');
    assert.doesNotMatch(before, /▀|▄/, 'today\'s line');
    look = {...TODAY, line: 'area', heatmap: 'ramp'};
    assert.ok(cb, 'the pane listens');
    (cb as unknown as (l: Look) => void)(look);
    await sleep(80);
    const after = strip(r.lastFrame());
    assert.match(after, /pla\/rev/, 'the ramp: two keys a line');
    assert.match(after, /▀|▄/, 'the area: half blocks');
  } finally {
    r.unmount();
    setDrawLook(TODAY, 3, 0);
  }
});
