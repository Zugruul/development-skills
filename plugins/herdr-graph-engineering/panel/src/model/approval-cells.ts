// One-click plan approval drawn in terminal cells: the answer buttons placed on lines of a width (the
// NEEDS YOU choices rows, the answer popup) and the report tab's banner lines. Which question is the
// approval question, its options and its banners are data: model/approval.ts.

import {fit} from './derive.js';
import type {Lane} from './types.js';
import {approvalBanners, approvalOf, optionButtons, planHtml} from './approval.js';
import type {Button} from './targets.js';
import type {Intent} from '../state/intent.js';

type Marks = ReadonlyMap<string, unknown>;
type Outcomes = ReadonlyMap<string, {readonly ok: boolean}>;

/** The column where a NEEDS YOU choices row's buttons start ("  │   [Approve] ..."). */
export const CHOICES_LEFT = 6;

/** A button placed on a line: columns from (inclusive) to (exclusive), relative to the line's start. */
export interface PlacedButton {
  readonly text: string;
  readonly from: number;
  readonly to: number;
  readonly intent: Intent;
}

/** One line of the report tab's banner: a text, or buttons (each one line, cut to the width). */
export interface BannerLine {
  readonly text: string;
  readonly tone: 'red' | 'grey';
  readonly bold?: boolean;
  readonly buttons?: readonly PlacedButton[];
}

/** A button's text cut to `room` columns, its end kept: "[Request chan…]". */
function cutButton(text: string, room: number): string {
  if (text.length <= room) return text;
  return room >= 3 && text.endsWith(']') ? `${text.slice(0, room - 2)}…]` : text.slice(0, Math.max(1, room));
}

/**
 * Buttons laid out from column `left`, one space apart, onto as many lines of `width` as they need; a
 * button wider than a line is cut to it. With `reserve`, the lines are chosen as if each button had
 * that text instead (its widest form), so a mark that comes and goes never moves a button to another
 * line; the buttons are then drawn with their own text, one space apart, from `left`.
 */
export function placeButtons(buttons: readonly Button[], width: number, left = 0, reserve?: readonly string[]): PlacedButton[][] {
  const room = Math.max(1, width - left);
  const groups: Button[][] = [];
  let group: Button[] = [];
  let x = left;
  buttons.forEach((b, i) => {
    const len = Math.min((reserve?.[i] ?? b.text).length, room);
    if (group.length && x + len > width) { groups.push(group); group = []; x = left; }
    group.push(b);
    x += len + 1;
  });
  if (group.length) groups.push(group);
  return groups.map((g) => {
    let at = left;
    return g.map((b) => {
      const text = cutButton(b.text, room);
      const placed = {text, from: at, to: at + text.length, intent: b.intent};
      at += text.length + 1;
      return placed;
    });
  });
}

/**
 * The answer buttons of approval question `id` laid out from column `left` onto as many lines of
 * `width` as they need, every option on some line. Each line holds the options it would hold in
 * their widest form ("[Approve …]"), so a send's mark never moves an option to another line.
 */
export function optionLines(lane: Lane, id: number, width: number, left: number, pending: Marks, outcomes: Outcomes, file?: string): PlacedButton[][] {
  const buttons = optionButtons(lane, id, pending, outcomes, file);
  return placeButtons(buttons, width, left, buttons.map((b) => (b.intent.type === 'choose' ? `[${b.intent.label} …]` : b.text)));
}

/**
 * The NEEDS YOU buttons of approval question `id`: [open plan] first, which opens the plan's HTML view
 * in the browser (no report file needed), then its option buttons, laid out as optionLines does. No
 * plan file or no option: no [open plan] row of its own.
 */
export function needsChoiceLines(lane: Lane, id: number, width: number, left: number, pending: Marks, outcomes: Outcomes): PlacedButton[][] {
  const options = optionButtons(lane, id, pending, outcomes);
  if (!options.length) return [];
  const ref = approvalOf(lane, id)?.question.ref;
  const open: Button[] = ref ? [{text: '[open plan]', intent: {type: 'openPlan', path: planHtml(ref), view: 'html'}}] : [];
  const buttons = [...open, ...options];
  return placeButtons(buttons, width, left, buttons.map((b) => (b.intent.type === 'choose' ? `[${b.intent.label} …]` : b.text)));
}

/**
 * The report tab's banner lines, above its file list: per banner the question with its id, the plan
 * file, the option buttons with [open HTML] and [open MD], and a blank line. The view draws these lines
 * and a click is tested against the same buttons (model/targets-cells.ts).
 */
export function bannerLines(lane: Lane, width: number, real: ReadonlyMap<string, string>, pending: Marks, outcomes: Outcomes): BannerLine[] {
  const out: BannerLine[] = [];
  for (const b of approvalBanners(lane, real)) {
    out.push({text: fit(`Question ${b.id} · ${b.title} · waits for you`, width), tone: 'red', bold: true});
    out.push({text: fit(`plan: ${b.file}`, width), tone: 'grey'});
    const buttons: Button[] = [
      ...optionButtons(lane, b.id, pending, outcomes, b.ref),
      {text: '[open HTML]', intent: {type: 'openPlan', path: planHtml(b.ref), view: 'html'}},
      {text: '[open MD]', intent: {type: 'openPlan', path: b.ref, view: 'md'}},
    ];
    for (const line of placeButtons(buttons, width)) out.push({text: '', tone: 'grey', buttons: line});
    out.push({text: '', tone: 'grey'});
  }
  return out;
}
