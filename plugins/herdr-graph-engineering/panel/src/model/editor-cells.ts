// A text box in terminal cells (model/editor.ts has the text and the cursor): the rows of the answer
// box, wrapped and scrolled with the cursor in view, and the one line of a filter.

import {isWide} from './clean.js';
import {graphemes, type Editor} from './editor.js';

/** The answer box shows at most this many rows of its text, then it scrolls. */
export const EDITOR_MAX_ROWS = 5;

export interface EditorRow {
  readonly text: string;
  /** Where the row starts in the text. */
  readonly from: number;
}

export interface EditorView {
  /** The rows on screen. */
  readonly rows: readonly EditorRow[];
  /** The cursor, in the rows on screen and in cells. */
  readonly cursorRow: number;
  readonly cursorCol: number;
  /** Rows are hidden above, or below. */
  readonly above: boolean;
  readonly below: boolean;
}

const cells = (grapheme: string): number => (isWide(grapheme) ? 2 : /^\p{M}/u.test(grapheme) ? 0 : 1);
const widthOf = (text: string): number => graphemes(text).reduce((n, g) => n + cells(g.segment), 0);

/** Every row of a text at `width` cells: a line breaks after a space when it can; each character is in one row. */
function wrapRows(text: string, width: number): EditorRow[] {
  const rows: EditorRow[] = [];
  let from = 0;
  let used = 0;
  let breakAt = 0;
  for (const {index, segment} of graphemes(text)) {
    if (segment === '\n') {
      rows.push({text: text.slice(from, index), from});
      from = breakAt = index + 1;
      used = 0;
      continue;
    }
    const w = cells(segment);
    if (used + w > width && index > from) {
      const cut = breakAt > from ? breakAt : index;
      rows.push({text: text.slice(from, cut), from});
      from = breakAt = cut;
      used = widthOf(text.slice(from, index));
    }
    used += w;
    if (segment === ' ') breakAt = index + 1;
  }
  rows.push({text: text.slice(from), from});
  return rows;
}

/** The rows of a text box on screen: `width` cells of text (the cursor after a full row takes one more), at most `max` rows. */
export function editorRows(e: Editor, width: number, max: number): EditorView {
  const all = wrapRows(e.text, Math.max(2, width));
  const at = Math.max(0, all.findLastIndex((r) => r.from <= e.cursor));
  const top = Math.max(0, at - max + 1);
  const row = all[at] as EditorRow;
  return {rows: all.slice(top, top + max), cursorRow: at - top, cursorCol: widthOf(e.text.slice(row.from, e.cursor)), above: top > 0, below: top + max < all.length};
}

/** The place in the text of a cell of the rows on screen; past the end of a row: after its last character that stays in it. */
export function caretAtCell(v: EditorView, row: number, col: number): number {
  const r = v.rows[Math.max(0, Math.min(v.rows.length - 1, row))] as EditorRow;
  let x = 0;
  let at = r.from;
  const gs = graphemes(r.text);
  for (const g of gs) {
    if (x + cells(g.segment) > col) return at;
    x += cells(g.segment);
    at = r.from + g.index + g.segment.length;
  }
  // the end of a wrapped row is the start of the next one: stay in this row
  const next = v.rows[row + 1];
  return next && next.from === at && gs.length ? r.from + (gs.at(-1)?.index ?? 0) : at;
}

/** The columns of an answer box's text: its width less the › mark and the cell of a cursor after a full row. */
export const editorWidth = (textWidth: number): number => textWidth - 3;

/** A one-line text box with ▏ at the cursor: a text wider than `width` keeps the part that ends at the cursor. */
export function caretLine(e: Editor, width: number): string {
  let head = e.text.slice(0, e.cursor);
  if (widthOf(head) + 1 > width) {
    const gs = graphemes(head);
    while (gs.length && widthOf(gs.map((g) => g.segment).join('')) + 2 > width) gs.shift();
    head = `…${gs.map((g) => g.segment).join('')}`;
  }
  return `${head}▏${e.text.slice(e.cursor)}`;
}
