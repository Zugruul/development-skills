// The chart kinds of the data pane (plan section 3, slice S3), drawn as lines of coloured text:
//   - line: asciichart (one or more series, at most 4), y labels, the time axis below; or the braille style
//   - scatter: braille dots
//   - spark: one row a series
//   - bar: horizontal bars by category (state)
//   - gauge (and progress): one meter line, its tone from meta.thresholds (state)
//   - heatmap: a row per key, a column per x
// Every look choice comes from model/chart-style.ts. Pure: a stream history in, lines out.
// Draw: the window's raw points where they cover it, else the 1-minute summary; then downsampled to the
// chart width with min and max per bucket, so a spike stays visible.

import asciichart from 'asciichart';
import {axisFormat, formatTime, formatY, seriesColor, styleOf, thresholdTone, type ChartStyle} from './chart-style.js';
import {seg, type ColorName, type Line, type Seg} from './lines.js';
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
const joined = (cols: readonly Col[], n: number, t0: number, t1: number): Col[] => bridge(downsample(cols, n, t0, t1), t0, t1, medianStep(cols));

interface Series { readonly id: string; readonly name: string; readonly color: ColorName; readonly cols: Col[] }

const isObj = (v: unknown): v is Record<string, unknown> => typeof v === 'object' && v !== null && !Array.isArray(v);

/** The series of the window in meta.series order, then the rest; each with its name and colour. */
function seriesOf(h: StreamHistory, data: WindowData, style: ChartStyle): Series[] {
  const metaSeries = Array.isArray(h.meta?.['series']) ? (h.meta['series'] as unknown[]).filter(isObj) : [];
  const ids = [...metaSeries.map((s) => String(s['id'] ?? '')).filter((id) => data.series.has(id)), ...[...data.series.keys()].filter((k) => !metaSeries.some((s) => s['id'] === k))];
  return [...new Set(ids)].map((id, i) => {
    const m = metaSeries.find((s) => s['id'] === id);
    const label = typeof m?.['label'] === 'string' && m['label'] ? m['label'] : id;
    return {id, name: label.slice(0, 32), color: seriesColor(i, m?.['color'], style), cols: data.series.get(id) ?? []};
  });
}

/** The y range of the values, widened by meta.y; a flat range is opened by 1 each way. */
function yRange(values: readonly number[], h: StreamHistory): [number, number] {
  let lo = Number.POSITIVE_INFINITY;
  let hi = Number.NEGATIVE_INFINITY;
  for (const v of values) if (Number.isFinite(v)) { lo = Math.min(lo, v); hi = Math.max(hi, v); }
  const y = isObj(h.meta?.['y']) ? h.meta['y'] : {};
  if (typeof y['min'] === 'number' && Number.isFinite(y['min'])) lo = Math.min(lo, y['min']);
  if (typeof y['max'] === 'number' && Number.isFinite(y['max'])) hi = Math.max(hi, y['max']);
  if (hi === lo) { lo -= 1; hi += 1; }
  return [lo, hi];
}

const cut = (l: Line, w: number): Line => {
  const out: Seg[] = [];
  let left = w;
  for (const s of l) {
    if (left <= 0) break;
    if (s.text.length <= left) { out.push(s); left -= s.text.length; continue; }
    out.push({...s, text: s.text.slice(0, left)});
    left = 0;
  }
  return out;
};
const width = (l: Line): number => l.reduce((n, s) => n + s.text.length, 0);
const noPoints = (): Line[] => [[seg('no points in this window', 'dim')]];

/** Merges neighbouring cells of one colour into one segment. */
function cellsLine(cells: ReadonlyArray<{readonly ch: string; readonly color?: ColorName}>): Seg[] {
  const out: Seg[] = [];
  for (const c of cells) {
    const last = out[out.length - 1];
    if (last && last.color === c.color) out[out.length - 1] = {...last, text: last.text + c.ch};
    else out.push(c.color ? seg(c.ch, c.color) : seg(c.ch));
  }
  return out;
}

/** The time labels under `n` plot columns, the first at t0, the last at t1, others every time_spacing columns. */
function timeAxis(t0: number, t1: number, n: number, indent: number, style: ChartStyle): Line {
  const row = Array.from({length: n}, () => ' ');
  const at = (c: number): number => (n <= 1 ? t0 : t0 + ((t1 - t0) * c) / (n - 1));
  const put = (c: number, text: string): void => { for (let i = 0; i < text.length && c + i < n; i++) row[c + i] = text[i] ?? ' '; };
  // the label format from the time between two labels (auto: seconds under a minute); a label equal
  // to the one before it says nothing, so it is left out
  const step = n > 1 ? ((t1 - t0) / (n - 1)) * Math.max(style.time_spacing, 9) : Number.POSITIVE_INFINITY;
  const fmt = (ms: number): string => formatTime(ms, style, step);
  const len = fmt(t0).length;
  if (n < len) return [];
  const last = n - len;
  const spacing = Math.max(len + 1, style.time_spacing);
  let prev = '';
  for (let c = 0; c <= last; c += spacing) {
    const text = fmt(at(c));
    if ((c === 0 || last - c > len) && text !== prev) { put(c, text); prev = text; }
  }
  const end = fmt(at(n - 1));
  if (last > len && t1 > t0 && end !== prev) put(last, end);
  return [seg(' '.repeat(indent)), seg(row.join('').trimEnd(), style.label)];
}

function legend(series: readonly Series[], more: number, style: ChartStyle, w: number): Line {
  const out: Seg[] = [];
  for (const s of series) out.push(seg(`${out.length ? '  ' : ''}━ `, s.color), seg(s.name, style.label));
  if (more > 0) out.push(seg(`  +${more} more`, 'dim'));
  return cut(out, w);
}

interface Fit { readonly w: number; readonly rows: number; readonly grow: boolean }

/** The parts a line or scatter chart can afford in `rows`: legend, time axis, then the plot rows. */
function plan(rows: number, wantLegend: boolean, style: ChartStyle, grow: boolean): {legend: boolean; axis: boolean; plotRows: number} {
  const legendOn = wantLegend && rows >= 5;
  const axis = rows >= 4;
  const room = rows - (legendOn ? 1 : 0) - (axis ? 1 : 0);
  return {legend: legendOn, axis, plotRows: Math.max(1, grow ? room : Math.min(room, style.height + 1))};
}

/**
 * y labels of one width and one format: the width is measured over every value the chart prints
 * (`printed`), the format is chosen once for the axis lo..hi (chart-style.ts axisFormat), the unit sits
 * beside it when unit_pos is label. A label is padded or cut to exactly that width, so no row shifts.
 */
function labeller(printed: readonly number[], lo: number, hi: number, h: StreamHistory, style: ChartStyle): {w: number; fmt: (v: number) => string} {
  const unit = style.unit_pos === 'label' && h.unit ? ` ${h.unit}` : '';
  const f = axisFormat(lo, hi, style);
  const w = Math.max(2, style.padding, ...printed.map((v) => f(v).length + unit.length));
  return {w, fmt: (v) => `${f(v)}${unit}`.padStart(w).slice(0, w)};
}

/** The values asciichart prints beside its rows: hi - r × (hi - lo) / height, r = 0..height. */
const asciiRowValues = (lo: number, hi: number, height: number): number[] => Array.from({length: height + 1}, (_, r) => hi - (r * (hi - lo)) / height);

/** A line chart drawn by asciichart: each series in its colour, gaps left empty, the time axis below. */
function asciiLine(h: StreamHistory, data: WindowData, style: ChartStyle, fit: Fit): Line[] {
  const all = seriesOf(h, data, style);
  const shown = all.slice(0, LINE_SERIES_MAX);
  const p = plan(fit.rows, shown.length > 1, style, fit.grow);
  const maxCols = Math.max(...shown.map((s) => s.cols.length));
  const [lo0, hi0] = yRange(shown.flatMap((s) => s.cols.flatMap((c) => [c.min, c.max])), h);
  const height = Math.max(1, p.plotRows - 1);
  const lab0 = labeller(asciiRowValues(lo0, hi0, height), lo0, hi0, h, style);
  const n = Math.min(maxCols, fit.w - lab0.w - 1);
  if (n < 2) return lastValues(h, all, style, fit);
  const picked = shown.map((s) => linePick(joined(s.cols, n, data.t0, data.t1)));
  const [lo, hi] = yRange(picked.flat(), h);
  const lab = labeller(asciiRowValues(lo, hi, height), lo, hi, h, style);
  const cols = Math.min(n, fit.w - lab.w - 1);
  const values = picked.map((v) => v.slice(0, cols));
  // asciichart takes no NaN: a gap is filled with the value before it, then its cells are emptied below
  const filled = values.map((v) => {
    const first = v.find((x) => Number.isFinite(x)) ?? lo;
    let prev = first;
    return v.map((x) => (Number.isFinite(x) ? (prev = x) : prev));
  });
  const markers = shown.map((_, j) => `\x1b[${90 + j}m`);
  const out = asciichart.plot(filled, {height, min: lo, max: hi, offset: 2, colors: markers, symbols: style.symbols, format: lab.fmt});
  // each row: the label, then cells; a cell drawn by series j carries its marker
  const grid = out.split('\n').map((row) => {
    const label = row.slice(0, lab.w);
    const cells: Array<{ch: string; s: number}> = [];
    const re = /\x1b\[(\d+)m([\s\S])\x1b\[0m|([\s\S])/g;
    let m: RegExpExecArray | null;
    const rest = row.slice(lab.w);
    while ((m = re.exec(rest))) cells.push(m[3] !== undefined ? {ch: m[3], s: -1} : {ch: m[2] ?? ' ', s: Number(m[1]) - 90});
    return {label, cells};
  });
  values.forEach((v, j) => v.forEach((x, i) => {
    if (Number.isFinite(x)) return;
    for (const r of grid) {
      // the segment into point i sits in cell i, the one out of it in cell i + 1; point 0 is cell 0 (the axis)
      for (const c of i === 0 ? [0, 1] : [i, i + 1]) {
        const cell = r.cells[c];
        if (cell?.s === j) r.cells[c] = c === 0 ? {ch: style.symbols[1] ?? '┤', s: -1} : {ch: ' ', s: -1};
      }
    }
  }));
  const lines: Line[] = [];
  if (p.legend) lines.push(legend(shown, all.length - shown.length, style, fit.w));
  for (const r of grid) {
    lines.push([seg(r.label, style.label), ...cellsLine(r.cells.map((c) => ({ch: c.ch, color: c.s >= 0 ? shown[c.s]?.color : style.axis})))]);
  }
  if (p.axis) lines.push(timeAxis(data.t0, data.t1, cols, lab.w + 1, style));
  return lines;
}

// braille: 2 × 4 dots a cell; bit of each dot, by [x][y]
const DOT: readonly (readonly number[])[] = [[0x01, 0x02, 0x04, 0x40], [0x08, 0x10, 0x20, 0x80]];

/** A braille chart: a line (a vertical stroke a dot column, joined to the one before) or scatter dots. */
function braille(h: StreamHistory, data: WindowData, style: ChartStyle, fit: Fit, mode: 'line' | 'scatter'): Line[] {
  const all = seriesOf(h, data, style);
  const shown = mode === 'line' ? all.slice(0, LINE_SERIES_MAX) : all.slice(0, 8);
  const p = plan(fit.rows, shown.length > 1, style, fit.grow);
  const [lo, hi] = yRange(shown.flatMap((s) => s.cols.flatMap((c) => [c.min, c.max])), h);
  const rows = p.plotRows;
  const dh = rows * 4;
  // the labels it prints: the top, the bottom, and the middle row's centre from 5 rows up
  const labelRows = new Map<number, number>([[0, hi], [rows - 1, lo]]);
  const mid = Math.floor((rows - 1) / 2);
  if (rows >= 5) labelRows.set(mid, hi - ((mid * 4 + 1.5) / (dh - 1)) * (hi - lo));
  const lab = labeller([...labelRows.values()], lo, hi, h, style);
  const cw = fit.w - lab.w - 1;
  if (cw < 2) return lastValues(h, all, style, fit);
  const dw = cw * 2;
  const bits = Array.from({length: rows}, () => new Array<number>(cw).fill(0));
  const color = Array.from({length: rows}, () => new Array<ColorName | undefined>(cw).fill(undefined));
  const dy = (v: number): number => Math.max(0, Math.min(dh - 1, Math.round(((hi - v) / (hi - lo)) * (dh - 1))));
  const dot = (x: number, y: number, c: ColorName): void => {
    const cx = Math.floor(x / 2);
    const cy = Math.floor(y / 4);
    const row = bits[cy];
    if (!row || cx >= cw) return;
    row[cx] = (row[cx] ?? 0) | (DOT[x % 2]?.[y % 4] ?? 0);
    const crow = color[cy];
    if (crow) crow[cx] = c;
  };
  for (const s of shown) {
    // a line bridges the empty columns that are no real gap; scatter draws only the points it has
    const cols = mode === 'line' ? joined(s.cols, dw, data.t0, data.t1) : downsample(s.cols, dw, data.t0, data.t1);
    let prev: number | null = null;
    cols.forEach((c, x) => {
      if (Number.isNaN(c.last)) { prev = null; return; }
      if (mode === 'scatter') { for (const v of new Set([c.min, c.max, c.last])) dot(x, dy(v), s.color); return; }
      let top = dy(c.max);
      let bottom = dy(c.min);
      if (prev !== null) { top = Math.min(top, prev); bottom = Math.max(bottom, prev); }
      for (let y = top; y <= bottom; y++) dot(x, y, s.color);
      prev = dy(c.last);
    });
  }
  const lines: Line[] = [];
  if (p.legend) lines.push(legend(shown, all.length - shown.length, style, fit.w));
  for (let r = 0; r < rows; r++) {
    const v = labelRows.get(r);
    const label = v === undefined ? ' '.repeat(lab.w) : lab.fmt(v);
    const cells = (bits[r] ?? []).map((b, i) => (b ? {ch: String.fromCharCode(0x2800 + b), color: color[r]?.[i]} : {ch: ' ', color: undefined}));
    while (cells.length && cells[cells.length - 1]?.ch === ' ') cells.pop();
    lines.push([seg(label, style.label), seg(v === undefined ? (style.symbols[9] ?? '│') : (style.symbols[1] ?? '┤'), style.axis), ...cellsLine(cells)]);
  }
  if (p.axis) lines.push(timeAxis(data.t0, data.t1, cw, lab.w + 1, style));
  return lines;
}

/** Too narrow for a plot: each series' last value. */
function lastValues(h: StreamHistory, series: readonly Series[], style: ChartStyle, fit: Fit): Line[] {
  return series.slice(0, Math.max(1, fit.rows)).map((s) => {
    const last = [...s.cols].reverse().find((c) => !Number.isNaN(c.last));
    return cut([seg(`${s.name} `, style.label), seg(last ? formatY(last.last, style) : '-', s.color, true)], fit.w);
  });
}

/** Spark: one row a series, its name, the blocks from min to max, its last value. */
function spark(h: StreamHistory, data: WindowData, style: ChartStyle, fit: Fit): Line[] {
  const all = seriesOf(h, data, style);
  const shown = all.slice(0, Math.max(1, fit.rows));
  const nameW = Math.min(12, Math.max(...shown.map((s) => s.name.length)));
  const chars = [...style.spark];
  const lastOf = (s: Series): number => [...s.cols].reverse().find((c) => !Number.isNaN(c.last))?.last ?? Number.NaN;
  const valW = Math.max(...shown.map((s) => formatY(lastOf(s), style).length)) + (h.unit ? h.unit.length + 1 : 0);
  const n = Math.min(Math.max(...shown.map((s) => s.cols.length)), fit.w - nameW - valW - 2);
  return shown.map((s) => {
    const last = lastOf(s);
    const value = `${formatY(last, style)}${h.unit ? ` ${h.unit}` : ''}`;
    if (n < 1) return cut([seg(`${s.name.slice(0, nameW).padEnd(nameW)} `, style.label), seg(value, s.color, true)], fit.w);
    const v = linePick(joined(s.cols, n, data.t0, data.t1));
    const [lo, hi] = yRange(v, h);
    const blocks = v.map((x) => (Number.isFinite(x) ? chars[Math.max(0, Math.min(chars.length - 1, Math.round(((x - lo) / (hi - lo)) * (chars.length - 1))))] ?? ' ' : ' ')).join('');
    return cut([seg(`${s.name.slice(0, nameW).padEnd(nameW)} `, style.label), seg(blocks, s.color), seg(` ${value}`, thresholdTone(last, h.meta?.['thresholds']) ?? 'fg', true)], fit.w);
  });
}

const count = (v: number): string => (Number.isInteger(v) ? v.toLocaleString('en-US') : String(Number(v.toPrecision(6))));

/** Bar: a row per category of the last state, the longest bar for the largest value, the value after it. */
function bars(h: StreamHistory, style: ChartStyle, fit: Fit): Line[] {
  const cats = isObj(h.state?.['cats']) ? Object.entries(h.state['cats']).filter((e): e is [string, number] => typeof e[1] === 'number' && Number.isFinite(e[1])) : [];
  if (!cats.length) return [[seg('no value yet', 'dim')]];
  const shown = cats.slice(0, Math.max(1, fit.rows));
  const keyW = Math.min(16, Math.max(...shown.map(([k]) => k.length)));
  const valW = Math.max(...shown.map(([, v]) => count(v).length));
  const cells = Math.max(1, fit.w - keyW - valW - 2);
  const max = Math.max(0, ...shown.map(([, v]) => v));
  const [full = '█', tail = ''] = [...style.bar];
  return shown.map(([k, v]) => {
    const on = max > 0 && v > 0 ? Math.round((v / max) * cells) : 0;
    const body = on > 0 ? full.repeat(on) : v > 0 ? tail || full : '';
    const tone = thresholdTone(v, h.meta?.['thresholds']) ?? style.colors[0] ?? 'cyan';
    return cut([seg(`${k.slice(0, keyW).padEnd(keyW)} `, style.label), seg(body, tone), seg(` ${count(v)}`)], fit.w);
  });
}

/** A meter line: `label ██████░░░ 62%`, its tone from the thresholds, else `done` at 100 %, else the first colour. */
export function gaugeLine(label: string, v: number, max: number, w: number, style: ChartStyle, tone: ColorName | null, doneTone?: ColorName): Line {
  const share = max > 0 ? Math.max(0, Math.min(1, v / max)) : 0;
  const pct = `${Math.round(share * 100)}%`;
  const cells = Math.max(4, Math.min(30, w - label.length - pct.length - 3));
  const on = Math.round(share * cells);
  const [fill = '█', empty = '░'] = [...style.gauge];
  const color = tone ?? (share >= 1 && doneTone ? doneTone : style.colors[0] ?? 'cyan');
  return cut([seg(label ? `${label} ` : '', style.label), seg(fill.repeat(on), color), seg(empty.repeat(cells - on), 'dim'), seg(` ${pct}`)], w);
}

function gauge(h: StreamHistory, style: ChartStyle, fit: Fit): Line[] {
  const s = h.state;
  if (!s || typeof s['v'] !== 'number') return [[seg('no value yet', 'dim')]];
  const max = typeof s['max'] === 'number' ? s['max'] : 1;
  const label = typeof s['label'] === 'string' ? s['label'].slice(0, 32) : '';
  return [gaugeLine(label, s['v'], max, fit.w, style, thresholdTone(s['v'], h.meta?.['thresholds']))];
}

/** Heatmap: a row per key, a column per x (in arrival order, the newest that fit), shades from min to max. */
function heatmap(h: StreamHistory, windowMs: number, nowMs: number, style: ChartStyle, fit: Fit): Line[] {
  const from = nowMs - windowMs;
  const keys = [...h.points.keys()];
  // one pass over the points, no sort of them: each x's first time (its column order) and each key's
  // cells; only the x labels (at most the raw cap) are sorted
  const firstTs = new Map<string, number>();
  const cells = new Map<string, Map<string, number>>();
  for (const k of keys) {
    const row = new Map<string, number>();
    for (const p of h.points.get(k) ?? []) {
      if (p.ts < from) continue;
      const x = p.x || formatTime(p.ts, style);
      const t = firstTs.get(x);
      if (t === undefined || p.ts < t) firstTs.set(x, p.ts);
      row.set(x, p.y);
    }
    if (row.size) cells.set(k, row);
  }
  if (!cells.size) return noPoints();
  const xs = [...firstTs.keys()].sort((a, b) => (firstTs.get(a) ?? 0) - (firstTs.get(b) ?? 0));
  const seenKeys = new Set(cells.keys());
  const shownKeys = keys.filter((k) => seenKeys.has(k));
  const extra = fit.rows - shownKeys.length;
  const rowsShown = shownKeys.slice(0, Math.max(1, Math.min(shownKeys.length, fit.rows - (extra >= 2 ? 2 : extra >= 1 ? 1 : 0))));
  const keyW = Math.min(16, Math.max(...rowsShown.map((k) => k.length)));
  const n = Math.max(1, Math.min(xs.length, fit.w - keyW - 1));
  const cols = xs.slice(-n);
  const values = rowsShown.flatMap((k) => cols.map((x) => cells.get(k)?.get(x)).filter((v): v is number => v !== undefined));
  const [lo, hi] = yRange(values, {...h, meta: null});
  const shades = [...style.heatmap];
  const shade = (v: number): string => shades[Math.max(0, Math.min(shades.length - 1, Math.round(((v - lo) / (hi - lo)) * (shades.length - 1))))] ?? ' ';
  const lines: Line[] = rowsShown.map((k) => [seg(`${k.slice(0, keyW).padEnd(keyW)} `, style.label),
    ...cellsLine(cols.map((x) => {
      const v = cells.get(k)?.get(x);
      return v === undefined ? {ch: ' '} : {ch: shade(v), color: thresholdTone(v, h.meta?.['thresholds']) ?? style.colors[0]};
    }))]);
  if (fit.rows - rowsShown.length >= 1) {
    const row = Array.from({length: cols.length}, () => ' ');
    const len = Math.max(...cols.map((x) => x.length));
    for (let c = 0; c + len <= cols.length; c += Math.max(len + 1, style.time_spacing)) for (let i = 0; i < (cols[c] ?? '').length; i++) row[c + i] = cols[c]?.[i] ?? ' ';
    lines.push([seg(' '.repeat(keyW + 1)), seg(row.join('').trimEnd(), style.label)]);
  }
  if (fit.rows - rowsShown.length >= 2) {
    const f = axisFormat(Math.min(...values), Math.max(...values), style);
    const low = f(Math.min(...values));
    const high = f(Math.max(...values));
    lines.push([seg(' '.repeat(keyW + 1)), seg(`${low} `, style.label), seg(style.heatmap, style.colors[0]), seg(` ${high}`, style.label)]);
  }
  return lines;
}

/** Wraps lines in the style's box. */
function boxed(lines: readonly Line[], w: number, style: ChartStyle): Line[] {
  const [tl = '┌', tr = '┐', bl = '└', br = '┘', across = '─', down = '│'] = [...style.frame];
  const inner = w - 2;
  return [
    [seg(`${tl}${across.repeat(inner)}${tr}`, style.axis)],
    ...lines.map((l) => { const c = cut(l, inner); return [seg(down, style.axis), ...c, seg(' '.repeat(inner - width(c))), seg(down, style.axis)]; }),
    [seg(`${bl}${across.repeat(inner)}${br}`, style.axis)],
  ];
}

export interface ChartFit {
  readonly width: number;
  /** The rows the chart may take. */
  readonly rows: number;
  readonly windowMs: number;
  readonly nowMs: number;
  /** Zoom: the plot fills the rows, past the style's height. */
  readonly grow?: boolean;
}

/** A chart stream's lines, at most `rows` of at most `width` columns. */
export function chartLines(h: StreamHistory, f: ChartFit): Line[] {
  const style = styleOf(h.meta);
  const box = style.box && f.rows >= 5 && f.width >= 10;
  const fit: Fit = {w: box ? f.width - 2 : f.width, rows: Math.max(1, box ? f.rows - 2 : f.rows), grow: f.grow ?? false};
  let lines: Line[];
  if (h.kind === 'bar') lines = bars(h, style, fit);
  else if (h.kind === 'gauge') lines = gauge(h, style, fit);
  else if (h.kind === 'heatmap') lines = heatmap(h, f.windowMs, f.nowMs, style, fit);
  else {
    const data = windowData(h, f.windowMs, f.nowMs);
    if (data.from === 'none') lines = noPoints();
    else if (h.kind === 'spark' || fit.rows < 2) lines = spark(h, data, style, fit);
    else if (h.kind === 'scatter') lines = braille(h, data, style, fit, 'scatter');
    else lines = style.line === 'braille' ? braille(h, data, style, fit, 'line') : asciiLine(h, data, style, fit);
  }
  lines = lines.slice(0, fit.rows).map((l) => cut(l, fit.w));
  return (box ? boxed(lines, f.width, style) : lines).slice(0, f.rows);
}

/** The rows a chart stream wants in a card, at its style's height. */
export function chartBodyRows(h: StreamHistory): number {
  const style = styleOf(h.meta);
  const box = style.box ? 2 : 0;
  switch (h.kind) {
    case 'bar': return box + Math.max(1, Math.min(16, isObj(h.state?.['cats']) ? Object.keys(h.state['cats']).length : 1));
    case 'gauge': return box + 1;
    case 'spark': return box + Math.max(1, Math.min(8, h.points.size));
    case 'heatmap': return box + Math.max(1, Math.min(16, h.points.size)) + 2;
    default: return box + style.height + 2 + (h.points.size > 1 ? 1 : 0);
  }
}
