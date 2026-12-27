// The AFK card as terminal cells: while AFK is on (model/afk.ts), "AFK ON" (bold, purple), then [turn off]. In
// the full next move card they are two lines of its right column, under the counter with [‹][›] and the item's
// number (cardLines draws them, view.side); with nothing waiting, two lines at the right end. A one-line card
// gets them on the same line; a pane too narrow gets them under the card, on one line, so no text is cut.
// "AFK ON · 3": 3 digest lines are for the user (Orchestrator.digest). What the user must do is a NEEDS YOU item, not one of them.
// Cell module (panel/module-kinds.txt).

import {buttonTone} from './button-state.js';
import {fitLine, type CardLine, type CardSeg} from './next-move-cells.js';
import type {ColorName} from './lines.js';
import type {Intent} from '../state/intent.js';

/** A card this wide or wider holds the AFK lines in its right column; under it, they go below. */
export const AFK_SIDE_MIN = 63;
/** The columns of the one-line form at the right end of a one-line card: " ▌ AFK ON [turn off]". */
export const AFK_INLINE_W = 20;
/** The one-line card keeps at least this many columns beside the one-line form. */
export const AFK_MIN_MAIN = 50;
export const AFK_TITLE = 'AFK ON';
/** The title with the number of digest lines that need the user; without one, the title alone. */
export const afkTitle = (digest = 0): string => (digest > 0 ? `${AFK_TITLE} · ${digest}` : AFK_TITLE);
export const AFK_BUTTON = '[turn off]';
const COLOR: ColorName = 'purple';
const INTENT: Intent = {type: 'afkOff'};

/** Where the AFK lines go: none (AFK off or no card), in the card's right column, on its one line, or under it. */
export type AfkPlace = 'none' | 'side' | 'inline' | 'below';
export interface AfkLayout {
  readonly place: AfkPlace;
  /** The rows of the next move card and the AFK lines together. */
  readonly rows: number;
  /** The columns left for the next move card. */
  readonly mainWidth: number;
}

/** AFK is on and the full card holds the AFK lines in its right column. */
export const afkInColumn = (on: boolean, width: number): boolean => on && width >= AFK_SIDE_MIN;

/**
 * The layout at `width` for a next move card of `cardRows` rows (cardRows). sideRows: its rows with
 * the AFK lines in its right column (afkSideRows); 0 in a short pane, whose card has one line.
 */
export function afkLayout(on: boolean, width: number, cardRows: number, sideRows = 0, digest = 0): AfkLayout {
  const inlineW = AFK_INLINE_W + afkTitle(digest).length - AFK_TITLE.length;
  if (!on || cardRows <= 0) return {place: 'none', rows: cardRows, mainWidth: width};
  if (sideRows && afkInColumn(on, width)) return {place: 'side', rows: sideRows, mainWidth: width};
  if (cardRows === 1 && width - inlineW >= AFK_MIN_MAIN) return {place: 'inline', rows: 1, mainWidth: width - inlineW};
  return {place: 'below', rows: cardRows + 1, mainWidth: width};
}

/**
 * The rows of a card of `cardRows` rows with the AFK lines in its right column: two with nothing waiting; else room
 * for the counter, the AFK lines and the rule, and one more when any item has a number. extra: the most rows that any
 * item needs more (sideExtraRows). Both count every item, so paging changes the height only where it does with AFK off.
 */
export const afkSideRows = (cardRows: number, items: number, anyId: boolean, extra: number): number =>
  (items === 0 ? 2 : Math.max(cardRows + extra, anyId ? 5 : 4));

const lenOf = (line: CardLine): number => line.reduce((n, s) => n + s.text.length, 0);

const bar = (): CardSeg => ({text: '▌ ', tone: 'move', color: COLOR});
const title = (digest: number): CardSeg => ({text: afkTitle(digest), tone: 'move', color: COLOR, bold: true});
const button = (off: boolean): CardSeg => ({text: AFK_BUTTON, tone: buttonTone(AFK_BUTTON, off), intent: INTENT});
const gap = (n = 1): CardSeg => ({text: ' '.repeat(n), tone: 'dim'});
const isRule = (line: CardLine | undefined): boolean => line?.length === 1 && /^╌+$/.test(line[0]?.text ?? '');

/** The AFK lines of the right column. off: [turn off] is grey, as in withAfkCard. */
export const afkSide = (off: boolean, digest = 0): readonly CardSeg[] => [title(digest), button(off)];

/**
 * The next move card's lines (drawn `layout.mainWidth` wide) with the AFK lines on the one line or under it; in the
 * right column cardLines drew them already. off: [turn off] is grey (its request runs, or it was sent and the view still says AFK is on).
 */
export function withAfkCard(lines: readonly CardLine[], layout: AfkLayout, width: number, off = false, digest = 0): readonly CardLine[] {
  switch (layout.place) {
    case 'none':
    case 'side': return lines;
    case 'inline': return [[...fitLine(lines[0] ?? [], layout.mainWidth), gap(), bar(), title(digest), gap(), button(off)]];
    case 'below': {
      const one: CardLine = [bar(), title(digest), gap(), button(off)];
      const below = fitLine(one, Math.max(width, lenOf(one)));
      return isRule(lines.at(-1)) && lines.length > 1 ? [...lines.slice(0, -1), below, lines.at(-1) as CardLine] : [...lines, below];
    }
  }
}
