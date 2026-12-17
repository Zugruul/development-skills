// The one editor of every text box of the panel (the answer, the filters): a text and a cursor, and
// what each key does to them. Pure. A character is a whole grapheme (an emoji, a letter with its
// accents), never one UTF-16 unit. What bytes give which operation: input/text-keys.ts. How it is
// drawn: model/editor-cells.ts.

import type {Intent} from '../state/intent.js';

export interface Editor {
  readonly text: string;
  /** Where the next character goes in: an offset in `text`, always between two graphemes. */
  readonly cursor: number;
}

export type EditOp = 'left' | 'right' | 'wordLeft' | 'wordRight' | 'home' | 'end'
  | 'backspace' | 'delete' | 'wordBackspace' | 'wordDelete' | 'killStart' | 'killEnd';

const SEGMENTS = new Intl.Segmenter(undefined, {granularity: 'grapheme'});

/** The graphemes of a text, with where each starts. */
export function graphemes(text: string): {readonly index: number; readonly segment: string}[] {
  return [...SEGMENTS.segment(text)];
}

/** The start of the grapheme before `at`. */
function before(text: string, at: number): number {
  return at <= 0 ? 0 : SEGMENTS.segment(text).containing(at - 1)?.index ?? 0;
}

/** The end of the grapheme at `at`. */
function after(text: string, at: number): number {
  const g = at >= text.length ? undefined : SEGMENTS.segment(text).containing(at);
  return g ? g.index + g.segment.length : text.length;
}

const isWord = (grapheme: string): boolean => /[\p{L}\p{N}_]/u.test(grapheme);

/** Over what is no word, then over the word: the start of the word before `at`, or the end of the next one. */
function wordFrom(text: string, at: number, back: boolean): number {
  const side = (from: number): string => (back ? text.slice(before(text, from), from) : text.slice(from, after(text, from)));
  const step = (from: number): number => (back ? before(text, from) : after(text, from));
  let i = at;
  while (side(i) && !isWord(side(i))) i = step(i);
  while (side(i) && isWord(side(i))) i = step(i);
  return i;
}

/** The text with `from`..`to` taken out, the cursor there. */
const cut = (e: Editor, from: number, to: number): Editor => ({text: e.text.slice(0, from) + e.text.slice(to), cursor: from});

/** One operation, `count` times (a held key). */
export function edit(e: Editor, op: EditOp, count = 1): Editor {
  let now = e;
  for (let i = 0; i < count; i++) now = once(now, op);
  return now;
}

function once(e: Editor, op: EditOp): Editor {
  const {text, cursor} = e;
  const lineStart = text.lastIndexOf('\n', cursor - 1) + 1;
  const nl = text.indexOf('\n', cursor);
  const lineEnd = nl < 0 ? text.length : nl;
  switch (op) {
    case 'left': return {text, cursor: before(text, cursor)};
    case 'right': return {text, cursor: after(text, cursor)};
    case 'wordLeft': return {text, cursor: wordFrom(text, cursor, true)};
    case 'wordRight': return {text, cursor: wordFrom(text, cursor, false)};
    case 'home': return {text, cursor: cursor === 0 ? 0 : lineStart};
    case 'end': return {text, cursor: lineEnd};
    case 'backspace': return cut(e, before(text, cursor), cursor);
    case 'delete': return cut(e, cursor, after(text, cursor));
    case 'wordBackspace': return cut(e, wordFrom(text, cursor, true), cursor);
    case 'wordDelete': return cut(e, cursor, wordFrom(text, cursor, false));
    case 'killStart': return cut(e, cursor === 0 ? 0 : lineStart, cursor);
    case 'killEnd': return cut(e, cursor, lineEnd);
  }
}

/** What a text box's intent does to its text; null: the intent is not for the text. */
export function applyEdit(e: Editor, intent: Intent): Editor | null {
  switch (intent.type) {
    case 'text': return insert(e, intent.text);
    case 'edit': return edit(e, intent.op, intent.count);
    case 'caret': return {text: e.text, cursor: Math.max(0, Math.min(e.text.length, intent.at))};
    default: return null;
  }
}

/** Typed or pasted text at the cursor: its lines stay, a tab is a space, other control characters go. */
export function insert(e: Editor, raw: string): Editor {
  const add = raw.replace(/\r\n?/g, '\n').replace(/\t/g, ' ').replace(/[\x00-\x09\x0b-\x1f\x7f-\x9f]/g, '');
  return {text: e.text.slice(0, e.cursor) + add + e.text.slice(e.cursor), cursor: e.cursor + add.length};
}
