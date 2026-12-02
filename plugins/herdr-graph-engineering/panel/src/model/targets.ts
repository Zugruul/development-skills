// What a click hits, from the same models the views draw: the tab bar segments, the report
// tab's file lines, and (later) buttons. Pure: state and layout in, a target or null out.

import {isAbsolute, join} from 'node:path';
import {waitsForUser} from './derive.js';
import {windowFor} from './scroll.js';
import type {Lane} from './types.js';
import {detailBodyRows, type PanelLayout} from './layout.js';
import {DETAIL_TABS, type DetailTab, type Intent} from '../state/intent.js';

/** One clickable span of a pane line: columns from (inclusive) to (exclusive). */
export interface Target {
  readonly line: number;
  readonly from: number;
  readonly to: number;
  readonly intent: Intent;
}

/** One piece of the tab bar: a tab (with its number and badge), or a step arrow in a narrow detail. */
export interface TabSegment {
  readonly text: string;
  readonly tab?: DetailTab;
  readonly step?: -1 | 1;
  readonly active?: boolean;
  /** The lane asks something on this tab: a red dot. */
  readonly dot?: boolean;
}

const TAB_NAME: Readonly<Record<DetailTab, string>> = {graph: 'graph', report: 'report', activity: 'act', info: 'info'};

/** A detail narrower than this shows the short tab bar: the active tab in full, the others as 3 letters, and arrows. */
export const NARROW_TABS = 32;

/** A tab's badge: the report files, the activity lines; the graph tab shows a dot while the lane asks. */
function badge(lane: Lane | null, tab: DetailTab): string {
  if (!lane) return '';
  const n = tab === 'report' ? reportFiles(lane).length : tab === 'activity' ? lane.recent.length : 0;
  return n > 0 ? `·${n}` : '';
}

/** Whether the lane holds an open question that waits for the user (the graph tab's dot). */
export function asksUser(lane: Lane | null): boolean {
  if (!lane) return false;
  return lane.questions.some(waitsForUser) || (lane.questions.length === 0 && lane.question !== '');
}

/** The tab bar as drawn: " 1 graph● ", " 2 report·2 ", ... (each segment's text is its exact cells). */
export function tabSegments(lane: Lane | null, tab: DetailTab, width: number): TabSegment[] {
  const dot = asksUser(lane);
  const full = (t: DetailTab, i: number): TabSegment => ({
    text: ` ${i + 1} ${TAB_NAME[t]}${badge(lane, t)}${t === 'graph' && dot ? '●' : ''} `,
    tab: t, active: t === tab, dot: t === 'graph' && dot,
  });
  if (width >= NARROW_TABS) return DETAIL_TABS.map(full);
  return [
    {text: '‹', step: -1},
    ...DETAIL_TABS.map((t, i): TabSegment => (t === tab ? full(t, i) : {text: ` ${TAB_NAME[t].slice(0, 3)} `, tab: t, dot: t === 'graph' && dot})),
    {text: '›', step: 1},
  ];
}

/** A report file of a lane: a node's ref that is a file path, joined to the lane root when relative. */
export interface ReportFile {
  readonly node: string;
  readonly path: string;
}

/** Every node ref that is a file path (not a URL, not a commit or a note with spaces), in node order, once each. */
export function reportFiles(lane: Lane): ReportFile[] {
  const seen = new Set<string>();
  const out: ReportFile[] = [];
  for (const n of lane.nodes) {
    const ref = n.ref.trim();
    if (!ref || /^[a-z]+:\/\//i.test(ref) || /\s/.test(ref) || !/[/.]/.test(ref)) continue;
    const path = isAbsolute(ref) ? ref : join(lane.root, ref);
    if (seen.has(path)) continue;
    seen.add(path);
    out.push({node: n.node, path});
  }
  return out;
}

/** Lines of the report tab above its file list (the summary and a blank line). */
export const REPORT_HEAD_LINES = 2;

/** A button of the detail's action bar, with its outcome mark, and what it does. */
export interface Button {
  readonly text: string;
  readonly intent: Intent;
}

type Marks = ReadonlyMap<string, unknown>;
type Outcomes = ReadonlyMap<string, {readonly ok: boolean}>;

/** "[f focus]" with the state of its effect: "[f focus …]" while it runs, then ✓ (2 s) or ✗. */
function marked(label: string, keys: readonly string[], pending: Marks, outcomes: Outcomes): string {
  if (keys.some((k) => pending.has(k))) return `[${label} …]`;
  const o = keys.map((k) => outcomes.get(k)).find(Boolean);
  return o ? `[${label} ${o.ok ? '✓' : '✗'}]` : `[${label}]`;
}

/** The buttons that apply to the lane, and only those (a button that does not apply is not drawn). */
export function actionButtons(lane: Lane, narrow: boolean, pending: Marks, outcomes: Outcomes): Button[] {
  const key = `${lane.root}#${lane.lane}`;
  const out: Button[] = [];
  if (asksUser(lane)) {
    const answering = [...pending.keys(), ...outcomes.keys()].filter((k) => k.startsWith(`answer:${key}:`));
    out.push({text: marked('a answer', answering, pending, outcomes), intent: {type: 'answer'}});
  }
  if (focusTarget(lane)) out.push({text: marked('f focus', [`focus:${key}`], pending, outcomes), intent: {type: 'goTo'}});
  const pr = lane.prs[0];
  if (pr) out.push({text: marked('o PR', [`open:${pr.url}`], pending, outcomes), intent: {type: 'openPr'}});
  if (lane.section === 'done' || lane.section === 'closed') out.push({text: marked('x close', [`close:${key}`], pending, outcomes), intent: {type: 'close'}});
  if (narrow) out.push({text: '[z zoom]', intent: {type: 'zoom'}});
  return out;
}

/** The agent f focuses, as the bash panel picks it: the blocked one, else a running one, else any live one. */
export function focusTarget(lane: Lane): string | undefined {
  const live = lane.nodes.filter((n) => n.agent && n.live);
  return (live.find((n) => n.live === 'blocked') ?? live.find((n) => n.status === 'running') ?? live[0])?.agent;
}

/** What targetAt reads of the state. */
export interface TargetState {
  readonly mode: 'list' | 'detail';
  readonly tab: DetailTab;
  readonly detailScroll: number;
  readonly pending?: Marks;
  readonly outcomes?: Outcomes;
}

const NO_MARKS: ReadonlyMap<string, never> = new Map<string, never>();

/** The target under a pane line and column, or null: a tab, a step arrow, a report file, a button. */
export function targetAt(state: TargetState, ctx: {readonly layout: PanelLayout; readonly lane: Lane | null}, line: number, col: number): Target | null {
  const d = ctx.layout.detail;
  if (!d || line < d.top || line >= d.top + d.height || col < d.left || col >= d.left + d.width) return null;
  if (line === d.top + d.height - 1 && ctx.lane) {
    let x = d.left;
    for (const b of actionButtons(ctx.lane, d.left === 0, state.pending ?? NO_MARKS, state.outcomes ?? NO_MARKS)) {
      if (col >= x && col < x + b.text.length) return {line, from: x, to: x + b.text.length, intent: b.intent};
      x += b.text.length + 1;
    }
    return null;
  }
  if (line === d.top + 1) {
    let x = d.left;
    for (const seg of tabSegments(ctx.lane, state.tab, d.width)) {
      const to = x + seg.text.length;
      if (col >= x && col < to) {
        const intent: Intent | null = seg.tab ? {type: 'tabTo', tab: seg.tab} : seg.step ? {type: 'tab', delta: seg.step} : null;
        return intent ? {line, from: x, to, intent} : null;
      }
      x = to;
    }
    return null;
  }
  const bodyTop = d.top + 3;
  if (state.tab === 'report' && ctx.lane && line >= bodyTop) {
    const files = reportFiles(ctx.lane);
    const rows = detailBodyRows(d.height);
    const total = files.length ? REPORT_HEAD_LINES + files.length : 1;
    const win = windowFor(total, rows);
    const row = line - bodyTop;
    if (row >= win.rows) return null;
    const scroll = state.mode === 'detail' ? Math.min(state.detailScroll, win.max) : 0;
    const file = files[scroll + row - REPORT_HEAD_LINES];
    if (file && scroll + row >= REPORT_HEAD_LINES) return {line, from: d.left, to: d.left + d.width, intent: {type: 'open', url: file.path}};
  }
  return null;
}
