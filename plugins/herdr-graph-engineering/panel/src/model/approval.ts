// One-click plan approval, bound to its question (panel UX plan, PR 5). The approval question is the
// one the orchestrator recorded with `lane.sh ask --purpose plan-approval --ref PLAN.md --option ...`:
// view.json gives it purpose, approval_ok (its node still needs a plan node), ref and options. Only
// such a question gets answer buttons, one per option of its own, each sending its own id; with no
// options it is still the approval question (banner, open actions, free text) with no answer buttons.
// The report tab's banner and the answer popup's buttons also need a listed report file whose real
// path is the question's ref (the NEEDS YOU row shows no file, so it does not). Pure: the real
// paths come in as a map (source/real-paths.ts resolves them outside the render path).

import {fit, laneKey, shortTitle, waitsForUser} from './derive.js';
import {markedLabel, reportFiles, type Button} from './targets.js';
import type {Intent} from '../state/intent.js';
import type {Lane, Question} from './types.js';

export const PLAN_APPROVAL = 'plan-approval';

type Marks = ReadonlyMap<string, unknown>;

/** The column where a NEEDS YOU choices row's buttons start ("  │   [Approve] ..."). */
export const CHOICES_LEFT = 6;
type Outcomes = ReadonlyMap<string, {readonly ok: boolean}>;

export interface Approval {
  readonly question: Question;
  readonly options: readonly string[];
}

/**
 * The approval question `id` of the lane with its options (maybe none), or null: it must be open and
 * wait for the user (not AFK-decided) and carry purpose plan-approval with approval_ok true. Options
 * only decide the answer buttons, never whether it is the approval question.
 */
export function approvalOf(lane: Lane, id: number): Approval | null {
  const q = lane.questions.find((x) => x.id === id);
  if (!q || q.purpose !== PLAN_APPROVAL || q.approval_ok !== true || q.afk === true || !waitsForUser(q)) return null;
  return {question: q, options: q.options ?? []};
}

/** The option that asks for changes: it opens the answer popup so the user says why. */
export function isRequestChanges(label: string): boolean {
  return label.trim().toLowerCase() === 'request changes';
}

/** The HTML view beside a plan's Markdown file (plan-view.sh render writes it). */
export function planHtml(ref: string): string {
  return ref.replace(/\.md$/i, '') + '.html';
}

/** The pending/outcome key of an answer to question `id` of the lane (the sendAnswer effect's target). */
export function answerKey(lane: Lane, id: number): string {
  return `answer:${laneKey(lane)}:question:${id}`;
}

/** The answer buttons of approval question `id`: one per option, in order, each with the send's mark (none without options). */
export function optionButtons(lane: Lane, id: number, pending: Marks, outcomes: Outcomes, file?: string): Button[] {
  const a = approvalOf(lane, id);
  if (!a) return [];
  const key = answerKey(lane, id);
  return a.options.map((label) => ({
    text: markedLabel(label, [key], pending, outcomes),
    intent: {type: 'choose', key: laneKey(lane), id, label, ...(file ? {file} : {})},
  }));
}

/** An approval question shown in the report tab: its id, title, plan file and the listed file that is it. */
export interface Banner {
  readonly id: number;
  readonly title: string;
  readonly ref: string;
  readonly file: string;
}

/**
 * The approval banners of the lane's report tab: each approval question (approvalOf) whose ref and a
 * listed report file have the same real path. A path the map does not resolve shows no banner.
 */
export function approvalBanners(lane: Lane, real: ReadonlyMap<string, string>): Banner[] {
  const files = reportFiles(lane);
  const out: Banner[] = [];
  for (const q of lane.questions) {
    if (!approvalOf(lane, q.id) || !q.ref) continue;
    const want = real.get(q.ref);
    if (!want) continue;
    const file = files.find((f) => real.get(f.path) === want);
    if (file) out.push({id: q.id, title: shortTitle(q.title, q.text ?? ''), ref: q.ref, file: file.path});
  }
  return out;
}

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
 * The report tab's banner lines, above its file list: per banner the question with its id, the plan
 * file, the option buttons with [open HTML] and [open MD], and a blank line. The view draws these lines
 * and a click is tested against the same buttons (model/targets.ts).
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
