// The intents of one input event in a text box (input/text-keys.ts), with no wait for the rest of a code.
import {createTextKeys, type TextIntent} from '../src/input/text-keys.js';

export function typed(chunk: string): TextIntent[] {
  const out: TextIntent[] = [];
  createTextKeys((i) => out.push(i), () => () => undefined).feed(chunk);
  return out;
}
