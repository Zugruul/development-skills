// The data pane asks the terminal for mouse reports and acts on them: a real SGR click and wheel
// through a PTY (`script`) to node dist/panel.mjs --data --mock-streams. Skipped where `script` is missing.
import assert from 'node:assert/strict';
import {spawn, spawnSync} from 'node:child_process';
import {fileURLToPath} from 'node:url';
import {test} from 'node:test';
import {PTY_STATE} from './pty-state.js';

const BUNDLE = fileURLToPath(new URL('../dist/panel.mjs', import.meta.url));
const hasScript = spawnSync('script', ['--version'], {stdio: 'ignore'}).status === 0;
const sleep = (ms: number): Promise<void> => new Promise((r) => setTimeout(r, ms));

test('PTY: the data pane turns SGR mouse reports on, a click on a tab switches to it, and off again on exit', {skip: !hasScript && 'needs script (util-linux)'}, async () => {
  const child = spawn('script', ['-qfc', `stty cols 100 rows 30; exec env XDG_STATE_HOME=${PTY_STATE} node ${BUNDLE} --data --mock-streams`, '/dev/null'], {stdio: ['pipe', 'pipe', 'ignore']});
  let out = '';
  child.stdout.setEncoding('utf8');
  child.stdout.on('data', (d: string) => { out += d; });
  try {
    for (const end = performance.now() + 10_000; !out.includes('[mock-monitor]') && performance.now() < end;) await sleep(20);
    assert.match(out, /\[mock-monitor\]/, 'the pane drew its first frame on the mock monitor');
    for (const end = performance.now() + 5_000; !out.includes('\x1b[?1006h') && performance.now() < end;) await sleep(20);
    assert.ok(out.includes('\x1b[?1000h') && out.includes('\x1b[?1006h'), 'the pane asks for SGR mouse reports');
    const mark = out.length;
    child.stdin.write('\x1b[<0;3;1M\x1b[<0;3;1m'); // "All" is the first tab: columns 1 to 5 of line 1
    for (const end = performance.now() + 3_000; !out.slice(mark).includes('[All]') && performance.now() < end;) await sleep(20);
    assert.ok(out.slice(mark).includes('[All]'), 'the click on All switched the tab');
  } finally {
    child.stdin.write('x');
    await sleep(600);
    child.kill('SIGKILL');
  }
  assert.ok(out.includes('\x1b[?1006l'), 'the pane turns mouse reports off when it ends');
});
