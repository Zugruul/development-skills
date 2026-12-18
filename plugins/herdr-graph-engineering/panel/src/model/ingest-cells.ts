// The INGESTION group as a one-line table in terminal cells: column titles under the header, one
// line per ingest lane, and the [stop] and x (close) marks at the right end, as on a monitor row.
// Pure: the rows, the row view and the click test read the same columns, so a click on a mark
// always hits what is drawn. The cells' text is data: model/ingest.ts.

import {fit} from './derive.js';
import {checkText} from './monitor.js';
import {fedText} from './ingest.js';
import type {Lane} from './types.js';

/** The lead of an ingest line: its fold caret and a space (one arrow, as a lane row). */
const LEAD = 2;
const BUF_W = 6;
const TODAY_W = 6;
const FED_W = 18;
const FETCH_W = 7;
/** The marks at the right end: " [stop] x". */
const MARKS = ' [stop] x';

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
  const body = `${folded ? '▸' : '▾'} ` + cell(l.lane, c.name) + cell(buf, c.buf) + cell(String(g?.today ?? 0), c.today)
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
