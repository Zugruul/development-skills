// The chart kinds of the data pane (plan section 3, slice S3), drawn in terminal cells, as lines of coloured text:
//   - line: asciichart (one or more series, at most 4), y labels, the time axis below; or the braille style
//   - scatter: braille dots
//   - spark: one row a series
//   - bar: horizontal bars by category (state)
//   - gauge (and progress): one meter line, its tone from meta.thresholds (state)
//   - heatmap: a row per key, a column per x
// Every look choice comes from model/chart-style.ts; the Look's styles per kind (axes, area, eighths, pie,
// spark marks, the heatmap ramp) from its lookStyle, under the stream's own meta.style. Pure but for the
// Look the front end set (model/look-cells.ts): a stream history in, lines out. The series are data:
// model/charts.ts.
// Draw: the window's raw points where they cover it, else the 1-minute summary; then downsampled to the
// chart width with min and max per bucket, so a spike stays visible.

import asciichart from 'asciichart';
import {axisFormat, formatTime, formatY, lookStyle, seriesColor, styleOf, thresholdTone, toneColor, type ChartStyle} from './chart-style.js';
import {mixColor, seg, type ColorName, type Line, type Seg} from './lines.js';
import {colorLevel, drawLook, EIGHTHS, eighthsBar, pieGlyph} from './look-cells.js';
import type {StreamHistory} from './stream-history.js';
import {count, downsample, isObj, joined, LINE_SERIES_MAX, linePick, windowData, yRange, type Col, type WindowData} from './charts.js';

interface Series { readonly id: string; readonly name: string; readonly color: ColorName; readonly cols: Col[] }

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

/** The time labels under `n` plot columns, the first at t0, the last at t1, others every time_spacing columns: each label's column and text. */
function timeLabels(t0: number, t1: number, n: number, style: ChartStyle): {c: number; text: string}[] | null {
  const at = (c: number): number => (n <= 1 ? t0 : t0 + ((t1 - t0) * c) / (n - 1));
  // the label format from the time between two labels (auto: seconds under a minute); a label equal
  // to the one before it says nothing, so it is left out
  const step = n > 1 ? ((t1 - t0) / (n - 1)) * Math.max(style.time_spacing, 9) : Number.POSITIVE_INFINITY;
  const fmt = (ms: number): string => formatTime(ms, style, step);
  const len = fmt(t0).length;
  if (n < len) return null;
  const last = n - len;
  const spacing = Math.max(len + 1, style.time_spacing);
  const out: {c: number; text: string}[] = [];
  let prev = '';
  for (let c = 0; c <= last; c += spacing) {
    const text = fmt(at(c));
    if ((c === 0 || last - c > len) && text !== prev) { out.push({c, text}); prev = text; }
  }
  const end = fmt(at(n - 1));
  if (last > len && t1 > t0 && end !== prev) out.push({c: last, text: end});
  return out;
}

/** The labels as one row of `n` columns. */
function labelRow(labels: readonly {c: number; text: string}[], n: number): string {
  const row = Array.from({length: n}, () => ' ');
  for (const {c, text} of labels) for (let i = 0; i < text.length && c + i < n; i++) row[c + i] = text[i] ?? ' ';
  return row.join('').trimEnd();
}

/** The time labels under `n` plot columns, the first at t0, the last at t1, others every time_spacing columns. */
function timeAxis(t0: number, t1: number, n: number, indent: number, style: ChartStyle): Line {
  const labels = timeLabels(t0, t1, n, style);
  if (!labels) return [];
  return [seg(' '.repeat(indent)), seg(labelRow(labels, n), style.label)];
}

/**
 * The axes style's time axis: a └──┴── line with a ┴ under each label, then the labels; the last one is
 * now when the window ends at now (its last point under a minute before it).
 */
function timeAxisTicks(t0: number, t1: number, n: number, labelW: number, style: ChartStyle, nowMs: number): Line[] {
  let labels = timeLabels(t0, t1, n, style) ?? [];
  if (nowMs - t1 >= 0 && nowMs - t1 < 60_000 && n >= 4) {
    const c = n - 3;
    labels = [...labels.filter((l) => l.c + l.text.length < c), {c, text: 'now'}];
  }
  const ticks = Array.from({length: n}, () => '─');
  for (const l of labels) ticks[l.c] = '┴';
  return [
    [seg(' '.repeat(labelW)), seg(`└${ticks.join('')}`, style.axis)],
    [seg(' '.repeat(labelW + 1)), seg(labelRow(labels, n), style.label)],
  ];
}

/** A tick step of 1, 2, 2.5 or 5 × 10ⁿ: about `count` steps over `range`. */
export function niceStep(range: number, count: number): number {
  const raw = Math.abs(range) / Math.max(1, count);
  if (!(raw > 0) || !Number.isFinite(raw)) return 1;
  const mag = 10 ** Math.floor(Math.log10(raw));
  for (const m of [1, 2, 2.5, 5, 10]) if (m * mag >= raw - 1e-12) return m * mag;
  return 10 * mag;
}

/** The tick rows of an axis from hi (row 0) to lo (row rows - 1): row → value, at multiples of a nice step; and its label format. */
function tickRows(lo: number, hi: number, rows: number, style: ChartStyle): {at: Map<number, number>; fmt: (v: number) => string} {
  const step = niceStep(hi - lo, Math.max(1, Math.ceil((rows - 1) / 2)));
  const at = new Map<number, number>();
  if (rows >= 2 && hi > lo) {
    for (let t = Math.ceil(lo / step - 1e-9) * step; t <= hi + 1e-9; t += step) {
      const r = Math.round(((hi - t) / (hi - lo)) * (rows - 1));
      if (r >= 0 && r < rows && !at.has(r)) at.set(r, Math.abs(t) < step / 1e6 ? 0 : t);
    }
  }
  const mant = step / 10 ** Math.floor(Math.log10(step));
  const decimals = Math.max(0, -Math.floor(Math.log10(step)) + (Math.abs(mant - 2.5) < 1e-9 ? 1 : 0));
  return {at, fmt: axisFormat(lo, hi, {...style, decimals})};
}

/** The end labels of the axes style, one per series (`cpu 72`), each on the row of its last value or the nearest free one. */
function endLabels(series: readonly {name: string; color: ColorName; last: number}[], rowOf: (v: number) => number, rows: number, style: ChartStyle): Map<number, Seg> {
  const out = new Map<number, Seg>();
  for (const s of series) {
    if (!Number.isFinite(s.last)) continue;
    const want = Math.max(0, Math.min(rows - 1, rowOf(s.last)));
    for (let d = 0; d < rows; d++) {
      const r = [want + d, want - d].find((x) => x >= 0 && x < rows && !out.has(x));
      if (r !== undefined) { out.set(r, seg(` ${s.name} ${formatY(s.last, style)}`, s.color)); break; }
    }
  }
  return out;
}

/** The widest end label. */
const endWidth = (series: readonly {name: string; last: number}[], style: ChartStyle): number =>
  Math.max(0, ...series.map((s) => (Number.isFinite(s.last) ? ` ${s.name} ${formatY(s.last, style)}`.length : 0)));

/** The unit on top of the y axis, right-aligned to the labels. */
const unitLine = (unit: string, labelW: number, style: ChartStyle): Line => [seg(unit.padStart(labelW), style.label)];

const lastFinite = (v: readonly number[]): number => [...v].reverse().find((x) => Number.isFinite(x)) ?? Number.NaN;

function legend(series: readonly Series[], more: number, style: ChartStyle, w: number): Line {
  const out: Seg[] = [];
  for (const s of series) out.push(seg(`${out.length ? '  ' : ''}━ `, s.color), seg(s.name, style.label));
  if (more > 0) out.push(seg(`  +${more} more`, 'dim'));
  return cut(out, w);
}

interface Fit { readonly w: number; readonly rows: number; readonly grow: boolean; readonly nowMs?: number }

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

/** A line chart drawn by asciichart: each series in its colour, gaps left empty, the time axis below; with the axes style, nice ticks, the unit on top, end labels and ┴ ticks. */
function asciiLine(h: StreamHistory, data: WindowData, style: ChartStyle, fit: Fit): Line[] {
  const axes = style.axes && fit.w >= 40;
  const all = seriesOf(h, data, style);
  const shown = all.slice(0, LINE_SERIES_MAX);
  // axes: the legend row holds the unit on top of the y axis (end labels name the series), and the time axis takes a ┴ line too
  const p = plan(fit.rows, axes ? Boolean(h.unit) : shown.length > 1, style, fit.grow);
  const maxCols = Math.max(...shown.map((s) => s.cols.length));
  const [lo0, hi0] = yRange(shown.flatMap((s) => s.cols.flatMap((c) => [c.min, c.max])), h);
  const height = Math.max(1, p.plotRows - 1 - (axes && p.axis && p.plotRows > 2 ? 1 : 0));
  const lab0 = labeller(asciiRowValues(lo0, hi0, height), lo0, hi0, h, style);
  const ends0 = axes ? endWidth(shown.map((s) => ({name: s.name, last: lastFinite(s.cols.map((c) => c.last))})), style) : 0;
  const n = Math.min(maxCols, fit.w - lab0.w - 1 - ends0);
  if (n < 2) return lastValues(h, all, style, fit);
  const picked = shown.map((s) => linePick(joined(s.cols, n, data.t0, data.t1)));
  const [lo, hi] = yRange(picked.flat(), h);
  const lab = labeller(asciiRowValues(lo, hi, height), lo, hi, h, style);
  const lasts = shown.map((s, j) => ({name: s.name, color: s.color, last: lastFinite(picked[j] ?? [])}));
  const ends = axes ? endWidth(lasts, style) : 0;
  const cols = Math.min(n, fit.w - lab.w - 1 - ends);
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
  if (!axes) {
    if (p.legend) lines.push(legend(shown, all.length - shown.length, style, fit.w));
    for (const r of grid) {
      lines.push([seg(r.label, style.label), ...cellsLine(r.cells.map((c) => ({ch: c.ch, color: c.s >= 0 ? shown[c.s]?.color : style.axis})))]);
    }
    if (p.axis) lines.push(timeAxis(data.t0, data.t1, cols, lab.w + 1, style));
    return lines;
  }
  // axes: labels only on the tick rows (a └ ┤ │ axis), the end labels after the plot, the ┴ time axis with now
  if (p.legend && h.unit) lines.push(unitLine(h.unit, lab.w, style));
  const ticks = tickRows(lo, hi, height + 1, style);
  const endAt = endLabels(lasts, (v) => Math.round(((hi - v) / (hi - lo)) * height), height + 1, style);
  grid.forEach((r, i) => {
    const t = ticks.at.get(i);
    const label = t === undefined ? ' '.repeat(lab.w) : ticks.fmt(t).padStart(lab.w).slice(0, lab.w);
    const cells = r.cells.slice(0, cols + 1).map((c, k) => (k === 0 && c.s < 0 && c.ch === (style.symbols[1] ?? '┤') && t === undefined ? {...c, ch: style.symbols[9] ?? '│'} : c));
    while (cells.length < cols + 1) cells.push({ch: ' ', s: -1});
    const end = endAt.get(i);
    const row: Seg[] = [seg(label, style.label), ...cellsLine(cells.map((c) => ({ch: c.ch, color: c.s >= 0 ? shown[c.s]?.color : style.axis})))];
    lines.push(end ? [...row, end] : trimLine(row));
  });
  if (p.axis) lines.push(...timeAxisTicks(data.t0, data.t1, cols, lab.w, style, fit.nowMs ?? data.t1));
  return lines;
}

/** A line with its trailing spaces dropped. */
function trimLine(l: readonly Seg[]): Seg[] {
  const out = [...l];
  while (out.length && /^\s*$/.test(out[out.length - 1]?.text ?? '')) out.pop();
  const last = out[out.length - 1];
  if (last) out[out.length - 1] = {...last, text: last.text.replace(/\s+$/, '')};
  return out;
}

/** Cells with a colour and a background, neighbours of one pair merged. */
function cellsLine2(cells: ReadonlyArray<{readonly ch: string; readonly color?: ColorName; readonly bg?: ColorName}>): Seg[] {
  const out: Seg[] = [];
  for (const c of cells) {
    const last = out[out.length - 1];
    if (last && last.color === c.color && last.bg === c.bg) out[out.length - 1] = {...last, text: last.text + c.ch};
    else out.push({text: c.ch, ...(c.color ? {color: c.color} : {}), ...(c.bg ? {bg: c.bg} : {})});
  }
  return out;
}

/** A half-block cell from its two pixels: ▀ (the top one as colour, the bottom one as background), ▄, █ or a space. */
function halfCell(top: ColorName | undefined, bottom: ColorName | undefined): {ch: string; color?: ColorName; bg?: ColorName} {
  if (top && bottom) return top === bottom ? {ch: '█', color: top} : {ch: '▀', color: top, bg: bottom};
  if (top) return {ch: '▀', color: top};
  if (bottom) return {ch: '▄', color: bottom};
  return {ch: ' '};
}

/**
 * The area style (needs 256 colours): two pixels a cell with half blocks; the first series a filled area
 * (its line pixel in its colour, the fill a mix of it with the panel background), the others half-block
 * lines. With axes, the ticks, the unit on top, the end labels and the ┴ time axis as asciiLine draws them.
 */
function areaLine(h: StreamHistory, data: WindowData, style: ChartStyle, fit: Fit): Line[] {
  const axes = style.axes && fit.w >= 40;
  const all = seriesOf(h, data, style);
  const shown = all.slice(0, LINE_SERIES_MAX);
  const p = plan(fit.rows, axes ? Boolean(h.unit) : shown.length > 1, style, fit.grow);
  const rows = Math.max(1, p.plotRows - (axes && p.axis && p.plotRows > 2 ? 1 : 0));
  const [lo, hi] = yRange(shown.flatMap((s) => s.cols.flatMap((c) => [c.min, c.max])), h);
  const px = rows * 2;
  // the labels: the axes' tick rows, else the top, the bottom and the middle row from 5 rows up (as braille)
  const ticks = axes ? tickRows(lo, hi, rows, style) : null;
  const labelRows = new Map<number, number>(ticks ? ticks.at : [[0, hi], [rows - 1, lo]]);
  if (!ticks && rows >= 5) { const mid = Math.floor((rows - 1) / 2); labelRows.set(mid, hi - ((mid * 2 + 0.5) / (px - 1)) * (hi - lo)); }
  const lab = labeller([...labelRows.values()], lo, hi, h, style);
  const fmt = ticks ? (v: number): string => ticks.fmt(v).padStart(lab.w).slice(0, lab.w) : lab.fmt;
  const lasts0 = shown.map((s) => ({name: s.name, color: s.color, last: lastFinite(s.cols.map((c) => c.last))}));
  const cw = Math.min(Math.max(...shown.map((s) => s.cols.length)) * 2, fit.w - lab.w - 1 - (axes ? endWidth(lasts0, style) : 0));
  if (cw < 2) return lastValues(h, all, style, fit);
  const top = Array.from({length: rows}, () => new Array<ColorName | undefined>(cw).fill(undefined));
  const bottom = Array.from({length: rows}, () => new Array<ColorName | undefined>(cw).fill(undefined));
  const pyOf = (v: number): number => Math.max(0, Math.min(px - 1, Math.round(((v - lo) / (hi - lo)) * (px - 1))));
  const put = (x: number, py: number, c: ColorName): void => {
    const r = rows - 1 - Math.floor(py / 2);
    const half = py % 2 === 1 ? top : bottom;
    const row = half[r];
    if (row && x < cw) row[x] = c;
  };
  const picked = shown.map((s) => linePick(joined(s.cols, cw, data.t0, data.t1)));
  picked.forEach((vals, j) => {
    const color = shown[j]?.color ?? 'cyan';
    const fill = mixColor(color, 4);
    vals.forEach((v, x) => {
      if (!Number.isFinite(v)) return;
      const y = pyOf(v);
      if (j === 0) for (let q = 0; q < y; q++) put(x, q, fill);
      put(x, y, color);
    });
  });
  const lasts = shown.map((s, j) => ({name: s.name, color: s.color, last: lastFinite(picked[j] ?? [])}));
  const endAt = axes ? endLabels(lasts, (v) => rows - 1 - Math.floor(pyOf(v) / 2), rows, style) : new Map<number, Seg>();
  const lines: Line[] = [];
  if (axes) { if (p.legend && h.unit) lines.push(unitLine(h.unit, lab.w, style)); }
  else if (p.legend) lines.push(legend(shown, all.length - shown.length, style, fit.w));
  for (let r = 0; r < rows; r++) {
    const v = labelRows.get(r);
    const label = v === undefined ? ' '.repeat(lab.w) : fmt(v);
    const cells = Array.from({length: cw}, (_, x) => halfCell(top[r]?.[x], bottom[r]?.[x]));
    const row: Seg[] = [seg(label, style.label), seg(v === undefined ? (style.symbols[9] ?? '│') : (style.symbols[1] ?? '┤'), style.axis), ...cellsLine2(cells)];
    const end = endAt.get(r);
    lines.push(end ? [...row, end] : trimLine(row));
  }
  if (p.axis) lines.push(...(axes ? timeAxisTicks(data.t0, data.t1, cw, lab.w, style, fit.nowMs ?? data.t1) : [timeAxis(data.t0, data.t1, cw, lab.w + 1, style)]));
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

/** The {gte, tone} entries of meta.thresholds with a number gte, smallest first. */
function gteEntries(thresholds: unknown): {gte: number; tone: ColorName | null}[] {
  if (!Array.isArray(thresholds)) return [];
  return thresholds.filter(isObj).filter((t) => typeof t['gte'] === 'number' && Number.isFinite(t['gte']))
    .map((t) => ({gte: t['gte'] as number, tone: toneColor(t['tone'])})).sort((a, b) => a.gte - b.gte);
}

/**
 * The spark marks style: the row as today, then ↓min ↑max and, with thresholds, ≥n (the smallest gte, in
 * its tone); each cell takes the tone of the highest gte it reaches. The parts drop when the row would keep
 * fewer than 8 spark cells: first ≥n, then ↓↑. Without colour a row with a breach ends in !.
 */
function sparkMarks(h: StreamHistory, data: WindowData, style: ChartStyle, fit: Fit): Line[] | null {
  const all = seriesOf(h, data, style);
  const shown = all.slice(0, Math.max(1, fit.rows));
  const nameW = Math.min(12, Math.max(...shown.map((s) => s.name.length)));
  const chars = [...style.spark];
  const gtes = gteEntries(h.meta?.['thresholds']);
  const lastOf = (s: Series): number => [...s.cols].reverse().find((c) => !Number.isNaN(c.last))?.last ?? Number.NaN;
  const valueOf = (s: Series): string => `${formatY(lastOf(s), style)}${h.unit ? ` ${h.unit}` : ''}`;
  const valW = Math.max(...shown.map((s) => valueOf(s).length));
  const maxCols = Math.max(...shown.map((s) => s.cols.length));
  const minMax = (s: Series): string => {
    const v = s.cols.flatMap((c) => [c.min, c.max]).filter((x) => Number.isFinite(x));
    return v.length ? ` ↓${formatY(Math.min(...v), style)} ↑${formatY(Math.max(...v), style)}` : '';
  };
  const first = gtes[0];
  const gteText = first ? ` ≥${formatY(first.gte, style)}` : '';
  const bang = style.mono && first ? 1 : 0;
  const mmW = Math.max(...shown.map((s) => minMax(s).length));
  const room = (marks: number): number => Math.min(maxCols, fit.w - nameW - valW - 2 - marks);
  const withGte = mmW + gteText.length + bang;
  const parts = room(withGte) >= 8 && gteText ? 2 : room(mmW + bang) >= 8 ? 1 : 0;
  if (!parts) return null;
  const n = room(parts === 2 ? withGte : mmW + bang);
  return shown.map((s) => {
    const v = linePick(joined(s.cols, n, data.t0, data.t1));
    const [lo, hi] = yRange(v, h);
    let breach = false;
    const cells = v.map((x) => {
      if (!Number.isFinite(x)) return {ch: ' ', color: s.color};
      const ch = chars[Math.max(0, Math.min(chars.length - 1, Math.round(((x - lo) / (hi - lo)) * (chars.length - 1))))] ?? ' ';
      const reached = gtes.filter((g) => x >= g.gte).at(-1);
      if (reached) breach = true;
      return {ch, color: reached ? reached.tone ?? s.color : s.color};
    });
    const last = lastOf(s);
    return [seg(`${s.name.slice(0, nameW).padEnd(nameW)} `, style.label), ...cellsLine(cells),
      seg(` ${valueOf(s)}`, thresholdTone(last, h.meta?.['thresholds']) ?? 'fg', true),
      seg(minMax(s), style.label),
      ...(parts === 2 && first ? [seg(gteText, first.tone ?? s.color)] : []),
      ...(bang && breach ? [seg('!', 'red', true)] : [])];
  });
}

/** Spark: one row a series, its name, the blocks from min to max, its last value. */
function spark(h: StreamHistory, data: WindowData, style: ChartStyle, fit: Fit): Line[] {
  if (style.spark_marks && fit.w >= 40) {
    const marked = sparkMarks(h, data, style, fit);
    if (marked) return marked;
  }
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
    const body = style.eighths ? (max > 0 && v > 0 ? eighthsBar((v / max) * cells, full) || (EIGHTHS[0] ?? '▏') : '')
      : on > 0 ? full.repeat(on) : v > 0 ? tail || full : '';
    const tone = thresholdTone(v, h.meta?.['thresholds']) ?? style.colors[0] ?? 'cyan';
    return cut([seg(`${k.slice(0, keyW).padEnd(keyW)} `, style.label), seg(body, tone), seg(` ${count(v)}`)], fit.w);
  });
}

/** A meter line: `label ██████░░░ 62%`, its tone from the thresholds, else `done` at 100 %, else the first colour. */
export function gaugeLine(label: string, v: number, max: number, w: number, style: ChartStyle, tone: ColorName | null, doneTone?: ColorName): Line {
  const share = max > 0 ? Math.max(0, Math.min(1, v / max)) : 0;
  const pct = `${Math.round(share * 100)}%`;
  const [fill = '█', empty = '░'] = [...style.gauge];
  const color = tone ?? (share >= 1 && doneTone ? doneTone : style.colors[0] ?? 'cyan');
  if (style.eighths) {
    // eighths: the bar in steps of one eighth of a cell; +pie: ○◔◑◕● before it, always with its number
    const pie = style.pie ? `${pieGlyph(share)} ` : '';
    const cells = Math.max(4, Math.min(30, w - label.length - pct.length - 3 - pie.length));
    const bar = eighthsBar(share * cells, fill);
    return cut([seg(label ? `${label} ` : '', style.label), ...(pie ? [seg(pie, color)] : []), seg(bar, color), seg(empty.repeat(Math.max(0, cells - [...bar].length)), 'dim'), seg(` ${pct}`)], w);
  }
  const cells = Math.max(4, Math.min(30, w - label.length - pct.length - 3));
  const on = Math.round(share * cells);
  return cut([seg(label ? `${label} ` : '', style.label), seg(fill.repeat(on), color), seg(empty.repeat(cells - on), 'dim'), seg(` ${pct}`)], w);
}

function gauge(h: StreamHistory, style: ChartStyle, fit: Fit): Line[] {
  const s = h.state;
  if (!s || typeof s['v'] !== 'number') return [[seg('no value yet', 'dim')]];
  const max = typeof s['max'] === 'number' ? s['max'] : 1;
  const label = typeof s['label'] === 'string' ? s['label'].slice(0, 32) : '';
  return [gaugeLine(label, s['v'], max, fit.w, style, thresholdTone(s['v'], h.meta?.['thresholds']))];
}

interface HeatCells { readonly keys: string[]; readonly xs: string[]; readonly cells: Map<string, Map<string, number>> }

/** The heatmap's cells in the window: the keys in order, the x labels in arrival order, each key's value per x. */
function heatCells(h: StreamHistory, windowMs: number, nowMs: number, style: ChartStyle): HeatCells | null {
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
  if (!cells.size) return null;
  const xs = [...firstTs.keys()].sort((a, b) => (firstTs.get(a) ?? 0) - (firstTs.get(b) ?? 0));
  const seenKeys = new Set(cells.keys());
  return {keys: keys.filter((k) => seenKeys.has(k)), xs, cells};
}

/** The x labels row of a heatmap under its cells. */
function heatXLine(cols: readonly string[], keyW: number, style: ChartStyle): Line {
  const row = Array.from({length: cols.length}, () => ' ');
  const len = Math.max(...cols.map((x) => x.length));
  for (let c = 0; c + len <= cols.length; c += Math.max(len + 1, style.time_spacing)) for (let i = 0; i < (cols[c] ?? '').length; i++) row[c + i] = cols[c]?.[i] ?? ' ';
  return [seg(' '.repeat(keyW + 1)), seg(row.join('').trimEnd(), style.label)];
}

/** Heatmap: a row per key, a column per x (in arrival order, the newest that fit), shades from min to max. */
function heatmap(h: StreamHistory, windowMs: number, nowMs: number, style: ChartStyle, fit: Fit): Line[] {
  const hc = heatCells(h, windowMs, nowMs, style);
  if (!hc) return noPoints();
  if (style.heat === 'ramp') return heatRamp(h, hc, style, fit);
  const {keys: shownKeys, xs, cells} = hc;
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
  if (fit.rows - rowsShown.length >= 1) lines.push(heatXLine(cols, keyW, style));
  if (fit.rows - rowsShown.length >= 2) {
    const f = axisFormat(Math.min(...values), Math.max(...values), style);
    const low = f(Math.min(...values));
    const high = f(Math.max(...values));
    lines.push([seg(' '.repeat(keyW + 1)), seg(`${low} `, style.label), seg(style.heatmap, style.colors[0]), seg(` ${high}`, style.label)]);
  }
  return lines;
}

/**
 * The ramp style (needs 256 colours): 9 steps from the panel background to the first colour, two keys a
 * line with ▀ (the top half the first key, the bottom half the second), labelled k1/k2 with 3 letters
 * each; an odd last key on its own line with its full name. The legend is the ramp, and from 60 columns
 * it says which half is which.
 */
function heatRamp(h: StreamHistory, hc: HeatCells, style: ChartStyle, fit: Fit): Line[] {
  const {keys, xs, cells} = hc;
  const pairs: string[][] = [];
  for (let i = 0; i < keys.length; i += 2) pairs.push(keys.slice(i, i + 2));
  const extra = fit.rows - pairs.length;
  const shown = pairs.slice(0, Math.max(1, Math.min(pairs.length, fit.rows - (extra >= 2 ? 2 : extra >= 1 ? 1 : 0))));
  // 3 letters a key; keys that share their first 3 letters (pod-a, pod-b) take the first and the last 2 (p-a, p-b)
  const short = (k: string): string => (keys.some((o) => o !== k && o.slice(0, 3) === k.slice(0, 3)) && k.length > 3 ? `${k[0] ?? ''}${k.slice(-2)}` : k.slice(0, 3));
  const labelOf = (p: readonly string[]): string => (p.length === 2 ? `${short(p[0] ?? '')}/${short(p[1] ?? '')}` : (p[0] ?? '').slice(0, 16));
  const keyW = Math.min(16, Math.max(...shown.map((p) => labelOf(p).length)));
  const n = Math.max(1, Math.min(xs.length, fit.w - keyW - 1));
  const cols = xs.slice(-n);
  const values = shown.flat().flatMap((k) => cols.map((x) => cells.get(k)?.get(x)).filter((v): v is number => v !== undefined));
  const [lo, hi] = yRange(values, {...h, meta: null});
  const base = style.colors[0] ?? 'cyan';
  const ramp = (v: number | undefined): ColorName | undefined => (v === undefined ? undefined : mixColor(base, 1 + Math.round(((v - lo) / (hi - lo)) * 8)));
  const lines: Line[] = shown.map((p) => [seg(`${labelOf(p).padEnd(keyW)} `, style.label),
    ...cellsLine2(cols.map((x) => halfCell(ramp(cells.get(p[0] ?? '')?.get(x)), p.length === 2 ? ramp(cells.get(p[1] ?? '')?.get(x)) : undefined)))]);
  if (fit.rows - shown.length >= 1) lines.push(heatXLine(cols, keyW, style));
  if (fit.rows - shown.length >= 2) {
    const f = axisFormat(Math.min(...values), Math.max(...values), style);
    const steps: Seg[] = Array.from({length: 9}, (_, i) => seg('█', mixColor(base, i + 1)));
    lines.push([seg(' '.repeat(keyW + 1)), seg(`${f(Math.min(...values))} `, style.label), ...steps, seg(` ${f(Math.max(...values))}`, style.label),
      ...(fit.w >= 60 ? [seg('  ▀ top key · ▄ bottom key', 'dim')] : [])]);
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
  // the Look's styles per kind, then the stream's own meta.style on top (an explicit key wins)
  const style = styleOf(h.meta, lookStyle(drawLook(), colorLevel()));
  const box = style.box && f.rows >= 5 && f.width >= 10;
  const fit: Fit = {w: box ? f.width - 2 : f.width, rows: Math.max(1, box ? f.rows - 2 : f.rows), grow: f.grow ?? false, nowMs: f.nowMs};
  let lines: Line[];
  if (h.kind === 'bar') lines = bars(h, style, fit);
  else if (h.kind === 'gauge') lines = gauge(h, style, fit);
  else if (h.kind === 'heatmap') lines = heatmap(h, f.windowMs, f.nowMs, style, fit);
  else {
    const data = windowData(h, f.windowMs, f.nowMs);
    if (data.from === 'none') lines = noPoints();
    else if (h.kind === 'spark' || fit.rows < 2) lines = spark(h, data, style, fit);
    else if (h.kind === 'scatter') lines = braille(h, data, style, fit, 'scatter');
    else lines = style.line === 'braille' ? braille(h, data, style, fit, 'line') : style.area ? areaLine(h, data, style, fit) : asciiLine(h, data, style, fit);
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
