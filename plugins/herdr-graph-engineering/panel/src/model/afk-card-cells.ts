// The AFK card as terminal cells: while AFK is on (model/afk.ts), a small card at the right end of the next
// move card's rows, in the same style (an accent bar, a bold first line): "AFK ON", then [turn off]. The next
// move card is narrower by its width. A one-line card gets it on the same line; a pane too narrow for both
// gets it under the card, on one line, so no text is cut.
// Cell module (panel/module-kinds.txt).

import {buttonTone} from './button-state.js';
import type {CardLine, CardSeg} from './next-move-cells.js';
import type {ColorName} from './lines.js';
import type {Intent} from '../state/intent.js';

/** The columns of the card beside the next move card: a gap, the bar, "[turn off]". */
export const AFK_SIDE_W = 13;
/** The columns of the one-line form at the right end of a one-line card: " ▌ AFK ON [turn off]". */
export const AFK_INLINE_W = 20;
/** The next move card keeps at least this many columns beside the AFK card; under it, the card goes below. */
export const AFK_MIN_MAIN = 50;
export const AFK_TITLE = 'AFK ON';
export const AFK_BUTTON = '[turn off]';
const COLOR: ColorName = 'purple';
const INTENT: Intent = {type: 'afkOff'};

/** Where the AFK card goes: none (AFK off or no card), beside the card, on its one line, or under it. */
export type AfkPlace = 'none' | 'side' | 'inline' | 'below';
export interface AfkLayout {
  readonly place: AfkPlace;
  /** The rows of the next move card and the AFK card together. */
  readonly rows: number;
  /** The columns left for the next move card. */
  readonly mainWidth: number;
}

/**
 * The layout at `width` for a next move card of `cardRows` rows (cardRows). twoRows: the card has one line but
 * room for two (nothing waits, a tall pane): it takes a second row so the AFK card keeps its two lines.
 */
export function afkLayout(on: boolean, width: number, cardRows: number, twoRows = false): AfkLayout {
  if (!on || cardRows <= 0) return {place: 'none', rows: cardRows, mainWidth: width};
  const rows = twoRows && cardRows === 1 ? 2 : cardRows;
  if (rows >= 2 && width - AFK_SIDE_W >= AFK_MIN_MAIN) return {place: 'side', rows, mainWidth: width - AFK_SIDE_W};
  if (cardRows === 1 && width - AFK_INLINE_W >= AFK_MIN_MAIN) return {place: 'inline', rows: 1, mainWidth: width - AFK_INLINE_W};
  return {place: 'below', rows: cardRows + 1, mainWidth: width};
}

/** The width of the next move card's side of the layout for reasonRows, before its rows are known. */
export const afkSideWidth = (on: boolean, width: number): number => (on && width - AFK_SIDE_W >= AFK_MIN_MAIN ? width - AFK_SIDE_W : width);

const lenOf = (line: CardLine): number => line.reduce((n, s) => n + s.text.length, 0);

/** The line at exactly `width` columns: cut at the edge, or padded with spaces. */
function fitLine(line: CardLine, width: number): CardLine {
  const out: CardSeg[] = [];
  let left = width;
  for (const s of line) {
    if (left <= 0) break;
    out.push(s.text.length <= left ? s : {...s, text: s.text.slice(0, left)});
    left -= Math.min(left, s.text.length);
  }
  return left > 0 ? [...out, {text: ' '.repeat(left), tone: 'dim'}] : out;
}

const bar = (): CardSeg => ({text: '▌ ', tone: 'move', color: COLOR});
const title = (): CardSeg => ({text: AFK_TITLE, tone: 'move', color: COLOR, bold: true});
const button = (off: boolean): CardSeg => ({text: AFK_BUTTON, tone: buttonTone(AFK_BUTTON, off), intent: INTENT});
const gap = (n = 1): CardSeg => ({text: ' '.repeat(n), tone: 'dim'});
const isRule = (line: CardLine | undefined): boolean => line?.length === 1 && /^╌+$/.test(line[0]?.text ?? '');

/**
 * The next move card's lines (drawn `layout.mainWidth` wide) with the AFK card, every line `width` wide where the
 * AFK card stands beside it. off: [turn off] is grey (its request runs, or it was sent and the view still says AFK is on).
 */
export function withAfkCard(lines: readonly CardLine[], layout: AfkLayout, width: number, off = false): readonly CardLine[] {
  switch (layout.place) {
    case 'none': return lines;
    case 'inline': return [[...fitLine(lines[0] ?? [], layout.mainWidth), gap(), bar(), title(), gap(), button(off)]];
    case 'side': {
      const side: readonly CardLine[] = [[gap(), bar(), title(), gap(AFK_SIDE_W - 3 - AFK_TITLE.length)], [gap(), bar(), button(off)]];
      const out: CardLine[] = [];
      for (let i = 0; i < layout.rows; i++) {
        const line = lines[i] ?? [];
        // the rule under the card spans both cards
        if (i === layout.rows - 1 && i >= 2 && isRule(line)) { out.push([{text: '╌'.repeat(width), tone: 'dim'}]); continue; }
        out.push([...fitLine(line, layout.mainWidth), ...(side[i] ?? [gap(AFK_SIDE_W)])]);
      }
      return out;
    }
    case 'below': {
      const one: CardLine = [bar(), title(), gap(), button(off)];
      const below = fitLine(one, Math.max(width, lenOf(one)));
      return isRule(lines.at(-1)) && lines.length > 1 ? [...lines.slice(0, -1), below, lines.at(-1) as CardLine] : [...lines, below];
    }
  }
}
