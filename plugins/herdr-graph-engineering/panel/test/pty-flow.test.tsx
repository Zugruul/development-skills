// Panel-ux PR 6 through a real PTY (`script`) and the VT screen (test/vt.ts): the graph tab opens
// on the lane flow map (tall at 48 columns: ▶ now and ▷ next on top, the map │ time switch), t
// shows the time view, t again the map. Skipped where `script` is missing.
import assert from 'node:assert/strict';
import {spawn, spawnSync} from 'node:child_process';
import {mkdtempSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {fileURLToPath} from 'node:url';
import {test} from 'node:test';
import {Screen} from './vt.js';

const BUNDLE = fileURLToPath(new URL('../dist/panel.mjs', import.meta.url));
const hasScript = spawnSync('script', ['--version'], {stdio: 'ignore'}).status === 0;
const sleep = (ms: number): Promise<void> => new Promise((r) => setTimeout(r, ms));
const COLS = 48;
const ROWS = 40;

test('PTY 48 columns: the map, t, the map again', {skip: !hasScript && 'needs script (util-linux)'}, async () => {
  // the remembered view goes to a scratch state folder, never the user's own
  const state = mkdtempSync(join(tmpdir(), 'pty-flow-'));
  const child = spawn('script', ['-qfc', `stty cols ${COLS} rows ${ROWS}; exec env XDG_STATE_HOME=${state} node ${BUNDLE} --mock`, '/dev/null'], {stdio: ['pipe', 'pipe', 'ignore']});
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
    // the rate-limit lane (working, its tests gate runs): its detail opens on the map
    await key('/');
    for (const ch of 'rate-limit') await key(ch);
    await key('\r');
    await key('j');
    await key('\r');
    let lines = await until((l) => l.some((x) => /▶ now/.test(x)));
    assert.ok(lines.some((l) => /map │ time/.test(l)), `the view switch:\n${lines.join('\n')}`);
    assert.ok(lines.some((l) => /▶ now/.test(l)) && lines.some((l) => /▷ next/.test(l)), `now and next:\n${lines.join('\n')}`);
    await key('t');
    lines = await until((l) => l.some((x) => /span /.test(x)));
    assert.ok(lines.some((l) => /span /.test(l)), `t shows the time view:\n${lines.join('\n')}`);
    await key('t');
    lines = await until((l) => l.some((x) => /▶ now/.test(x)));
    assert.ok(lines.some((l) => /▶ now/.test(l)), `t again shows the map:\n${lines.join('\n')}`);
  } finally {
    child.stdin.write('\x03');
    await sleep(100);
    child.kill('SIGKILL');
  }
});
