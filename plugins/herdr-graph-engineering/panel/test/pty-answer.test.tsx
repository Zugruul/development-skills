// The answer box in a real PTY (`script`), with the byte sequences a terminal sends, also cut in two:
// keys that arrive together, Alt keys, a paste, Esc and the text it keeps, and the frames a key costs.
// Skipped where `script` is missing.
import assert from 'node:assert/strict';
import {spawn, spawnSync} from 'node:child_process';
import {existsSync, readFileSync} from 'node:fs';
import {join} from 'node:path';
import {fileURLToPath} from 'node:url';
import {test} from 'node:test';
import {Screen} from './vt.js';
import {PTY_STATE_FOLDED as PTY_STATE} from './pty-state.js';

const BUNDLE = fileURLToPath(new URL('../dist/panel.mjs', import.meta.url));
const hasScript = spawnSync('script', ['--version'], {stdio: 'ignore'}).status === 0;
const sleep = (ms: number): Promise<void> => new Promise((r) => setTimeout(r, ms));
const COLS = 100;
const ROWS = 40;

interface Panel {
  readonly send: (s: string) => void;
  readonly screen: () => string[];
  /** Waits until the box's text is `text` (its first row); fails with the screen. */
  readonly draft: (text: string, why: string) => Promise<void>;
  readonly until: (ok: (lines: string[]) => boolean, why: string) => Promise<void>;
  readonly out: () => string;
}

async function panel(name: string, run: (p: Panel) => Promise<void>): Promise<void> {
  const log = join(PTY_STATE, `${name}.log`);
  const child = spawn('script', ['-qfc', `stty cols ${COLS} rows ${ROWS}; exec env XDG_STATE_HOME=${PTY_STATE} HERDR_GRAPH_PANEL_RENDER_LOG=${log} node ${BUNDLE} --mock`, '/dev/null'], {stdio: ['pipe', 'pipe', 'ignore']});
  let out = '';
  child.stdout.setEncoding('utf8');
  child.stdout.on('data', (d: string) => { out += d; });
  const screen = (): string[] => { const s = new Screen(ROWS, COLS); s.write(out); return s.lines(); };
  const until = async (ok: (lines: string[]) => boolean, why: string): Promise<void> => {
    for (let i = 0; i < 100 && !ok(screen()); i++) await sleep(50);
    assert.ok(ok(screen()), `${why}:\n${screen().join('\n')}`);
  };
  const box = (lines: string[]): string | undefined => lines.map((l) => /│ › (.*?)\s*│/.exec(l)?.[1]).find((x) => x !== undefined);
  try {
    await until((l) => l.some((x) => x.includes('[? keys]')), 'the panel starts');
    child.stdin.write('g');
    await sleep(100);
    child.stdin.write('n'); // the next waiting item: the question of a lane
    await until((l) => l.some((x) => x.includes('[Retry')) || l.some((x) => x.includes('2 of ')), 'the question is on the card');
    child.stdin.write('a');
    await until((l) => l.some((x) => x.includes('[Enter send]')), 'the answer box opens');
    await run({send: (s) => { child.stdin.write(s); }, screen, until, out: () => out, draft: (text, why) => until((l) => box(l) === text, why)});
  } finally {
    child.stdin.write('\x03');
    await sleep(100);
    child.kill();
  }
}
const open = (l: string[]): boolean => l.some((x) => x.includes('[Enter send]'));
const opts = {skip: !hasScript && 'needs script (util-linux)'};

test('PTY answer box: a held Backspace, the arrows, words and lines edit the text', opts, async () => {
  await panel('edit', async (p) => {
    p.send('use the quick queue');
    await p.draft('use the quick queue', 'the text');
    p.send('\x7f\x7f\x7f\x7f\x7f');
    await p.draft('use the quick', 'five Backspaces in one read delete five characters');
    p.send('\x1b[1;3D');
    p.send('\x1b[1;3D');
    p.send('X');
    await p.draft('use Xthe quick', 'Alt+← jumps a word');
    p.send('\x1b[D\x1b[3~');
    await p.draft('use the quick', '← then Delete deletes the character after the cursor');
    p.send('\x15');
    await p.draft('the quick', 'Ctrl+U deletes to the start');
  });
});

test('PTY answer box: an Alt key cut in two never closes the box; Esc closes it and the text comes back', opts, async () => {
  await panel('cut', async (p) => {
    p.send('one two');
    await p.draft('one two', 'the text');
    p.send('\x1b');
    await sleep(40);
    p.send('b');
    await sleep(200);
    p.send('X');
    await p.draft('one Xtwo', 'ESC, then b: Alt+B');
    p.send('\x1b[1;');
    await sleep(40);
    p.send('3D');
    await sleep(200);
    p.send('Y');
    await p.draft('one YXtwo', 'a cut Alt+← jumps to the start of the word');
    p.send('\x1b');
    // the box's title row: a row the box covered may keep a piece of its frame until the next full draw
    await p.until((l) => !l.some((x) => x.includes('Answer checkout-retry')), 'Esc alone closes the box');
    p.send('a');
    await p.draft('one YXtwo', 'the same question opens with the text again');
  });
});

test('PTY answer box: a paste of many lines is text and is never sent', opts, async () => {
  await panel('paste', async (p) => {
    p.send('\x1b[200~first\rsecond\r\x1b[201~');
    await p.until((l) => l.some((x) => x.includes('│ › first')) && l.some((x) => x.includes('│   second')), 'both lines');
    await sleep(200);
    assert.ok(open(p.screen()), `not sent:\n${p.screen().join('\n')}`);
  });
});

test('PTY answer box: a key draws only the rows of the text, no frame of the screen behind', opts, async () => {
  await panel('rows', async (p) => {
    const log = join(PTY_STATE, 'rows.log');
    const frames = (): number => (existsSync(log) ? readFileSync(log, 'utf8').split('\n').length - 1 : 0);
    p.send('a');
    await p.draft('a', 'the first character');
    await sleep(300);
    const before = frames();
    const from = p.out().length;
    for (const ch of 'bcdefghijklmnopqrst') { p.send(ch); await sleep(20); }
    await p.draft('abcdefghijklmnopqrst', 'every key');
    await sleep(100);
    assert.equal(frames(), before, 'no Ink frame');
    const bytes = p.out().length - from;
    assert.ok(bytes < 19 * 400, `${bytes} bytes for 19 keys: one row each`);
  });
});
