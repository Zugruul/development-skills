// The data pane as lines (plan section 1, "Layout of several streams"; addendum for S2: an All tab and
// one tab per monitor). Pure: a snapshot of the lanes and the pane state in, coloured lines out.
//   - the tab bar: All, then one tab per monitor lane with data; a closed monitor's tab is dimmed "(closed)"
//   - the header: monitor, streams, last update, records dropped
//   - the grid: two streams a row at 120 columns or more, one at 60-119; under 60 one a row and the
//     line "pane narrow: Enter zooms a stream"; log streams go last and are taller
//   - All: one section per monitor, its header line, then its streams; the focus crosses sections
// Text kinds (kv, table, log, md, progress, alert) are drawn here; the chart kinds (line, spark, bar, gauge,
// heatmap, scatter) by model/charts-cells.ts, in cards as tall as their style asks (slice S3).

import {CHART_KINDS} from './charts.js';
import {chartBodyRows, chartLines, gaugeLine} from './charts-cells.js';
import {styleOf} from './chart-style.js';
import {renderMarkdown} from './markdown-cells.js';
import {pctlBodyRows, pctlLines} from './pctl-cells.js';
import type {PctlWindow} from './pctl.js';
import {seg, type ColorName, type Line, type Seg} from './lines.js';
import {deletedLabel, hhmm, holderOf, logLabel, markFor, pointLabel, stateLabel, stripEscapes, TEXT_KINDS, WINDOWS, type LogEntry, type StreamHistory} from './stream-history.js';
import {cleanText} from './clean.js';
import {clockText, spansDay} from './stats.js';
import type {LaneData} from '../source/stream-source.js';

export const CARD_H = 8;
export const LOG_H = 10;
export const LEVELS = ['debug', 'info', 'warn', 'error'] as const;
export type Level = (typeof LEVELS)[number];

export interface DataViewState {
  /** 'all' or a lane name. */
  readonly tab: string;
  readonly focus: number;
  readonly zoom: boolean;
  readonly windowMs: number;
  readonly filter: string;
  /** The cursor in the filter while it is typed; absent: its end. */
  readonly filterCursor?: number;
  readonly minLevel: Level;
  readonly follow: boolean;
  /** Zoomed log or table: the first row shown when follow is off (g G). */
  readonly rowScroll: number;
  /** The log lines a click expanded (logKey): each shows in full, wrapped over several rows. */
  readonly expanded?: readonly string[];
  /** The data tab of a monitor's details: no focus, no zoom and no reveal, so no line names their keys. */
  readonly embedded?: boolean;
  /** The protected stream r revealed, and until when (epoch ms): the data rules, phase 5. */
  readonly revealed?: {readonly lane: string; readonly stream: string; readonly until: number};
  /** A pctl stream's selected row (J K) and window (h): 0 and the last hour when absent. */
  readonly pctlRow?: number;
  readonly pctlWin?: PctlWindow;
}

/** How long r reveals a protected stream. */
export const REVEAL_MS = 5 * 60 * 1000;

/**
 * The class the stream shows with: its own (class.json); with none, protected when a data mark holds for
 * it. A released class ends with its lane: it holds only while the lane that it names is the last one of
 * the name, else the stream is protected.
 */
export function protectionOf(x: Shown): StreamHistory['protection'] {
  const own = x.stream.protection;
  if (own?.cls === 'released' && own.lane !== undefined && own.lane === holderOf(x.lane.marked)) return own;
  if (own?.tags.length) return {cls: 'protected', tags: own.tags};
  const tags = markFor(x.lane.marked, x.stream.created);
  return tags || own ? {cls: 'protected', tags: tags ?? []} : null;
}

/** The stream is protected (protectionOf) and not revealed now: the pane shows only its lock line. */
export function isLocked(x: Shown, v: DataViewState, nowMs: number): boolean {
  if (protectionOf(x)?.cls !== 'protected') return false;
  const r = v.revealed;
  return !(r && r.lane === x.lane.lane && r.stream === x.stream.id && r.until > nowMs);
}

/** The class mark of a title: released or revealed; empty for no class (a locked stream has no title: lockLine). */
function classMark(x: Shown, v: DataViewState, nowMs: number): string {
  const p = protectionOf(x);
  if (!p) return '';
  if (p.cls === 'released') return 'released';
  return `revealed ${Math.max(1, Math.ceil(((v.revealed?.until ?? nowMs) - nowMs) / 60000))}m`;
}

/** All that a locked stream shows, in the grid, the zoom and the details tab: no title, unit or label. A mark that cannot be read has no tags. */
function lockLine(x: Shown, focused: boolean, v: DataViewState, width: number): Line {
  const tags = protectionOf(x)?.tags ?? [];
  return cutLine([seg(focused ? '▸ ' : '  ', 'cyan', true),
    seg(`protected${tags.length ? ` (${tags.join(', ')})` : ''} · ${v.embedded ? 'locked here' : 'r reveals it for 5 minutes'}`, 'amber')], width);
}

export interface Shown {
  readonly lane: LaneData;
  readonly stream: StreamHistory;
}

/** The tab the pane shows: the chosen one while that monitor has data, else All. */
export function effectiveTab(tab: string, lanes: readonly LaneData[]): string {
  return tab !== 'all' && lanes.some((l) => l.lane === tab) ? tab : 'all';
}

export function tabNames(lanes: readonly LaneData[]): string[] {
  return ['all', ...lanes.map((l) => l.lane)];
}

/** The streams of the tab, in order: one lane's, or every lane's, section after section. */
export function shownStreams(tab: string, lanes: readonly LaneData[]): Shown[] {
  const t = effectiveTab(tab, lanes);
  return lanes.filter((l) => t === 'all' || l.lane === t).flatMap((lane) => order(lane.streams).map((stream) => ({lane, stream})));
}

/** Text kinds first by creation, then the rest, log and trace last (they take the rows that are left). */
function order(streams: readonly StreamHistory[]): StreamHistory[] {
  const tall = (s: StreamHistory): number => (s.kind === 'log' || s.kind === 'trace' ? 1 : 0);
  return [...streams].sort((a, b) => tall(a) - tall(b));
}

const fitText = (s: string, w: number): string => (s.length <= w ? s : w <= 1 ? s.slice(0, w) : `${s.slice(0, w - 1)}…`);
const lineWidth = (l: Line): number => l.reduce((n, s) => n + s.text.length, 0);

/** Cuts a line to a width, keeping colours. */
export function cutLine(l: Line, w: number): Line {
  const out: Seg[] = [];
  let left = w;
  for (const s of l) {
    if (left <= 0) break;
    if (s.text.length <= left) { out.push(s); left -= s.text.length; continue; }
    out.push({...s, text: fitText(s.text, left)});
    left = 0;
  }
  return out;
}

const pad = (l: Line, w: number): Line => {
  const c = cutLine(l, w);
  const n = lineWidth(c);
  return n < w ? [...c, seg(' '.repeat(w - n))] : c;
};

const updatedText = (ms: number | null): string => (ms === null ? 'no update yet' : `updated ${hhmm(ms)}`);

/** "mon · 6 streams · updated 15:51 · 2 dropped" (and the lane's state). */
export function laneHeader(l: LaneData): string {
  const n = l.streams.length;
  const parts = [l.lane, `${n} stream${n === 1 ? '' : 's'}`, updatedText(l.updated)];
  if (l.dropped > 0) parts.push(`${l.dropped} dropped`);
  if (l.gone) parts.push(`no data folder for ${l.lane} (closed or renamed)`);
  else if (l.closed) parts.push('lane closed');
  return parts.join(' · ');
}

/** The tab rows: tabs packed onto as many rows as the width needs, never split; a tab wider than the width is cut alone on its row. */
export function tabBar(tabs: readonly string[], active: string, lanes: readonly LaneData[], width: number): Line[] {
  return tabLayout(tabs, active, lanes, width).rows;
}

/** Where a tab sits on the tab rows: its row (0-based) and its columns [from, to), 0-based. */
export interface TabHit {
  readonly tab: string;
  readonly row: number;
  readonly from: number;
  readonly to: number;
}

/** The tab under a 0-based tab row and column (a click), or null between tabs and past the last one. */
export function tabAt(tabs: readonly string[], active: string, lanes: readonly LaneData[], width: number, row: number, col: number): string | null {
  return tabLayout(tabs, active, lanes, width).hits.find((h) => h.row === row && col >= h.from && col < h.to)?.tab ?? null;
}

function tabLayout(tabs: readonly string[], active: string, lanes: readonly LaneData[], width: number): {rows: Line[]; hits: TabHit[]} {
  const rows: Line[] = [];
  const hits: TabHit[] = [];
  let row: Seg[] = [];
  for (const t of tabs) {
    const lane = lanes.find((l) => l.lane === t);
    const name = t === 'all' ? 'All' : `${t}${lane?.closed || lane?.gone ? ' (closed)' : ''}`;
    const tab: Seg = t === active ? {text: `[${name}]`, color: 'cyan', bold: true} : seg(` ${name} `, lane?.closed || lane?.gone ? 'dim' : 'grey');
    if (row.length && lineWidth(row) + 1 + tab.text.length > width) { rows.push(row); row = []; }
    if (row.length) row.push(seg(' '));
    const from = lineWidth(row);
    hits.push({tab: t, row: rows.length, from, to: Math.min(width, from + tab.text.length)});
    row.push(tab);
  }
  if (row.length) rows.push(row);
  return {rows: rows.map((r) => cutLine(r, width)), hits};
}

const LEVEL_COLOR: Readonly<Record<string, ColorName>> = {error: 'red', fatal: 'red', warn: 'amber', warning: 'amber', info: 'fg', debug: 'grey', trace: 'grey'};
const TONE_COLOR: Readonly<Record<string, ColorName>> = {red: 'red', amber: 'amber', green: 'green', cyan: 'cyan', grey: 'grey', blue: 'blue'};

export const levelRank = (level: string): number => {
  const i = (LEVELS as readonly string[]).indexOf(level === 'warning' ? 'warn' : level === 'fatal' ? 'error' : level === 'trace' ? 'debug' : level);
  return i < 0 ? 1 : i;
};


/** The log lines that pass the filter, the lowest level and the time window. */
export function logRows(h: StreamHistory, v: DataViewState, nowMs: number): LogEntry[] {
  const q = v.filter.toLowerCase();
  const from = nowMs - v.windowMs;
  const min = levelRank(v.minLevel);
  return h.logs.filter((e) => levelRank(e.level) >= min && (!Number.isFinite(from) || e.ts >= from)
    && (!q || e.msg.toLowerCase().includes(q) || e.src.toLowerCase().includes(q) || e.level.includes(q)));
}

/** A log line's key in DataViewState.expanded. */
export const logKey = (h: StreamHistory, e: LogEntry): string => `${h.id}\t${e.ts}\t${e.level}\t${e.src}\t${e.msg}`;

/** The report a log line names at its end (" · report: <path>", roles/monitor.md "Each check"), or null. */
export const logReport = (msg: string): string | null => /(?:^|\s)report: (\S+)\s*$/.exec(msg)?.[1] ?? null;

/** The file a click at 0-based column `col` of a drawn line opens (a [report] button), or null. */
export function openAt(l: Line | undefined, col: number): string | null {
  let at = 0;
  for (const s of l ?? []) {
    if (col >= at && col < at + s.text.length) return s.open ?? null;
    at += s.text.length;
  }
  return null;
}

/** A line over rows of `width` columns, keeping colours. */
function wrapLine(l: Line, width: number): Line[] {
  const w = Math.max(1, width);
  const rows: Line[] = [];
  let row: Seg[] = [];
  let left = w;
  for (const s of l) {
    let t = s.text;
    while (t.length) {
      const part = t.slice(0, left);
      row.push({...s, text: part});
      t = t.slice(part.length);
      left -= part.length;
      if (left === 0) { rows.push(row); row = []; left = w; }
    }
  }
  if (row.length || !rows.length) rows.push(row);
  return rows;
}

/**
 * The log rows and, row by row, the key of the log line each one draws (an expanded line takes several)
 * and whether the row is the first row of its log line.
 */
function logLines(h: StreamHistory, v: DataViewState, nowMs: number, width: number): {lines: Line[]; keys: string[]; firsts: boolean[]} {
  const lines: Line[] = [];
  const keys: string[] = [];
  const firsts: boolean[] = [];
  const rows = logRows(h, v, nowMs);
  // the shown log lines carry their date when they cover more than 24 h
  const long = spansDay(rows.map((e) => e.ts));
  for (const e of rows) {
    const key = logKey(h, e);
    const report = logReport(e.msg);
    const line: Line = [
      seg(`${clockText(e.ts, long, true)} `, 'dim'), seg(e.level.padEnd(5), LEVEL_COLOR[e.level] ?? 'fg'), seg(' '),
      ...(e.src ? [seg(`${e.src} `, 'grey')] : []), ...(report ? [{text: '[report]', color: 'blue' as const, open: report}, seg(' ')] : []), seg(e.msg),
    ];
    const rows = v.expanded?.includes(key) ? wrapLine(line, width) : [cutLine(line, width)];
    rows.forEach((r, i) => { lines.push(r); keys.push(key); firsts.push(i === 0); });
  }
  return {lines, keys, firsts};
}

const isObj = (v: unknown): v is Record<string, unknown> => typeof v === 'object' && v !== null && !Array.isArray(v);
const text = (v: unknown, max = 256): string => (typeof v === 'string' ? cleanText(stripEscapes(v)).replace(/\n/g, ' ').slice(0, max)
  : typeof v === 'number' && Number.isFinite(v) ? String(v) : typeof v === 'boolean' ? String(v) : '');

function kvLines(items: Record<string, unknown>, width: number): Line[] {
  const keys = Object.keys(items).slice(0, 64);
  const kw = Math.min(24, Math.max(0, ...keys.map((k) => text(k, 64).length)));
  return keys.map((k) => cutLine([seg(text(k, 64).padEnd(kw), 'grey'), seg('  '), seg(text(items[k]))], width));
}

function tableLines(cols: readonly unknown[], rows: readonly unknown[], width: number): Line[] {
  const head = cols.slice(0, 16).map((c) => text(c, 64));
  const body = rows.slice(0, 500).filter(Array.isArray).map((r) => (r as unknown[]).slice(0, head.length || 16).map((c) => text(c, 128)));
  const n = Math.max(head.length, ...body.map((r) => r.length));
  const w = Array.from({length: n}, (_, i) => Math.min(32, Math.max((head[i] ?? '').length, ...body.map((r) => (r[i] ?? '').length))));
  const row = (cells: readonly string[]): string => cells.map((c, i) => c.padEnd(w[i] ?? 0)).join('  ').trimEnd();
  return [...(head.length ? [cutLine([{text: row(head), bold: true, color: 'fg'}], width)] : []), ...body.map((r) => cutLine([seg(row(r))], width))];
}

/**
 * The body of one stream: its kind's lines (the last alert first, in its tone). A chart takes at most
 * `rows` lines (a card's room); `grow` lets it fill them past its style's height (zoom).
 */
export function streamBody(h: StreamHistory, v: DataViewState, nowMs: number, width: number, rows = CARD_H - 1, grow = false): Line[] {
  return streamBodyKeys(h, v, nowMs, width, rows, grow).lines;
}

/** streamBody, with the log line key of each body line (null: not a log line) and whether it starts its entry. */
function streamBodyKeys(h: StreamHistory, v: DataViewState, nowMs: number, width: number, rows = CARD_H - 1, grow = false): {lines: Line[]; keys: (string | null)[]; firsts: boolean[]} {
  const s = h.state;
  const lines: Line[] = [];
  const lastAlert = h.alerts[h.alerts.length - 1];
  if (lastAlert && h.kind !== 'alert') lines.push(cutLine([seg(`! ${lastAlert.text}`, TONE_COLOR[lastAlert.tone] ?? 'amber', true)], width));
  switch (h.kind) {
    case 'kv':
      if (s && isObj(s['items'])) lines.push(...kvLines(s['items'], width));
      break;
    case 'table':
      if (s && Array.isArray(s['cols']) && Array.isArray(s['rows'])) lines.push(...tableLines(s['cols'], s['rows'], width));
      break;
    case 'md':
      if (s && typeof s['text'] === 'string') lines.push(...renderMarkdown(stripEscapes(s['text']).slice(0, 4096), Math.max(8, width)).lines.map((l) => cutLine(l, width)));
      break;
    case 'progress': {
      const done = typeof s?.['done'] === 'number' ? s['done'] : 0;
      const total = typeof s?.['total'] === 'number' ? s['total'] : 1;
      if (s) lines.push(gaugeLine(text(s['label'], 32), done, total, width, styleOf(h.meta), null, 'green'));
      break;
    }
    case 'alert': {
      const shown = h.alerts.slice(-20);
      const long = spansDay(shown.map((x) => x.ts));
      for (const a of [...shown].reverse()) lines.push(cutLine([seg(`${clockText(a.ts, long)} `, 'dim'), seg(`● ${a.text}`, TONE_COLOR[a.tone] ?? 'amber')], width));
      break;
    }
    case 'log':
    case 'trace': {
      const log = logLines(h, v, nowMs, width);
      const keys: (string | null)[] = lines.map(() => null);
      const firsts: boolean[] = lines.map(() => true);
      lines.push(...log.lines);
      keys.push(...log.keys);
      firsts.push(...log.firsts);
      if (lines.length) return {lines, keys, firsts};
      break;
    }
    case 'pctl':
      if (h.pctl.length) lines.push(...pctlLines(h, {row: v.pctlRow ?? 0, win: v.pctlWin ?? '1h'}, width));
      break;
    case 'frame':
      lines.push([seg('a pre-drawn picture: not drawn in this version', 'grey')]);
      break;
    default:
      if (CHART_KINDS.has(h.kind)) lines.push(...chartLines(h, {width, rows: Math.max(1, rows - lines.length), windowMs: v.windowMs, nowMs, grow}));
      else {
        for (const [series, raw] of h.points) {
          const last = raw[raw.length - 1];
          if (last) lines.push(cutLine([seg(`${series} `, 'grey'), seg(`${Number(last.y.toPrecision(6))}${h.unit ? ` ${h.unit}` : ''}`, 'fg', true), seg(` · ${raw.length} points`, 'dim')], width));
        }
      }
  }
  if (!lines.length) lines.push([seg(h.loading ? 'reading its files' : 'no records yet', 'dim')]);
  return {lines, keys: lines.map(() => null), firsts: lines.map(() => true)};
}

/** The dim label after a stream's title: its kind and its cover. */
export function streamLabel(h: StreamHistory, v: DataViewState, nowMs: number, counts?: Readonly<Record<string, {dropped?: number; evicted?: number; deleted_by_age?: number}>>): string {
  const cover = h.kind === 'log' || h.kind === 'trace' ? logLabel(h)
    : h.state ? stateLabel(h)
      : h.points.size ? pointLabel(h, v.windowMs, nowMs)
        : h.kind === 'alert' ? `${h.alertTotal} alert${h.alertTotal === 1 ? '' : 's'}`
          : h.kind === 'pctl' && h.pctl.length ? `updated ${hhmm(h.pctl[h.pctl.length - 1]?.ts ?? 0)}` : '';
  const del = deletedLabel(h, counts?.[h.id]);
  // the open scan of a large stream takes a moment: the card says so while it runs (plan section 3)
  return [h.loading ? `loading ${h.id}…` : '', h.kind === 'unknown' ? '' : h.kind, cover, del, h.skipped ? `${h.skipped} bad lines skipped` : ''].filter(Boolean).join(' · ');
}

const isChart = (h: StreamHistory): boolean => CHART_KINDS.has(h.kind);

/** A stream's title: a chart's unit after it when its style puts the unit in the title. */
export function streamTitle(h: StreamHistory): string {
  return isChart(h) && h.unit && styleOf(h.meta).unit_pos === 'title' ? `${h.title} (${h.unit})` : h.title;
}

/** The lines a card of this stream wants: the title, then its body (a chart: as tall as its style asks). */
export function cardHeight(h: StreamHistory): number {
  if (h.kind === 'log' || h.kind === 'trace') return LOG_H;
  if (h.kind === 'pctl') return Math.max(CARD_H, 1 + pctlBodyRows(h) + (h.alerts.length ? 1 : 0));
  return isChart(h) ? Math.max(CARD_H, 1 + chartBodyRows(h) + (h.alerts.length ? 1 : 0)) : CARD_H;
}

export const SEE_ALL = '[see all]';
const isLog = (h: StreamHistory): boolean => h.kind === 'log' || h.kind === 'trace';

/** The columns [from, to) of a log card's [see all] button on its title line, relative to the card. */
export function seeAllCols(h: StreamHistory): {from: number; to: number} | null {
  if (!isLog(h)) return null;
  const from = 2 + streamTitle(h).length + 2;
  return {from, to: from + SEE_ALL.length};
}

/** A card's body lines and the log line key of each (null: not a log line). */
function cardBody(x: Shown, v: DataViewState, nowMs: number, width: number, height: number): {lines: Line[]; keys: (string | null)[]} {
  const h = x.stream;
  if (isLocked(x, v, nowMs)) return {lines: [], keys: []};
  const all = streamBodyKeys(h, v, nowMs, width - 2, height - 1);
  // a log keeps its newest lines in view while follow is on
  const room = height - 1;
  const n = all.lines.length;
  if (isLog(h)) {
    // a log shows `room` entries; an expanded entry adds its extra rows and the card grows, never drops an entry
    const starts = all.firsts.flatMap((f, i) => (f ? [i] : []));
    const first = v.follow ? Math.max(0, starts.length - room) : 0;
    const from = starts[first] ?? 0;
    const to = starts[first + room] ?? n;
    return {lines: all.lines.slice(from, to), keys: all.keys.slice(from, to)};
  }
  let lines = all.lines.slice(0, room);
  const keys = all.keys.slice(0, room);
  if (n > room) { lines = [...all.lines.slice(0, room - 1), [seg(`… ${n - room + 1} more · ${v.embedded ? 'D: data pane' : 'Enter zooms'}`, 'dim')]]; keys[room - 1] = null; }
  return {lines, keys};
}

/** One stream as a card of `height` lines: the title line, then its body (the overflow said in the last line). */
export function card(x: Shown, focused: boolean, v: DataViewState, nowMs: number, width: number, height: number): Line[] {
  const h = x.stream;
  if (isLocked(x, v, nowMs)) return [lockLine(x, focused, v, width)];
  const title: Line = cutLine([
    seg(focused ? '▸ ' : '  ', 'cyan', true), {text: streamTitle(h), bold: true, color: h.gone ? 'dim' : 'fg'},
    ...(isLog(h) && !v.embedded ? [seg('  '), seg(SEE_ALL, 'cyan')] : []),
    seg(`  ${streamLabel(h, v, nowMs, x.lane.counts)}`, 'dim'),
    ...(classMark(x, v, nowMs) ? [seg(`  ${classMark(x, v, nowMs)}`, 'amber')] : []),
  ], width);
  const lines = cardBody(x, v, nowMs, width, height).lines.map((l): Line => [seg('  '), ...l]);
  return isChart(h) && styleOf(h.meta).title_pos === 'bottom' ? [...lines, title] : [title, ...lines];
}

/** The key of the log line on row `row` of a card's body (0: the first line under the title), or null. */
export function cardLogKeyAt(x: Shown, v: DataViewState, nowMs: number, width: number, height: number, row: number): string | null {
  if (!isLog(x.stream) || row < 0) return null;
  return cardBody(x, v, nowMs, width, height).keys[row] ?? null;
}

/** The key of the log line on zoomed body line `line` (0: the title line), or null. */
export function zoomLogKeyAt(x: Shown, v: DataViewState, nowMs: number, width: number, height: number, line: number): string | null {
  if (!isLog(x.stream) || line < 1 || isLocked(x, v, nowMs)) return null;
  const room = Math.max(1, height - 2);
  if (line > room) return null;
  const {first} = zoomWindow(x, v, nowMs, width, height);
  return streamBodyKeys(x.stream, v, nowMs, width - 2, room, true).keys[first + line - 1] ?? null;
}

/** DataViewState.expanded with `key` toggled: one line is expanded at a time, so expanding it collapses the others. */
export const toggleExpanded = (expanded: readonly string[] | undefined, key: string): string[] =>
  (expanded ?? []).includes(key) ? [] : [key];

export const gridCols = (width: number): 1 | 2 => (width >= 120 ? 2 : 1);

export interface GridView {
  readonly lines: Line[];
  /** The first and last line of each shown stream, by its index in shownStreams. */
  readonly spans: ReadonlyArray<readonly [number, number]>;
  /** The lines a scroll may start at, ascending: 0, each card row's first line (a section's first row: its header line). */
  readonly rows: readonly number[];
  /** The card height of each shown stream, by its index in shownStreams (a click on a log line). */
  readonly heights?: readonly number[];
}

/**
 * The first body line to show so the focused span is in view, scrolled by whole rows (addendum: "The
 * sections scroll by whole rows"): the last row start at or above the span when it is above, else the
 * first row start that shows the span's end; never past the last row start that fills the body.
 */
export function rowScroll(grid: GridView, focus: number, current: number, height: number): number {
  const rows = grid.rows.length ? grid.rows : [0];
  const atOrBelow = (n: number): number => rows.filter((r) => r <= n).at(-1) ?? 0;
  const maxTop = atOrBelow(Math.max(0, grid.lines.length - height));
  let top = atOrBelow(Math.min(current, maxTop));
  const span = grid.spans[focus];
  if (span) {
    if (span[0] < top) top = atOrBelow(span[0]);
    else if (span[1] >= top + height) top = rows.find((r) => r <= span[0] && span[1] < r + height) ?? atOrBelow(span[0]);
  }
  return top;
}

/**
 * The first body line after `notches` wheel notches (+ down, - up) from `current`: by whole rows, as
 * the keys scroll; never past the last row start that fills the body.
 */
export function wheelScroll(grid: GridView, current: number, height: number, notches: number): number {
  const rows = grid.rows.length ? grid.rows : [0];
  const maxTop = rows.filter((r) => r <= Math.max(0, grid.lines.length - height)).at(-1) ?? 0;
  const last = Math.max(0, rows.indexOf(maxTop));
  const at = Math.max(0, rows.filter((r) => r <= current).length - 1);
  return rows[Math.max(0, Math.min(last, at + notches))] ?? 0;
}

/**
 * The stream to focus so `rowScroll` keeps the body at `top`: the focused one when it is in view, else
 * the first one that starts at or below `top` and ends in view, else the first one that starts there.
 */
export function focusInView(grid: GridView, focus: number, top: number, height: number): number {
  const inView = (sp: readonly [number, number] | undefined): boolean => sp !== undefined && sp[0] >= top && sp[1] < top + height;
  if (inView(grid.spans[focus])) return focus;
  const fits = grid.spans.findIndex(inView);
  if (fits >= 0) return fits;
  const starts = grid.spans.findIndex((sp) => sp !== undefined && sp[0] >= top);
  return starts >= 0 ? starts : focus;
}

/** The stream whose card is under a grid line and a 0-based column (a click), or -1. */
export function cardAt(grid: GridView, line: number, col: number, width: number): number {
  if (gridCols(width) === 1) return grid.spans.findIndex((sp) => sp !== undefined && line >= sp[0] && line <= sp[1]);
  // two columns: the column from `col` first, then that column's card of the clicked row; the cards of
  // one row share their first line, the left one first, and each keeps its own height (gridLines)
  const colW = Math.floor((width - 2) / 2);
  const k = col < colW ? 0 : col >= colW + 2 ? 1 : -1;
  if (k < 0) return -1;
  const start = Math.max(-1, ...grid.spans.map((sp) => (sp !== undefined && sp[0] <= line ? sp[0] : -1)));
  if (start < 0) return -1;
  const i = grid.spans.flatMap((sp, j) => (sp !== undefined && sp[0] === start ? [j] : []))[k];
  const sp = i === undefined ? undefined : grid.spans[i];
  return sp !== undefined && line <= sp[1] ? (i as number) : -1;
}

/** The zoomed body's first line and its last possible first line (the wheel and g G move between them). */
export function zoomWindow(x: Shown, v: DataViewState, nowMs: number, width: number, height: number): {first: number; max: number} {
  const h = x.stream;
  const room = Math.max(1, height - 2);
  const all = streamBody(h, v, nowMs, width - 2, room, true);
  const max = isLocked(x, v, nowMs) ? 0 : Math.max(0, all.length - room);
  return {first: v.follow && (h.kind === 'log' || h.kind === 'trace') ? max : Math.min(v.rowScroll, max), max};
}

/** A copy of the lanes whose histories no later record changes (pause: the reader changes them in place). */
export function freezeLanes(lanes: readonly LaneData[]): LaneData[] {
  const copyMap = <T,>(m: Map<string, T[]>): Map<string, T[]> => new Map([...m].map(([k, v]) => [k, v.map((x) => (typeof x === 'object' && x !== null ? {...x} : x))]));
  return lanes.map((l) => ({...l, streams: l.streams.map((h) => ({
    ...h, state: h.state ? {...h.state} : null, meta: h.meta ? {...h.meta} : null,
    points: copyMap(h.points), summary: copyMap(h.summary), logs: [...h.logs], alerts: [...h.alerts], pctl: [...h.pctl],
  }))}));
}

/**
 * The frozen lanes of a pause with the locks of the live ones: a stream that is protected now is protected
 * in the copy too. Only a lock comes in; nothing else changes. The same array when there is no new lock.
 */
export function withLocks(frozen: readonly LaneData[], live: readonly LaneData[]): readonly LaneData[] {
  let changed = false;
  const out = frozen.map((lane) => {
    const now = live.find((l) => l.lane === lane.lane);
    if (!now) return lane;
    return {...lane, streams: lane.streams.map((stream) => {
      if (protectionOf({lane, stream})?.cls === 'protected') return stream;
      // a stream that the live lane has no more: the mark of the lane still holds for it
      const p = protectionOf({lane: now, stream: now.streams.find((x) => x.id === stream.id) ?? stream});
      if (p?.cls !== 'protected') return stream;
      changed = true;
      return {...stream, protection: p};
    })};
  });
  return changed ? out : frozen;
}

/** The grid of the tab: All gets a header line per monitor; the cards sit one or two a row. */
export function gridLines(lanes: readonly LaneData[], v: DataViewState, nowMs: number, width: number, height: number): GridView {
  const t = effectiveTab(v.tab, lanes);
  const cols = gridCols(width);
  const colW = cols === 2 ? Math.floor((width - 2) / 2) : width;
  const lines: Line[] = [];
  const spans: Array<[number, number]> = [];
  const heights: number[] = [];
  const rows: number[] = [0];
  if (width < 60 && !v.embedded) lines.push([seg('pane narrow: Enter zooms a stream', 'amber')]);
  const shownLanes = lanes.filter((l) => t === 'all' || l.lane === t);
  if (!shownLanes.length) {
    lines.push([seg('no data yet: a monitor pushes with monitor.sh push (references/monitor/14-data-streams-the-data-pane.md)', 'grey')]);
    return {lines, spans, rows, heights};
  }
  let index = 0;
  for (const lane of shownLanes) {
    const sectionTop = lines.length;
    if (t === 'all') lines.push(cutLine([seg(`── ${laneHeader(lane)} ──`, lane.closed || lane.gone ? 'dim' : 'cyan', true)], width));
    const streams = order(lane.streams);
    if (!streams.length) lines.push([seg('  no streams yet', 'dim')]);
    for (let i = 0; i < streams.length; i += cols) {
      const row = streams.slice(i, i + cols);
      const tall = row.some((s) => s.kind === 'log' || s.kind === 'trace');
      const h = tall ? Math.max(6, Math.min(LOG_H, height - 2)) : Math.min(Math.max(...row.map(cardHeight)), Math.max(CARD_H, height - 2));
      const cards = row.map((s, k) => card({lane, stream: s}, v.focus === index + k, v, nowMs, colW, h));
      const rowH = Math.max(...cards.map((c) => c.length));
      const top = lines.length;
      rows.push(i === 0 ? sectionTop : top);
      for (let r = 0; r < rowH; r++) {
        lines.push(cols === 2 ? [...pad(cards[0]?.[r] ?? [], colW), seg('  '), ...cutLine(cards[1]?.[r] ?? [], colW)] : cutLine(cards[0]?.[r] ?? [], width));
      }
      row.forEach((s, k) => { spans[index + k] = [top, top + (cards[k]?.length ?? 1) - 1]; heights[index + k] = h; });
      index += row.length;
      lines.push([]);
    }
  }
  return {lines, spans, rows: [...new Set(rows)].sort((a, b) => a - b), heights};
}

/** The focused stream over the whole body: its title, then as many body lines as fit (g G move a log or table). */
export function zoomLines(x: Shown, v: DataViewState, nowMs: number, width: number, height: number): Line[] {
  const h = x.stream;
  const room = Math.max(1, height - 2);
  if (isLocked(x, v, nowMs)) return [lockLine(x, true, v, width), cutLine([seg('Esc back', 'dim')], width)];
  const all = streamBody(h, v, nowMs, width - 2, room, true);
  const max = Math.max(0, all.length - room);
  const first = v.follow && (h.kind === 'log' || h.kind === 'trace') ? max : Math.min(v.rowScroll, max);
  const title = cutLine([seg('▸ ', 'cyan', true), {text: streamTitle(h), bold: true, color: 'fg'}, seg(`  ${streamLabel(h, v, nowMs, x.lane.counts)}`, 'dim'),
    ...(classMark(x, v, nowMs) ? [seg(`  ${classMark(x, v, nowMs)}`, 'amber')] : [])], width);
  const tail = all.length > room ? [cutLine([seg(`lines ${first + 1}–${first + Math.min(room, all.length)} of ${all.length} · g G first, last · Esc back`, 'dim')], width)] : [cutLine([seg('Esc back', 'dim')], width)];
  return [title, ...all.slice(first, first + room).map((l) => [seg('  '), ...l]), ...tail];
}

export const windowLabel = (ms: number): string => WINDOWS.find((w) => w.ms === ms)?.label ?? 'all';

/** The status flags: window, level, follow, paused. */
export function flagsText(v: DataViewState, paused: boolean): string {
  return [`window ${windowLabel(v.windowMs)}`, `level ≥ ${v.minLevel}`, `follow ${v.follow ? 'on' : 'off'}`, ...(paused ? ['paused'] : []), ...(v.filter ? [`/ ${v.filter}`] : [])].join(' · ');
}

export const DATA_KEYS: readonly (readonly [string, string])[] = [
  ['j k ↑ ↓', 'focus the next or previous stream'],
  ['1-9', 'focus stream N (in All, over every monitor)'],
  ['Tab Shift+Tab [ ]', 'the next or previous tab (All, then one tab per monitor)'],
  ['0', 'the All tab'],
  ['Enter / Esc', 'zoom the focused stream (a log: [see all]) / back to the grid'],
  ['w', 'time window: 5m, 1h, 24h, all in memory'],
  ['J K h', 'command times (pctl): the next or previous row, the window (last hour, since the start)'],
  ['p', 'pause redraws (records still arrive)'],
  ['/ L F', 'log: filter text, lowest level, follow on or off'],
  ['g G', 'zoomed log or table: first or last row'],
  ['r', 'reveal the focused protected stream for 5 minutes (r again locks it)'],
  ['Esc D x', 'close the pane (Esc first leaves the filter input, a zoomed stream or this help)'],
  ['click', 'a tab: show it; a stream: focus it, then zoom it; a log line: expand or collapse it; [see all]: zoom the log; [report]: open the file'],
  ['wheel', 'scroll the grid by rows, a zoomed log or table by lines'],
  ['?', 'this help'],
];

export function helpLines(width: number): Line[] {
  const kw = Math.max(...DATA_KEYS.map(([k]) => k.length));
  return [[seg('Keys of the data pane', 'fg', true)], [], ...DATA_KEYS.map(([k, what]) => cutLine([seg(k.padEnd(kw), 'cyan'), seg('  '), seg(what)], width)), [], [seg('? or Esc: back', 'dim')]];
}

export const TEXT_KIND_SET = new Set<string>(TEXT_KINDS);
