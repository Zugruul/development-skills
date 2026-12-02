// The list as flat rows, one terminal line each. Pure: the same snapshot,
// folds, filter and width give the same rows. The list view draws a window of
// them, and a mouse click maps to a row by its screen line with no layout pass.

import {chainText, fit, focusNode, laneKey, prLabel, prTone, SECTION_ORDER, SECTION_TITLE, shortTitle, splitRecent, waitsForUser, wrap, type PrTone, liveAskLine, liveAsksShown} from './derive.js';
import type {Lane, Section, ViewSnapshot} from './types.js';

/** What the [x] of a NEEDS YOU title row dismisses: an orchestrator entry, or one question of a lane. */
export type Dismiss =
  | {readonly kind: 'orch'; readonly session: string; readonly id: number}
  | {readonly kind: 'question'; readonly key: string; readonly id: number};

/** The columns the [x] takes at the right end of a title row. */
export const DISMISS_MARK = '[x]';
/** "[start]" and its space, left of the [x] of every NEEDS YOU title. */
export const START_MARK = '[start]';
const START_ROOM = START_MARK.length + 1;

export type Row =
  | {readonly kind: 'header'; readonly id: string; readonly section: Section; readonly title: string; readonly count: number}
  | {readonly kind: 'title'; readonly id: string; readonly title: string; readonly text: string; readonly dismiss: Dismiss; readonly key?: string}
  | {readonly kind: 'orch'; readonly id: string; readonly session: string; readonly text: string}
  | {readonly kind: 'prompt'; readonly id: string; readonly session: string; readonly entry: number; readonly index: number; readonly text: string}
  | {readonly kind: 'lane'; readonly id: string; readonly key: string; readonly lane: Lane; readonly folded: boolean}
  | {readonly kind: 'goal'; readonly id: string; readonly key: string; readonly text: string; readonly first: boolean}
  | {readonly kind: 'chain'; readonly id: string; readonly key: string; readonly text: string; readonly first: boolean}
  /** qid: the open question this row shows (absent for an old view.json's one question line). */
  | {readonly kind: 'question'; readonly id: string; readonly key: string; readonly text: string; readonly first: boolean; readonly qid?: number}
  | {readonly kind: 'attention'; readonly id: string; readonly key: string; readonly text: string; readonly first: boolean}
  | {readonly kind: 'pr'; readonly id: string; readonly key: string; readonly label: string; readonly tone: PrTone; readonly url: string}
  | {readonly kind: 'last'; readonly id: string; readonly key: string; readonly text: string; readonly first: boolean}
  | {readonly kind: 'more'; readonly id: string; readonly hidden: number}
  | {readonly kind: 'gap'; readonly id: string};

export interface RowOptions {
  /** Lanes whose fold differs from the default (open unfolded, closed folded), by key. */
  readonly flipped: ReadonlySet<string>;
  readonly allClosed: boolean;
  /** A case-insensitive part of the lane name, repository or branch; empty shows all. */
  readonly filter: string;
  /** Columns for the text, the indent already taken off. */
  readonly width: number;
}

const CLOSED_SHOWN = 5;
/** Joins a lane row id and a child part. A lane key holds a path, so never '/'. */
export const ID_SEP = '\u001f';
const INDENT = 4;

/** Whether a row is a place the cursor can stop on. */
export function isSelectable(r: Row): boolean {
  return r.kind === 'title' || r.kind === 'lane' || r.kind === 'pr' || r.kind === 'prompt' || r.kind === 'more' || (r.kind === 'question' && r.first);
}

/** The lane key a row belongs to, or null for headers and gaps. */
export function rowLaneKey(r: Row): string | null {
  return ('key' in r && r.key) || null;
}

function matches(l: Lane, filter: string): boolean {
  if (!filter) return true;
  const f = filter.toLowerCase();
  return [l.lane, l.repo, l.branch, l.pattern_name].some((s) => s.toLowerCase().includes(f));
}

function laneRows(l: Lane, folded: boolean, width: number, now: string): Row[] {
  const key = laneKey(l);
  const rows: Row[] = [{kind: 'lane', id: `L${key}`, key, lane: l, folded}];
  const w = Math.max(10, width - INDENT);
  // a queued lane says what it waits for, folded or not (as the bash panel)
  if (l.start) {
    const text = `queued: ${l.start.text}` + (l.start.error ? `; its start failed: ${l.start.error}` : '');
    wrap(text, w - 2).forEach((piece, i) => rows.push({kind: 'last', id: `L${key}${ID_SEP}start${i ? `:${i}` : ''}`, key, text: piece, first: i === 0}));
  }
  if (folded) return rows;
  // Every text row wraps (continuations indented 2): the list never cuts a
  // goal, chain, question, note or last line. The first piece keeps the id.
  const wrapped = <K extends 'goal' | 'chain' | 'question' | 'attention' | 'last'>(kind: K, id: string, text: string): void => {
    wrap(text, w - 2).forEach((piece, i) => rows.push({kind, id: i ? `${id}:${i}` : id, key, text: piece, first: i === 0} as Row));
  };
  if (l.goal && l.section !== 'closed') wrapped('goal', `L${key}${ID_SEP}goal`, `◎ ${l.goal.node}: ${l.goal.text}`);
  if (l.nodes.length) wrapped('chain', `L${key}${ID_SEP}chain`, chainText(l, now));
  const asked = l.section === 'needs' ? askedQuestions(l) : [];
  for (const q of asked) {
    // the title line with its [x] (the leaf prefix takes 4 columns, " [x]" 4 more), then the question below it
    const title = shortTitle(q.title, q.text);
    rows.push({kind: 'title', id: `L${key}${ID_SEP}t${q.id}`, key, title, text: fit(`? ${title}`, w - 4 - START_ROOM), dismiss: {kind: 'question', key, id: q.id}});
    const first = q.text.split('\n')[0] ?? '';
    if (first && first !== title) {
      wrap(first, w - 2).forEach((piece, i) => rows.push({kind: 'question', id: `L${key}${ID_SEP}q${q.id}${i ? `:${i}` : ''}`, key, text: piece, first: i === 0, qid: q.id}));
    }
  }
  // no recorded question waits: each live ask of an agent on its own row, else the lane's question line
  const live = liveAsksShown(l);
  if (!asked.length && live.length) live.forEach((a, i) => wrapped('question', `L${key}${ID_SEP}k${i}`, `? ${liveAskLine(a)}`));
  else if (!asked.length && l.question) wrapped('question', `L${key}${ID_SEP}q`, `? ${l.question}`);
  for (const [i, a] of l.attention.entries()) wrapped('attention', `L${key}${ID_SEP}a${i}`, a);
  const fn = focusNode(l);
  if (fn?.progress) wrapped('last', `L${key}${ID_SEP}progress`, `${fn.node}: ${fn.progress}`);
  for (const p of l.prs) {
    rows.push({kind: 'pr', id: `L${key}${ID_SEP}pr${p.number}`, key, label: prLabel(p), tone: prTone(p), url: p.url});
  }
  const last = l.recent.at(-1);
  if (last && l.section !== 'closed') {
    const {time, text} = splitRecent(last);
    wrapped('last', `L${key}${ID_SEP}last`, `last ${time}: ${text}`);
  }
  return rows;
}

/** The open questions of the user's a lane shows under NEEDS YOU, each with its text: an old view.json
 * without the text gives the lane's one question line. A question AFK decides, the close question, the
 * advice and the cleanup question wait for nobody (waitsForUser). */
function askedQuestions(l: Lane): {id: number; text: string; title?: string}[] {
  const open = l.questions.filter(waitsForUser);
  return open.flatMap((q) => {
    const text = q.text ?? (open.length === 1 ? l.question : '');
    return text ? [{id: q.id, text, ...(q.title ? {title: q.title} : {})}] : [];
  });
}

/** Every row of the list, in display order. */
export function buildRows(snap: ViewSnapshot, opt: RowOptions): Row[] {
  const rows: Row[] = [];
  const bySection = new Map<Section, Lane[]>();
  for (const l of snap.lanes) {
    if (!matches(l, opt.filter)) continue;
    const list = bySection.get(l.section) ?? [];
    list.push(l);
    bySection.set(l.section, list);
  }
  for (const section of SECTION_ORDER) {
    const lanes = bySection.get(section) ?? [];
    const needs = section === 'needs' && !opt.filter ? snap.needs : [];
    if (!lanes.length && !needs.length) continue;
    if (rows.length) rows.push({kind: 'gap', id: `gap-${section}`});
    rows.push({kind: 'header', id: `H${section}`, section, title: SECTION_TITLE[section], count: lanes.length + needs.length});
    for (const n of needs) {
      // the title line with its [x] at the right end, then what the user must do
      const title = shortTitle(n.title, n.text);
      rows.push({kind: 'title', id: `O${n.session}:${n.id}`, title, text: fit(`● ${title}`, opt.width - 4 - START_ROOM), dismiss: {kind: 'orch', session: n.session, id: n.id}});
      const detail = n.session === 'graph' ? n.text : `${n.session}: ${n.text}`;
      if (detail !== title) {
        wrap(detail, opt.width - 2).forEach((text, i) => rows.push({kind: 'orch', id: `O${n.session}:${n.id}~${i}`, session: n.session, text}));
      }
      n.prompts.forEach((p, i) => rows.push({kind: 'prompt', id: `O${n.session}:${n.id}:${i}`, session: n.session, entry: n.id, index: i, text: p}));
    }
    const sorted = section === 'closed' ? [...lanes].sort((a, b) => (b.closed ?? '').localeCompare(a.closed ?? '')) : lanes;
    const shown = section === 'closed' && !opt.allClosed ? sorted.slice(0, CLOSED_SHOWN) : sorted;
    for (const l of shown) {
      const defaultFolded = section === 'closed' || section === 'done';
      const folded = opt.flipped.has(laneKey(l)) ? !defaultFolded : defaultFolded;
      rows.push(...laneRows(l, folded, opt.width, snap.now));
    }
    if (shown.length < sorted.length) rows.push({kind: 'more', id: 'more-closed', hidden: sorted.length - shown.length});
  }
  return rows;
}
