// What a click hits, from the same models the views draw: the tab bar segments, the report tab's file
// line and links, the popups' boxes and buttons, the status line's chips, and the buttons with their
// columns; and the action bar fitted to the detail's width. Pure: state and layout in, a target or
// null out. The button and link lists themselves (what each button does, its label and mark) are
// data: model/targets.ts.

import {laneKey, wrap} from './derive.js';
import {factsStatus} from './facts.js';
import {clockText} from './stats.js';
import {windowFor} from './scroll.js';
import {epicsConfigScroll} from './epics-cells.js';
import {lookScroll} from './look-cells.js';
import type {Lane, ViewSnapshot} from './types.js';
import {caretAtCell, EDITOR_MAX_ROWS, editorRows, editorWidth, type EditorView} from './editor-cells.js';
import {detailBodyRows, POPUP_FIXED_ROWS, popupTextWidth, popupWidth, type PanelLayout} from './layout.js';
import {tabsOf, type DetailTab, type Intent} from '../state/intent.js';
import {isTextPopup, type Extent, type Popup} from '../state/update.js';
import type {ColorName, Line, Seg} from './lines.js';
import {laneAction} from './lane-action.js';
import {CARD_CONFIRM} from './next-move.js';
import {CONFLICT_MARK, flagNumbers, withMarks} from './pr-mark.js';
import {START_MARK, type Row} from './row-model.js';
import {PR_COLOR} from './tones.js';
import {detailLines, graphHead, pauseLines, reportView} from './detail-lines.js';
import type {GraphView} from './flow.js';
import type {MapLayout} from '../source/ui-state.js';
import {switchAt} from './flow-cells.js';
import {type AuditFilter, type ObsTab} from './observe.js';
import {obsSegments} from './observe-cells.js';
import type {ReportDoc} from './report-doc.js';
import type {NodeFile} from './node-file.js';
import {openAt} from './data-view.js';
import type {TabData} from './data-tab.js';
import {standupBadge} from './standup.js';
import {bannerLines, CHOICES_LEFT, needsChoiceLines, optionLines, placeButtons, type PlacedButton} from './approval-cells.js';
import {actionList, asksUser, laneBadges, needCount, laneNeedsStart, laneStartTarget, markedLabel, popupButtons, popupChoices, reportFiles, type Button} from './targets.js';
import {NO_BOARD_UI, type BoardUi} from './ingest-board.js';

export {CHOICES_LEFT};

/** A scrollable view's rows with its lines (a popup's LinesView), so a click and the hover find the links in them. */
export interface LinesExtent extends Extent {
  readonly lines?: readonly Line[];
  /** The answer popup: the most rows its text takes (answerRows). */
  readonly draftMax?: number;
}

type Marks = ReadonlyMap<string, unknown>;
type Outcomes = ReadonlyMap<string, {readonly ok: boolean}>;
const NO_MARKS: ReadonlyMap<string, never> = new Map<string, never>();
const NO_REAL: ReadonlyMap<string, string> = new Map<string, string>();

// ---- the action bar ----

const barCells = (buttons: readonly Button[]): number => buttons.reduce((n, b) => n + b.text.length, 0) + Math.max(0, buttons.length - 1);

/**
 * The action bar as drawn on the detail's last row, from the real detail width: the buttons that
 * apply to the lane, and only those, each with its key and word and every mark ("[f focus …]"), as the
 * next move card shows them. A label never shortens to its key: when they do not all fit, whole buttons
 * drop from the right, the first one last (as the card's fitButtons drops them); the keys still work.
 */
export function actionButtons(lane: Lane, narrow: boolean, pending: Marks, outcomes: Outcomes, width = Number.MAX_SAFE_INTEGER): Button[] {
  const out = actionList(lane, narrow, pending, outcomes);
  while (out.length > 0 && barCells(out) > width) out.pop();
  return out;
}


/** A piece of the action bar as drawn: of a button, a space between two, or the red * after a number. */
export interface BarSeg {
  readonly text: string;
  readonly button?: Button;
  readonly conflict?: true;
  readonly star?: true;
  /** Of the red *, or of the number of a pull request. */
  readonly color?: ColorName;
}

/** A button as drawn: the number of a pull request whose merge status is known is a piece of its own. */
function barSegs(button: Button): BarSeg[] {
  const {text, pr} = button;
  const at = pr && pr.tone !== 'unknown' ? text.indexOf(pr.num) : -1;
  if (!pr || at < 0) return [{text, button}];
  const end = at + pr.num.length;
  return [{text: text.slice(0, at), button}, {text: pr.num, button, color: PR_COLOR[pr.tone]}, {text: text.slice(end), button}];
}

/** The buttons of the action bar (actionButtons) as one line of at most `width` columns, with the number of the pull request in the colour of its merge status, and its conflict mark. */
export function actionBarLine(buttons: readonly Button[], width: number): readonly BarSeg[] {
  const segs = buttons.flatMap((button, i): BarSeg[] => [...(i ? [{text: ' '}] : []), ...flagNumbers<BarSeg>(barSegs(button), button.conflict ? [button.conflict] : [])]);
  return withMarks<BarSeg>(segs, width, {text: CONFLICT_MARK, star: true, color: 'red'});
}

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

const TAB_NAME: Readonly<Record<DetailTab, string>> = {graph: 'graph', report: 'report', activity: 'act', info: 'info', observe: 'observability', standup: 'standup', data: 'data'};

/** A tab's badge: the report files, the activity lines, the standup entries not shared; the graph tab shows a dot while the lane asks. */
function badge(lane: Lane | null, tab: DetailTab): string {
  if (!lane) return '';
  const n = tab === 'report' ? reportFiles(lane).length : tab === 'activity' ? (lane.audit ?? lane.recent).length : tab === 'standup' ? standupBadge(lane) : 0;
  return n > 0 ? `·${n}` : '';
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
  const tabs = tabsOf(lane);
  const mark = (t: DetailTab): string => (t === 'graph' && dot ? '●' : '');
  const seg = (t: DetailTab, text: string): TabSegment => ({text, tab: t, active: t === tab, dot: t === 'graph' && dot});
  const full = (t: DetailTab, i: number): TabSegment => seg(t, ` ${i + 1} ${TAB_NAME[t]}${badge(lane, t)}${mark(t)} `);
  const short = (t: DetailTab): TabSegment => seg(t, ` ${TAB_NAME[t].slice(0, 3)}${mark(t)} `);
  const num = (t: DetailTab, i: number): TabSegment => seg(t, ` ${i + 1}${mark(t)} `);
  const named = (t: DetailTab, i: number): TabSegment => seg(t, ` ${i + 1} ${TAB_NAME[t]}${mark(t)} `);
  const arrows = (segs: TabSegment[]): TabSegment[] => [{text: '‹', step: -1}, ...segs, {text: '›', step: 1}];
  const forms: TabSegment[][] = [
    tabs.map(full),
    arrows(tabs.map((t, i) => (t === tab ? full(t, i) : short(t)))),
    tabs.map((t, i) => (t === tab ? full(t, i) : short(t))),
    tabs.map((t, i) => (t === tab ? named(t, i) : num(t, i))),
    tabs.map(num),
    // the narrowest: each number and one space, the active one too
    tabs.map((t, i) => seg(t, `${i + 1}${mark(t)} `)),
  ];
  return forms.find((f) => cells(f) <= width) ?? (forms.at(-1) as TabSegment[]);
}

/** What targetAt reads of the state. */
export interface TargetState {
  readonly mode: 'list' | 'detail';
  readonly tab: DetailTab;
  readonly detailScroll: number;
  readonly pending?: Marks;
  readonly outcomes?: Outcomes;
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
  /** The data tab's time window. */
  readonly dataWindowMs?: number;
  /** What the user opened or chose on an ingest lane's board: its lines above the map. */
  readonly board?: BoardUi;
}

/** The target under a pane line and column, or null: a tab, a step arrow, a report file, a button. */
export function targetAt(state: TargetState, ctx: {readonly layout: PanelLayout; readonly lane: Lane | null; readonly report?: ReportDoc | null; readonly real?: ReadonlyMap<string, string>; readonly now?: string; readonly peers?: readonly Lane[]; readonly events?: ReportDoc | null; readonly nodeFiles?: readonly NodeFile[]; readonly streams?: TabData | null}, line: number, col: number): Target | null {
  const d = ctx.layout.detail;
  if (!d || line < d.top || line >= d.top + d.height || col < d.left || col >= d.left + d.width) return null;
  if (line === d.top + d.height - 1 && ctx.lane) {
    let x = d.left;
    for (const s of actionBarLine(actionButtons(ctx.lane, d.left === 0, state.pending ?? NO_MARKS, state.outcomes ?? NO_MARKS, d.width), d.width)) {
      const to = x + s.text.length;
      if (col >= x && col < to) return s.button ? {line, from: x, to, intent: s.button.intent} : null;
      x = to;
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
    const lines = detailLines(ctx.lane, 'observe', ctx.now ?? new Date().toISOString(), d.width, 0, {obsTab: state.obsTab ?? 'metrics', auditFilter: state.auditFilter ?? 'all', events: ctx.events ?? null, peers: ctx.peers ?? []});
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
  // the standup tab's body: an entry's box marks or moves the shared marker; a link opens
  if (state.tab === 'standup' && ctx.lane && line >= bodyTop && state.mode === 'detail') {
    const rows = detailBodyRows(d.height);
    if (line - bodyTop >= rows) return null;
    const lines = detailLines(ctx.lane, 'standup', ctx.now ?? new Date().toISOString(), d.width, 0, {pending: state.pending ?? NO_MARKS, outcomes: state.outcomes ?? NO_MARKS});
    const scroll = Math.min(state.detailScroll, windowFor(lines.length, rows).max);
    let x = d.left;
    for (const s of lines[scroll + line - bodyTop] ?? []) {
      const to = x + s.text.length;
      if (col >= x && col < to) {
        if (s.standup !== undefined) return {line, from: x, to, intent: {type: 'standupMark', key: laneKey(ctx.lane), id: s.standup}};
        if (s.exclude !== undefined) return {line, from: x, to, intent: {type: 'standupExclude', key: laneKey(ctx.lane), id: s.exclude}};
        if (s.shareAll) return {line, from: x, to, intent: {type: 'standupShare', keys: [laneKey(ctx.lane)]}};
        if (s.open) return {line, from: x, to, intent: {type: 'open', url: s.open}};
        return null;
      }
      x = to;
    }
    return null;
  }
  // the data tab's body: the [report] of a log line opens its file, as in the data pane
  if (state.tab === 'data' && ctx.lane && line >= bodyTop && state.mode === 'detail') {
    const rows = detailBodyRows(d.height);
    const lines = detailLines(ctx.lane, 'data', ctx.now ?? new Date().toISOString(), d.width, 0, {height: rows, streams: ctx.streams, dataWindowMs: state.dataWindowMs});
    const win = windowFor(lines.length, rows);
    if (line - bodyTop >= win.rows) return null;
    const url = openAt(lines[Math.min(state.detailScroll, win.max) + line - bodyTop], col - d.left);
    return url === null ? null : {line, from: col, to: col + 1, intent: {type: 'open', url}};
  }
  // the graph tab's map │ time switch: the right edge of the first line under the goal and the questions
  if (state.tab === 'graph' && ctx.lane && line >= bodyTop) {
    const head = graphHead(ctx.lane, d.width, ctx.now ?? new Date().toISOString(), {ui: state.board ?? NO_BOARD_UI, lanes: ctx.peers ?? []}).length;
    const scroll = state.mode === 'detail' ? state.detailScroll : 0;
    const view = scroll + line - bodyTop === head ? switchAt(col - d.left, d.width) : null;
    if (view) return {line, from: d.left + (view === 'map' ? d.width - 10 : d.width - 4), to: d.left + (view === 'map' ? d.width - 7 : d.width), intent: {type: 'graphView', view}};
    // under the map: a box of the lane graph selects its node; a link of the node's details opens
    const rows = detailBodyRows(d.height);
    if (line - bodyTop >= rows) return null;
    const lines = detailLines(ctx.lane, 'graph', ctx.now ?? new Date().toISOString(), d.width, 0, {graphView: state.graphView ?? 'map', mapLayout: state.mapLayout ?? 'auto', ...(ctx.peers ? {peers: ctx.peers} : {}),
      height: rows, station: state.mode === 'detail' ? state.station ?? -1 : -1, graphNode: state.boxNode ?? null, ...(ctx.nodeFiles ? {files: ctx.nodeFiles} : {}), board: state.board ?? NO_BOARD_UI});
    let x = d.left;
    for (const s of lines[scroll + line - bodyTop] ?? []) {
      const to = x + s.text.length;
      if (col >= x && col < to) {
        if (s.node) return {line, from: x, to, intent: {type: 'nodeSelect', node: s.node}};
        if (s.files) return {line, from: x, to, intent: {type: 'openFiles', paths: s.files}};
        if (s.layout) return s.layout === state.mapLayout ? null : {line, from: x, to, intent: {type: 'mapLayout', layout: s.layout}};
        // an ingest lane's board (model/ingest-board-cells.ts): a lane, an epic, a fold, a task, an owner
        if (s.lane) return {line, from: x, to, intent: {type: 'laneTo', lane: s.lane}};
        if (s.epic) return {line, from: x, to, intent: {type: 'screen', screen: 'epics'}};
        if (s.board) return {line, from: x, to, intent: {type: 'board', act: s.board}};
        if (s.mark) return {line, from: x, to, intent: {type: 'lifecycleMark', event: s.mark}};
        if (s.open) return {line, from: x, to, intent: {type: 'open', url: s.open}};
        return null;
      }
      x = to;
    }
    return null;
  }
  if (state.tab === 'report' && ctx.lane && line >= bodyTop) {
    // the approval banners (model/approval.ts, drawn by model/approval-cells.ts) sit above the file line; the report view draws the same lines
    const marks = {real: ctx.real ?? NO_REAL, pending: state.pending ?? NO_MARKS, outcomes: state.outcomes ?? NO_MARKS, mermaidSource: state.mermaidSource ?? false, now: ctx.now ?? new Date().toISOString()};
    const above = pauseLines(ctx.lane, d.width, marks.now).length;
    const banner = bannerLines(ctx.lane, d.width, marks.real, marks.pending, marks.outcomes);
    const lines = reportView(ctx.lane, d.width, state.fileCursor ?? 0, ctx.report ?? null, marks).lines;
    const win = windowFor(lines.length, detailBodyRows(d.height));
    const row = line - bodyTop;
    if (row >= win.rows) return null;
    const scroll = state.mode === 'detail' ? Math.min(state.detailScroll, win.max) : 0;
    const at = scroll + row;
    if (at >= above && at < above + banner.length) {
      const b = (banner[at - above]?.buttons ?? []).find((x) => col >= d.left + x.from && col < d.left + x.to);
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

/** The buttons of a NEEDS YOU choices row as drawn, with their columns: those of its line of the options. */
export function choiceRowButtons(lane: Lane | undefined, row: Extract<Row, {kind: 'choices'}>, width: number, pending: Marks, outcomes: Outcomes): PlacedButton[] {
  if (!lane) return [];
  return needsChoiceLines(lane, row.qid, width, CHOICES_LEFT, pending, outcomes)[row.line] ?? [];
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
  /** The answer popup: its text, right above the buttons. */
  readonly draft: EditorView | null;
}

/** Rows a LinesView takes for `total` lines in `rows` rows (model/scroll.ts): the shown lines, and the indicator. */
function linesRows(total: number, rows: number): number {
  if (total <= 0) return 0;
  const win = windowFor(total, rows);
  return win.scrollable ? win.rows + 1 : total;
}

/** The confirm popup's explanation, as lines of the popup's text width. */
export function confirmLines(verb: 'close' | 'clear' | 'close-monitor' | 'close-ingest' | 'stop-ingest' | 'lifecycle', width: number, questions = 0, text = ''): string[] {
  if (verb === 'lifecycle') return wrap(text, width);
  if (verb === 'stop-ingest') return wrap('Stops fetching and proposing: the lane goes to DONE, its files stay; ingest.sh resume brings it back.', width);
  if (verb === 'close-ingest') {
    return wrap(`Stops the ingest lane and closes it: ${questions} open question${questions === 1 ? ' is' : 's are'} withdrawn; its buffer and archive files stay.`, width);
  }
  if (verb === 'close-monitor') {
    return wrap(`Stops the monitor and closes the lane: ${questions} open question${questions === 1 ? ' is' : 's are'} withdrawn; the findings file stays.`, width);
  }
  return wrap(verb === 'clear' ? 'Moves the lane file to closed/cleared/.' : 'Asks its orchestrator to clean it up; it confirms with you first.', width);
}

/** The answer popup's option buttons laid out on as many lines of the popup's text width as they need. */
export function popupChoiceRows(popup: Popup, lanes: ReadonlyMap<string, Lane> | undefined, real: ReadonlyMap<string, string> | undefined, columns: number): PlacedButton[][] {
  return placeButtons(popupChoices(popup, lanes, real), popupTextWidth(columns));
}

/** The rows of the answer popup inside its border: for the question, and the most for the text typed (it grows, the question gives). */
export function answerRows(p: {readonly draft: string; readonly cursor?: number}, inner: number, choiceRows: number, textWidth: number): {readonly question: number; readonly draftMax: number} {
  const free = Math.max(1, inner - POPUP_FIXED_ROWS.answer - choiceRows);
  const draftMax = Math.min(EDITOR_MAX_ROWS, free);
  return {question: free - (draftView(p, draftMax, textWidth).rows.length - 1), draftMax};
}

/** The text of an answer popup as its rows on screen. */
export function draftView(p: {readonly draft: string; readonly cursor?: number}, max: number, textWidth: number): EditorView {
  return editorRows({text: p.draft, cursor: p.cursor ?? p.draft.length}, editorWidth(textWidth), max);
}

/** The popup's box: 2 lines down, 2 columns in (ui/Popup.tsx draws it there), a border, one column of padding. */
export function popupBox(state: {readonly popup: Popup | null}, ctx: {readonly popup: LinesExtent; readonly lanes?: ReadonlyMap<string, Lane>; readonly real?: ReadonlyMap<string, string>}, columns: number): PopupBox | null {
  const p = state.popup;
  if (!p) return null;
  const top = 2;
  const left = 2;
  const tw = popupTextWidth(columns);
  const choices = popupChoices(p, ctx.lanes, ctx.real);
  const choiceRows = placeButtons(choices, tw);
  const draft = isTextPopup(p) ? draftView(p, ctx.popup.draftMax ?? EDITOR_MAX_ROWS, tw) : null;
  const draftRows = draft?.rows.length ?? 1;
  let content: number;
  switch (p.kind) {
    case 'help': case 'alerts': case 'stats': case 'why': case 'rounds': case 'note': content = 1 + linesRows(ctx.popup.total, ctx.popup.rows) + 1; break;
    case 'confirm': content = 1 + confirmLines(p.verb, tw, p.questions ?? 0, p.text ?? '').length + 1; break;
    case 'answer': case 'setup': content = 1 + linesRows(ctx.popup.total, ctx.popup.rows) + 2 + draftRows + choiceRows.length; break;
    case 'pick': content = 1 + p.refs.length + 1; break;
    case 'outline': case 'files': content = 1 + linesRows(ctx.popup.total, ctx.popup.rows) + 1; break;
    case 'look': case 'epicsConfig': content = 1 + linesRows(ctx.popup.total, ctx.popup.rows); break;
  }
  const buttonLine = top + content;
  return {top, left, width: popupWidth(columns), height: content + 2, textLeft: left + 2, buttonLine, buttons: popupButtons(p),
    choiceLine: choiceRows.length ? buttonLine - draftRows - choiceRows.length : -1, choices, choiceRows, draft};
}

/** The line of each row of the epics settings popup in its lines: the first line that carries its index. */
export function configRowLines(lines: readonly Line[]): number[] {
  const out: number[] = [];
  lines.forEach((l, n) => { for (const s of l) if (s.epicsConfig !== undefined && out[s.epicsConfig] === undefined) out[s.epicsConfig] = n; });
  return out;
}

/** The files popup's first line on screen: the window that keeps the cursor's line in view. */
export function fileScroll(total: number, rows: number, cursor: number): number {
  const win = windowFor(total, rows);
  return Math.max(0, Math.min(cursor - win.rows + 1, win.max));
}

/**
 * The target of a link (a segment with `open`) in a popup's scrollable lines at a pane line and
 * column, or null. The lines start under the border and the title (ui/Popup.tsx), scrolled as
 * LinesView scrolls them.
 */
export function popupLinkAt(state: {readonly popup: Popup | null}, ctx: {readonly popup: LinesExtent; readonly lanes?: ReadonlyMap<string, Lane>; readonly real?: ReadonlyMap<string, string>}, columns: number, line: number, col: number): string | null {
  return popupSegAt(state, ctx, columns, line, col)?.open ?? null;
}

/** The segment of a popup's scrollable lines at a pane line and column, or null (popupLinkAt). */
function popupSegAt(state: {readonly popup: Popup | null}, ctx: {readonly popup: LinesExtent; readonly lanes?: ReadonlyMap<string, Lane>; readonly real?: ReadonlyMap<string, string>}, columns: number, line: number, col: number): Seg | null {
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
    if (col >= x && col < x + s.text.length) return s;
    x += s.text.length;
  }
  return null;
}

/** A click while a popup is open: a button or a link acts; outside, help and alerts close; anything else does nothing. */
export function popupClick(state: {readonly popup: Popup | null}, ctx: {readonly popup: LinesExtent; readonly lanes?: ReadonlyMap<string, Lane>; readonly real?: ReadonlyMap<string, string>}, columns: number, line: number, col: number): Intent | 'close' | null {
  const box = popupBox(state, ctx, columns);
  if (!box) return null;
  const inside = line >= box.top && line < box.top + box.height && col >= box.left && col < box.left + box.width;
  if (!inside) return state.popup?.kind === 'help' || state.popup?.kind === 'alerts' || state.popup?.kind === 'stats' || state.popup?.kind === 'why' || state.popup?.kind === 'rounds' || state.popup?.kind === 'note' || state.popup?.kind === 'look' || state.popup?.kind === 'epicsConfig' ? 'close' : null;
  if (state.popup?.kind === 'epicsConfig') {
    // a row toggles (model/epics-cells.ts epicsConfigLines); the window follows the cursor (epicsConfigScroll)
    const lines = ctx.popup.lines ?? [];
    const rowLines = configRowLines(lines);
    const win = windowFor(lines.length, ctx.popup.rows);
    const first = epicsConfigScroll(rowLines, lines.length, ctx.popup.rows, state.popup.cursor);
    const at = line - (box.top + 2);
    if (at < 0 || at >= Math.min(win.rows, lines.length - first)) return null;
    const row = (lines[first + at] ?? []).find((s) => s.epicsConfig !== undefined)?.epicsConfig;
    return row === undefined ? null : {type: 'epicsConfigSet', op: 'toggle', row};
  }
  if (state.popup?.kind === 'look') {
    // a row's ‹ or › steps that kind (model/look-cells.ts lookLines); the lines start under the border and the title,
    // in the window that follows the cursor (lookScroll); the scroll hint and the rows below the window are not rows
    const lines = ctx.popup.lines ?? [];
    const win = windowFor(lines.length, ctx.popup.rows);
    const first = lookScroll(lines.length, ctx.popup.rows, state.popup.cursor);
    const at = line - (box.top + 2);
    if (at < 0 || at >= Math.min(win.rows, lines.length - first)) return null;
    const l = lines[first + at];
    let x = box.textLeft;
    for (const s of l ?? []) {
      if (col >= x && col < x + s.text.length) return s.lookStep ? {type: 'lookStep', delta: s.lookStep.delta, kind: s.lookStep.kind} : null;
      x += s.text.length;
    }
    return null;
  }
  if (state.popup?.kind === 'files') {
    // a line of the list opens what it names; the window follows the cursor (fileScroll)
    const win = windowFor(ctx.popup.total, ctx.popup.rows);
    const at = line - (box.top + 2);
    if (at >= 0 && at < Math.min(win.rows, ctx.popup.total)) return state.popup.buttons[fileScroll(ctx.popup.total, ctx.popup.rows, state.popup.cursor) + at]?.intent ?? null;
  }
  const choiceRow = box.choiceLine >= 0 ? box.choiceRows[line - box.choiceLine] : undefined;
  if (choiceRow) {
    const b = choiceRow.find((x) => col >= box.textLeft + x.from && col < box.textLeft + x.to);
    return b ? b.intent : null;
  }
  const hit = popupSegAt(state, ctx, columns, line, col);
  // a file of the answer popup opens as the card's buttons do; the popup and its text stay
  if (hit?.files) return {type: 'openFiles', paths: hit.files};
  if (hit?.open) return {type: 'open', url: hit.open};
  // a click in the text: the cursor goes there (after the › mark and its space)
  if (box.draft && line < box.buttonLine && line >= box.buttonLine - box.draft.rows.length) return {type: 'caret', at: caretAtCell(box.draft, line - box.buttonLine + box.draft.rows.length, col - box.textLeft - 2)};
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
  /** The chip does nothing now: it is grey. */
  readonly off?: boolean;
}

/** What the status line shows besides its chips. */
export interface StatusFacts {
  readonly needs: number;
  readonly alertsOrMore: boolean;
  readonly filter: string;
  readonly filterEditing: boolean;
  readonly writtenAt: string;
  readonly facts: string;
  /** The chips that do nothing now (state/context.ts chipsOff): words of their ids. */
  readonly off?: string;
  /** The label of [f focus] with its mark (state/context.ts focusChip): the epics screen has it; '' elsewhere. */
  readonly focus?: string;
  /** The columns of the line: [f focus] shows in it at each width, as [f] when its word has no room. */
  readonly width?: number;
}

/** The chips of the status line; id: how state/context.ts chipsOff names it. */
const CHIPS: readonly {readonly text: string; readonly intent: Intent; readonly id?: 'filter' | 'focus' | 'needs' | 'blocked' | 'failed' | 'done'}[] = [
  {text: '[? keys]', intent: {type: 'help'}},
  {text: '[/ filter]', intent: {type: 'filterStart'}, id: 'filter'},
  {text: '[f focus]', intent: {type: 'goTo'}, id: 'focus'},
  {text: '[n next]', intent: {type: 'nextKind', kind: 'needs', delta: 1}, id: 'needs'},
  {text: '[b]', intent: {type: 'nextKind', kind: 'blocked', delta: 1}, id: 'blocked'},
  {text: '[e]', intent: {type: 'nextKind', kind: 'failed', delta: 1}, id: 'failed'},
  {text: '[d]', intent: {type: 'nextKind', kind: 'done', delta: 1}, id: 'done'},
];

/** The status line, left to right: needs, alerts, filter, the view stamp (local time, as every time the panel draws: clockText) and facts age, then the chips. */
export function statusParts(f: StatusFacts): StatusPart[] {
  const own: StatusPart[] = [];
  if (f.needs > 0) own.push({text: `${f.needs} need you  `, tone: 'red', bold: true});
  if (f.alertsOrMore) own.push({text: '! all  ', tone: 'red', bold: true});
  if (f.filter && !f.filterEditing) own.push({text: `filter: ${f.filter}  `, tone: 'amber'});
  const stamp: StatusPart = {text: `view ${clockText(f.writtenAt, false, true)}`, tone: 'grey'};
  const facts: StatusPart = {text: ` · ${f.facts}`, tone: 'grey'};
  const gap: StatusPart = {text: '  ', tone: 'dim'};
  const off = new Set((f.off ?? '').split(' '));
  const focus = f.focus ?? '';
  const chips = (list: typeof CHIPS, label: string): StatusPart[] => list.filter((c) => c.id !== 'focus' || label).map((c, i) =>
    ({text: `${i ? ' ' : ''}${c.id === 'focus' ? label : c.text}`, tone: 'chip', intent: c.intent, ...(c.id && off.has(c.id) ? {off: true} : {})}));
  const full = [...own, stamp, facts, gap, ...chips(CHIPS, focus)];
  if (!focus) return full;
  // a line too long for [f focus]: first b e d drop, then its word, then the facts age, then the view stamp
  const width = f.width ?? Infinity;
  const fitsTo = (parts: readonly StatusPart[], type: Intent['type']): boolean =>
    parts.slice(0, parts.findIndex((p) => p.intent?.type === type) + 1).reduce((n, p) => n + p.text.length, 0) <= width;
  if (fitsTo(full, 'nextKind')) return full;
  const short = focus.replace('f focus', 'f');
  for (const head of [[...own, stamp, facts, gap], [...own, stamp, gap], own]) {
    const line = [...head, ...chips(CHIPS, short)];
    if (fitsTo(line, 'goTo')) return line;
  }
  // the narrowest: [? keys] [f], then what is left of the line
  return [...chips(CHIPS.filter((c) => c.intent.type === 'help' || c.id === 'focus'), short), gap, ...own];
}

/** The chips of the status line (the pane's last line) with their columns, cut at the width as the view cuts them. */
export function footerChips(state: {readonly message: string; readonly filter: string; readonly filterEditing: boolean},
  ctx: {readonly alerts: readonly string[]; readonly alertsAll: readonly string[]; readonly statusLine?: number},
  snap: ViewSnapshot, width: number, focus = ''): Target[] {
  const parts = statusParts({
    focus, width,
    needs: needCount(snap), alertsOrMore: ctx.alertsAll.length > ctx.alerts.length || ctx.alerts.length > 0,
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

/** A NEEDS YOU lane with no open request (its requests carry their own [start]) gets [start] left of its head's badges, or null. */
export function laneHeadStart(lane: Lane, width: number, pending: Marks, outcomes: Outcomes): Target | null {
  if (!laneNeedsStart(lane)) return null;
  const text = markedLabel(START_MARK.slice(1, -1), [laneStartTarget(lane)], pending, outcomes);
  const badges = laneBadges(lane);
  const to = width - (badges ? badges.length + 1 : 0);
  return {text, line: -1, from: to - text.length, to, intent: {type: 'start'}};
}

/** The columns a lane head keeps for its chevron and the start of its name beside the button of its row. */
const NAME_ROOM = 12;

/** The button of a lane head as drawn, with its columns; row: the button of the selected row (model/lane-action.ts), else [start] of a NEEDS YOU lane. */
export interface HeadButton {
  readonly text: string;
  readonly from: number;
  readonly to: number;
  readonly row: boolean;
  /** Grey: it does nothing now. */
  readonly off: boolean;
}

/**
 * The button of the selected lane row, right-aligned before the badges, as [start] of a NEEDS YOU lane:
 * [confirm?] while it asks (armed). Null in a section without one, and in a list too narrow for a name beside it.
 */
export function laneRowButton(lane: Lane, width: number, armed: boolean, pending: Marks, outcomes: Outcomes): HeadButton | null {
  const a = laneAction(lane);
  if (!a) return null;
  const text = armed ? CARD_CONFIRM : markedLabel(a.label, [a.key], pending, outcomes);
  const badges = laneBadges(lane);
  const to = width - (badges ? badges.length + 1 : 0);
  const from = to - text.length;
  return from - 1 < NAME_ROOM ? null : {text, from, to, row: true, off: a.off !== ''};
}

/** The one button of a lane head: [start] of a NEEDS YOU lane, else the button of the selected row. */
export function laneHeadButton(lane: Lane, width: number, sel: {readonly selected: boolean; readonly armed: boolean}, pending: Marks, outcomes: Outcomes): HeadButton | null {
  const start = laneHeadStart(lane, width, pending, outcomes);
  if (start) return {text: start.text ?? '', from: start.from, to: start.to, row: false, off: false};
  return sel.selected ? laneRowButton(lane, width, sel.armed, pending, outcomes) : null;
}
