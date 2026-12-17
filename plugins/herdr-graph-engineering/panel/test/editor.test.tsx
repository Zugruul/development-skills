// The one editor model of every text box (model/editor.ts), its rows in the answer box
// (model/editor-cells.ts) and the byte sequences that reach it (input/text-keys.ts): no terminal here.
import assert from 'node:assert/strict';
import {test} from 'node:test';
import {createTextKeys, PASTE_REST_MS, ESC_REST_MS, type TextIntent} from '../src/input/text-keys.js';
import {caretLine, caretAtCell, editorRows} from '../src/model/editor-cells.js';
import {edit, insert, type EditOp, type Editor} from '../src/model/editor.js';

/** "ab|cd": the text with | at the cursor. */
const ed = (s: string): Editor => ({text: s.replace('|', ''), cursor: s.indexOf('|')});
const show = (e: Editor): string => `${e.text.slice(0, e.cursor)}|${e.text.slice(e.cursor)}`;

test('editor: each operation, on plain text, words, lines and whole graphemes', () => {
  const family = '👨‍👩‍👧';
  const cases: readonly (readonly [EditOp, string, string])[] = [
    ['left', 'ab|c', 'a|bc'], ['left', '|abc', '|abc'], ['right', 'a|bc', 'ab|c'], ['right', 'abc|', 'abc|'],
    ['left', `a${family}|b`, `a|${family}b`], ['right', `a|${family}b`, `a${family}|b`],
    ['left', 'cafe\u0301|', 'caf|e\u0301'], ['backspace', 'cafe\u0301|', 'caf|'], ['delete', '|e\u0301a', '|a'],
    ['backspace', `a${family}|b`, 'a|b'], ['delete', `a|${family}b`, 'a|b'], ['backspace', '|a', '|a'], ['delete', 'a|', 'a|'], ['delete', '|', '|'],
    ['wordLeft', 'use the queue|', 'use the |queue'], ['wordLeft', 'use the |queue', 'use |the queue'], ['wordLeft', '  |a', '|  a'],
    ['wordRight', '|use the queue', 'use| the queue'], ['wordRight', 'use| the queue', 'use the| queue'], ['wordRight', 'a|  ', 'a  |'],
    ['wordLeft', 'a/b, ação|', 'a/b, |ação'], ['wordLeft', 'a/b, |ação', 'a/|b, ação'],
    ['home', 'one\ntwo|', 'one\n|two'], ['end', 'on|e\ntwo', 'one|\ntwo'],
    ['wordBackspace', 'use the queue|', 'use the |'], ['wordBackspace', 'use the |queue', 'use |queue'], ['wordDelete', 'use| the queue', 'use| queue'],
    ['killStart', 'one\ntwo| x', 'one\n| x'], ['killEnd', 'on|e\ntwo', 'on|\ntwo'],
  ];
  for (const [op, from, to] of cases) assert.equal(show(edit(ed(from), op)), to, `${op} on ${from}`);
});

test('editor: text goes in at the cursor; a pasted text keeps its lines and loses its control characters', () => {
  assert.equal(show(insert(ed('a|d'), 'bc')), 'abc|d');
  assert.equal(show(insert(ed('|'), 'one\r\ntwo\rthree\tx\x07\x1b')), 'one\ntwo\nthree x|');
  assert.equal(show(insert(ed('👨|'), '\u200d👩')), '👨\u200d👩|', 'a joined emoji in two parts is one character');
});

test('editor rows: the text wraps over up to 5 rows, then scrolls with the cursor in view', () => {
  assert.deepEqual(editorRows(ed('the quick brown fox|'), 10, 5).rows.map((r) => r.text), ['the quick ', 'brown fox']);
  const long = Array.from({length: 12}, (_, i) => `word${i}`).join(' ');
  const end = editorRows({text: long, cursor: long.length}, 10, 5);
  assert.equal(end.rows.length, 5);
  assert.equal(end.above, true);
  assert.equal(end.rows[end.cursorRow]?.text, 'word11');
  const start = editorRows({text: long, cursor: 0}, 10, 5);
  assert.deepEqual([start.cursorRow, start.cursorCol, start.above, start.below], [0, 0, false, true]);
  for (let at = 0; at <= long.length; at++) {
    const v = editorRows({text: long, cursor: at}, 10, 5);
    assert.ok(v.cursorRow >= 0 && v.cursorRow < v.rows.length && v.cursorCol <= 10, `the cursor ${at} is in view`);
  }
  assert.deepEqual(editorRows(ed('a\n\nb|'), 10, 5).rows.map((r) => r.text), ['a', '', 'b']);
  assert.deepEqual(editorRows(ed('界界界|'), 4, 5).rows.map((r) => r.text), ['界界', '界'], 'a wide character takes two cells');
});

test('editor rows: a cell gives the place in the text; the one-line box keeps the cursor in view', () => {
  const v = editorRows(ed('the quick brown fox|'), 10, 5);
  assert.equal(caretAtCell(v, 1, 2), 12);
  assert.equal(caretAtCell(v, 0, 99), 9, 'past the end of a wrapped row: its last character');
  assert.equal(caretAtCell(v, 1, 99), 19);
  assert.equal(caretLine(ed('ab|cd'), 20), 'ab▏cd');
  assert.equal(caretLine(ed(`${'x'.repeat(30)}end|`), 10), '…xxxxxend▏');
});

/** What a run of input events gives; a number waits that many ms (a fake clock). */
function keys(...events: readonly (string | number)[]): TextIntent[] {
  const out: TextIntent[] = [];
  let timer: {at: number; run: () => void} | null = null;
  let now = 0;
  const k = createTextKeys((i) => out.push(i), (run, ms) => { timer = {at: now + ms, run}; return () => { timer = null; }; });
  const pass = (ms: number): void => {
    now += ms;
    const t = timer;
    if (t && t.at <= now) { timer = null; t.run(); }
  };
  for (const e of events) if (typeof e === 'number') pass(e); else k.feed(e);
  pass(5000);
  return out;
}
const op = (o: EditOp, count = 1): TextIntent => ({type: 'edit', op: o, count});

test('text keys: the codes of xterm, Windows Terminal, kitty, rxvt and tmux-like programs', () => {
  const table: readonly (readonly [EditOp, readonly string[]])[] = [
    ['left', ['\x1b[D', '\x1bOD', '\x1b[1;1D']], ['right', ['\x1b[C', '\x1bOC']],
    ['wordLeft', ['\x1b[1;3D', '\x1b[1;5D', '\x1bb', '\x1bB', '\x1b\x1b[D', '\x1bOd', '\x1b[98;3u']],
    ['wordRight', ['\x1b[1;3C', '\x1b[1;5C', '\x1bf', '\x1bF', '\x1b\x1b[C', '\x1bOc', '\x1b[102;3u']],
    ['home', ['\x1b[H', '\x1bOH', '\x1b[1~', '\x1b[7~', '\x01', '\x1b[97;5u']], ['end', ['\x1b[F', '\x1bOF', '\x1b[4~', '\x1b[8~', '\x05', '\x1b[101;5u']],
    ['backspace', ['\x7f', '\x1b[127u']], ['delete', ['\x1b[3~', '\x04', '\x1b[100;5u']],
    ['wordBackspace', ['\x1b\x7f', '\x1b\x08', '\x17', '\x08', '\x1b[127;3u', '\x1b[127;5u', '\x1b[27;5;127~', '\x1b[119;5u']],
    ['wordDelete', ['\x1bd', '\x1b[3;5~', '\x1b[3;3~', '\x1b[3^', '\x1b[100;3u']],
    ['killStart', ['\x15', '\x1b[117;5u']], ['killEnd', ['\x0b', '\x1b[107;5u']],
  ];
  for (const [o, codes] of table) {
    for (const code of codes) {
      assert.deepEqual(keys(code), [op(o)], `${JSON.stringify(code)} is ${o}`);
      for (let i = 1; i < code.length; i++) assert.deepEqual(keys(code.slice(0, i), 30, code.slice(i)), [op(o)], `${JSON.stringify(code)} cut at ${i}`);
    }
  }
});

test('text keys: keys that arrive together in a slow moment are all read', () => {
  assert.deepEqual(keys('\x7f\x7f\x7f'), [op('backspace', 3)], 'a held Backspace');
  assert.deepEqual(keys('ab\x7fc'), [{type: 'text', text: 'ab'}, op('backspace'), {type: 'text', text: 'c'}]);
  assert.deepEqual(keys('yes\r'), [{type: 'text', text: 'yes'}, {type: 'submit'}]);
  assert.deepEqual(keys('a', '\x1b[D', '\x1b[D', 'b'), [{type: 'text', text: 'a'}, op('left'), op('left'), {type: 'text', text: 'b'}]);
});

test('text keys: Esc alone closes; an unknown Alt key, a cut code and a mouse report never do', () => {
  assert.deepEqual(keys('\x1b'), [{type: 'back'}]);
  assert.deepEqual(keys('\x1b', ESC_REST_MS + 1, 'b'), [{type: 'back'}, {type: 'text', text: 'b'}]);
  assert.deepEqual(keys('\x1b[27u'), [{type: 'back'}], 'Esc of the kitty protocol');
  for (const code of ['\x1bx', '\x1b[99~', '\x1b[1;5Z', '\x1b[1;3', '\x1b[<35;10;5M', '\x1b[I', '\x1b[100;5:3u', '\x07', '\t']) assert.deepEqual(keys(code), [], JSON.stringify(code));
  assert.deepEqual(keys('\x1b[<35;10', 5, ';5M', 'a'), [{type: 'text', text: 'a'}], 'a cut mouse report is no text');
  assert.deepEqual(keys('[a'), [{type: 'text', text: '[a'}]);
  assert.deepEqual(keys('\x1b[97u', '\x1b[65;2u'), [{type: 'text', text: 'a'}, {type: 'text', text: 'A'}]);
});

test('text keys: a paste is text and never Enter, with and without the paste marks', () => {
  assert.deepEqual(keys('\x1b[200~', 'one\rtwo\r', '\x1b[201~'), [{type: 'text', text: 'one\ntwo\n'}]);
  assert.deepEqual(keys('\x1b[200~', 'one\r', 20, 'two', '\x1b', 5, '[201~', '\r').filter((i) => i.type !== 'text'), [{type: 'submit'}], 'the Enter after it sends');
  assert.deepEqual(keys('one\rtwo\r'), [{type: 'text', text: 'one\ntwo\n'}], 'a terminal with no paste marks');
  assert.deepEqual(keys('\x1b[200~', 'x', PASTE_REST_MS + 1, '\r'), [{type: 'text', text: 'x'}, {type: 'submit'}], 'a lost end mark does not lock Enter');
  for (const code of ['\n', '\x1b\r', '\x1b[13;2u']) assert.deepEqual(keys(code), [{type: 'text', text: '\n'}], `${JSON.stringify(code)} is a new line`);
});

test('text keys: ↑ ↓ PgUp PgDn scroll the question', () => {
  assert.deepEqual(keys('\x1b[A', '\x1b[B', '\x1b[5~', '\x1b[6~'), [{type: 'move', delta: -1}, {type: 'move', delta: 1}, {type: 'page', direction: -1}, {type: 'page', direction: 1}]);
});
