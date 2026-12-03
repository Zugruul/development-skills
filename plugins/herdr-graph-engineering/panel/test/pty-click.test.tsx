// Fix B: a click in the wide preview, sent as a real SGR mouse report through a PTY
// (`script`), never opens the detail of a list row. Skipped where `script` is missing.
import assert from 'node:assert/strict';
import {spawn, spawnSync} from 'node:child_process';
import {fileURLToPath} from 'node:url';
import {test} from 'node:test';
import {PTY_STATE} from './pty-state.js';

const BUNDLE = fileURLToPath(new URL('../dist/panel.mjs', import.meta.url));
const hasScript = spawnSync('script', ['--version'], {stdio: 'ignore'}).status === 0;
const sleep = (ms: number): Promise<void> => new Promise((r) => setTimeout(r, ms));

test('PTY: two clicks in the preview body of a wide pane do not open a detail', {skip: !hasScript && 'needs script (util-linux)'}, async () => {
  const child = spawn('script', ['-qfc', `stty cols 130 rows 20; exec env XDG_STATE_HOME=${PTY_STATE} node ${BUNDLE} --mock`, '/dev/null'], {stdio: ['pipe', 'pipe', 'ignore']});
  let out = '';
  child.stdout.setEncoding('utf8');
  child.stdout.on('data', (d: string) => { out += d; });
  try {
    await sleep(1200);
    assert.match(out, /NEEDS YOU/, 'the panel drew its first frame');
    // the preview starts right of the list (about column 64 of 130); row 6 is a list row's line
    const click = '\x1b[<0;100;6M\x1b[<0;100;6m';
    child.stdin.write(click);
    await sleep(150);
    child.stdin.write(click);
    await sleep(400);
    assert.doesNotMatch(out, /\(Esc: back\)/, 'no detail opened');
  } finally {
    child.stdin.write('\x03');
    await sleep(100);
    child.kill('SIGKILL');
  }
});
