// The overview strip and the stats popup drawn in terminal cells: their lines, segments and tones.
// The numbers (medians, today's counts, the slow node, the hourly buckets) are data: model/stats.ts.

import {fitSegs, MARK_SEG, seg, type Line, type Seg} from './lines.js';
import {flagNumbers, withMarks} from './pr-mark.js';
import {SECTION_COLOR} from './tones.js';
import {marksOn, spark, sparkMarks} from './observe-cells.js';
import type {Section, ViewSnapshot} from './types.js';
import {hhmm, isoOf, oldestAsk, plural, statItems} from './stats.js';

// ---- the overview strip ----

/** The sections the strip counts, with a long and a short label; finished lanes are not counted. */
const STRIP: readonly (readonly [Section, string, string])[] = [
  ['needs', 'needs', 'need'], ['monitoring', 'monitoring', 'mon'], ['ingestion', 'ingest', 'ing'], ['paused', 'paused', 'pause'], ['planning', 'plan', 'plan'], ['working', 'work', 'work'],
  ['reviewing', 'review', 'rev'], ['landable', 'land', 'land'], ['queued', 'queued', 'q'],
];

/**
 * The strip above the list: coloured counts of the open sections and the oldest
 * open ask. Both describe the current state of the lanes in view, so they are
 * complete for them. It shortens to fit: short labels, then bare counts, then no ask.
 */
export function overviewLine(snap: ViewSnapshot, width: number): Line {
  const counts = STRIP.map(([s, long, short]) => ({s, long, short, n: snap.lanes.filter((l) => l.section === s).length})).filter((c) => c.n > 0);
  if (!counts.length) return [seg('nothing open', 'grey')];
  const ask = oldestAsk(snap.lanes, snap.now);
  const askText = (short: boolean): string => (ask ? `${short ? 'ask' : 'oldest ask'} ${ask.age}${ask.never ? '*' : ''}` : '');
  const build = (labels: 'long' | 'short' | 'bare', askForm: 'long' | 'short' | 'none'): Seg[] => {
    const out: Seg[] = [];
    counts.forEach((c, i) => {
      const gap = i === 0 ? '' : labels === 'long' ? '  ' : ' ';
      const label = labels === 'long' ? ` ${c.n} ${c.long}` : labels === 'short' ? `${c.n} ${c.short}` : `${c.n}`;
      out.push(seg(`${gap}●`, SECTION_COLOR[c.s]), seg(label, labels === 'bare' ? SECTION_COLOR[c.s] : 'grey'));
    });
    const a = askForm === 'none' ? '' : askText(askForm === 'short');
    if (a) out.push(seg(labels === 'long' ? '  ·  ' : ' · ', 'dim'), seg(a, 'amber'));
    return out;
  };
  const tries: readonly (readonly ['long' | 'short' | 'bare', 'long' | 'short' | 'none'])[] = [
    ['long', 'long'], ['short', 'long'], ['short', 'short'], ['bare', 'short'], ['bare', 'none'],
  ];
  for (const [labels, askForm] of tries) {
    const segs = build(labels, askForm);
    if (segs.reduce((n, s) => n + s.text.length, 0) <= width) return segs;
  }
  // even bare counts are too wide: as many as fit
  const out: Seg[] = [];
  let used = 0;
  for (const s of build('bare', 'none')) {
    if (used + s.text.length > width) break;
    out.push(s);
    used += s.text.length;
  }
  return out;
}

/** The stats popup's lines: the coverage on top, then each line with its source and coverage under it. */
export function statsLines(snap: ViewSnapshot, width: number): Line[] {
  const out: Line[] = [];
  const top = Math.max(0, ...snap.lanes.map((l) => l.stats_window?.hour_start ?? 0));
  const stale = top > 0 && Date.parse(snap.now) / 1000 - top >= 3600;
  out.push(...fitSegs([seg(`lanes in view; a cleared lane is gone (${plural(snap.lanes.length, 'lane')})`, 'grey'),
    ...(stale ? [seg(`  as of ${hhmm(snap.writtenAt || isoOf(top))}`, 'amber')] : [])], width, 2));
  const labelW = Math.min(38, Math.max(12, Math.floor(width * 0.55)));
  for (const it of statItems(snap)) {
    out.push([]);
    // spark marks: ↓min ↑max after the spark, only when the line still fits on one line (else as today)
    const marks = it.counts && marksOn() ? sparkMarks(it.counts) : '';
    const body = it.counts ? `${spark(it.counts)}${marks && labelW + spark(it.counts).length + marks.length + 1 + it.value.length <= width ? marks : ''} ${it.value}` : it.value;
    out.push(...fitSegs([seg(`${it.label} `.padEnd(labelW), 'fg', true), seg(body, it.failed ? 'red' : (it.value.startsWith('n/a') ? 'amber' : 'fg'))], width, 2));
    for (const [i, d] of (it.detail ?? []).entries()) {
      const num = it.conflicts?.get(i);
      out.push(...fitSegs([seg(`  ${d}`, 'grey')], width, 4).map((l) => (num ? withMarks(flagNumbers(l, [num]), width, MARK_SEG) : l)));
    }
    for (const n of it.notes) out.push(...fitSegs([seg(`  ${n}`, 'dim')], width, 4));
  }
  return out;
}
