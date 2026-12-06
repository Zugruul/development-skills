// The INGESTION group (references/ingest.md, the approved preview): a one-line table per ingest
// lane under its source group (github, jira, clickup, then custom source slugs), column titles under
// the header: name, buffer fill, items consumed today, the lane it fed, the last fetch; and the
// [stop] and x (close) marks at the right end, as on a monitor row. Pure: the rows, the row view
// and the click test read the same columns, so a click on a mark always hits what is drawn.

import {fit} from './derive.js';
import {checkText} from './monitor.js';
import type {Lane} from './types.js';

/** The lead of an ingest line: its caret, a space, the ingest mark and a space. */
const LEAD = 4;
const BUF_W = 6;
const TODAY_W = 6;
const FED_W = 18;
const FETCH_W = 7;
/** The marks at the right end: " [stop] x". */
const MARKS = ' [stop] x';
/** The source groups shown first, in this order; custom source slugs follow, sorted. */
const SOURCE_ORDER: readonly string[] = ['github', 'jira', 'clickup'];

export interface IngestCols {
  readonly name: number;
  readonly buf: number;
  readonly today: number;
  readonly fed: number;
  readonly fetch: number;
}

/** The column widths at a list width; the name takes what is left (at least 4). */
export function ingestCols(width: number): IngestCols {
  return {name: Math.max(4, width - LEAD - BUF_W - TODAY_W - FED_W - FETCH_W - MARKS.length), buf: BUF_W, today: TODAY_W, fed: FED_W, fetch: FETCH_W};
}

const cell = (text: string, w: number): string => fit(text, w - 1).padEnd(w);

/** The column titles under the INGESTION header. */
export function ingestHead(width: number): string {
  const c = ingestCols(width);
  return ' '.repeat(LEAD) + cell('name / scope', c.name) + cell('buf', c.buf) + cell('today', c.today) + cell('fed', c.fed) + cell('fetch', c.fetch);
}

/** The rank of a source slug: the three presets first, then the rest by name. */
export function sourceRank(source: string): number {
  const i = SOURCE_ORDER.indexOf(source);
  return i < 0 ? SOURCE_ORDER.length : i;
}

/** The ingest lanes of the group in display order: by source group, then by name. */
export function ingestOrder(lanes: readonly Lane[]): Lane[] {
  const src = (l: Lane): string => l.ingest?.source ?? '';
  return [...lanes].sort((a, b) => sourceRank(src(a)) - sourceRank(src(b)) || src(a).localeCompare(src(b)) || a.lane.localeCompare(b.lane));
}

/** The "fed" cell: the open proposal, else the lanes it fed, else "-". */
export function fedText(l: Lane): string {
  const g = l.ingest;
  if (!g) return '';
  if (g.proposal) return '1 waits in NEEDS';
  if (!g.fed.length) return '-';
  return g.fed.length === 1 ? (g.fed[0]?.lane ?? '-') : `${g.fed[0]?.lane ?? ''} +${g.fed.length - 1}`;
}

/** The tone of the buffer cell: red while the fetch fails, amber below refill-below, else normal. */
export function bufferTone(l: Lane): 'red' | 'amber' | 'normal' {
  const g = l.ingest;
  if (!g) return 'normal';
  if (g.error) return 'red';
  return g.buffer.count < g.buffer.refill_below ? 'amber' : 'normal';
}

export interface IngestLine {
  readonly text: string;
  /** The columns of each cell, for the row view's colours. */
  readonly name: readonly [number, number];
  readonly buf: readonly [number, number];
  readonly fed: readonly [number, number];
  readonly fetch: readonly [number, number];
  /** [stop] from stop up to stopTo (not included), x at close. */
  readonly stop: number;
  readonly stopTo: number;
  readonly close: number;
}

/** One ingest line at a list width, with the columns of its cells and of its [stop] and x marks. */
export function ingestLine(l: Lane, folded: boolean, width: number): IngestLine {
  const c = ingestCols(width);
  const g = l.ingest;
  const fetch = checkText(g?.last_fetch ?? null) + (g?.error ? '!' : '');
  const buf = g ? `${g.buffer.count}/${g.buffer.size}` : '';
  const body = `${folded ? '▸' : '▾'} ↓ ` + cell(l.lane, c.name) + cell(buf, c.buf) + cell(String(g?.today ?? 0), c.today)
    + cell(fedText(l), c.fed) + cell(fetch, c.fetch);
  const room = Math.max(0, width - MARKS.length);
  const text = fit(body.trimEnd(), room).padEnd(room) + MARKS;
  const at = (from: number, w: number): readonly [number, number] => [Math.min(from, room), Math.min(from + w, room)];
  let x = LEAD;
  const name = at(x, c.name); x += c.name;
  const bufAt = at(x, c.buf); x += c.buf + c.today;
  const fed = at(x, c.fed); x += c.fed;
  const fetchAt = at(x, c.fetch);
  return {text, name, buf: bufAt, fed, fetch: fetchAt, stop: width - 8, stopTo: width - 2, close: width - 1};
}

/** The scope line under an ingest row: what it reads (scope and query). */
export function scopeText(l: Lane): string {
  const g = l.ingest;
  if (!g) return '';
  const what = [g.scope, g.query].filter((s) => s !== '').join(' · ');
  return what || `${g.source}/${g.instance}`;
}

/** The red error line of a failing ingest lane, or "". */
export function errorText(l: Lane): string {
  const e = l.ingest?.error;
  if (!e) return '';
  return `✗ ${e.text} · ${e.fails} fail${e.fails === 1 ? '' : 's'} · next ${checkText(l.ingest?.next_fetch ?? null)}`;
}

/** The row facts of an ingest lane in one line, for one shown outside its group (NEEDS YOU, DONE). */
export function ingestSummary(l: Lane): string {
  const g = l.ingest;
  if (!g) return '';
  return `↓ ingesting ${g.source}/${g.instance}: buffer ${g.buffer.count}/${g.buffer.size} · today ${g.today} · mode ${g.mode}`
    + (g.proposal ? ` · proposes ${g.proposal.id}` : '') + (g.stopped ? ' · stopped by the user' : '');
}

/** A lane the panel can stop or close as an ingest lane: pattern ingest, in INGESTION or DONE, also under NEEDS YOU. */
export function closableIngest(l: Lane): boolean {
  if (l.pattern_name !== 'ingest') return false;
  const where = l.section === 'needs' ? (l.base_section ?? l.state ?? '') : l.section;
  return where === 'ingestion' || where === 'monitoring' || where === 'done';
}
