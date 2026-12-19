// One-click plan approval, bound to its question (panel UX plan, PR 5). The approval question is the
// one the orchestrator recorded with `lane.sh ask --purpose plan-approval --ref PLAN.md --option ...`:
// view.json gives it purpose, approval_ok (its node still needs a plan node), ref and options. Only
// such a question gets answer buttons, one per option of its own, each sending its own id; with no
// options it is still the approval question (banner, open actions, free text) with no answer buttons.
// The report tab's banner and the answer popup's buttons also need a listed report file whose real
// path is the question's ref (the NEEDS YOU row shows no file, so it does not). Pure: the real
// paths come in as a map (source/real-paths.ts resolves them outside the render path).

import {laneKey, shortTitle, waitsForUser} from './derive.js';
import {markedLabel, reportFiles, type Button} from './targets.js';
import type {Lane, Question} from './types.js';

export const PLAN_APPROVAL = 'plan-approval';

type Marks = ReadonlyMap<string, unknown>;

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

/** An option that needs the user's words (request changes; a waiting plan's steer and fix): it opens the answer popup. */
export function isRequestChanges(label: string): boolean {
  return ['request changes', 'steer', 'fix'].includes(label.trim().toLowerCase());
}

/** The HTML view of a plan: an HTML plan itself, else the file beside its Markdown (plan-view.sh render writes it). */
export function planHtml(ref: string): string {
  return /\.html?$/i.test(ref) ? ref : ref.replace(/\.md$/i, '') + '.html';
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
