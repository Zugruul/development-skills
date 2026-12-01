// The list as flat rows, one terminal line each. Pure: the same snapshot,
// folds, filter and width give the same rows. The list view draws a window of
// them, and a mouse click maps to a row by its screen line with no layout pass.

import {chainText, focusNode, laneKey, prLabel, prTone, SECTION_ORDER, SECTION_TITLE, splitRecent, wrap, type PrTone} from './derive.js';
import type {Lane, Section, ViewSnapshot} from './types.js';

export type Row =
  | {readonly kind: 'header'; readonly id: string; readonly section: Section; readonly title: string; readonly count: number}
  | {readonly kind: 'orch'; readonly id: string; readonly session: string; readonly text: string; readonly first: boolean}
  | {readonly kind: 'prompt'; readonly id: string; readonly session: string; readonly text: string}
  | {readonly kind: 'lane'; readonly id: string; readonly key: string; readonly lane: Lane; readonly folded: boolean}
  | {readonly kind: 'goal'; readonly id: string; readonly key: string; readonly text: string; readonly first: boolean}
  | {readonly kind: 'chain'; readonly id: string; readonly key: string; readonly text: string; readonly first: boolean}
  | {readonly kind: 'question'; readonly id: string; readonly key: string; readonly text: string; readonly first: boolean}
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
  return r.kind === 'lane' || r.kind === 'pr' || r.kind === 'prompt' || r.kind === 'more' || r.kind === 'question';
}

/** The lane key a row belongs to, or null for headers and gaps. */
export function rowLaneKey(r: Row): string | null {
  return 'key' in r ? r.key : null;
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
  if (l.question) wrapped('question', `L${key}${ID_SEP}q`, `? ${l.question}`);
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
      wrap(`● ${n.session}  ${n.text}`, opt.width - 2).forEach((text, i) =>
        rows.push({kind: 'orch', id: i ? `O${n.session}:${n.id}~${i}` : `O${n.session}:${n.id}`, session: n.session, text, first: i === 0}));
      n.prompts.forEach((p, i) => rows.push({kind: 'prompt', id: `O${n.session}:${n.id}:${i}`, session: n.session, text: p}));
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
