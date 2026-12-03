// Panel-ux PR 3 through a real PTY (`script`) and the VT screen (test/vt.ts): v in the graph
// tab draws the lane's boxes at 40 columns, and v again gives the node list back with no box
// line left on the screen (no ghost lines) and no full-screen clear. Skipped where `script` is missing.
import assert from 'node:assert/strict';
import {spawn, spawnSync} from 'node:child_process';
import {fileURLToPath} from 'node:url';
import {test} from 'node:test';
import {Screen} from './vt.js';

const BUNDLE = fileURLToPath(new URL('../dist/panel.mjs', import.meta.url));
const hasScript = spawnSync('script', ['--version'], {stdio: 'ignore'}).status === 0;
const sleep = (ms: number): Promise<void> => new Promise((r) => setTimeout(r, ms));
const COLS = 40;
const ROWS = 30;

test('PTY 40 columns: v draws the boxes, v gives the node list back', {skip: !hasScript && 'needs script (util-linux)'}, async () => {
  const child = spawn('script', ['-qfc', `stty cols ${COLS} rows ${ROWS}; exec node ${BUNDLE} --mock`, '/dev/null'], {stdio: ['pipe', 'pipe', 'ignore']});
  let out = '';
  child.stdout.setEncoding('utf8');
  child.stdout.on('data', (d: string) => { out += d; });
  const screen = (): string[] => { const s = new Screen(ROWS, COLS); s.write(out); return s.lines(); };
  const until = async (ok: (lines: string[]) => boolean): Promise<string[]> => {
    for (let i = 0; i < 50; i++) {
      const lines = screen();
      if (ok(lines)) return lines;
      await sleep(100);
    }
    return screen();
  };
  const key = async (k: string): Promise<void> => { child.stdin.write(k); await sleep(150); };
  try {
    await until((l) => l.some((x) => /NEEDS YOU/.test(x)));
    await key('n');
    await key('\r');
    await until((l) => l.some((x) => /Esc: b/.test(x)));
    await key('z');
    const from = out.length;
    await key('v');
    let lines = await until((l) => l.some((x) => /boxes \(v: node list\)/.test(x)));
    assert.ok(lines.some((l) => /boxes \(v: node list\)/.test(l)), `v shows the boxes:\n${lines.join('\n')}`);
    assert.ok(lines.some((l) => /[┌╭]─+[┐╮]/.test(l)), `a box:\n${lines.join('\n')}`);
    assert.ok(lines.every((l) => l.length <= COLS));
    await key('v');
    lines = await until((l) => !l.some((x) => /boxes \(v: node list\)/.test(x)));
    assert.ok(!lines.some((l) => /[┌╭└╰]─+[┐╮┘╯]|▼/.test(l)), `no box line left behind:\n${lines.join('\n')}`);
    assert.equal(out.slice(from).split('\x1b[2J').length - 1, 0, 'no full-screen clear');
  } finally {
    child.stdin.write('\x03');
    await sleep(100);
    child.kill('SIGKILL');
  }
});
