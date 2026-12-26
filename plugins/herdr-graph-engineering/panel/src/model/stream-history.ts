// One data stream in memory (plan section 3, "History in memory"): what the data pane keeps of a
// stream folder s/<id>/ (meta.json, state.json, old.jsonl, active.jsonl; references/monitor.md, "Data
// streams"). The reader (source/stream-reader.ts) feeds it one record at a time; the views read it.
// Kept: the last 2,000 raw points a series and a 1-minute summary of 1,440 buckets (24 h); the last
// 2,000 log lines or spans; the last 50 alerts; the last 500 checks of a pctl stream; the latest state (state.json itself). A reader ignores
// unknown fields and skips unknown record types (schema v1).

import {cleanText} from './clean.js';
import {platform} from '../platform/index.js';
import {parsePctl, PCTL_MAX, type PctlCheck} from './pctl.js';

export const RAW_MAX = 2000;
export const SUMMARY_MAX = 1440;
export const LOG_MAX = 2000;
export const ALERT_MAX = 50;
/** One record line, meta.json and state.json: larger is skipped (the writer's cap). */
export const LINE_MAX = 4096;

export const KINDS = ['line', 'bar', 'spark', 'scatter', 'heatmap', 'gauge', 'log', 'trace', 'table', 'kv', 'md', 'progress', 'alert', 'frame', 'pctl'] as const;
export type StreamKind = (typeof KINDS)[number];
/** The kinds this pane draws as text (slice S2); the chart kinds are drawn by model/charts-cells.ts (S3). */
export const TEXT_KINDS: readonly StreamKind[] = ['kv', 'table', 'log', 'md', 'progress', 'alert'];

const STATE_TYPES = new Set(['table', 'kv', 'bar', 'gauge', 'progress', 'md', 'frame']);
const KIND_OF_TYPE: Readonly<Record<string, StreamKind>> = {
  pt: 'line', pts: 'line', cell: 'heatmap', log: 'log', span: 'trace', alert: 'alert',
  table: 'table', kv: 'kv', bar: 'bar', gauge: 'gauge', progress: 'progress', md: 'md', frame: 'frame', pctl: 'pctl',
};

/** A raw point; a heatmap cell keeps its column label x. */
export interface Point { readonly ts: number; readonly y: number; readonly x?: string }
export interface Bucket { readonly minute: number; min: number; max: number; last: number }
export interface LogEntry { readonly ts: number; readonly level: string; readonly src: string; readonly msg: string }
export interface AlertEntry { readonly ts: number; readonly tone: string; readonly text: string }

export interface StreamHistory {
  readonly id: string;
  /** meta.kind, else the kind of state.json's type, else of the first appended record. */
  kind: StreamKind | 'unknown';
  title: string;
  unit: string;
  /** meta.created (epoch ms), else null: the grid orders streams by it. */
  created: number | null;
  meta: Record<string, unknown> | null;
  state: Record<string, unknown> | null;
  stateTs: number | null;
  points: Map<string, Point[]>;
  summary: Map<string, Bucket[]>;
  pointTotal: number;
  logs: LogEntry[];
  /** Log lines (or spans) read in all, also those no longer in memory. */
  logTotal: number;
  alerts: AlertEntry[];
  alertTotal: number;
  /** The checks of a pctl stream (model/pctl.ts), oldest first: the last 500. */
  pctl: PctlCheck[];
  /** Lines that did not parse, or were over 4 KiB. */
  skipped: number;
  /** Set when data the pane had read was deleted on disk (eviction, age, a drop). */
  deleted: 'deleted' | null;
  /** The data rules class (class.json of a marked lane's stream, references/data-rules.md): null when none. lane: the creation time of the lane that wrote it. */
  protection?: {readonly cls: 'protected' | 'released'; readonly tags: readonly string[]; readonly lane?: string} | null;
  /** The stream folder is gone (monitor.sh streams --drop, the engine): its history stays, labelled. */
  gone: boolean;
  /** The newest record time (epoch ms). */
  updated: number | null;
  /** Bumped on every change, so a view can tell an old history from a new one. */
  version: number;
  /** Its open scan has not finished yet: the card says "loading <id>…" (plan section 3). */
  loading?: boolean;
}

export function emptyHistory(id: string): StreamHistory {
  return {id, kind: 'unknown', title: id, unit: '', created: null, meta: null, state: null, stateTs: null,
    points: new Map(), summary: new Map(), pointTotal: 0, logs: [], logTotal: 0, alerts: [], alertTotal: 0, pctl: [],
    skipped: 0, deleted: null, gone: false, updated: null, version: 0, protection: null};
}

const isObj = (v: unknown): v is Record<string, unknown> => typeof v === 'object' && v !== null && !Array.isArray(v);
const str = (v: unknown, max = 512): string => (typeof v === 'string' ? cleanText(stripEscapes(v)).replace(/\n/g, ' ').slice(0, max) : typeof v === 'number' && Number.isFinite(v) ? String(v) : '');
const num = (v: unknown): number | null => (typeof v === 'number' && Number.isFinite(v) ? v : null);

/** Whole escape sequences out (CSI, OSC, DCS, SOS, PM, APC, two-character ESC x), before cleanText. The writer already did this; the reader does it again. */
export function stripEscapes(s: string): string {
  if (!/[\x1b\x9b\x90\x9d\x98\x9e\x9f]/.test(s)) return s;
  return s
    .replace(/(\x1b\[|\x9b)[0-?]*[ -/]*[@-~]?/g, '')
    .replace(/(\x1b[\]PX^_]|[\x90\x9d\x98\x9e\x9f])[\s\S]*?(\x07|\x1b\\|\x9c|$)/g, '')
    .replace(/\x1b[ -~]?/g, '');
}

/** A record time: epoch ms, or an RFC 3339 text; anything else is null. */
export function timeOf(v: unknown): number | null {
  if (typeof v === 'number' && Number.isFinite(v)) return v;
  if (typeof v === 'string') {
    const t = Date.parse(v);
    return Number.isFinite(t) ? t : null;
  }
  return null;
}

const kindOk = (k: unknown): k is StreamKind => typeof k === 'string' && (KINDS as readonly string[]).includes(k);

/** The tags of a mark or a class, clean; anything else: none. */
export const tagsOf = (v: unknown): string[] =>
  (Array.isArray(v) ? v : []).filter((t): t is string => typeof t === 'string').map((t) => str(t, 32)).slice(0, 8);

/** One lane of a name: open (rank 2), closed (1) or cleared (0). tags: its data mark, null for none ([]: a mark whose tags are not known). */
export interface LaneOfName {
  readonly rank: 0 | 1 | 2;
  /** Its creation time as its file has it; null: not known. */
  readonly created: string | null;
  readonly tags: readonly string[] | null;
}
/** Every lane of a name (source/lane-marks.ts). The scripts hold the same rule (scripts/src/stream.sh, STREAM_LOCK_JQ); one table of cases runs against both (tests/fixtures/stream-lock.json). */
export interface LaneMark { readonly lanes: readonly LaneOfName[] }

/**
 * The tags of the mark that holds for a stream made at `created`; null: no mark. It is the mark of the open
 * lane, and of the lane the stream was made in: the last one of the name made before it. When that lane is
 * not known, every mark of the name counts; with no lane of the name at all, the stream is not known to be free.
 */
export function markFor(m: LaneMark | null | undefined, created: number | null): readonly string[] | null {
  if (!m) return null;
  if (!m.lanes.length) return [];
  const lanes = m.lanes.map((l) => ({...l, at: timeOf(l.created)}));
  const from = created === null ? null : lanes.filter((l) => l.at !== null && l.at <= created)
    .reduce<(typeof lanes)[number] | null>((a, b) => (a && ((a.at ?? 0) > (b.at ?? 0) || (a.at === b.at && a.rank >= b.rank)) ? a : b), null);
  const marks = lanes.filter((l) => l.tags && (l.rank === 2 || !from || l.at === from.at || (l.at === null && l.rank >= from.rank)));
  return marks.length ? [...new Set(marks.flatMap((l) => l.tags ?? []))].sort() : null;
}

/** The creation time of the last lane of the name, the one whose releases hold; null: not known. */
export function holderOf(m: LaneMark | null | undefined): string | null {
  const top = Math.max(...(m?.lanes ?? []).map((l) => l.rank));
  const last = (m?.lanes ?? []).filter((l) => l.rank === top).map((l) => ({id: l.created, at: timeOf(l.created)}));
  if (last.some((l) => l.at === null)) return null;
  return last.reduce<(typeof last)[number] | null>((a, b) => (a && (a.at ?? 0) >= (b.at ?? 0) ? a : b), null)?.id ?? null;
}

/**
 * The data rules class of the stream (class.json), with the lane's tags and the lane that wrote it. Null:
 * there is no file, so no class. Only a marked lane's push makes the file: a content that is no class (an
 * empty object for a file that could not be read) is protected.
 */
export function applyClass(h: StreamHistory, c: Record<string, unknown> | null): void {
  const next = c ? {cls: c['class'] === 'released' ? 'released' : 'protected', tags: tagsOf(c['tags']), ...(typeof c['lane'] === 'string' ? {lane: c['lane']} : {})} as const : null;
  if (JSON.stringify(next) === JSON.stringify(h.protection ?? null)) return;
  h.protection = next;
  h.version++;
}

/** meta.json's record replaces the meta: kind, title, unit, created. */
export function applyMeta(h: StreamHistory, m: Record<string, unknown>): void {
  h.meta = m;
  if (kindOk(m['kind'])) h.kind = m['kind'];
  h.title = str(m['title'], 128) || h.id;
  h.unit = str(m['unit'], 32);
  h.created = timeOf(m['created']);
  h.version++;
}

/** state.json's record replaces the state (the last record wins); it sets the kind when no meta did. */
export function applyState(h: StreamHistory, s: Record<string, unknown>): void {
  const t = typeof s['t'] === 'string' ? s['t'] : '';
  if (!STATE_TYPES.has(t)) return;
  h.state = s;
  h.stateTs = timeOf(s['ts']);
  if (h.kind === 'unknown') h.kind = KIND_OF_TYPE[t] ?? 'unknown';
  if (h.stateTs !== null) h.updated = Math.max(h.updated ?? 0, h.stateTs);
  h.version++;
}

function addPoint(h: StreamHistory, series: string, ts: number, y: number, x?: string): void {
  let raw = h.points.get(series);
  if (!raw) { raw = []; h.points.set(series, raw); }
  raw.push(x === undefined ? {ts, y} : {ts, y, x});
  if (raw.length > RAW_MAX) raw.splice(0, raw.length - RAW_MAX);
  let sum = h.summary.get(series);
  if (!sum) { sum = []; h.summary.set(series, sum); }
  const minute = Math.floor(ts / 60_000);
  const last = sum[sum.length - 1];
  if (last && last.minute === minute) {
    last.min = Math.min(last.min, y);
    last.max = Math.max(last.max, y);
    last.last = y;
  } else if (!last || minute > last.minute) {
    sum.push({minute, min: y, max: y, last: y});
    if (sum.length > SUMMARY_MAX) sum.splice(0, sum.length - SUMMARY_MAX);
  }
  h.pointTotal++;
}

/** One appended record (a parsed line of old.jsonl or active.jsonl). Unknown types are skipped. */
export function applyRecord(h: StreamHistory, r: Record<string, unknown>): void {
  const t = typeof r['t'] === 'string' ? r['t'] : '';
  if (t === 'meta') { applyMeta(h, r); return; }
  if (STATE_TYPES.has(t)) { applyState(h, r); return; }
  const ts = timeOf(r['ts']) ?? Date.now();
  switch (t) {
    case 'pt': {
      const y = num(r['y']);
      if (y === null) return;
      addPoint(h, str(r['s'], 64) || 'value', ts, y);
      break;
    }
    case 'pts': {
      if (!isObj(r['y'])) return;
      for (const [s, v] of Object.entries(r['y'])) { const y = num(v); if (y !== null) addPoint(h, str(s, 64), ts, y); }
      break;
    }
    case 'cell': {
      const v = num(r['v']);
      if (v !== null) addPoint(h, `${str(r['yk'], 64)}`, ts, v, str(r['x'], 128));
      break;
    }
    case 'log':
    case 'span': {
      const msg = t === 'log' ? str(r['msg']) : `${str(r['name'], 128)} ${str(r['status'], 16)}`.trim();
      h.logs.push({ts, level: str(r['level'], 16).toLowerCase() || 'info', src: str(r['src'], 32), msg});
      if (h.logs.length > LOG_MAX) h.logs.splice(0, h.logs.length - LOG_MAX);
      h.logTotal++;
      break;
    }
    case 'alert': {
      h.alerts.push({ts, tone: str(r['tone'], 16) || 'amber', text: str(r['text'])});
      if (h.alerts.length > ALERT_MAX) h.alerts.splice(0, h.alerts.length - ALERT_MAX);
      h.alertTotal++;
      break;
    }
    case 'pctl': {
      const c = parsePctl(r, ts);
      if (!c) return;
      h.pctl.push(c);
      if (h.pctl.length > PCTL_MAX) h.pctl.splice(0, h.pctl.length - PCTL_MAX);
      break;
    }
    default: return;
  }
  if (h.kind === 'unknown') h.kind = KIND_OF_TYPE[t] ?? 'unknown';
  h.updated = Math.max(h.updated ?? 0, ts);
  h.version++;
}

/** Parses one line; a line over 4 KiB or one that is no JSON object is skipped and counted. */
export function applyLine(h: StreamHistory, line: string): void {
  if (line === '') return;
  if (platform().utf8Bytes(line) > LINE_MAX) { h.skipped++; return; }
  let v: unknown;
  try { v = JSON.parse(line); } catch { h.skipped++; return; }
  if (!isObj(v)) { h.skipped++; return; }
  applyRecord(h, v);
}

/** A history from records, for tests and the mock: meta, state, then the appended records. */
export function historyFrom(id: string, meta: Record<string, unknown> | null, state: Record<string, unknown> | null, appended: readonly object[]): StreamHistory {
  const h = emptyHistory(id);
  if (meta) applyMeta(h, meta);
  if (state) applyState(h, state);
  for (const r of appended) applyRecord(h, r as Record<string, unknown>);
  return h;
}

/** HH:MM of a time, in the local time zone. */
export const hhmm = (ms: number): string => new Date(ms).toTimeString().slice(0, 5);
const count = (n: number): string => n.toLocaleString('en-US');

/** A log or trace stream's cover: "2,000 of 9,850 lines in memory · older: monitor.sh streams --show". */
export function logLabel(h: StreamHistory): string {
  const what = h.kind === 'trace' ? 'spans' : 'lines';
  if (h.logTotal > h.logs.length) return `${count(h.logs.length)} of ${count(h.logTotal)} ${what} in memory · older: monitor.sh streams --show`;
  return `${count(h.logs.length)} ${what}`;
}

/** A state stream's time: "as of 15:51". */
export function stateLabel(h: StreamHistory): string {
  return h.stateTs === null ? 'no time' : `as of ${hhmm(h.stateTs)}`;
}

/** The counters of counts.json for one stream (display only). */
export interface StreamCounts { readonly dropped?: number; readonly evicted?: number; readonly deleted_by_age?: number }

/** What deleted older data: the lane cap (eviction), the age, or unknown. Empty when nothing was deleted. */
export function deletedLabel(h: StreamHistory, c: StreamCounts | undefined): string {
  if (!h.deleted && !h.gone) return '';
  if (h.gone) return 'stream deleted';
  if ((c?.evicted ?? 0) > 0) return 'older data deleted (lane cap)';
  if ((c?.deleted_by_age ?? 0) > 0) return 'older data deleted (age)';
  return 'older data deleted';
}

export const WINDOWS: readonly {readonly label: string; readonly ms: number}[] = [
  {label: '5m', ms: 5 * 60_000}, {label: '1h', ms: 3_600_000}, {label: '24h', ms: 86_400_000}, {label: 'all', ms: Number.POSITIVE_INFINITY},
];
const windowName = (ms: number): string => WINDOWS.find((w) => w.ms === ms)?.label ?? `${Math.round(ms / 60_000)}m`;

/**
 * Raw points cover a time window when nothing older than the oldest raw point was dropped from it: the
 * window starts after the oldest raw point, or no point was dropped at all. The label and the charts
 * (model/charts.ts) both use this rule, so a chart draws what its label names.
 */
export function rawCovers(h: StreamHistory, windowMs: number, nowMs: number): boolean {
  let rawFrom = Number.POSITIVE_INFINITY;
  for (const raw of h.points.values()) rawFrom = Math.min(rawFrom, raw[0]?.ts ?? Number.POSITIVE_INFINITY);
  return nowMs - windowMs >= rawFrom || h.pointTotal <= RAW_MAX * Math.max(1, h.points.size);
}

/** A chart stream's cover for a time window: raw points where they cover it, else the 1-minute summary. */
export function pointLabel(h: StreamHistory, windowMs: number, nowMs: number): string {
  let rawFrom = Number.POSITIVE_INFINITY;
  let sumFrom = Number.POSITIVE_INFINITY;
  for (const raw of h.points.values()) rawFrom = Math.min(rawFrom, raw[0]?.ts ?? Number.POSITIVE_INFINITY);
  for (const sum of h.summary.values()) sumFrom = Math.min(sumFrom, (sum[0]?.minute ?? Number.POSITIVE_INFINITY) * 60_000);
  const name = windowName(windowMs);
  if (!Number.isFinite(rawFrom)) return `${name} · no points`;
  if (rawCovers(h, windowMs, nowMs)) return `${name} · raw`;
  return `${name} · 1-min summary from ${hhmm(sumFrom)}`;
}
