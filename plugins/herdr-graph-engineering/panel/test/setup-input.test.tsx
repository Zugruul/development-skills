// The keyboard of the guided set-up (src/setup/input.ts): bytes in, keys and pastes out.
import assert from 'node:assert/strict';
import {test} from 'node:test';
import {InputReader, type InputEvent} from '../src/setup/input.js';

/** Reads the parts, each at its time in ms, and gives what came out (with the end of a held part). */
function read(parts: readonly (readonly [number, string])[]): string[] {
  const out: string[] = [];
  const r = new InputReader((e: InputEvent) => out.push(e.type === 'key' ? e.key : `${e.type}:${e.text}${e.type === 'paste' && e.more ? '+' : ''}`));
  for (const [at, s] of parts) r.feed(s, at);
  r.flush();
  return out;
}

test('each key', () => {
  assert.deepEqual(read([[0, '\u001b[A'], [500, '\u001b[B'], [1000, '\u001b[C'], [1500, '\u001b[D'], [2000, '\r'], [2500, '\t'], [3000, '\u001b[Z'], [3500, '\u007f'], [4000, '\u0015'], [4500, '\u0003']]),
    ['up', 'down', 'right', 'left', 'enter', 'down', 'up', 'backspace', 'empty', 'stop']);
  assert.deepEqual(read([[0, '\u001bOA'], [500, '\u001bOB'], [1000, '\n']]), ['up', 'down', 'enter']);
});
test('two arrows in one part are two keys', () => assert.deepEqual(read([[0, '\u001b[B\u001b[B']]), ['down', 'down']));
test('a letter is text, never a command', () => assert.deepEqual(read([[0, 'q'], [500, 'y']]), ['text:q', 'text:y']));
test('a marked paste is one value, also in parts and with a cut mark', () => {
  assert.deepEqual(read([[0, '\u001b[200~abc'], [400, 'def'], [900, 'ghi\u001b[20'], [905, '1~']]), ['paste:abcdefghi']);
  assert.deepEqual(read([[0, '\u001b[2'], [5, '00~abc\r\n\u001b[201~']]), ['paste:abc\r\n']);
});
test('a paste with no marks, in parts: the parts belong together', () => {
  assert.deepEqual(read([[0, 'abcdef'], [60, 'ghijkl'], [130, 'm']]), ['paste:abcdef', 'paste:ghijkl+', 'paste:m+']);
  assert.deepEqual(read([[0, 'abcdef'], [600, 'ghijkl']]), ['paste:abcdef', 'paste:ghijkl']);
});
test('a line end inside or directly after a paste confirms nothing', () => {
  assert.deepEqual(read([[0, 'abcdef\r']]), ['paste:abcdef\r']);
  assert.deepEqual(read([[0, 'abcdef'], [40, '\r']]), ['paste:abcdef', 'paste:\r+']);
  assert.deepEqual(read([[0, '\u001b[200~abc\r\u001b[201~\r']]), ['paste:abc\r']);
  assert.deepEqual(read([[0, 'abcdef'], [900, '\r']]), ['paste:abcdef', 'enter']);
});
test('an unknown sequence and a lone Escape do nothing', () => assert.deepEqual(read([[0, '\u001b[15~'], [500, '\u001b[1;5C'], [1000, '\u001b'], [1500, 'x']]), ['text:x']));
test('Ctrl+C stops also inside a paste that never ends', () => assert.deepEqual(read([[0, '\u001b[200~abc'], [500, '\u0003']]), ['stop']));
test('a fast typist: Enter close behind a typed character is an Enter', () => assert.deepEqual(read([[0, 'a'], [90, 'b'], [180, '\r']]), ['text:a', 'text:b', 'enter']));
test('a part of one character, then the rest', () => assert.deepEqual(read([[0, 'a'], [20, 'bcdef']]), ['text:a', 'paste:bcdef+']));
