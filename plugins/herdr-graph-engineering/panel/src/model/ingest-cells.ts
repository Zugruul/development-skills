// The INGESTION group as a one-line table in terminal cells: column titles under the header, one
// line per ingest lane, and the x (close) mark at the right end; [stop] is in the lane's detail view
// (the board's header, model/ingest-board-cells.ts), away from the fetch time.
// Pure: the rows, the row view and the click test read the same columns, so a click on a mark
// always hits what is drawn. The cells' text is data: model/ingest.ts.

import {fit} from './derive.js';
import {checkText} from './monitor.js';
import type {Lane} from './types.js';

/** The lead of an ingest line: its fold caret and a space (one arrow, as a lane row). */
const LEAD = 2;
const BUF_W = 6;
const FETCH_W = 7;
/** The mark at the right end: " x". */
const MARKS = ' x';

export interface IngestCols {
  readonly name: number;
  readonly buf: number;
  readonly fetch: number;
}

/** The column widths at a list width; the name takes what is left (at least 4). */
export function ingestCols(width: number): IngestCols {
  return {name: Math.max(4, width - LEAD - BUF_W - FETCH_W - MARKS.length), buf: BUF_W, fetch: FETCH_W};
}

const cell = (text: string, w: number): string => fit(text, w - 1).padEnd(w);

/** The column titles of the INGESTION header line, at their columns (the header draws its title over the start). */
export function ingestHead(width: number): string {
  const c = ingestCols(width);
  return ' '.repeat(LEAD) + ' '.repeat(c.name) + cell('buf', c.buf) + cell('fetch', c.fetch);
}

export interface IngestLine {
  readonly text: string;
  /** The columns of each cell, for the row view's colours. */
  readonly name: readonly [number, number];
  readonly buf: readonly [number, number];
  readonly fed: readonly [number, number];
  readonly fetch: readonly [number, number];
  /** x at close. */
  readonly close: number;
}

/** One ingest line at a list width, with the columns of its cells and of its x mark. */
export function ingestLine(l: Lane, folded: boolean, width: number): IngestLine {
  const c = ingestCols(width);
  const g = l.ingest;
  const fetch = checkText(g?.last_fetch ?? null) + (g?.error ? '!' : '');
  const buf = g ? `${g.buffer.count}/${g.buffer.size}` : '';
  const body = `${folded ? '▸' : '▾'} ` + cell(l.lane, c.name) + cell(buf, c.buf) + cell(fetch, c.fetch);
  const room = Math.max(0, width - MARKS.length);
  const text = fit(body.trimEnd(), room).padEnd(room) + MARKS;
  const at = (from: number, w: number): readonly [number, number] => [Math.min(from, room), Math.min(from + w, room)];
  let x = LEAD;
  const name = at(x, c.name); x += c.name;
  const bufAt = at(x, c.buf); x += c.buf;
  // the fed cell moved to the unfolded lines (option C): an empty range keeps the row view's colours simple
  const fed = at(x, 0);
  const fetchAt = at(x, c.fetch);
  return {text, name, buf: bufAt, fed, fetch: fetchAt, close: width - 1};
}
