// The observability tab (5) through a real PTY (`script`) and the VT screen (test/vt.ts), at 40
// columns: 5 shows the tab with its sub-tab row under the tab bar, → steps to the timeline and
// the audit, 1 goes back to the graph tab. Skipped where `script` is missing.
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
const ROWS = 31; // the card's id line takes a row: with 31 the metrics stay in view

test('PTY 40 columns: 5 shows the observability tab and its sub-tabs; → steps them', {skip: !hasScript && 'needs script (util-linux)'}, async () => {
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
  try {
    await until((l) => l.some((x) => /NEEDS YOU/.test(x)));
    await key('n');
    await key('\r');
    await until((l) => l.some((x) => /Esc: b/.test(x)));
    await key('5');
    let lines = await until((l) => l.some((x) => /metrics/.test(x) && /aud/.test(x)));
    const row = lines.findIndex((x) => /metrics/.test(x) && /aud|audit/.test(x));
    assert.ok(row > 0, `the sub-tab row:\n${lines.join('\n')}`);
    assert.match(lines[row - 1] ?? '', /obs/, `the tab bar above it shows the tab:\n${lines.join('\n')}`);
    assert.ok(lines.some((x) => /Node run times/.test(x)), `metrics first:\n${lines.join('\n')}`);
    await key('\x1b[C');
    lines = await until((l) => l.some((x) => /time view of the graph/.test(x)));
    assert.ok(lines.some((x) => /time view of the graph/.test(x)), `→: the timeline:\n${lines.join('\n')}`);
    await key('\x1b[C');
    lines = await until((l) => l.some((x) => /filter \[all/.test(x)));
    assert.ok(lines.some((x) => /filter \[all/.test(x)), `→ again: the audit with its filter chips:\n${lines.join('\n')}`);
    await key('1');
    lines = await until((l) => !l.some((x) => /filter \[all/.test(x)));
    assert.ok(!lines.some((x) => /metrics/.test(x) && /aud/.test(x)), `1: the graph tab, no sub-tab row:\n${lines.join('\n')}`);
  } finally {
    child.stdin.write('\x03');
    await sleep(100);
    child.kill('SIGKILL');
  }
});
