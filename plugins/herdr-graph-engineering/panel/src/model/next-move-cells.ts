// The next move card as terminal cells: its height for the pane, its lines (segments with their tone and
// the intent of a click), and the hit test of a click on it. The data (the moves, their buttons) is
// model/next-move.ts. Layout B of the decision hub: 3 lines behind an accent bar, then a thin rule.
// Cell module (panel/module-kinds.txt).

import {fit} from './derive.js';
import {ageText, moreButton, type CardButton, type Move} from './next-move.js';
import type {Intent} from '../state/intent.js';
import type {ColorName} from './lines.js';
import {PR_COLOR} from './tones.js';

/** A pane this tall or taller shows the full card; from CARD_MIN_ROWS the one-line card; under it none (as the strip). */
export const CARD_FULL_ROWS = 22;
export const CARD_MIN_ROWS = 10;

export type CardTone = 'accent' | 'fg' | 'grey' | 'dim' | 'red' | 'chip';
export interface CardSeg {
  readonly text: string;
  readonly tone: CardTone;
  readonly bold?: boolean;
  /** A colour in place of the tone's (the "#943" of a PR button: its PR's state). */
  readonly color?: ColorName;
  readonly intent?: Intent;
}
export type CardLine = readonly CardSeg[];

/** The rows of the card: 0 while m hides the strip, on the standup screen or in a short pane; 1 when nothing waits or the pane is short; else 4. */
export function cardRows(state: {readonly strip: boolean; readonly screen: 'control' | 'standup'}, paneRows: number, hasMoves: boolean): number {
  if (!state.strip || state.screen !== 'control' || paneRows < CARD_MIN_ROWS) return 0;
  if (!hasMoves) return 1;
  return paneRows >= CARD_FULL_ROWS ? 4 : 1;
}

/** What the card shows: the moves, the current one and its buttons, the snapshot's now; and for the empty line the filter and the working lanes. */
export interface CardView {
  readonly moves: readonly Move[];
  readonly index: number;
  readonly buttons: readonly CardButton[];
  readonly now: string;
  readonly filter: string;
  readonly working: number;
}

const KEYLESS: readonly CardButton['act'][] = ['openHtml', 'show', 'dismiss'];

/**
 * The buttons that fit in `avail` columns, each with the text it shows: option buttons never shorten and
 * never drop; [open HTML], [show] and [x] drop first (from the right); then the PR buttons after the first
 * go into [+N more], from the right; then the others shorten to their key letter where they show one;
 * then they drop from the right.
 */
export function fitButtons(buttons: readonly CardButton[], avail: number): {readonly b: CardButton; readonly text: string}[] {
  let items = buttons.map((b) => ({b, text: b.text}));
  const len = (): number => items.reduce((n, x) => n + x.text.length, 0) + Math.max(0, items.length - 1);
  const dropLast = (ok: (b: CardButton) => boolean): boolean => {
    const i = items.findLastIndex((x) => !x.b.option && ok(x.b));
    if (i < 0) return false;
    items = items.filter((_, j) => j !== i);
    return true;
  };
  while (len() > avail && dropLast((b) => KEYLESS.includes(b.act) && b.more === undefined));
  const intoMore = (): boolean => {
    const firstPr = items.findIndex((x) => x.b.pr);
    const i = items.findLastIndex((x, j) => x.b.pr && j > firstPr);
    if (firstPr < 0 || i < 0) return false;
    const at = items.findIndex((x) => x.b.more !== undefined);
    const more = moreButton((at < 0 ? 0 : (items[at]?.b.more ?? 0)) + 1);
    items = items.filter((_, j) => j !== i);
    if (at < 0) items.splice(i, 0, {b: more, text: more.text});
    else items[at - 1] = {b: more, text: more.text};
    return true;
  };
  while (len() > avail && intoMore());
  if (len() > avail) items = items.map((x) => (x.b.short ? {...x, text: x.b.short} : x));
  while (len() > avail && dropLast(() => true));
  return items;
}

function buttonIntent(m: Move, b: CardButton): Intent {
  return {type: 'card', move: m.ref, act: b.act, ...(b.option !== undefined ? {label: b.option} : {}), ...(b.pr ? {url: b.pr.url} : {})};
}

/** The empty card: nothing waits (under a filter it names the filter). */
export function emptyText(view: Pick<CardView, 'filter' | 'working'>): string {
  if (view.filter) return `✓ nothing needs you in filter "${view.filter}"`;
  return `✓ nothing needs you · ${view.working ? `${view.working} lane${view.working === 1 ? '' : 's'} working` : 'nothing runs'}`;
}

/**
 * The card's lines at a width: `rows` 4 (the full card), 1 (the short line) or 0. The full card: NEXT, the
 * lane, the kind, the age and at the right the counter and [‹][›]; the question or reason; the buttons; a rule.
 * The short line: "▶ next:", the lane, line 2 cut, one button (never a decision, never [x]) and [›].
 */
export function cardLines(view: CardView, width: number, rows: number): readonly CardLine[] {
  if (rows <= 0) return [];
  const m = view.moves[view.index];
  if (!m) return [[{text: fit(emptyText(view), width), tone: 'grey'}]];
  const step = (delta: 1 | -1): Intent => ({type: 'card', move: m.ref, act: 'step', delta});
  const age = ageText(m.since, view.now);
  const head = `${m.name} · ${m.label}${age ? ` · ${age}` : ''}`;
  if (rows === 1) {
    const one = m.kind === 'approval' ? view.buttons.find((b) => b.act === 'answer') : view.buttons.find((b) => b.act !== 'dismiss');
    const right: CardSeg[] = [...(one ? [{text: one.text, tone: 'chip' as const, bold: true, intent: buttonIntent(m, one)}, {text: ' ', tone: 'dim' as const}] : []),
      {text: '[›]', tone: 'chip', intent: step(1)}];
    const rightLen = right.reduce((n, s) => n + s.text.length, 0);
    const lead = '▶ next: ';
    const body = fit(`${m.name} · ${m.text}`, Math.max(0, width - lead.length - rightLen - 1));
    const pad = Math.max(1, width - lead.length - body.length - rightLen);
    return [[{text: lead, tone: 'accent', bold: true}, {text: body, tone: 'fg'}, {text: ' '.repeat(pad), tone: 'dim'}, ...right]];
  }
  const counter = `${view.index + 1} of ${view.moves.length} `;
  const rightLen = counter.length + 6;
  const bar: CardSeg = {text: '▌ ', tone: 'accent'};
  const nextWord = 'NEXT  ';
  const headText = fit(head, Math.max(0, width - 2 - nextWord.length - rightLen - 1));
  const pad = Math.max(1, width - 2 - nextWord.length - headText.length - rightLen);
  const line1: CardLine = [bar, {text: nextWord, tone: 'accent', bold: true}, {text: headText, tone: 'fg', bold: true}, {text: ' '.repeat(pad), tone: 'dim'},
    {text: counter, tone: 'grey'}, {text: '[‹]', tone: 'chip', intent: step(-1)}, {text: '[›]', tone: 'chip', intent: step(1)}];
  const line2: CardLine = [bar, {text: fit(m.text, width - 2), tone: 'fg'}];
  const shown = fitButtons(view.buttons, width - 2);
  const line3: CardSeg[] = [bar];
  shown.forEach((x, i) => {
    if (i) line3.push({text: ' ', tone: 'dim'});
    const tone: CardTone = x.text === '[confirm?]' ? 'red' : 'chip';
    const intent = buttonIntent(m, x.b);
    const at = x.b.pr ? x.text.indexOf(x.b.pr.num) : -1;
    if (!x.b.pr || at < 0) { line3.push({text: x.text, tone, bold: x.b.bold, intent}); return; }
    const end = at + x.b.pr.num.length;
    line3.push({text: x.text.slice(0, at), tone, bold: x.b.bold, intent}, {text: x.b.pr.num, tone, color: PR_COLOR[x.b.pr.tone], bold: x.b.bold, intent},
      {text: x.text.slice(end), tone, bold: x.b.bold, intent});
  });
  return [line1, line2, line3, [{text: '╌'.repeat(Math.max(0, width)), tone: 'dim'}]];
}

/** The segment with an intent at line `line` of the card and column `col` (0 at the card's left edge), or null. */
export function cardTargetAt(lines: readonly CardLine[], line: number, col: number): Intent | null {
  let x = 0;
  for (const s of lines[line] ?? []) {
    if (col >= x && col < x + s.text.length) return s.intent ?? null;
    x += s.text.length;
  }
  return null;
}
