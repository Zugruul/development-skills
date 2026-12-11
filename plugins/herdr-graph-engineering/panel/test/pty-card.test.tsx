// Shift+← → through a real PTY (`script`) and Ink's own key parser: ESC [1;2C and ESC [1;2D step the
// next move card; a plain ESC [C keeps its fold (here: it opens the folded NEEDS YOU section).
// Skipped where `script` is missing.
import assert from 'node:assert/strict';
import {spawn, spawnSync} from 'node:child_process';
import {fileURLToPath} from 'node:url';
import {test} from 'node:test';
import {Screen} from './vt.js';
import {PTY_STATE_FOLDED as PTY_STATE} from './pty-state.js';

const BUNDLE = fileURLToPath(new URL('../dist/panel.mjs', import.meta.url));
const hasScript = spawnSync('script', ['--version'], {stdio: 'ignore'}).status === 0;
const sleep = (ms: number): Promise<void> => new Promise((r) => setTimeout(r, ms));
const COLS = 100;
const ROWS = 40;

test('PTY: Shift+→ and Shift+← step the card; a plain → folds', {skip: !hasScript && 'needs script (util-linux)'}, async () => {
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
  const counter = (lines: string[]): string => (lines.join('\n').match(/(\d+) of \d+ \[‹\]\[›\]/) ?? [])[1] ?? '';
  const key = async (k: string): Promise<void> => { child.stdin.write(k); await sleep(150); };
  try {
    let lines = await until((l) => counter(l) === '1');
    assert.equal(counter(lines), '1', `the card starts on move 1:\n${lines.join('\n')}`);
    await key('\x1b[1;2C');
    lines = await until((l) => counter(l) === '2');
    assert.equal(counter(lines), '2', `Shift+→ steps to move 2:\n${lines.join('\n')}`);
    await key('\x1b[1;2D');
    lines = await until((l) => counter(l) === '1');
    assert.equal(counter(lines), '1', `Shift+← steps back:\n${lines.join('\n')}`);
    assert.ok(lines.some((l) => /NEEDS YOU \(\d+\) ▸/.test(l)), `the section is folded:\n${lines.join('\n')}`);
    await key('g');
    await key('\x1b[C');
    lines = await until((l) => l.some((x) => /NEEDS YOU \(\d+\) ▾/.test(x)));
    assert.ok(lines.some((l) => /NEEDS YOU \(\d+\) ▾/.test(l)), `a plain → on the header opens the section:\n${lines.join('\n')}`);
  } finally {
    child.stdin.write('\x03');
    await sleep(100);
    child.kill();
  }
});
