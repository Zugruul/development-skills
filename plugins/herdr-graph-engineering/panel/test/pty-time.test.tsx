// Panel-ux PR 4 through a real PTY (`script`) and the VT screen (test/vt.ts): the
// overview strip is the first line at 40 columns, m hides it and gives the row to
// the list, t shows the graph tab's time view, M opens the stats popup.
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
const ROWS = 29; // 24 rows, one for the top tabs and more for the next move card

test('PTY 40 columns: the strip, m, t and M', {skip: !hasScript && 'needs script (util-linux)'}, async () => {
  const child = spawn('script', ['-qfc', `stty cols ${COLS} rows ${ROWS}; exec env XDG_STATE_HOME=${PTY_STATE} node ${BUNDLE} --mock`, '/dev/null'], {stdio: ['pipe', 'pipe', 'ignore']});
  let out = '';
  child.stdout.setEncoding('utf8');
  child.stdout.on('data', (d: string) => { out += d; });
  const screen = (): string[] => { const s = new Screen(ROWS, COLS); s.write(out); return s.lines(); };
  // the screen once `ok` holds, or after 5 s (a busy machine draws late; a fixed sleep would be flaky)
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
    let lines = await until((l) => /NEEDS YOU/.test(l[9] ?? ''));
    assert.match(lines[0] ?? '', /▌control│epics│standup/, `the top tabs are the first line:\n${lines.join('\n')}`);
    assert.match(lines[1] ?? '', /●2 .*ask \d+m/, `the strip is under them and fits:\n${lines.join('\n')}`);
    assert.match(lines[2] ?? '', /▌ NEEDS YOU/, 'the next move card under it');
    assert.match(lines[9] ?? '', /NEEDS YOU \(/, 'the list starts under the card (a Reason of 3 lines beside the id and the also: line: 3 items need you)');
    await key('m');
    lines = await until((l) => /NEEDS YOU/.test(l[1] ?? ''));
    assert.match(lines[1] ?? '', /NEEDS YOU/, `m hides the strip and the card; the list takes their rows:\n${lines.join('\n')}`);
    await key('m');
    await until((l) => /NEEDS YOU/.test(l[9] ?? ''));
    // the first lane that needs you, its detail, the time view; the question stays first, PgDn shows what is under it
    await key('n');
    await key('\r');
    await until((l) => l.some((x) => /Esc: b/.test(x)));
    await key('t');
    // the boxes and the node section follow the time view: page down until its axis shows
    for (let i = 0; i < 6 && !screen().some((x) => /span .*│ now/.test(x)); i++) await key('\x1b[6~');
    lines = await until((l) => l.some((x) => /span .*│ now/.test(x)));
    assert.ok(lines.some((l) => /span .*│ now/.test(l)), `t shows the time view:\n${lines.join('\n')}`);
    // the run bars are under the axis: ↓ one line at a time (the card's also: line leaves the body 7 lines)
    for (let i = 0; i < 6 && !screen().some((x) => /impl +█+/.test(x)); i++) await key('\x1b[B');
    lines = await until((l) => l.some((x) => /impl +█+/.test(x)));
    assert.ok(lines.some((l) => /impl +█+/.test(l)), `with a run bar:\n${lines.join('\n')}`);
    await key('M');
    lines = await until((l) => l.some((x) => /Stats/.test(x)));
    assert.ok(lines.some((l) => /Stats/.test(l)), `M opens the stats popup:\n${lines.join('\n')}`);
  } finally {
    child.stdin.write('\x03');
    await sleep(100);
    child.kill('SIGKILL');
  }
});
