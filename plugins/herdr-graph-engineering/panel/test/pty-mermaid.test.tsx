// The inline boxes through a real PTY (`script`) and the VT screen (test/vt.ts): at 40 columns
// the graph tab draws the lane's boxes under the map and a "Node:" section under them; > selects
// the next node and the section follows, with no full-screen clear; v changes nothing there.
// Skipped where `script` is missing.
import assert from 'node:assert/strict';
import {spawn, spawnSync} from 'node:child_process';
import {fileURLToPath} from 'node:url';
import {test} from 'node:test';
import {Screen} from './vt.js';
import {PTY_STATE} from './pty-state.js';

const BUNDLE = fileURLToPath(new URL('../dist/panel.mjs', import.meta.url));
const hasScript = spawnSync('script', ['--version'], {stdio: 'ignore'}).status === 0;
const sleep = (ms: number): Promise<void> => new Promise((r) => setTimeout(r, ms));
const COLS = 40;
const ROWS = 38; // 30 rows and the next move card (up to 8 rows here) above the list

test('PTY 40 columns: boxes and Node: under the map; > selects the next node; v does nothing', {skip: !hasScript && 'needs script (util-linux)'}, async () => {
  const child = spawn('script', ['-qfc', `stty cols ${COLS} rows ${ROWS}; exec env XDG_STATE_HOME=${PTY_STATE} node ${BUNDLE} --mock`, '/dev/null'], {stdio: ['pipe', 'pipe', 'ignore']});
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
  const node = (lines: string[]): string => (lines.find((l) => /^\s*Node: /.test(l)) ?? '').trim();
  try {
    await until((l) => l.some((x) => /NEEDS YOU/.test(x)));
    await key('n');
    await key('\r');
    await until((l) => l.some((x) => /Esc: b/.test(x)));
    await key('z');
    await key('G');
    let lines = await until((l) => l.some((x) => /^\s*Node: /.test(x)));
    assert.ok(lines.some((l) => /[┌╭]─+[┐╮]/.test(l)), `a box:\n${lines.join('\n')}`);
    assert.ok(lines.every((l) => l.length <= COLS));
    const first = node(lines);
    assert.ok(first, `the Node section:\n${lines.join('\n')}`);
    const from = out.length;
    await key('>');
    lines = await until((l) => node(l) !== '' && node(l) !== first);
    assert.notEqual(node(lines), first, `> selects the next node:\n${lines.join('\n')}`);
    assert.equal(out.slice(from).split('\x1b[2J').length - 1, 0, 'no full-screen clear');
    const before = screen().join('\n');
    await key('v');
    await sleep(200);
    assert.equal(screen().join('\n'), before, 'v changes nothing in the graph tab');
  } finally {
    child.stdin.write('\x03');
    await sleep(100);
    child.kill('SIGKILL');
  }
});
