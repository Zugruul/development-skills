// The card of a pctl stream (model/pctl.ts): command time percentiles as a table, one row per kind,
// columns p50 p75 p95 p99 n. Each value has a small bar on one shared scale with the 5 s target as a
// marked line (┃); a value over 5 s is red and marked "!", from 2.5 s to 5 s amber and marked "^";
// with n under 20, p95 and p99 are dim and marked "~". Under the table, for the selected row, a
// sparkline of p50 (█) and p95 (▒) over the checks, with the 5 s line (─). Every sign has a text mark,
// so no colour is the only sign. At a narrow width the bars go first, then the kind column shrinks.

import {seg, type ColorName, type Line, type Seg} from './lines.js';
import type {StreamHistory} from './stream-history.js';
import {
  PCTL_MIN_N, PCTL_TARGET_MS, PCTL_WINDOW_LABEL, PCTL_WINDOWS, pctlKinds, pctlLevel, pctlSeries, pctlText,
  type PctlRow, type PctlWindow,
} from './pctl.js';

export interface PctlView {
  /** The selected row (clamped to the rows there are). */
  readonly row: number;
  readonly win: PctlWindow;
}

/** The sparkline's height in rows. */
export const PCTL_SPARK_H = 4;
const COLS = ['p50', 'p75', 'p95', 'p99'] as const;
const VAL_W = 6;

const lineWidth = (l: Line): number => l.reduce((n, s) => n + [...s.text].length, 0);
const cut = (l: Line, w: number): Line => {
  const out: Seg[] = [];
  let left = w;
  for (const s of l) {
    if (left <= 0) break;
    const chars = [...s.text];
    if (chars.length <= left) { out.push(s); left -= chars.length; continue; }
    out.push({...s, text: chars.slice(0, left).join('')});
    left = 0;
  }
  return out;
};
const fit = (s: string, w: number): string => (s.length <= w ? s.padEnd(w) : w <= 1 ? s.slice(0, w) : `${s.slice(0, w - 1)}…`);

const toneOf = (ms: number): ColorName | undefined => {
  const l = pctlLevel(ms);
  return l === 'over' ? 'red' : l === 'near' ? 'amber' : undefined;
};
const markOf = (ms: number): string => {
  const l = pctlLevel(ms);
  return l === 'over' ? '!' : l === 'near' ? '^' : ' ';
};

/** The top of the shared scale: whole seconds, at least 1.25 times the target. */
const scaleTop = (values: readonly number[]): number => Math.ceil(Math.max(PCTL_TARGET_MS * 1.25, ...values) / 1000) * 1000;

/** One value cell: [bar of `bar` cells, a space,] the value right-aligned in 6, its mark. */
function cell(ms: number, rough: boolean, bar: number, top: number): Line {
  const text = `${rough ? '~' : ''}${pctlText(ms)}`.padStart(VAL_W);
  const tone = rough ? 'dim' : toneOf(ms);
  const out: Seg[] = [];
  if (bar > 0) {
    const on = Math.min(bar, Math.round((ms / top) * bar));
    const at = Math.min(bar - 1, Math.floor((PCTL_TARGET_MS / top) * bar));
    let track = '';
    let trackOn = '';
    for (let i = 0; i < bar; i++) {
      if (i === at) {
        if (trackOn) out.push(seg(trackOn, rough ? 'dim' : (toneOf(ms) ?? 'cyan')));
        if (track) out.push(seg(track, 'dim'));
        trackOn = ''; track = '';
        out.push(seg('┃', 'fg'));
      } else if (i < on) trackOn += '█';
      else track += '·';
    }
    if (trackOn) out.push(seg(trackOn, rough ? 'dim' : (toneOf(ms) ?? 'cyan')));
    if (track) out.push(seg(track, 'dim'));
    out.push(seg(' '));
  }
  out.push({text, color: tone, bold: tone === 'red'});
  out.push(seg(markOf(ms), tone));
  return out;
}

interface Layout { readonly kindW: number; readonly bar: number; readonly nW: number; readonly gap: number }

/** The widths: the kind column (4 to 16), the bars (none under 3 cells), the n column. */
function layout(kinds: readonly string[], rows: readonly PctlRow[], width: number): Layout {
  const nW = Math.max(1, ...rows.map((r) => String(r.n).length));
  const want = Math.min(16, Math.max(4, ...kinds.map((k) => k.length)));
  // 2 (row mark) + kind + 4 × (1 + [bar + 1] + 7) + 1 + n
  const fixed = 2 + 4 * (1 + VAL_W + 1) + 1 + nW;
  const bar = Math.floor((width - fixed - want) / 4) - 1;
  if (bar >= 3) return {kindW: want, bar: Math.min(16, bar), nW, gap: 1};
  if (width - fixed >= Math.min(want, 8)) return {kindW: Math.max(4, Math.min(want, width - fixed)), bar: 0, nW, gap: 1};
  // narrow: no space before a value (its 6 columns and the mark before it keep them apart)
  return {kindW: Math.max(4, Math.min(want, width - fixed + 4)), bar: 0, nW, gap: 0};
}

/** The rows the card body wants: header lines, the table, the scale line, the sparkline and its legend. */
export function pctlBodyRows(h: StreamHistory): number {
  const n = Math.max(1, ...PCTL_WINDOWS.map((w) => pctlKinds(h.pctl, w).length));
  return 2 + n + 1 + 1 + PCTL_SPARK_H + 1;
}

/** The body of a pctl card, at most `width` columns a line. */
export function pctlLines(h: StreamHistory, v: PctlView, width: number): Line[] {
  const checks = h.pctl;
  const winText = `window ${PCTL_WINDOW_LABEL[v.win]}`;
  const head: Line = cut([seg(winText, 'grey'), seg(` · ${checks.length} check${checks.length === 1 ? '' : 's'}`, 'dim')], width);
  const kinds = pctlKinds(checks, v.win);
  const last = checks[checks.length - 1]?.wins[v.win] ?? {};
  if (!kinds.length) return [head, [seg(checks.length ? `no samples in this window (${PCTL_WINDOW_LABEL[v.win]})` : 'no records yet', 'dim')]];
  const rows = kinds.map((k) => last[k] as PctlRow);
  const sel = Math.max(0, Math.min(kinds.length - 1, v.row));
  const top = scaleTop(rows.flatMap((r) => COLS.map((c) => r[c])));
  const L = layout(kinds, rows, width);
  const cellW = (L.bar > 0 ? L.bar + 1 : 0) + VAL_W + 1;
  const out: Line[] = [head];
  out.push(cut([seg(`  ${fit('kind', L.kindW)}`, 'grey', true),
    ...COLS.map((c) => seg(`${' '.repeat(L.gap)}${c.padStart(cellW - 1)} `, 'grey', true)), seg(` ${'n'.padStart(L.nW)}`, 'grey', true)], width));
  kinds.forEach((k, i) => {
    const r = rows[i] as PctlRow;
    const rough = r.n < PCTL_MIN_N;
    const on = i === sel;
    out.push(cut([seg(on ? '> ' : '  ', 'cyan', true), {text: fit(k, L.kindW), color: 'fg', bold: on},
      ...COLS.flatMap((c) => [seg(' '.repeat(L.gap)), ...cell(r[c], rough && (c === 'p95' || c === 'p99'), L.bar, top)]),
      seg(` ${String(r.n).padStart(L.nW)}`, rough ? 'amber' : 'grey')], width));
  });
  out.push(cut(width >= 60
    ? [seg(L.bar > 0 ? `scale 0-${pctlText(top)} · ┃ 5s target · ` : '5s target · ', 'dim'),
      seg('! over 5s', 'red'), seg(' · ', 'dim'), seg('^ over 2.5s', 'amber'), seg(` · ~ n under ${PCTL_MIN_N}`, 'dim')]
    : [seg('! >5s', 'red'), seg(' ', 'dim'), seg('^ >2.5s', 'amber'), seg(` ~ n<${PCTL_MIN_N}`, 'dim')], width));
  out.push(...spark(checks, v.win, kinds[sel] as string, width));
  return out;
}

/** The sparkline of p50 and p95 of one kind over the checks: PCTL_SPARK_H rows, then its legend. */
function spark(checks: StreamHistory['pctl'], win: PctlWindow, kind: string, width: number): Line[] {
  const labW = 5;
  const cols = Math.max(1, width - labW - 2);
  const p50 = pctlSeries(checks, win, kind, 'p50').slice(-cols);
  const p95 = pctlSeries(checks, win, kind, 'p95').slice(-cols);
  const top = scaleTop(p95.filter((x): x is number => x !== null));
  const step = top / PCTL_SPARK_H;
  const out: Line[] = [cut([seg(`${kind} over the checks`, 'fg', true)], width)];
  for (let r = PCTL_SPARK_H - 1; r >= 0; r--) {
    const lo = r * step;
    const hi = lo + step;
    const mid = lo + step / 2;
    const hasTarget = PCTL_TARGET_MS >= lo && PCTL_TARGET_MS < hi;
    const label = r === PCTL_SPARK_H - 1 ? pctlText(top) : hasTarget ? '5s' : r === 0 ? '0' : '';
    const line: Seg[] = [seg(`${label.padStart(labW)} `, hasTarget ? 'fg' : 'dim'), seg(hasTarget ? '┤' : '│', 'dim')];
    let run = '';
    let runTone: ColorName | undefined = 'dim';
    const flush = (): void => { if (run) line.push(seg(run, runTone)); run = ''; };
    p50.forEach((a, i) => {
      const b = p95[i] ?? null;
      let ch = ' ';
      let tone: ColorName | undefined = 'dim';
      if (a !== null && a >= mid) { ch = '█'; tone = toneOf(a) ?? 'cyan'; }
      else if (b !== null && b >= mid) { ch = '▒'; tone = toneOf(b) ?? 'grey'; }
      else if (hasTarget) { ch = '─'; tone = 'fg'; }
      if (tone !== runTone) { flush(); runTone = tone; }
      run += ch;
    });
    flush();
    out.push(cut(line, width));
  }
  const lastOf = (s: readonly (number | null)[]): number | null => [...s].reverse().find((x) => x !== null) ?? null;
  const a = lastOf(p50);
  const b = lastOf(p95);
  const val = (x: number | null): Line => (x === null ? [seg('-', 'dim')] : [{text: `${pctlText(x)}${markOf(x).trim()}`, color: toneOf(x) ?? 'fg', bold: true}]);
  out.push(cut([seg(' '.repeat(labW + 2)), seg('█ p50 ', 'cyan'), ...val(a), seg('  ▒ p95 ', 'grey'), ...val(b), seg('  ─ 5s', 'fg')], width));
  return out.map((l) => (lineWidth(l) > width ? cut(l, width) : l));
}
