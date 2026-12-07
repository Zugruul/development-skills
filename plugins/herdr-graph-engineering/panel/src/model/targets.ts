// What a click hits, from the same models the views draw: the tab bar segments, the report
// tab's file line and links, and the buttons. Pure: state and layout in, a target or null out.

import {isAbsolute, join} from 'node:path';
import {wrap} from './derive.js';
import {closableMonitor} from './monitor.js';
import {closableIngest} from './ingest.js';
import {hasLiveRequest, openRequests} from './requests.js';
import {factsStatus} from './facts.js';
import {clockText} from './stats.js';
import {windowFor} from './scroll.js';
import type {Lane, ViewSnapshot} from './types.js';
import {detailBodyRows, popupTextWidth, popupWidth, type PanelLayout} from './layout.js';
import {DETAIL_TABS, type DetailTab, type Intent} from '../state/intent.js';
import type {Extent, Popup} from '../state/update.js';
import {DISMISS_MARK, SEND_MARK, START_MARK, type Row} from './rows.js';
import {detailLines, graphHead, reportView, type GraphView} from './detail-lines.js';
import type {MapLayout} from '../source/ui-state.js';
import {switchAt} from './flow.js';
import {obsSegments, observeLines, type AuditFilter, type ObsTab} from './observe.js';
import type {ReportDoc} from './report-doc.js';
import type {NodeFile} from './node-file.js';
import {approvalBanners, bannerLines, CHOICES_LEFT, optionButtons, optionLines, placeButtons, type PlacedButton} from './approval.js';

/** One clickable span of a pane line: columns from (inclusive) to (exclusive). */
export interface Target {
  /** The chip's or button's label, when it has one. */
  readonly text?: string;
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

const TAB_NAME: Readonly<Record<DetailTab, string>> = {graph: 'graph', report: 'report', activity: 'act', info: 'info', observe: 'observability'};


/** A tab's badge: the report files, the activity lines; the graph tab shows a dot while the lane asks. */
function badge(lane: Lane | null, tab: DetailTab): string {
  if (!lane) return '';
  const n = tab === 'report' ? reportFiles(lane).length : tab === 'activity' ? (lane.audit ?? lane.recent).length : 0;
  return n > 0 ? `·${n}` : '';
}

/** Whether the lane holds an open request (model/requests.ts): the graph tab's dot, the a button. */
export function asksUser(lane: Lane | null): boolean {
  if (!lane) return false;
  return openRequests(lane).length > 0;
}

const cells = (segs: readonly TabSegment[]): number => segs.reduce((n, s) => n + s.text.length, 0);

/**
 * The tab bar as drawn (each segment's text is its exact cells), the widest form that fits the
 * width, badges included, so every tab stays on screen and clickable:
 * 1. all in full: " 1 graph● ", " 2 report·2 ", " 3 act·10 ", " 4 info ", " 5 observability ";
 * 2. the active tab in full, the others as 3 letters, with ‹ › arrows to step;
 * 3. the same without the arrows;
 * 4. the active tab's name, the others by number;
 * 5. every tab by number, the active one too;
 * 6. every tab by number with one space.
 */
export function tabSegments(lane: Lane | null, tab: DetailTab, width: number): TabSegment[] {
  const dot = asksUser(lane);
  const mark = (t: DetailTab): string => (t === 'graph' && dot ? '●' : '');
  const seg = (t: DetailTab, text: string): TabSegment => ({text, tab: t, active: t === tab, dot: t === 'graph' && dot});
  const full = (t: DetailTab, i: number): TabSegment => seg(t, ` ${i + 1} ${TAB_NAME[t]}${badge(lane, t)}${mark(t)} `);
  const short = (t: DetailTab): TabSegment => seg(t, ` ${TAB_NAME[t].slice(0, 3)}${mark(t)} `);
  const num = (t: DetailTab, i: number): TabSegment => seg(t, ` ${i + 1}${mark(t)} `);
  const named = (t: DetailTab, i: number): TabSegment => seg(t, ` ${i + 1} ${TAB_NAME[t]}${mark(t)} `);
  const arrows = (segs: TabSegment[]): TabSegment[] => [{text: '‹', step: -1}, ...segs, {text: '›', step: 1}];
  const forms: TabSegment[][] = [
    DETAIL_TABS.map(full),
    arrows(DETAIL_TABS.map((t, i) => (t === tab ? full(t, i) : short(t)))),
    DETAIL_TABS.map((t, i) => (t === tab ? full(t, i) : short(t))),
    DETAIL_TABS.map((t, i) => (t === tab ? named(t, i) : num(t, i))),
    DETAIL_TABS.map(num),
    // the narrowest: each number and one space, the active one too
    DETAIL_TABS.map((t, i) => seg(t, `${i + 1}${mark(t)} `)),
  ];
  return forms.find((f) => cells(f) <= width) ?? (forms.at(-1) as TabSegment[]);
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

/** A button of the detail's action bar, with its outcome mark, and what it does. */
export interface Button {
  readonly text: string;
  readonly intent: Intent;
}

type Marks = ReadonlyMap<string, unknown>;
type Outcomes = ReadonlyMap<string, {readonly ok: boolean}>;

/** "[f focus]" with the state of its effect: "[f focus …]" while it runs, then ✓ (2 s) or ✗; short: "[f …]". */
export function markedLabel(label: string, keys: readonly string[], pending: Marks, outcomes: Outcomes): string {
  if (keys.some((k) => pending.has(k))) return `[${label} …]`;
  const o = keys.map((k) => outcomes.get(k)).find(Boolean);
  return o ? `[${label} ${o.ok ? '✓' : '✗'}]` : `[${label}]`;
}

type ActionForm = 'long' | 'short' | 'tight';

const barCells = (buttons: readonly Button[]): number => buttons.reduce((n, b) => n + b.text.length, 0) + Math.max(0, buttons.length - 1);

/**
 * The action bar as drawn on the detail's last row, from the real detail width: the buttons that
 * apply to the lane, and only those, in the widest form that fits with every mark: "[f focus …]",
 * then "[f …]", then the bare key and mark "f…". When even that does not fit, the bar scrolls: a
 * window of buttons from `offset` with a "‹" (offset - 1) and "›" (offset + 1) step at its ends, so
 * every action is reachable by click at any width.
 */
export function actionButtons(lane: Lane, narrow: boolean, pending: Marks, outcomes: Outcomes, width = Number.MAX_SAFE_INTEGER, offset = 0): Button[] {
  const forms = (['long', 'short', 'tight'] as const).map((f) => actionList(lane, narrow, pending, outcomes, f));
  const fit = forms.find((b) => barCells(b) <= width);
  if (fit) return fit;
  const all = forms[2] as Button[];
  const start = Math.max(0, Math.min(offset, all.length - 1));
  const out: Button[] = [];
  if (start > 0) out.push({text: '‹', intent: {type: 'actionStep', delta: -1}});
  const room = (n: number): number => width - barCells([...out, ...all.slice(start, start + n)]);
  let n = 0;
  // as many buttons as fit, keeping a column and its space for "›" while more follow
  while (start + n < all.length && room(n + 1) >= (start + n + 1 < all.length ? 2 : 0)) n += 1;
  if (n === 0) n = 1;
  out.push(...all.slice(start, start + n));
  if (start + n < all.length) out.push({text: '›', intent: {type: 'actionStep', delta: 1}});
  return out;
}

function actionList(lane: Lane, narrow: boolean, pending: Marks, outcomes: Outcomes, form: ActionForm): Button[] {
  const marked = (label: string, keys: readonly string[], p: Marks, o: Outcomes): string => {
    if (form === 'long') return markedLabel(label, keys, p, o);
    const k = label.split(' ')[0] ?? label;
    if (form === 'short') return markedLabel(k, keys, p, o);
    const o1 = keys.map((x) => o.get(x)).find(Boolean);
    return `${k}${keys.some((x) => p.has(x)) ? '…' : o1 ? (o1.ok ? '✓' : '✗') : ''}`;
  };
  const key = `${lane.root}#${lane.lane}`;
  const out: Button[] = [];
  if (asksUser(lane)) {
    const answering = [...pending.keys(), ...outcomes.keys()].filter((k) => k.startsWith(`answer:${key}:`));
    out.push({text: marked('a answer', answering, pending, outcomes), intent: {type: 'answer'}});
  }
  if (focusTarget(lane)) out.push({text: marked('f focus', [`focus:${key}`], pending, outcomes), intent: {type: 'goTo'}});
  const pr = lane.prs[0];
  if (pr) out.push({text: marked('o PR', [`open:${pr.url}`], pending, outcomes), intent: {type: 'openPr'}});
  // a monitor moves between MONITORING, DONE and CLOSED: S names its move; x moves it (from MONITORING,
  // DONE or NEEDS YOU) or a DONE or CLOSED lane to closed. No button reads like closing the view
  const monitor = closableMonitor(lane);
  if (monitor && lane.state === 'monitoring') out.push({text: marked('S stop → done', [`stop:${key}`], pending, outcomes), intent: {type: 'stopMonitor'}});
  const ingest = closableIngest(lane);
  if (ingest && lane.state === 'monitoring') {
    out.push({text: marked('s start next', [`start:ingest:${key}`], pending, outcomes), intent: {type: 'start'}});
    out.push({text: marked('S stop → done', [`stop:${key}`], pending, outcomes), intent: {type: 'stopMonitor'}});
  }
  if (monitor || ingest || lane.section === 'done' || lane.section === 'closed') out.push({text: marked('x move to closed', [`close:${key}`], pending, outcomes), intent: {type: 'close'}});
  if (narrow) out.push({text: form === 'long' ? '[z zoom]' : form === 'short' ? '[z]' : 'z', intent: {type: 'zoom'}});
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
  /** The first action of a scrolled action bar (actionButtons). */
  readonly actionOffset?: number;
  /** The report tab's selected file. */
  readonly fileCursor?: number;
  /** The report tab shows mermaid source, not drawings (v). */
  readonly mermaidSource?: boolean;
  /** The graph tab's view: its map │ time switch is a target. */
  readonly graphView?: GraphView;
  /** The map's layout: the map layout control under the map is a target. */
  readonly mapLayout?: MapLayout;
  /** The map's station cursor, and the node selected in the boxes (already resolved for the lane: update.ts chosenNode). */
  readonly station?: number;
  readonly boxNode?: string | null;
  /** The observability tab's sub-tab and audit filter: its sub-tab row and filter chips are targets. */
  readonly obsTab?: ObsTab;
  readonly auditFilter?: AuditFilter;
}

const NO_MARKS: ReadonlyMap<string, never> = new Map<string, never>();

/** The target under a pane line and column, or null: a tab, a step arrow, a report file, a button. */
export function targetAt(state: TargetState, ctx: {readonly layout: PanelLayout; readonly lane: Lane | null; readonly report?: ReportDoc | null; readonly real?: ReadonlyMap<string, string>; readonly now?: string; readonly peers?: readonly Lane[]; readonly events?: ReportDoc | null; readonly nodeFiles?: readonly NodeFile[]}, line: number, col: number): Target | null {
  const d = ctx.layout.detail;
  if (!d || line < d.top || line >= d.top + d.height || col < d.left || col >= d.left + d.width) return null;
  if (line === d.top + d.height - 1 && ctx.lane) {
    let x = d.left;
    for (const b of actionButtons(ctx.lane, d.left === 0, state.pending ?? NO_MARKS, state.outcomes ?? NO_MARKS, d.width, state.actionOffset ?? 0)) {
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
  // the observability tab's sub-tab row, under the tab bar
  if (line === d.top + 2 && state.tab === 'observe') {
    let x = d.left;
    for (const s of obsSegments(state.obsTab ?? 'metrics', d.width)) {
      const to = x + s.text.length;
      if (col >= x && col < to) return s.active && state.mode === 'detail' ? null : {line, from: x, to, intent: {type: 'obsTab', tab: s.obs}};
      x = to;
    }
    return null;
  }
  const bodyTop = d.top + 3;
  // the observability tab's body: an audit filter chip, a link
  if (state.tab === 'observe' && ctx.lane && line >= bodyTop && state.mode === 'detail') {
    const rows = detailBodyRows(d.height);
    if (line - bodyTop >= rows) return null;
    const lines = observeLines(ctx.lane, ctx.now ?? new Date().toISOString(), d.width, {obsTab: state.obsTab ?? 'metrics', auditFilter: state.auditFilter ?? 'all', events: ctx.events ?? null, peers: ctx.peers ?? []});
    const scroll = Math.min(state.detailScroll, windowFor(lines.length, rows).max);
    let x = d.left;
    for (const s of lines[scroll + line - bodyTop] ?? []) {
      const to = x + s.text.length;
      if (col >= x && col < to) {
        if (s.filter) return s.filter === state.auditFilter ? null : {line, from: x, to, intent: {type: 'auditFilter', filter: s.filter}};
        if (s.open) return {line, from: x, to, intent: {type: 'open', url: s.open}};
        return null;
      }
      x = to;
    }
    return null;
  }
  // the graph tab's map │ time switch: the right edge of the first line under the goal and the questions
  if (state.tab === 'graph' && ctx.lane && line >= bodyTop) {
    const head = graphHead(ctx.lane, d.width).length;
    const scroll = state.mode === 'detail' ? state.detailScroll : 0;
    const view = scroll + line - bodyTop === head ? switchAt(col - d.left, d.width) : null;
    if (view) return {line, from: d.left + (view === 'map' ? d.width - 10 : d.width - 4), to: d.left + (view === 'map' ? d.width - 7 : d.width), intent: {type: 'graphView', view}};
    // under the map: a box of the lane graph selects its node; a link of the node's details opens
    const rows = detailBodyRows(d.height);
    if (line - bodyTop >= rows) return null;
    const lines = detailLines(ctx.lane, 'graph', ctx.now ?? new Date().toISOString(), d.width, 0, {graphView: state.graphView ?? 'map', mapLayout: state.mapLayout ?? 'auto', peers: ctx.peers ?? [],
      height: rows, station: state.mode === 'detail' ? state.station ?? -1 : -1, graphNode: state.boxNode ?? null, files: ctx.nodeFiles ?? []});
    let x = d.left;
    for (const s of lines[scroll + line - bodyTop] ?? []) {
      const to = x + s.text.length;
      if (col >= x && col < to) {
        if (s.node) return {line, from: x, to, intent: {type: 'nodeSelect', node: s.node}};
        if (s.layout) return s.layout === state.mapLayout ? null : {line, from: x, to, intent: {type: 'mapLayout', layout: s.layout}};
        if (s.open) return {line, from: x, to, intent: {type: 'open', url: s.open}};
        return null;
      }
      x = to;
    }
    return null;
  }
  if (state.tab === 'report' && ctx.lane && line >= bodyTop) {
    // the approval banners (model/approval.ts) sit above the file line; the report view draws the same lines
    const marks = {real: ctx.real ?? NO_REAL, pending: state.pending ?? NO_MARKS, outcomes: state.outcomes ?? NO_MARKS, mermaidSource: state.mermaidSource ?? false};
    const banner = bannerLines(ctx.lane, d.width, marks.real, marks.pending, marks.outcomes);
    const lines = reportView(ctx.lane, d.width, state.fileCursor ?? 0, ctx.report ?? null, marks).lines;
    const win = windowFor(lines.length, detailBodyRows(d.height));
    const row = line - bodyTop;
    if (row >= win.rows) return null;
    const scroll = state.mode === 'detail' ? Math.min(state.detailScroll, win.max) : 0;
    const at = scroll + row;
    if (at < banner.length) {
      const b = (banner[at]?.buttons ?? []).find((x) => col >= d.left + x.from && col < d.left + x.to);
      return b ? {text: b.text, line, from: d.left + b.from, to: d.left + b.to, intent: b.intent} : null;
    }
    // below them, the segment under the click: the file line's ‹ › and path, a link or a path in the text
    let x = d.left;
    for (const s of lines[at] ?? []) {
      const to = x + s.text.length;
      if (col >= x && col < to) {
        if (s.open) return {line, from: x, to, intent: {type: 'open', url: s.open}};
        if (s.step) return {line, from: x, to, intent: {type: 'reportFile', delta: s.step}};
        return null;
      }
      x = to;
    }
  }
  return null;
}

const NO_REAL: ReadonlyMap<string, string> = new Map<string, string>();

export {CHOICES_LEFT};

/** The answer buttons of a plan approval question (model/approval.ts optionButtons). */
export function choiceButtons(lane: Lane, id: number, pending: Marks, outcomes: Outcomes): Button[] {
  return optionButtons(lane, id, pending, outcomes);
}

/** The buttons of a NEEDS YOU choices row as drawn, with their columns: those of its line of the options. */
export function choiceRowButtons(lane: Lane | undefined, row: Extract<Row, {kind: 'choices'}>, width: number, pending: Marks, outcomes: Outcomes): PlacedButton[] {
  if (!lane) return [];
  return optionLines(lane, row.qid, width, CHOICES_LEFT, pending, outcomes)[row.line] ?? [];
}

// ---- popups: one box model for the view and the click ----

/** Where a popup is drawn (pane lines and columns), its buttons on its last text line and any option lines. */
export interface PopupBox {
  readonly top: number;
  readonly left: number;
  readonly width: number;
  readonly height: number;
  /** The first column of text inside the border and padding. */
  readonly textLeft: number;
  readonly buttonLine: number;
  readonly buttons: readonly Button[];
  /** The answer popup of a plan approval question: its option buttons on the lines right above the
   * draft, the first at choiceLine, laid out in choiceRows (columns from textLeft); none (and
   * choiceLine -1) for any other popup or question. */
  readonly choiceLine: number;
  readonly choices: readonly Button[];
  readonly choiceRows: readonly (readonly PlacedButton[])[];
}

/** Rows a LinesView takes for `total` lines in `rows` rows (model/scroll.ts): the shown lines, and the indicator. */
function linesRows(total: number, rows: number): number {
  if (total <= 0) return 0;
  const win = windowFor(total, rows);
  return win.scrollable ? win.rows + 1 : total;
}

/** The confirm popup's explanation, as lines of the popup's text width. */
export function confirmLines(verb: 'close' | 'clear' | 'close-monitor' | 'close-ingest', width: number, questions = 0): string[] {
  if (verb === 'close-ingest') {
    return wrap(`Stops the ingest lane and closes it: ${questions} open question${questions === 1 ? ' is' : 's are'} withdrawn; its buffer and archive files stay.`, width);
  }
  if (verb === 'close-monitor') {
    return wrap(`Stops the monitor and closes the lane: ${questions} open question${questions === 1 ? ' is' : 's are'} withdrawn; the findings file stays.`, width);
  }
  return wrap(verb === 'clear' ? 'Moves the lane file to closed/cleared/.' : 'Asks its orchestrator to clean it up; it confirms with you first.', width);
}

/** The buttons of a popup's last line. */
export function popupButtons(popup: Popup): Button[] {
  switch (popup.kind) {
    case 'confirm': return [{text: '[Enter yes]', intent: {type: 'submit'}}, {text: '[Esc no]', intent: {type: 'back'}}];
    case 'answer': return popup.sending ? [{text: '[Esc hide]', intent: {type: 'back'}}] : [{text: '[Enter send]', intent: {type: 'submit'}}, {text: '[Esc cancel]', intent: {type: 'back'}}];
    case 'pick': return [{text: '[Enter answer]', intent: {type: 'submit'}}, {text: '[Esc cancel]', intent: {type: 'back'}}];
    case 'outline': return [{text: '[Enter jump]', intent: {type: 'submit'}}, {text: '[Esc cancel]', intent: {type: 'back'}}];
    case 'rounds': return [{text: '[Enter open lane history]', intent: {type: 'submit'}}, {text: '[Esc back]', intent: {type: 'back'}}];
    default: return [];
  }
}

/**
 * The option buttons of an answer popup: only for a plan approval question that passes the whole check,
 * a listed report file whose real path is its ref included (model/approval.ts approvalBanners). Each
 * carries that ref, so the click checks the file again (state/update.ts choose).
 */
export function popupChoices(popup: Popup, lanes: ReadonlyMap<string, Lane> | undefined, real: ReadonlyMap<string, string> | undefined): Button[] {
  if (popup.kind !== 'answer' || popup.ref.kind !== 'question') return [];
  const lane = lanes?.get(popup.key);
  const id = popup.ref.id;
  const banner = lane ? approvalBanners(lane, real ?? NO_REAL).find((b) => b.id === id) : undefined;
  return lane && banner ? optionButtons(lane, id, NO_MARKS, NO_MARKS, banner.ref) : [];
}

/** The answer popup's option buttons laid out on as many lines of the popup's text width as they need. */
export function popupChoiceRows(popup: Popup, lanes: ReadonlyMap<string, Lane> | undefined, real: ReadonlyMap<string, string> | undefined, columns: number): PlacedButton[][] {
  return placeButtons(popupChoices(popup, lanes, real), popupTextWidth(columns));
}

/** The popup's box: 2 lines down, 2 columns in (ui/Popup.tsx draws it there), a border, one column of padding. */
export function popupBox(state: {readonly popup: Popup | null}, ctx: {readonly popup: Extent; readonly lanes?: ReadonlyMap<string, Lane>; readonly real?: ReadonlyMap<string, string>}, columns: number): PopupBox | null {
  const p = state.popup;
  if (!p) return null;
  const top = 2;
  const left = 2;
  const tw = popupTextWidth(columns);
  const choices = popupChoices(p, ctx.lanes, ctx.real);
  const choiceRows = placeButtons(choices, tw);
  let content: number;
  switch (p.kind) {
    case 'help': case 'alerts': case 'stats': case 'why': case 'rounds': content = 1 + linesRows(ctx.popup.total, ctx.popup.rows) + 1; break;
    case 'confirm': content = 1 + confirmLines(p.verb, tw, p.questions ?? 0).length + 1; break;
    case 'answer': content = 1 + linesRows(ctx.popup.total, ctx.popup.rows) + 3 + choiceRows.length; break;
    case 'pick': content = 1 + p.refs.length + 1; break;
    case 'outline': content = 1 + linesRows(ctx.popup.total, ctx.popup.rows) + 1; break;
  }
  const buttonLine = top + content;
  return {top, left, width: popupWidth(columns), height: content + 2, textLeft: left + 2, buttonLine, buttons: popupButtons(p),
    choiceLine: choiceRows.length ? buttonLine - 1 - choiceRows.length : -1, choices, choiceRows};
}

/**
 * The target of a link (a segment with `open`) in a popup's scrollable lines at a pane line and
 * column, or null. The lines start under the border and the title (ui/Popup.tsx), scrolled as
 * LinesView scrolls them.
 */
export function popupLinkAt(state: {readonly popup: Popup | null}, ctx: {readonly popup: Extent; readonly lanes?: ReadonlyMap<string, Lane>; readonly real?: ReadonlyMap<string, string>}, columns: number, line: number, col: number): string | null {
  const p = state.popup;
  const lines = ctx.popup.lines;
  const box = popupBox(state, ctx, columns);
  if (!p || !lines?.length || !box || !('scroll' in p)) return null;
  const win = windowFor(lines.length, ctx.popup.rows);
  const first = Math.max(0, Math.min(p.scroll, win.max));
  const at = line - (box.top + 2);
  if (at < 0 || at >= Math.min(win.rows, lines.length - first)) return null;
  let x = box.textLeft;
  for (const s of lines[first + at] ?? []) {
    if (col >= x && col < x + s.text.length) return s.open ?? null;
    x += s.text.length;
  }
  return null;
}

/** A click while a popup is open: a button or a link acts; outside, help and alerts close; anything else does nothing. */
export function popupClick(state: {readonly popup: Popup | null}, ctx: {readonly popup: Extent; readonly lanes?: ReadonlyMap<string, Lane>; readonly real?: ReadonlyMap<string, string>}, columns: number, line: number, col: number): Intent | 'close' | null {
  const box = popupBox(state, ctx, columns);
  if (!box) return null;
  const inside = line >= box.top && line < box.top + box.height && col >= box.left && col < box.left + box.width;
  if (!inside) return state.popup?.kind === 'help' || state.popup?.kind === 'alerts' || state.popup?.kind === 'stats' || state.popup?.kind === 'why' || state.popup?.kind === 'rounds' ? 'close' : null;
  const choiceRow = box.choiceLine >= 0 ? box.choiceRows[line - box.choiceLine] : undefined;
  if (choiceRow) {
    const b = choiceRow.find((x) => col >= box.textLeft + x.from && col < box.textLeft + x.to);
    return b ? b.intent : null;
  }
  const link = popupLinkAt(state, ctx, columns, line, col);
  if (link) return {type: 'open', url: link};
  if (line !== box.buttonLine) return null;
  let x = box.textLeft;
  for (const b of box.buttons) {
    if (col >= x && col < x + b.text.length) return b.intent;
    x += b.text.length + 1;
  }
  return null;
}

// ---- footer: the status line's parts and its chips ----

/** One part of the status line; a chip carries the intent of its click. */
export interface StatusPart {
  readonly text: string;
  readonly tone: 'red' | 'amber' | 'grey' | 'dim' | 'chip';
  readonly bold?: boolean;
  readonly intent?: Intent;
}

/** What the status line shows besides its chips. */
export interface StatusFacts {
  readonly needs: number;
  readonly alertsOrMore: boolean;
  readonly filter: string;
  readonly filterEditing: boolean;
  readonly writtenAt: string;
  readonly facts: string;
}

const CHIPS: readonly {readonly text: string; readonly intent: Intent}[] = [
  {text: '[? keys]', intent: {type: 'help'}},
  {text: '[/ filter]', intent: {type: 'filterStart'}},
  {text: '[n next]', intent: {type: 'nextNeeds'}},
];

/** The status line, left to right: needs, alerts, filter, the view stamp (local time, as every time the panel draws: clockText) and facts age, then the chips. */
export function statusParts(f: StatusFacts): StatusPart[] {
  const parts: StatusPart[] = [];
  if (f.needs > 0) parts.push({text: `${f.needs} need you  `, tone: 'red', bold: true});
  if (f.alertsOrMore) parts.push({text: '! all  ', tone: 'red', bold: true});
  if (f.filter && !f.filterEditing) parts.push({text: `filter: ${f.filter}  `, tone: 'amber'});
  parts.push({text: `view ${clockText(f.writtenAt, false, true)}`, tone: 'grey'}, {text: ` · ${f.facts}`, tone: 'grey'}, {text: '  ', tone: 'dim'});
  CHIPS.forEach((c, i) => parts.push({text: i ? ` ${c.text}` : c.text, tone: 'chip', intent: c.intent}));
  return parts;
}

/** The NEEDS YOU count of the header and footer: lanes in NEEDS YOU and orchestrator needs. */
export function needCount(snap: ViewSnapshot): number {
  return snap.lanes.filter((l) => l.section === 'needs').length + snap.needs.length;
}

/** The chips of the status line (the pane's last line) with their columns, cut at the width as the view cuts them. */
export function footerChips(state: {readonly message: string; readonly filter: string; readonly filterEditing: boolean},
  ctx: {readonly alerts: readonly string[]; readonly alertsAll: readonly string[]; readonly statusLine?: number},
  snap: ViewSnapshot, width: number): Target[] {
  const parts = statusParts({
    needs: needCount(snap), alertsOrMore: ctx.alertsAll.length > ctx.alerts.length || ctx.alerts.length > 0 || state.message.length > width - 2,
    filter: state.filter, filterEditing: state.filterEditing, writtenAt: snap.writtenAt, facts: factsStatus(snap.lanes, snap.now),
  });
  const line = ctx.statusLine ?? -1;
  const out: Target[] = [];
  let x = 0;
  for (const p of parts) {
    const lead = p.text.length - p.text.trimStart().length;
    if (p.intent && x + p.text.length <= width) out.push({text: p.text.trim(), line, from: x + lead, to: x + p.text.length, intent: p.intent});
    x += p.text.length;
  }
  return out;
}

// ---- [start] on NEEDS YOU items ----

/** The pending/outcome key of a title row's [start] (the same key as its startItem effect). */
export function startTarget(row: Extract<Row, {kind: 'title'}>): string {
  const d = row.dismiss;
  if (d.kind === 'orch') return `start:session-need:${d.session}:${d.id}`;
  const r = row.ref;
  if (r?.kind === 'live') return `start:live-ask:${d.key}:${r.node}:${r.agent}:${r.gen}`;
  if (d.kind === 'question') return `start:lane-question:${d.key}:${d.id}`;
  return `start:lane-needs:${d.key}`;
}

/** The key of a lane head's [start] (a lane in NEEDS YOU with no recorded question). */
export function laneStartTarget(lane: Lane): string {
  return `start:lane-needs:${lane.root}#${lane.lane}`;
}

/** The pending/outcome key of a title row's [send] (the same key as its typePrompt effect), or null when it has none. */
export function sendTarget(row: Extract<Row, {kind: 'title'}>): string | null {
  return row.prompt !== undefined && row.dismiss.kind === 'orch' ? `prompt:${row.dismiss.session}:${row.dismiss.id}:0` : null;
}

/** The buttons at the right end of a NEEDS YOU title: [start] ([send] for a prompt the user sends), then [x] only where a command removes the item. */
export function itemButtons(row: Extract<Row, {kind: 'title'}>, pending: Marks, outcomes: Outcomes): Button[] {
  const send = sendTarget(row);
  const start: Button = send
    ? {text: markedLabel(SEND_MARK.slice(1, -1), [send], pending, outcomes), intent: {type: 'start'}}
    : {text: markedLabel(START_MARK.slice(1, -1), [startTarget(row)], pending, outcomes), intent: {type: 'start'}};
  return row.dismiss.kind === 'none' ? [start] : [start, {text: DISMISS_MARK, intent: {type: 'close'}}];
}

/** The badges at the right end of a lane head: "asks · ‼ manual · queue 2/3". */
export function laneBadges(lane: Lane): string {
  const badges: string[] = [];
  if (hasLiveRequest(lane)) badges.push('asks');
  if (lane.manual) badges.push('‼ manual');
  if (lane.queue) badges.push(`queue ${lane.queue.place}/${lane.queue.of}`);
  return badges.join(' · ');
}

/** A NEEDS YOU lane with no open request (its requests carry their own [start]) gets [start] left of its head's badges, or null. */
export function laneHeadStart(lane: Lane, width: number, pending: Marks, outcomes: Outcomes): Target | null {
  if (lane.section !== 'needs' || openRequests(lane).length > 0) return null;
  const text = markedLabel(START_MARK.slice(1, -1), [laneStartTarget(lane)], pending, outcomes);
  const badges = laneBadges(lane);
  const to = width - (badges ? badges.length + 1 : 0);
  return {text, line: -1, from: to - text.length, to, intent: {type: 'start'}};
}
