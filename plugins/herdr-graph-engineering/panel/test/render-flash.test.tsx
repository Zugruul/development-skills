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
import {bigFixture} from '../src/model/fixture.js';
import {frameRows} from '../src/model/layout.js';
import {MockSource} from '../src/source/view-source.js';
import {App} from '../src/ui/App.js';
import {OK} from './ok.js';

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
    for (let i = 0; i < 6; i++) { writeFileSync(view, text); await sleep(400); }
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
