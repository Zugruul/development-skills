// Every look choice of the data pane's charts, in one place (plan section 3, "Chart look: easy to
// adjust"). No renderer (model/charts-cells.ts) holds a look constant of its own: a look change is one edit
// here and an update of the goldens (test/goldens/charts/, UPDATE_GOLDENS=1).
// A stream may override these names in meta.style (references/monitor.md, "Schema v1"). The writer
// already keeps only known keys, finite numbers and text of at most 16 characters; styleOf checks
// again and ignores anything else.

import type {ColorName} from './lines.js';
import type {Look} from './look.js';

export type LineStyle = 'asciichart' | 'braille';
export type YFormat = 'auto' | 'fixed' | 'si';

export interface ChartStyle {
  /** asciichart's height: the plot rows less one (a card draws height + 1 rows, then the time axis). */
  readonly height: number;
  /** The least width of the y labels, in columns. */
  readonly padding: number;
  /** The y labels: fixed decimals, SI suffixes (1.2k), or auto (SI from 10,000 up). */
  readonly format: YFormat;
  readonly decimals: number;
  /** asciichart's 10 drawing characters. */
  readonly symbols: readonly string[];
  /** The series colour order (a series' meta colour comes first). */
  readonly colors: readonly ColorName[];
  readonly line: LineStyle;
  /** The time axis: the label format (auto: hh:mm:ss when two labels are under a minute apart) and the least columns between two labels. */
  readonly time_format: 'auto' | 'hh:mm' | 'hh:mm:ss';
  readonly time_spacing: number;
  /** A frame around the chart. */
  readonly box: boolean;
  /** The card title above or below the chart. */
  readonly title_pos: 'top' | 'bottom';
  /** The unit: in the card title, beside the y labels, or not shown. */
  readonly unit_pos: 'title' | 'label' | 'none';
  /** The spark characters, lowest first. */
  readonly spark: string;
  /** The bar's full cell, then the tail of a value under one cell. */
  readonly bar: string;
  /** The gauge's filled and empty cell. */
  readonly gauge: string;
  /** The heatmap shades, lowest first. */
  readonly heatmap: string;
  /** The box characters: top-left, top-right, bottom-left, bottom-right, across, down. */
  readonly frame: string;
  /** The colours of the chart parts that are no series. */
  readonly axis: ColorName;
  readonly label: ColorName;
  // The Look (model/look.ts, set by lookStyle); a stream's meta.style cannot set these.
  /** line axes: ticks at 1, 2, 2.5 or 5 × 10ⁿ, the unit on top, end labels, ┴ ticks and now. */
  readonly axes: boolean;
  /** line area: the first series as half blocks over a filled area (needs 256 colours). */
  readonly area: boolean;
  /** bars and gauges in steps of one eighth of a cell. */
  readonly eighths: boolean;
  /** a pie glyph before each gauge. */
  readonly pie: boolean;
  /** spark marks: ↓min ↑max, the smallest threshold and the breach cells. */
  readonly spark_marks: boolean;
  /** the heatmap: today's shades, or the ramp (2 keys a line with ▀, needs 256 colours). */
  readonly heat: 'shades' | 'ramp';
  /** No colour (NO_COLOR): a spark row with a breach gets ! after it. */
  readonly mono: boolean;
}

export const DEFAULT_STYLE: ChartStyle = {
  height: 8,
  padding: 0,
  format: 'auto',
  decimals: 1,
  symbols: ['┼', '┤', '╶', '╴', '─', '╰', '╭', '╮', '╯', '│'],
  colors: ['cyan', 'amber', 'green', 'purple', 'red', 'blue'],
  line: 'asciichart',
  time_format: 'auto',
  time_spacing: 12,
  box: false,
  title_pos: 'top',
  unit_pos: 'title',
  spark: '▁▂▃▄▅▆▇█',
  bar: '█▏',
  gauge: '█░',
  heatmap: '░▒▓█',
  frame: '┌┐└┘─│',
  axis: 'dim',
  label: 'grey',
  axes: false,
  area: false,
  eighths: false,
  pie: false,
  spark_marks: false,
  heat: 'shades',
  mono: false,
};

/**
 * The chart style of the Look's line, bars, spark and heatmap kinds at a colour depth (0 to 3): today's
 * look is DEFAULT_STYLE itself; area and ramp need 256 colours and draw today's line and shades below.
 * The stream's own meta.style comes on top of it (styleOf(meta, lookStyle(...))).
 */
export function lookStyle(look: Look, level: number): ChartStyle {
  const deep = level >= 2;
  const area = deep && (look.line === 'area' || look.line === 'area+axes');
  const axes = look.line === 'axes' || look.line === 'area+axes';
  const heat = deep && look.heatmap === 'ramp' ? 'ramp' : 'shades';
  const eighths = look.bars !== 'today';
  const pie = look.bars === 'eighths+pie';
  const marks = look.spark === 'marks';
  const mono = level <= 0;
  if (!area && !axes && heat === 'shades' && !eighths && !marks) return DEFAULT_STYLE;
  return {...DEFAULT_STYLE, axes, area, heat, eighths, pie, spark_marks: marks, mono};
}

/** The tone names of references/monitor.md and model/tones.ts, as colours. */
const TONES: Readonly<Record<string, ColorName>> = {cyan: 'cyan', amber: 'amber', red: 'red', green: 'green', grey: 'grey', purple: 'purple', blue: 'blue'};
export const toneColor = (name: unknown): ColorName | null => (typeof name === 'string' ? TONES[name] ?? null : null);

const isObj = (v: unknown): v is Record<string, unknown> => typeof v === 'object' && v !== null && !Array.isArray(v);
const int = (v: unknown, lo: number, hi: number): number | null => (typeof v === 'number' && Number.isFinite(v) ? Math.max(lo, Math.min(hi, Math.round(v))) : null);
const chars = (v: unknown, min: number): string | null => (typeof v === 'string' && [...v].length >= min && v.length <= 16 && !/[\x00-\x1f\x7f-\x9f]/.test(v) ? v : null);
const oneOf = <T extends string>(v: unknown, names: readonly T[]): T | null => (typeof v === 'string' && (names as readonly string[]).includes(v) ? v as T : null);

/** The style of a stream: the defaults, then the known keys of meta.style that pass their check. */
export function styleOf(meta: Record<string, unknown> | null | undefined, base: ChartStyle = DEFAULT_STYLE): ChartStyle {
  const s = meta?.['style'];
  if (!isObj(s)) return base;
  const colors = Array.isArray(s['colors']) ? s['colors'].map(toneColor).filter((c): c is ColorName => c !== null).slice(0, 8) : [];
  return {
    ...base,
    height: int(s['height'], 1, 30) ?? base.height,
    padding: int(s['padding'], 0, 16) ?? base.padding,
    format: oneOf(s['format'], ['auto', 'fixed', 'si'] as const) ?? base.format,
    decimals: int(s['decimals'], 0, 6) ?? base.decimals,
    colors: colors.length ? colors : base.colors,
    line: oneOf(s['line'], ['asciichart', 'braille'] as const) ?? base.line,
    box: typeof s['box'] === 'boolean' ? s['box'] : base.box,
    title_pos: oneOf(s['title_pos'], ['top', 'bottom'] as const) ?? base.title_pos,
    unit_pos: oneOf(s['unit_pos'], ['title', 'label', 'none'] as const) ?? base.unit_pos,
    spark: chars(s['spark'], 2) ?? base.spark,
    bar: chars(s['bar'], 1) ?? base.bar,
    gauge: chars(s['gauge'], 2) ?? base.gauge,
    heatmap: chars(s['heatmap'], 2) ?? base.heatmap,
  };
}

const SI: readonly (readonly [number, string])[] = [[1e12, 'T'], [1e9, 'G'], [1e6, 'M'], [1e3, 'k']];
const trim = (s: string): string => (s.includes('.') ? s.replace(/\.?0+$/, '') : s);

/** A value: fixed decimals, or SI (12.3k, 2.5M) with format si, or auto (SI from 10,000 up). */
export function formatY(v: number, style: ChartStyle): string {
  return axisFormat(v, v, style)(v);
}

/**
 * One format for every label of an axis from lo to hi: SI for all of them with format si, or with auto
 * when the larger end reaches 10,000; else fixed decimals for all. So one axis never mixes 11.6k and 9050.0.
 */
export function axisFormat(lo: number, hi: number, style: ChartStyle): (v: number) => string {
  const top = Math.max(Math.abs(lo), Math.abs(hi));
  const si = style.format === 'si' || (style.format === 'auto' && top >= 10_000);
  if (!si) return (v) => fixed(v, style.decimals);
  // one SI scale for the whole axis, from its larger end: -200 on a 12k axis is -0.2k
  const [n, suffix] = SI.find(([k]) => top >= k) ?? [1, ''];
  return (v) => (Number.isFinite(v) ? `${noNegZero(trim((v / n).toFixed(suffix ? Math.max(1, style.decimals) : style.decimals)))}${suffix}` : '');
}

const noNegZero = (s: string): string => (/^-0(\.0*)?$/.test(s) ? s.slice(1) : s);
const fixed = (v: number, decimals: number): string => (Number.isFinite(v) ? noNegZero(v.toFixed(decimals)) : '');

/** A time on the axis, in the local time zone; `stepMs` (the time between two labels) decides auto. */
export function formatTime(ms: number, style: ChartStyle, stepMs = Number.POSITIVE_INFINITY): string {
  const t = new Date(ms).toTimeString();
  const seconds = style.time_format === 'hh:mm:ss' || (style.time_format === 'auto' && stepMs < 60_000);
  return seconds ? t.slice(0, 8) : t.slice(0, 5);
}

/** The colour of series i: its meta colour, else the style's order. */
export function seriesColor(i: number, metaColor: unknown, style: ChartStyle): ColorName {
  return toneColor(metaColor) ?? style.colors[i % style.colors.length] ?? 'fg';
}

/** The tone of a value by meta.thresholds ({gte, lte, tone}): the first that holds, else null. */
export function thresholdTone(v: number, thresholds: unknown): ColorName | null {
  if (!Array.isArray(thresholds)) return null;
  for (const t of thresholds) {
    if (!isObj(t)) continue;
    const gte = typeof t['gte'] === 'number' ? t['gte'] : null;
    const lte = typeof t['lte'] === 'number' ? t['lte'] : null;
    if (gte === null && lte === null) continue;
    if ((gte === null || v >= gte) && (lte === null || v <= lte)) return toneColor(t['tone']);
  }
  return null;
}
