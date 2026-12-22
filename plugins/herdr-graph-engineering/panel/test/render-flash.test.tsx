// The full-screen flash: Ink clears the whole screen on every render when the
// frame is as tall as the terminal. The panel draws rows-1 lines, so a render
// at the end of a tall list redraws in place and an unchanged one writes nothing.
import assert from 'node:assert/strict';
import {spawn, spawnSync} from 'node:child_process';
import {mkdtempSync, readFileSync, rmSync, writeFileSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {fileURLToPath} from 'node:url';
import {test} from 'node:test';
import {render} from 'ink-testing-library';
import {bigFixture, FIXTURE} from '../src/model/fixture.js';
import {frameRows} from '../src/model/layout.js';
import {MockSource} from '../src/source/view-source.js';
import {App} from '../src/ui/App.js';
import {OK} from './ok.js';
import {Screen} from './vt.js';

const BUNDLE = fileURLToPath(new URL('../dist/panel.mjs', import.meta.url));
const hasScript = spawnSync('script', ['--version'], {stdio: 'ignore'}).status === 0;
const sleep = (ms: number): Promise<void> => new Promise((r) => setTimeout(r, ms));

test('the frame stays below the pane rows, the footer on its last line', () => {
  for (const rows of [5, 12, 20, 50]) assert.ok(frameRows(rows) < rows, `frameRows(${rows})`);
  const app = render(<App source={new MockSource(bigFixture(30))} effects={{run: async () => OK}} size={{columns: 80, rows: 20}} mouse={false} />);
  const lines = (app.lastFrame() ?? '').split('\n');
  assert.equal(lines.length, 19, 'a 20-row pane gets a 19-line frame');
  assert.match(lines[18] ?? '', /\S/, 'the status line is the frame\'s last line');
  app.unmount();
});

test('PTY: at the end of a tall list, view.json rewrites never clear the screen', {skip: !hasScript && 'needs script (util-linux)'}, async () => {
  const dir = mkdtempSync(join(tmpdir(), 'panel-flash-'));
  const view = join(dir, 'view.json');
  const log = join(dir, 'render.log');
  writeFileSync(view, JSON.stringify(bigFixture(30).lanes));
  const child = spawn('script', ['-qfc', `stty cols 80 rows 20; exec node ${BUNDLE} --view-dir ${dir} --poll-ms 250`, '/dev/null'],
    {stdio: ['pipe', 'pipe', 'ignore'], env: {...process.env, XDG_STATE_HOME: join(dir, 'state'), HERDR_GRAPH_PANEL_RENDER_LOG: log}});
  let out = '';
  child.stdout.setEncoding('utf8');
  child.stdout.on('data', (d: string) => { out += d; });
  try {
    await sleep(1500);
    child.stdin.write('G'); // the list's end
    await sleep(400);
    const from = out.length;
    // idle: no input and no new view, so (almost) no render
    const idleFrom = readFileSync(log, 'utf8').split('\n').length;
    await sleep(1500);
    const idle = readFileSync(log, 'utf8').split('\n').length - idleFrom;
    assert.ok(idle <= 1, `renders at idle in 1.5 s: ${idle}`);
    const text = readFileSync(view, 'utf8');
    // 1 s apart: each rewrite moves the footer's "view HH:MM:SS", so each one draws (an unchanged screen draws no frame)
    for (let i = 0; i < 6; i++) { writeFileSync(view, text); await sleep(1000); }
    const tail = out.slice(from);
    assert.equal(tail.split('\x1b[2J').length - 1, 0, 'no full-screen clear after the first frame');
    const lines = readFileSync(log, 'utf8').trim().split('\n');
    assert.ok(lines.length >= 4, `the render log has a line per render: ${lines.length}`);
    for (const l of lines) {
      const m = /frame=(\d+) rows=(\d+) cleared=(yes|no)/.exec(l);
      assert.ok(m, `log line: ${l}`);
      assert.ok(Number(m[1]) < Number(m[2]), `frame below rows: ${l}`);
    }
    assert.ok(lines.slice(1).every((l) => l.endsWith('cleared=no')), 'no render after the first cleared the screen');
  } finally {
    child.stdin.write('\x03');
    await sleep(100);
    child.kill('SIGKILL');
    rmSync(dir, {recursive: true, force: true});
  }
});

// Ghost lines: Ink 6.8's incremental redraw moved up one line less than it drew
// once the frame was shorter than the pane, so every render left a line behind.
test('PTY: after expanding a done lane and several renders, no line shows twice and the frame follows new snapshots', {skip: !hasScript && 'needs script (util-linux)'}, async () => {
  const COLS = 50;
  const ROWS = 20;
  const dir = mkdtempSync(join(tmpdir(), 'panel-ghost-'));
  const view = join(dir, 'view.json');
  const merged = FIXTURE.lanes.find((l) => l.lane === 'upload-limits');
  assert.ok(merged, 'the fixture has a merged lane');
  const done = {...merged, lane: 'panel-pointer', section: 'done', status: 'done', finished: true,
    prs: merged.prs.map((p) => ({...p, number: 730, url: 'https://github.com/example/repo/pull/730'})),
    recent: ['2026-11-30T17:44:00Z question: Close lane panel-pointer (agent, gate and worktree, 1 tab); the branch stays']};
  writeFileSync(view, JSON.stringify([done]));
  const child = spawn('script', ['-qfc', `stty cols ${COLS} rows ${ROWS}; exec node ${BUNDLE} --view-dir ${dir} --poll-ms 250`, '/dev/null'],
    {stdio: ['pipe', 'pipe', 'ignore'], env: {...process.env, TZ: 'UTC', XDG_STATE_HOME: join(dir, 'state')}});
  let out = '';
  child.stdout.setEncoding('utf8');
  child.stdout.on('data', (d: string) => { out += d; });
  try {
    await sleep(1500);
    child.stdin.write('G'); // the done lane
    await sleep(300);
    child.stdin.write('\x1b[C'); // unfold it
    await sleep(400);
    const from = out.length;
    const text = readFileSync(view, 'utf8');
    for (let i = 0; i < 5; i++) {
      writeFileSync(view, text);
      await sleep(350);
      child.stdin.write(`\x1b[<35;${10 + i};${3 + i}M`); // a mouse move: hover and pointer shape
      await sleep(100);
    }
    const screen = new Screen(ROWS, COLS);
    screen.write(out);
    const lines = screen.lines();
    const shown = lines.join('\n');
    // the next move card's [open PR #730] and the lane's own row name the PR too: count the PR line (its ●) only
    assert.equal(lines.filter((l) => l.includes('● #730')).length, 1, `the PR line shows once:\n${shown}`);
    assert.equal(lines.filter((l) => /last (\d\d-\d\d )?17:44/.test(l)).length, 1, `the last line shows once:\n${shown}`);
    assert.equal(lines.filter((l) => /need you|view \d/.test(l)).length, 1, `the footer shows once:\n${shown}`);
    const text2 = lines.filter((l) => l.trim() !== '' && !/^[\s─│]*$/.test(l));
    assert.equal(new Set(text2).size, text2.length, `no line twice:\n${shown}`);
    // the "stuck" panel: the frame follows new snapshots (the lane closes, then leaves the list)
    const screenNow = (): string[] => { const s = new Screen(ROWS, COLS); s.write(out); return s.lines(); };
    writeFileSync(view, JSON.stringify([{...done, section: 'closed', closed: '2026-11-30T18:00:00Z'}]));
    await sleep(1200);
    let now = screenNow();
    assert.equal(now.filter((l) => l.includes('CLOSED (1)')).length, 1, `the lane shows under CLOSED:\n${now.join('\n')}`);
    assert.ok(!now.some((l) => l.includes('DONE (1)')), `no DONE header left behind:\n${now.join('\n')}`);
    writeFileSync(view, JSON.stringify([]));
    await sleep(1200);
    now = screenNow();
    assert.ok(!now.some((l) => /panel-pointer|#730|CLOSED/.test(l)), `the removed lane leaves the screen:\n${now.join('\n')}`);
    assert.equal(out.slice(from).split('\x1b[2J').length - 1, 0, 'no full-screen clear after the first frame');
  } finally {
    child.stdin.write('\x03');
    await sleep(100);
    child.kill('SIGKILL');
    rmSync(dir, {recursive: true, force: true});
  }
});
