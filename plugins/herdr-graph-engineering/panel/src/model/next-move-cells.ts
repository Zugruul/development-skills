// The next move card as terminal cells: its height for the pane, its lines (segments with their tone and
// the intent of a click), and the hit test of a click on it. The data (the moves, their buttons) is
// model/next-move.ts, the words of its Reason model/reason.ts. Layout B of the decision hub: the head, the
// Reason (one line or more) and the buttons behind an accent bar, then a thin rule.
// Cell module (panel/module-kinds.txt).

import {fit, wrap, type PrTone} from './derive.js';
import {buttonOff, buttonTone, type ButtonTone} from './button-state.js';
import {ageText, CARD_CONFIRM, moreButton, moveColour, moveFiles, moveId, type CardButton, type CardColour, type Move} from './next-move.js';
import {reasonOf, type ReasonLink} from './reason.js';
import type {Intent} from '../state/intent.js';
import type {ColorName} from './lines.js';
import {CONFLICT_MARK, conflictNums, flagNumbers, withMarks} from './pr-mark.js';
import type {Screen} from './types.js';
import {PR_COLOR, SECTION_COLOR, STATUS_COLOR} from './tones.js';

/** A pane this tall or taller shows the full card; from CARD_MIN_ROWS the one-line card; under it none (as the strip). */
export const CARD_FULL_ROWS = 22;
export const CARD_MIN_ROWS = 10;

/**
 * What a segment is: move (the bar and the word: the move's colour, in `color`), text (the Reason: amber
 * for NEEDS YOU, else the plain text colour, in `color`), a button's tone (model/button-state.ts: the same on
 * every screen), fg, grey, dim. No terminal colour here: ui/NextMove.tsx maps them.
 */
export type CardTone = 'move' | 'text' | ButtonTone | 'fg' | 'grey' | 'dim';
export interface CardSeg {
  readonly text: string;
  readonly tone: CardTone;
  readonly bold?: boolean;
  /** The colour of a move or text segment, and the "#943" of a PR button (its PR's state). */
  readonly color?: ColorName;
  readonly intent?: Intent;
  /** The file URL of the Reason's link (an OSC 8 link), for a file that the terminal may open by itself. */
  readonly link?: string;
  /** The number of a pull request that conflicts, and the red * after it (model/pr-mark.ts). */
  readonly conflict?: true;
  readonly star?: true;
}
/** The *: no button, a click on it does nothing. */
const CARD_MARK: CardSeg = {text: CONFLICT_MARK, tone: 'text', color: 'red', star: true};
export type CardLine = readonly CardSeg[];

/**
 * The rows of the card: 0 while m hides the strip, on the standup screen or in a short pane; 1 when nothing
 * waits or the pane is short; else 3 and the Reason's lines (reasonRows), and one more with the also: line (two or more
 * items need you). The item's number (moveId) takes no row: it stands right of the Reason's first line.
 */
export function cardRows(state: {readonly strip: boolean; readonly screen: Screen}, paneRows: number, hasMoves: boolean, also = false, reason = 1): number {
  if (!state.strip || state.screen === 'standup' || paneRows < CARD_MIN_ROWS) return 0;
  if (!hasMoves) return 1;
  return paneRows >= CARD_FULL_ROWS ? 3 + reason + (also ? 1 : 0) : 1;
}

/** The Reason box is at least this wide beside the right column; a narrower card draws no id. */
const BODY_MIN = 12;

/**
 * The right column of a card `width` columns wide with `total` items: as wide as the widest counter and
 * [‹][›] (so paging keeps it), or the id when longer; 0 without an id and without the AFK lines (side), or when
 * the Reason box left of it (with 1 column of gap) would be narrower than BODY_MIN.
 */
export function idColumn(width: number, total: number, id: string | null, side = false): number {
  if (!id && !side) return 0;
  const col = Math.max(`${total} of ${total} `.length + 6, id?.length ?? 0);
  return width - 2 - col - 1 >= BODY_MIN ? col : 0;
}

type Links = ReadonlyMap<string, ReasonLink> | undefined;
/** The buttons the card draws (fitButtons). */
type Shown = readonly {readonly b: CardButton; readonly text: string}[];

/** A path without its last separator: "/a/b/" is "/a/b". */
const samePath = (p: string): string => (p.length > 1 ? p.replace(/[\\/]+$/, '') : p);

/**
 * The first reference of the move's reason that exists, with its link and its words; null without one, or
 * when an open button drawn under it (`shown`) opens the same file: one file is shown once, as the button.
 */
function linkOf(m: Move, links: Links, shown: Shown): {readonly path: string; readonly label: string; readonly link: ReasonLink} | null {
  const reason = reasonOf(m);
  for (const path of reason.refs) {
    const link = links?.get(path);
    if (link && shown.some((x) => x.b.act === 'files')) {
      const opened = moveFiles(m).flatMap((b) => (b.intent.type === 'openFiles' ? b.intent.paths : []));
      if (opened.some((p) => samePath(p) === samePath(path))) return null;
    }
    if (link) return {path, label: link.folder ? 'open folder' : reason.label, link};
  }
  return null;
}

const REASON = 'Reason: ';

/** The Reason wrapped to `width` in at most `max` lines: its text is cut with … first, its link (at the end) never. */
function reasonLines(m: Move, links: Links, shown: Shown, width: number, max: number, color: ColorName): CardLine[] {
  const at = linkOf(m, links, shown);
  const label = at && at.label.length <= width ? at.label : '';
  // the link is one word for wrap(): its spaces are a character no text holds (model/clean.ts)
  const word = label.replace(/ /g, '\u0001');
  const words = reasonOf(m).text.split(' ');
  const lay = (n: number): string[] => wrap(`${REASON}${words.slice(0, n).join(' ')}${n < words.length ? '…' : ''}${word ? ` ${word}` : ''}`, width);
  let n = words.length;
  // each line holds at most width characters: no need to try more words than fit
  if (lay(n).length > max) n = Math.min(n, Math.ceil((width * max) / 2));
  while (n > 0 && lay(n).length > max) n--;
  return lay(n).slice(0, max).map((line, i): CardLine => {
    const segs: CardSeg[] = [];
    let rest = line;
    if (i === 0 && rest.startsWith(REASON)) {
      segs.push({text: REASON, tone: 'grey'});
      rest = rest.slice(REASON.length);
    }
    const cut = word && at ? rest.indexOf(word) : -1;
    if (cut < 0 || !at) return [...segs, {text: rest, tone: 'text', color}];
    if (cut) segs.push({text: rest.slice(0, cut), tone: 'text', color});
    return [...segs, {text: label, tone: 'text', color: 'blue', ...(at.link.url ? {link: at.link.url} : {}), intent: {type: 'openFiles', paths: [at.path]}}];
  });
}

/** The columns of the box left of the right column (`col` wide, 0 without one), after the bar. */
const boxWidth = (width: number, col: number): number => width - 2 - (col ? col + 1 : 0);

/** The buttons in rows of at most `avail` columns: only buttons that never drop (fitButtons) take more than one row. */
function buttonLines(shown: Shown, avail: number): Shown[] {
  const out: {readonly b: CardButton; readonly text: string}[][] = [[]];
  let used = 0;
  for (const x of shown) {
    if (used && used + 1 + x.text.length > avail) { out.push([]); used = 0; }
    out.at(-1)?.push(x);
    used += (used ? 1 : 0) + x.text.length;
  }
  return out;
}

/** The line at exactly `width` columns: cut at the edge, or padded with spaces. */
export function fitLine(line: CardLine, width: number): CardLine {
  const out: CardSeg[] = [];
  let left = width;
  for (const s of line) {
    if (left <= 0) break;
    out.push(s.text.length <= left ? s : {...s, text: s.text.slice(0, left)});
    left -= Math.min(left, s.text.length);
  }
  return left > 0 ? [...out, {text: ' '.repeat(left), tone: 'dim'}] : out;
}

/**
 * The lines the Reason takes on a card `width` columns wide with `total` items, with the card's buttons (cardLines draws the same ones): what it needs, at most 2 in a pane of CARD_FULL_ROWS and one more for each 6 rows, up to 6.
 * Beside an id (idColumn) every line wraps left of the right column.
 */
export function reasonRows(m: Move, links: Links, buttons: readonly CardButton[], width: number, paneRows: number, total = 1): number {
  return plainReason(m, links, buttons, width, paneRows, total).length;
}

/** The Reason's lines on a card without the AFK lines. */
function plainReason(m: Move, links: Links, buttons: readonly CardButton[], width: number, paneRows: number, total: number): CardLine[] {
  const max = Math.max(1, Math.min(6, 2 + Math.floor((paneRows - CARD_FULL_ROWS) / 6)));
  return reasonLines(m, links, fitButtons(buttons, width - 2), boxWidth(width, idColumn(width, total, moveId(m))), max, 'fg');
}

/**
 * The rows the move's card needs more than without the AFK lines (view.side), because its text wraps left of their
 * column: the Reason shows all it shows without them, and option buttons wider than the box take more rows.
 */
export function sideExtraRows(m: Move, links: Links, buttons: readonly CardButton[], width: number, paneRows: number, total: number): number {
  const box = boxWidth(width, idColumn(width, total, moveId(m), true));
  const shown = fitButtons(buttons, box);
  const more = buttonLines(shown, box).length - 1;
  // beside a number the Reason has the same box without the AFK lines
  if (idColumn(width, total, moveId(m))) return more;
  const size = (lines: readonly CardLine[]): number => lines.flat().map((s) => s.text).join('').replace(/[\s…]/g, '').length;
  const plain = plainReason(m, links, buttons, width, paneRows, total);
  let n = plain.length;
  while (n < plain.length * 2 && size(reasonLines(m, links, shown, box, n, 'fg')) < size(plain)) n++;
  return n - plain.length + more;
}

/** The also: line's item: the NEEDS YOU item after the card's (its name, since when) and how many more come after it. */
export interface CardAlso {
  readonly move: Move;
  readonly more: number;
}

/** The also: line of the card on move `index`: the tier 1 move after it (wrapping), else the first; null with fewer than two tier 1 moves. */
export function alsoOf(ms: readonly Move[], index: number): CardAlso | null {
  const t1 = ms.filter((m) => m.tier === 1);
  if (t1.length < 2) return null;
  const at = t1.indexOf(ms[index] as Move);
  const move = (at >= 0 ? t1[(at + 1) % t1.length] : t1[0]) as Move;
  return {move, more: t1.length - (at >= 0 ? 2 : 1)};
}

/** What the card shows: the moves, the current one and its buttons, the snapshot's now; and for the empty line the filter and the working lanes. */
export interface CardView {
  readonly moves: readonly Move[];
  readonly index: number;
  readonly buttons: readonly CardButton[];
  readonly now: string;
  readonly filter: string;
  /** The lanes that go on without the user (workingLanes). */
  readonly working: readonly string[];
  /** The also: line (rows 5): the next NEEDS YOU item and how many more. */
  readonly also?: CardAlso | null;
  /** The references that exist, with their links (source/reason-links.ts). */
  readonly links?: ReadonlyMap<string, ReasonLink>;
  /** The mark of [N address all] on the also: line ("…" while it runs, ✓ or ✗ after): label in, button text out (model/targets.ts markedLabel). */
  readonly addressAll?: (label: string) => string;
  /** How many items [N address all] sends (model/address-all.ts addressCount); 0 or missing: the also: line has no button. */
  readonly addressCount?: number;
  /** The AFK lines (model/afk-card-cells.ts afkSide), one a row, right-aligned in the right column under the counter and the id. */
  readonly side?: readonly CardSeg[];
}

const KEYLESS: readonly CardButton['act'][] = ['openHtml', 'show', 'dismiss'];

/** [N address all] on the also: line, as on the NEEDS YOU header (model/rows.ts ADDRESS_ALL_MARK), and its pending key (state/update.ts effectTarget). */
export const ADDRESS_ALL_LABEL = 'N address all';
export const ADDRESS_ALL_TARGET = 'address-all';

/** The colour name of a card colour: the section colours of the list (model/tones.ts). */
export const CARD_COLOR: Readonly<Record<CardColour, ColorName>> = {
  needs: SECTION_COLOR.needs, failed: STATUS_COLOR.failed, landable: SECTION_COLOR.landable, merged: SECTION_COLOR.merged, done: SECTION_COLOR.done,
};

/** A button's tone: [start], [send], [fix], [approve merge] and [mark ready] are the filled ones. */
const toneOf = (b: CardButton): ButtonTone => buttonTone(b.text, b.off !== undefined, b.act === 'start' || b.act === 'fix' || b.act === 'approve');

/**
 * The buttons that fit in `avail` columns, each with the text it shows: option buttons never drop;
 * [open HTML], [show] and [dismiss] drop first (from the right; an armed [confirm?] stays); then the PR buttons after the first go into
 * [+N more], from the right; then whole buttons drop from the right, the bold one last. The [open] of a question's files
 * stands right after the bold button or the options (moveButtons), so it is the last one to drop before the bold one.
 * A label never shortens.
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
  while (len() > avail && dropLast((b) => KEYLESS.includes(b.act) && b.more === undefined && b.text !== CARD_CONFIRM));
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
  while (len() > avail && dropLast((b) => !b.bold && b.text !== CARD_CONFIRM));
  while (len() > avail && dropLast((b) => b.text !== CARD_CONFIRM));
  // only options and an armed [confirm?] are left and they are too wide: [confirm?] first, so the cut at the card's edge never hides it
  if (len() > avail) items = [...items.filter((x) => x.text === CARD_CONFIRM), ...items.filter((x) => x.text !== CARD_CONFIRM)];
  return items;
}

/** The number in a PR button: the colour of its merge status; one that is not known keeps the button colour. */
const prNumColor = (tone: PrTone): Partial<CardSeg> => (tone === 'unknown' ? {} : {color: PR_COLOR[tone]});

function buttonIntent(m: Move, b: CardButton): Intent {
  return {type: 'card', move: m.ref, act: b.act, ...(b.option !== undefined ? {label: b.option} : {}), ...(b.pr ? {url: b.pr.url} : {})};
}

/** The empty card: nothing waits (under a filter it names the filter). */
export function emptyText(view: Pick<CardView, 'filter' | 'working'>): string {
  if (view.filter) return `✓ nothing needs you in filter "${view.filter}"`;
  const n = view.working.length;
  return `✓ nothing needs you · ${n ? `${n} lane${n === 1 ? ' goes' : 's go'} on: ${view.working.join(', ')}` : 'nothing runs'}`;
}

/**
 * The card's lines at a width: `rows` as cardRows gives them: 4 or more (the full card), 1 (the short line) or 0. The full card: NEEDS YOU (a tier 1 move) or NEXT, the lane, the kind, the age and at the right
 * the counter and [‹][›]; the Reason, in the rows left for it, in a box left of the pager's column (idColumn), with the item's number (moveId) right of its first line, dim, its last character under the pager's;
 * the buttons; also: the next NEEDS YOU item; a rule.
 * With the AFK lines (view.side) they stand under the id in that column, and the buttons and the also: line stay left of it too;
 * the rows that are left stay empty above the rule. With nothing waiting they stand at the right end of two rows.
 * The short line: "▶ next:", the lane, the Reason cut, one button (never a decision; [dismiss] only for a panel alert, its one button) and [›].
 */
export function cardLines(view: CardView, width: number, rows: number): readonly CardLine[] {
  if (rows <= 0) return [];
  const m = view.moves[view.index];
  const side = view.side ?? [];
  if (!m && side.length) {
    const room = width - Math.max(...side.map((s) => s.text.length)) - 1;
    return side.map((s, i) => [...fitLine(i ? [] : [{text: fit(emptyText(view), room), tone: 'grey'}], width - s.text.length), s]);
  }
  if (!m) return [[{text: fit(emptyText(view), width), tone: 'grey'}]];
  const step = (delta: 1 | -1): Intent => ({type: 'card', move: m.ref, act: 'step', delta});
  const color = CARD_COLOR[moveColour(m)];
  const textColor: ColorName = m.tier === 1 ? 'amber' : 'fg';
  const mv = (text: string, extra: Partial<CardSeg> = {}): CardSeg => ({text, tone: 'move', color, ...extra});
  const btn = (b: CardButton, text: string, extra: Partial<CardSeg> = {}): CardSeg => {
    return {text, tone: toneOf(b), bold: b.bold || b.option !== undefined, intent: buttonIntent(m, b), ...extra};
  };
  // [‹][›]: grey while there is no other item
  const stepTone = buttonTone('[›]', buttonOff({act: 'step', count: view.moves.length}) !== '');
  const stepBtn = (text: string, delta: 1 | -1): CardSeg => ({text, tone: stepTone, intent: step(delta)});
  const age = ageText(m.since, view.now);
  const tail = `${m.label}${age ? ` · ${age}` : ''}`;
  if (rows === 1) {
    const one = m.ref.kind === 'request' && m.kind !== 'ui' && m.kind !== 'block' ? view.buttons.find((b) => b.act === 'answer') : m.kind === 'alert' ? view.buttons.find((b) => b.act === 'dismiss') : view.buttons.find((b) => b.act !== 'dismiss');
    const right: CardSeg[] = [...(one ? [btn(one, one.text, {bold: true}), {text: ' ', tone: 'dim' as const}] : []), stepBtn('[›]', 1)];
    const rightLen = right.reduce((n, s) => n + s.text.length, 0);
    const lead = m.tier === 1 ? '▶ needs you: ' : '▶ next: ';
    const body = fit(`${m.name} · ${reasonOf(m).text}`, Math.max(0, width - lead.length - rightLen - 1));
    const pad = Math.max(1, width - lead.length - body.length - rightLen);
    return [[mv(lead, {bold: true}), {text: body, tone: 'fg'}, {text: ' '.repeat(pad), tone: 'dim'}, ...right]];
  }
  const counter = `${view.index + 1} of ${view.moves.length} `;
  const rightLen = counter.length + 6;
  const bar = mv('▌ ');
  const nextWord = m.tier === 1 ? 'NEEDS YOU  ' : 'NEXT  ';
  const headRoom = Math.max(0, width - 2 - nextWord.length - rightLen - 1);
  // the epic after the task: cut before the kind and the age, and left out when only a few letters fit
  const epicRoom = headRoom - m.name.length - tail.length - 6;
  const epic = m.epic && epicRoom >= Math.min(6, m.epic.length) ? ` · ${fit(m.epic, epicRoom)}` : '';
  const headText = fit(`${m.name}${epic} · ${tail}`, headRoom);
  const pad = Math.max(1, width - 2 - nextWord.length - headText.length - rightLen);
  const line1: CardLine = [bar, mv(nextWord, {bold: true}), {text: headText, tone: 'fg', bold: true}, {text: ' '.repeat(pad), tone: 'dim'},
    {text: counter, tone: 'grey'}, stepBtn('[‹]', -1), stepBtn('[›]', 1)];
  const also = rows >= 5 ? view.also : null;
  // two boxes under line 1: the Reason left, the id right of its first line, in the pager's column (idColumn)
  const col = idColumn(width, view.moves.length, moveId(m), side.length > 0);
  const id = col ? moveId(m) : null;
  const box = boxWidth(width, col);
  const avail = side.length ? box : width - 2;
  const shown = fitButtons(view.buttons, avail);
  const buttonsIn = side.length ? buttonLines(shown, avail) : [shown];
  const reason = reasonLines(m, view.links, shown, box, Math.max(1, rows - (also ? 3 : 2) - buttonsIn.length), textColor).map((l, i): CardLine => {
    if (i || !id || side.length) return [bar, ...l];
    // `width` columns like line 1, so the id's last character sits under the pager's ]
    const len = l.reduce((n, s) => n + s.text.length, 0);
    return [bar, ...l, {text: ' '.repeat(Math.max(1, width - 2 - len - id.length)), tone: 'dim'}, {text: id, tone: 'dim'}];
  });
  // the kind of a lane can name a pull request: "#820 checks failing"
  const head: CardLine[] = [withMarks<CardSeg>(line1.flatMap((s, i) => (i === 2 ? flagNumbers<CardSeg>([s], conflictNums(m.lane?.prs ?? [])) : [s])), width, CARD_MARK)];
  const line3 = buttonsIn.map((row): CardLine => {
    const segs: CardSeg[] = [bar];
    row.forEach((x, i) => {
      if (i) segs.push({text: ' ', tone: 'dim'});
      const at = x.b.pr ? x.text.indexOf(x.b.pr.num) : -1;
      if (!x.b.pr || at < 0) { segs.push(btn(x.b, x.text)); return; }
      const end = at + x.b.pr.num.length;
      segs.push(btn(x.b, x.text.slice(0, at)), btn(x.b, x.b.pr.num, {...prNumColor(x.b.pr.tone), ...(x.b.pr.conflict ? {conflict: true} : {})}), btn(x.b, x.text.slice(end)));
    });
    return withMarks<CardSeg>(segs, 2 + avail, CARD_MARK);
  });
  const rule: CardLine = [{text: '╌'.repeat(Math.max(0, width)), tone: 'dim'}];
  /** The rows between line 1 and the rule; with the AFK lines, each cut or padded to the box, then its line of the right column. */
  const full = (body: readonly CardLine[]): readonly CardLine[] => {
    if (!side.length) return [...head, ...body, rule];
    const right: readonly CardSeg[] = [...(id ? [{text: id, tone: 'dim' as const}] : []), ...side];
    return [...head, ...Array.from({length: Math.max(body.length, rows - 2)}, (_, i): CardLine => {
      const s = right[i];
      const gap: CardSeg = {text: ' '.repeat(width - 2 - box - (s?.text.length ?? 0)), tone: 'dim'};
      return [...fitLine(body[i] ?? [bar], 2 + box), gap, ...(s ? [s] : [])];
    }), rule];
  };
  if (!also) return full([...reason, ...line3]);
  const alsoAge = ageText(also.move.since, view.now);
  const lead = '▌ also: ';
  const name = `${also.move.name}${alsoAge ? ` · ${alsoAge}` : ''}`;
  // [N address all (8)] at the right, where "then N more" was: with the count while the name still fits whole, else
  // without it while some of the name fits, else none (key N still works);
  // none too when no item is for an orchestrator
  const mark = view.addressAll ?? ((label: string): string => `[${label}]`);
  const count = view.addressCount ?? 0;
  const withCount = mark(`${ADDRESS_ALL_LABEL} (${count})`);
  const plain = mark(ADDRESS_ALL_LABEL);
  const alsoW = 2 + avail;
  const all = !count ? '' : lead.length + name.length + 1 + withCount.length <= alsoW ? withCount : lead.length + Math.min(name.length, 12) + 1 + plain.length <= alsoW ? plain : '';
  const what = fit(name, Math.max(0, alsoW - lead.length - all.length - (all ? 1 : 0)));
  const gap = Math.max(1, alsoW - lead.length - what.length - all.length);
  const allIntent: Intent = {type: 'addressAll'};
  const line4: CardLine = [bar, {text: 'also: ', tone: 'grey'}, {text: what, tone: 'grey'},
    ...(all ? [{text: ' '.repeat(gap), tone: 'dim' as const}, {text: all, tone: buttonTone(all), intent: allIntent}] : [])];
  return full([...reason, ...line3, line4]);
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
