// The chart streams of the data pane as data (plan section 3, slice S3): the window's columns of each
// series (the raw points where they cover the window, else the 1-minute summary), downsampled to a
// number of columns with min and max per bucket so a spike stays visible, the gaps bridged, and the
// y range. Pure: a stream history in, columns out. model/charts-cells.ts draws them.

import {rawCovers, type StreamHistory, type StreamKind} from './stream-history.js';

export const CHART_KINDS: ReadonlySet<StreamKind | 'unknown'> = new Set(['line', 'spark', 'scatter', 'heatmap', 'bar', 'gauge']);
/** asciichart draws at most this many series in one chart. */
export const LINE_SERIES_MAX = 4;

/** One column of a series: its time, and the min, max and last value of the points in it (NaN: none). */
export interface Col { readonly ts: number; readonly min: number; readonly max: number; readonly last: number }

export interface WindowData {
  /** raw points, the 1-minute summary, or no point in the window. */
  readonly from: 'raw' | 'summary' | 'none';
  readonly series: Map<string, Col[]>;
  readonly t0: number;
  readonly t1: number;
}

/** The columns of a time window: raw points where they cover it (stream-history.ts rawCovers), else the summary. */
export function windowData(h: StreamHistory, windowMs: number, nowMs: number): WindowData {
  const from = nowMs - windowMs;
  const raw = rawCovers(h, windowMs, nowMs);
  const series = new Map<string, Col[]>();
  if (raw) {
    for (const [k, pts] of h.points) {
      const cols = pts.filter((p) => !(p.ts < from)).map((p) => ({ts: p.ts, min: p.y, max: p.y, last: p.y}));
      if (cols.length) series.set(k, cols);
    }
  } else {
    for (const [k, sum] of h.summary) {
      const cols = sum.filter((b) => !((b.minute + 1) * 60_000 <= from)).map((b) => ({ts: b.minute * 60_000, min: b.min, max: b.max, last: b.last}));
      if (cols.length) series.set(k, cols);
    }
  }
  let t0 = Number.POSITIVE_INFINITY;
  let t1 = Number.NEGATIVE_INFINITY;
  for (const cols of series.values()) for (const c of cols) { t0 = Math.min(t0, c.ts); t1 = Math.max(t1, c.ts); }
  if (!series.size) return {from: 'none', series, t0: nowMs, t1: nowMs};
  return {from: raw ? 'raw' : 'summary', series, t0, t1};
}

const GAP: Col = {ts: 0, min: Number.NaN, max: Number.NaN, last: Number.NaN};

/** n columns of equal time from t0 to t1: min and max of each, the last value; an empty column is a gap (NaN). */
export function downsample(cols: readonly Col[], n: number, t0: number, t1: number): Col[] {
  const count = Math.max(1, Math.floor(n));
  const span = t1 - t0;
  const out: Array<{ts: number; min: number; max: number; last: number}> = Array.from({length: count}, (_, i) => ({...GAP, ts: t0 + (span * i) / count}));
  for (const c of cols) {
    const i = span > 0 ? Math.min(count - 1, Math.max(0, Math.floor(((c.ts - t0) / span) * count))) : 0;
    const b = out[i];
    if (!b) continue;
    if (Number.isNaN(b.last)) { b.min = c.min; b.max = c.max; } else { b.min = Math.min(b.min, c.min); b.max = Math.max(b.max, c.max); }
    b.last = c.last;
  }
  return out;
}

/**
 * One value a column for a line: the min or the max, whichever lies farther from the value before, so a
 * rising line takes the max, a falling one the min, and a spike or a dip in a column is drawn. NaN: a gap.
 */
export function linePick(cols: readonly Col[]): number[] {
  let prev = Number.NaN;
  return cols.map((c) => {
    if (Number.isNaN(c.last)) return Number.NaN;
    const ref = Number.isNaN(prev) ? c.last : prev;
    const v = c.max - ref >= ref - c.min ? c.max : c.min;
    prev = v;
    return v;
  });
}

/** The median time between two neighbouring points of the columns (0 for fewer than 2). */
export function medianStep(cols: readonly Col[]): number {
  const steps: number[] = [];
  for (let i = 1; i < cols.length; i++) { const d = (cols[i]?.ts ?? 0) - (cols[i - 1]?.ts ?? 0); if (d > 0) steps.push(d); }
  steps.sort((a, b) => a - b);
  return steps[Math.floor(steps.length / 2)] ?? 0;
}

/**
 * Tells a real gap from an empty column: points do not arrive on an exact clock, so equal time columns
 * leave some empty while their neighbours hold two. An empty run between two filled columns that spans
 * no more than 2 × the series' median step is bridged (its value runs straight from one neighbour to the
 * other); a longer run stays a gap (NaN). Leading and trailing empty columns stay empty.
 */
export function bridge(buckets: readonly Col[], t0: number, t1: number, step: number): Col[] {
  const out = [...buckets];
  const w = buckets.length ? (t1 - t0) / buckets.length : 0;
  let i = 0;
  while (i < out.length) {
    if (!Number.isNaN(out[i]?.last ?? Number.NaN)) { i++; continue; }
    let j = i;
    while (j < out.length && Number.isNaN(out[j]?.last ?? Number.NaN)) j++;
    const left = out[i - 1];
    const right = out[j];
    if (left && right && (j - i) * w <= 2 * step) {
      for (let k = i; k < j; k++) {
        const v = left.last + ((right.last - left.last) * (k - i + 1)) / (j - i + 1);
        out[k] = {ts: out[k]?.ts ?? 0, min: v, max: v, last: v};
      }
    }
    i = j;
  }
  return out;
}

/** downsample, then bridge the empty columns that are no real gap (line, braille line, spark). */
export const joined = (cols: readonly Col[], n: number, t0: number, t1: number): Col[] => bridge(downsample(cols, n, t0, t1), t0, t1, medianStep(cols));

export const isObj = (v: unknown): v is Record<string, unknown> => typeof v === 'object' && v !== null && !Array.isArray(v);

/** The y range of the values, widened by meta.y; a flat range is opened by 1 each way. */
export function yRange(values: readonly number[], h: StreamHistory): [number, number] {
  let lo = Number.POSITIVE_INFINITY;
  let hi = Number.NEGATIVE_INFINITY;
  for (const v of values) if (Number.isFinite(v)) { lo = Math.min(lo, v); hi = Math.max(hi, v); }
  const y = isObj(h.meta?.['y']) ? h.meta['y'] : {};
  if (typeof y['min'] === 'number' && Number.isFinite(y['min'])) lo = Math.min(lo, y['min']);
  if (typeof y['max'] === 'number' && Number.isFinite(y['max'])) hi = Math.max(hi, y['max']);
  if (hi === lo) { lo -= 1; hi += 1; }
  return [lo, hi];
}

/** A count as shown: 1,234 for an integer, else 6 significant digits. */
export const count = (v: number): string => (Number.isInteger(v) ? v.toLocaleString('en-US') : String(Number(v.toPrecision(6))));
