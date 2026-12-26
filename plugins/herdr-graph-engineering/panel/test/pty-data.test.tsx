// The data pane through a real PTY (`script`) and the VT screen (test/vt.ts): the bundle with --data
// reads a repository's streams (DATA_REPO, DATA_LANE), sets its own terminal title, and takes its keys.
// Skipped where `script` is missing.
import assert from 'node:assert/strict';
import {spawn, spawnSync} from 'node:child_process';
import {appendFileSync, mkdirSync, mkdtempSync, rmSync, writeFileSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {fileURLToPath} from 'node:url';
import {test} from 'node:test';
import {Screen} from './vt.js';
import {PTY_STATE} from './pty-state.js';

const BUNDLE = fileURLToPath(new URL('../dist/panel.mjs', import.meta.url));
const hasScript = spawnSync('script', ['--version'], {stdio: 'ignore'}).status === 0;
const sleep = (ms: number): Promise<void> => new Promise((r) => setTimeout(r, ms));
const COLS = 100;
const ROWS = 40;
const T0 = Date.UTC(2026, 11, 4, 15, 0, 0);
/** The view of plain lanes: without one no mark is known, and every stream is locked. */
const plainView = (common: string, ...lanes: string[]): void => writeFileSync(join(common, 'herdr-graph', 'view.json'),
  JSON.stringify(lanes.map((lane) => ({view_version: 1, lane, section: 'monitoring', created: '2026-12-04T10:00:00Z', data: null}))));

test('PTY: --data shows the tabs and the streams, sets its title, and takes Tab, 0, Enter, Esc and new records', {skip: !hasScript && 'needs script (util-linux)'}, async () => {
  const common = mkdtempSync(join(tmpdir(), 'pty-data-'));
  const lanes = join(common, 'herdr-graph', 'streams', 'lanes');
  const put = (lane: string, stream: string, file: string, recs: readonly object[]): void => {
    const dir = join(lanes, lane, 's', stream);
    mkdirSync(dir, {recursive: true});
    appendFileSync(join(dir, file), recs.map((r) => `${JSON.stringify(r)}\n`).join(''));
  };
  put('mon', 'facts', 'meta.json', [{t: 'meta', v: 1, kind: 'kv', title: 'Facts', created: T0}]);
  writeFileSync(join(lanes, 'mon', 's', 'facts', 'state.json'), JSON.stringify({t: 'kv', ts: T0, items: {version: '1.4.2'}}));
  put('mon', 'api', 'active.jsonl', [{t: 'log', ts: T0, level: 'info', msg: 'request served'}]);
  put('mon-b', 'other', 'active.jsonl', [{t: 'log', ts: T0, level: 'error', msg: 'disk full on b'}]);
  plainView(common, 'mon', 'mon-b');
  const env = `XDG_STATE_HOME=${PTY_STATE} DATA_REPO=${common} DATA_LANE=mon DATA_SOURCE=w1:p2`;
  const child = spawn('script', ['-qfc', `stty cols ${COLS} rows ${ROWS}; exec env ${env} node ${BUNDLE} --data --no-mouse`, '/dev/null'], {stdio: ['pipe', 'pipe', 'ignore']});
  let out = '';
  child.stdout.setEncoding('utf8');
  child.stdout.on('data', (d: string) => { out += d; });
  const screen = (): string[] => { const s = new Screen(ROWS, COLS); s.write(out); return s.lines(); };
  const until = async (ok: (lines: string[]) => boolean): Promise<string[]> => {
    for (let i = 0; i < 60; i++) {
      const lines = screen();
      if (ok(lines)) return lines;
      await sleep(100);
    }
    return screen();
  };
  const key = async (k: string): Promise<void> => { child.stdin.write(k); await sleep(150); };
  try {
    let lines = await until((l) => l.some((x) => /request served/.test(x)));
    assert.match(lines[0] ?? '', /\[mon\]/, `the selected monitor's tab:\n${lines.join('\n')}`);
    assert.ok(out.includes('\x1b]0;herdr-graph-data\x07'), 'the data pane\'s own terminal title, never the graph panel\'s');
    await key('\t');
    lines = await until((l) => l.some((x) => /disk full on b/.test(x)));
    assert.match(lines[0] ?? '', /\[mon-b\]/, `Tab: the next monitor:\n${lines.join('\n')}`);
    await key('0');
    lines = await until((l) => /\[All\]/.test(l[0] ?? ''));
    assert.ok(lines.some((x) => /── mon ·/.test(x)) && lines.some((x) => /── mon-b ·/.test(x)), `0: All, a section per monitor:\n${lines.join('\n')}`);
    await key('1');
    await key('\r');
    lines = await until((l) => !l.some((x) => /disk full on b/.test(x)));
    assert.ok(lines.some((x) => /Facts/.test(x)), `Enter: the focused stream zoomed:\n${lines.join('\n')}`);
    await key('\x1b');
    lines = await until((l) => l.some((x) => /disk full on b/.test(x)));
    put('mon', 'api', 'active.jsonl', [{t: 'log', ts: T0 + 1000, level: 'warn', msg: 'a new record arrives'}]);
    lines = await until((l) => l.some((x) => /a new record arrives/.test(x)));
    assert.ok(lines.some((x) => /a new record arrives/.test(x)), `a new record is drawn:\n${lines.join('\n')}`);
  } finally {
    child.stdin.write('\x03');
    await sleep(100);
    child.kill('SIGKILL');
    rmSync(common, {recursive: true, force: true});
  }
});

test('PTY: a line stream on disk is drawn as a chart, and a new point redraws it (slice S3)', {skip: !hasScript && 'needs script (util-linux)'}, async () => {
  const common = mkdtempSync(join(tmpdir(), 'pty-chart-'));
  const dir = join(common, 'herdr-graph', 'streams', 'lanes', 'mon', 's', 'lat');
  mkdirSync(dir, {recursive: true});
  plainView(common, 'mon');
  writeFileSync(join(dir, 'meta.json'), JSON.stringify({t: 'meta', v: 1, kind: 'line', title: 'Latency', unit: 'ms', created: T0}));
  appendFileSync(join(dir, 'active.jsonl'), Array.from({length: 40}, (_, i) => `${JSON.stringify({t: 'pt', ts: T0 + i * 5000, s: 'p95', y: 100 + (i % 9) * 10})}\n`).join(''));
  const env = `XDG_STATE_HOME=${PTY_STATE} DATA_REPO=${common} DATA_LANE=mon`;
  const child = spawn('script', ['-qfc', `stty cols ${COLS} rows ${ROWS}; exec env ${env} node ${BUNDLE} --data --no-mouse`, '/dev/null'], {stdio: ['pipe', 'pipe', 'ignore']});
  let out = '';
  child.stdout.setEncoding('utf8');
  child.stdout.on('data', (d: string) => { out += d; });
  const screen = (): string[] => { const s = new Screen(ROWS, COLS); s.write(out); return s.lines(); };
  const until = async (ok: (lines: string[]) => boolean): Promise<string[]> => {
    for (let i = 0; i < 60; i++) {
      const lines = screen();
      if (ok(lines)) return lines;
      await sleep(100);
    }
    return screen();
  };
  try {
    let lines = await until((l) => l.some((x) => /┤/.test(x)));
    assert.ok(lines.some((x) => /Latency \(ms\)/.test(x)), `the chart card:\n${lines.join('\n')}`);
    assert.ok(lines.some((x) => /180\.0/.test(x)), `the y labels:\n${lines.join('\n')}`);
    appendFileSync(join(dir, 'active.jsonl'), `${JSON.stringify({t: 'pt', ts: T0 + 41 * 5000, s: 'p95', y: 777})}\n`);
    lines = await until((l) => l.some((x) => /777\.0/.test(x)));
    assert.ok(lines.some((x) => /777\.0/.test(x)), `a new point redraws the chart:\n${lines.join('\n')}`);
  } finally {
    child.stdin.write('\x03');
    await sleep(100);
    child.kill('SIGKILL');
    rmSync(common, {recursive: true, force: true});
  }
});

test('PTY: --data --mock-streams draws every chart kind from a fixture, without a repository', {skip: !hasScript && 'needs script (util-linux)'}, async () => {
  const child = spawn('script', ['-qfc', `stty cols 140 rows 80; exec env XDG_STATE_HOME=${PTY_STATE} node ${BUNDLE} --data --mock-streams --no-mouse`, '/dev/null'], {stdio: ['pipe', 'pipe', 'ignore']});
  let out = '';
  child.stdout.setEncoding('utf8');
  child.stdout.on('data', (d: string) => { out += d; });
  const screen = (): string[] => { const s = new Screen(80, 140); s.write(out); return s.lines(); };
  try {
    let lines: string[] = [];
    for (let i = 0; i < 60; i++) {
      lines = screen();
      if (lines.some((x) => /┤/.test(x)) && lines.some((x) => /[⠁-⣿]/.test(x))) break;
      await sleep(100);
    }
    assert.ok(lines.some((x) => /┤/.test(x)), `an asciichart line:\n${lines.join('\n')}`);
    assert.ok(lines.some((x) => /[⠁-⣿]/.test(x)), `braille dots:\n${lines.join('\n')}`);
    assert.ok(lines.some((x) => /[▁▂▃▄▅▆▇]/.test(x)), `a spark:\n${lines.join('\n')}`);
  } finally {
    child.stdin.write('\x03');
    await sleep(100);
    child.kill('SIGKILL');
  }
});
