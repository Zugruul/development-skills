// The overview strip and the stats popup (panel-ux PR 4). Pure functions over
// view.json: every count comes from a field the engine computed over the whole
// lane file (src/view.sh), never from a bounded list. Each stats line names its
// source and its coverage; a lane whose view.json lacks a field counts as
// "engine too old", and a line no lane reports shows "n/a: engine too old", never 0.

import {duration, seconds, waitsForUser} from './derive.js';
import {factsStatus} from './facts.js';
import {fitSegs, seg, type ColorName, type Line, type Seg} from './lines.js';
import {SECTION_COLOR} from './tones.js';
import type {Check, GraphNode, Lane, Section, ViewSnapshot} from './types.js';

/** The median of a list, or null under 3 values (too few to mean anything). */
export function median(values: readonly number[]): number | null {
  if (values.length < 3) return null;
  const v = [...values].sort((a, b) => a - b);
  const mid = Math.floor(v.length / 2);
  return v.length % 2 ? (v[mid] as number) : ((v[mid - 1] as number) + (v[mid] as number)) / 2;
}

const DAY_MS = 86_400_000;
const pad2 = (n: number): string => String(n).padStart(2, '0');
const msOf = (t: string | number | null | undefined): number => (typeof t === 'number' ? t : t ? Date.parse(t) : NaN);

/** The one format of every time the panel draws: local "HH:MM" ("HH:MM:SS" with secs), with the
 * month and day first ("12-04 12:48") when `long` (a span over 24 h). A number is epoch ms; "?" for no time.
 * The engine and the panel run on one machine, in one time zone. */
export function clockText(t: string | number, long: boolean, secs = false): string {
  const d = new Date(msOf(t));
  if (Number.isNaN(d.getTime())) return '?';
  const time = `${pad2(d.getHours())}:${pad2(d.getMinutes())}${secs ? `:${pad2(d.getSeconds())}` : ''}`;
  return long ? `${pad2(d.getMonth() + 1)}-${pad2(d.getDate())} ${time}` : time;
}

/** True when the times (ISO text or epoch ms; the invalid ones left out) cover more than 24 h. */
export function spansDay(times: readonly (string | number | null | undefined)[]): boolean {
  const ms = times.map(msOf).filter(Number.isFinite);
  return ms.length > 1 && Math.max(...ms) - Math.min(...ms) > DAY_MS;
}

/** True when the lane has lived more than 24 h: from its oldest known time (history, node starts,
 * state spans, state since) to now. Every time drawn for such a lane carries its date (clockText). */
export function laneOverDay(lane: Lane, now: string): boolean {
  const lines = lane.audit ?? lane.recent;
  const first = /^\d{4}-\d\d-\d\dT[\d:]+Z/.exec(lines[0] ?? '')?.[0];
  return spansDay([now, first, lane.state_since, ...lane.nodes.map((n) => n.started_at), ...(lane.flow?.states ?? []).map((s) => s.since)]);
}

/** A time as local hh:mm; a number is epoch seconds. */
export function hhmm(t: string | number): string {
  return clockText(typeof t === 'number' ? t * 1000 : t, false);
}

const isoOf = (epochS: number): string => new Date(epochS * 1000).toISOString();

// ---- the overview strip ----

/** The sections the strip counts, with a long and a short label; finished lanes are not counted. */
const STRIP: readonly (readonly [Section, string, string])[] = [
  ['needs', 'needs', 'need'], ['monitoring', 'monitoring', 'mon'], ['ingestion', 'ingest', 'ing'], ['paused', 'paused', 'pause'], ['planning', 'plan', 'plan'], ['working', 'work', 'work'],
  ['reviewing', 'review', 'rev'], ['landable', 'land', 'land'], ['queued', 'queued', 'q'],
];

/** The oldest open question that waits for the user: its age, and * when it was never put to the user (its at time). */
function oldestAsk(lanes: readonly Lane[], now: string): {age: string; never: boolean} | null {
  let best: {t: number; never: boolean} | null = null;
  for (const l of lanes) {
    // what NEEDS YOU does not show, the strip does not count: a finished lane waits for no answer
    // (Item 3), and a merged or working lane's question is not under NEEDS YOU
    if (l.section !== 'needs') continue;
    for (const q of l.questions) {
      if (!waitsForUser(q) || q.kind === 'close' || q.kind === 'advice') continue;
      const when = q.asked_at ?? q.at ?? null;
      const t = when ? Date.parse(when) : NaN;
      if (!Number.isFinite(t)) continue;
      if (best === null || t < best.t) best = {t, never: !q.asked_at};
    }
  }
  if (!best) return null;
  return {age: duration(new Date(best.t).toISOString(), now) || '0m', never: best.never};
}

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

// ---- the stats popup ----

/** One stats line: its label (as on screen), the value, and dim lines under it (source, coverage, detail). */
interface StatLine {
  readonly label: string;
  readonly value: string;
  readonly color?: ColorName;
  readonly notes: readonly string[];
  readonly detail?: readonly string[];
}

const TOO_OLD = 'n/a: engine too old';
const plural = (n: number, word: string): string => `${n} ${word}${n === 1 ? '' : 's'}`;

/** Lanes split by what their view.json says about today: counted (today's window), from an earlier day, or no field. */
function todayLanes(lanes: readonly Lane[], has: (l: Lane) => boolean): {counted: Lane[]; older: number; missing: number} {
  const dayStart = Math.max(-1, ...lanes.filter((l) => l.stats_window && has(l)).map((l) => l.stats_window?.day_start ?? -1));
  const counted: Lane[] = [];
  let older = 0;
  let missing = 0;
  for (const l of lanes) {
    if (!l.stats_window || !has(l)) missing += 1;
    else if (l.stats_window.day_start === dayStart) counted.push(l);
    else older += 1;
  }
  return {counted, older, missing};
}

/** The coverage words of a today line: "(3 of 5 lanes)" when some lanes do not report it. */
function partOf(t: {counted: Lane[]; older: number; missing: number}, total: number): string {
  return t.counted.length < total ? ` (${t.counted.length} of ${total} lanes)` : '';
}

function partNotes(t: {older: number; missing: number}): string[] {
  const out: string[] = [];
  if (t.missing) out.push(`${plural(t.missing, 'lane')} with no count: ${TOO_OLD}`);
  if (t.older) out.push(`${plural(t.older, 'lane')} from an earlier day not counted`);
  return out;
}

/**
 * A check's verdict as the engine gives it (scripts/src/ci.sh ci_verdict): a check run that completed
 * with any conclusion but success, neutral or skipped failed, one not completed is pending; a status
 * context failed on FAILURE or ERROR and is pending on any other state but SUCCESS.
 */
function checkVerdict(c: Check): 'failed' | 'pending' | 'ok' {
  const up = (v: string | null | undefined): string => (v ?? '').toUpperCase();
  if ('status' in c || 'conclusion' in c) {
    if (up(c.status) !== 'COMPLETED') return 'pending';
    return ['SUCCESS', 'NEUTRAL', 'SKIPPED'].includes(up(c.conclusion)) ? 'ok' : 'failed';
  }
  if (['FAILURE', 'ERROR'].includes(up(c.state))) return 'failed';
  return up(c.state) === 'SUCCESS' ? 'ok' : 'pending';
}

const SPARK = '▁▂▃▄▅▆▇█';

/**
 * The runs started in each of the last 12 hours, over all lanes, aligned to the
 * newest hour any lane's view has: a lane whose view is older does not cover its
 * newest hours, and those buckets are incomplete (null). A lane whose hours start
 * off the hour of the others (views on both sides of a 30-minute clock change) has
 * buckets that each straddle two hours: a bucket with runs leaves both hours
 * incomplete, as its counts do not say in which of the two the runs started.
 */
export function hourlyBuckets(lanes: readonly Lane[]): {readonly hourStart: number; readonly counts: readonly (number | null)[]; readonly lanes: number} | null {
  const have = lanes.filter((l) => l.stats_window && l.runs_hourly);
  if (!have.length) return null;
  const top = Math.max(...have.map((l) => l.stats_window?.hour_start ?? 0));
  const counts: (number | null)[] = Array.from({length: 12}, () => 0);
  for (const l of have) {
    const behind = top - (l.stats_window?.hour_start ?? top);
    const shift = Math.floor(behind / 3600);
    const split = behind % 3600 !== 0;
    const at = (j: number): number => l.runs_hourly?.[j] ?? 0;
    for (let i = 0; i < 12; i++) {
      const j = i + shift;
      const c = counts[i];
      if (c === null || c === undefined) continue;
      if (!split) counts[i] = j > 11 ? null : c + at(j);
      // hour i holds the end of the lane's bucket j and the start of bucket j + 1
      else counts[i] = j + 1 > 11 || at(j) > 0 || at(j + 1) > 0 ? null : c;
    }
  }
  return {hourStart: top, counts, lanes: have.length};
}

function sparkline(counts: readonly (number | null)[]): string {
  const max = Math.max(0, ...counts.map((c) => c ?? 0));
  return counts.map((c) => {
    if (c === null) return '▒';
    if (c === 0 || max === 0) return SPARK[0];
    return SPARK[Math.max(1, Math.round((c / max) * (SPARK.length - 1)))];
  }).join('');
}

function statItems(snap: ViewSnapshot): StatLine[] {
  const lanes = snap.lanes;
  const total = lanes.length;
  const nowMs = Date.parse(snap.now);
  const items: StatLine[] = [];

  // 1. lanes that entered an end state today
  const ent = todayLanes(lanes, (l) => l.entered_today !== undefined);
  const entered = ent.counted.filter((l) => (l.entered_today ?? []).length > 0);
  items.push({
    label: 'entered DONE, MERGED or CLOSED today',
    value: ent.counted.length ? `${plural(entered.length, 'lane')}${partOf(ent, total)}` : TOO_OLD,
    notes: ['from each lane history (state lines, lane closed); one lane counts once', ...partNotes(ent)],
    detail: entered.map((l) => `${l.lane} → ${(l.entered_today ?? []).map((e) => `${e.to} ${hhmm(e.at)}`).join(', ')}`),
  });

  // 2-5. today's answers
  const ans = todayLanes(lanes, (l) => l.answer_stats !== undefined);
  const stats = ans.counted.map((l) => l.answer_stats).filter((a): a is NonNullable<Lane['answer_stats']> => a !== undefined);
  const sum = (k: 'answered_user' | 'answered_afk' | 'answered_unknown' | 'withdrawn'): number => stats.reduce((n, a) => n + a[k], 0);
  const some = ans.counted.length > 0;
  const unknown = sum('answered_unknown');
  items.push({
    label: 'your answers today',
    value: some ? `${sum('answered_user')}${partOf(ans, total)}` : TOO_OLD,
    notes: [...(some && unknown > 0 ? [`+ ${unknown} with no author recorded (before --by)`] : []),
      'from every question of the lane files (lane.sh answer)', ...partNotes(ans)],
  });
  const waits = stats.flatMap((a) => a.wait_s_user);
  const incomplete = stats.some((a) => a.wait_total !== undefined && a.wait_total > a.wait_s_user.length);
  const med = median(waits);
  items.push({
    label: 'median time to your answer',
    value: !some ? TOO_OLD : incomplete ? 'n/a (incomplete)' : med === null ? 'n/a (under 3 values)' : seconds(Math.round(med)),
    notes: [`from asked_at (else the question's at) to answered_at, ${plural(waits.length, 'answer')}`],
  });
  items.push({label: 'AFK answers today', value: some ? `${sum('answered_afk')}${partOf(ans, total)}` : TOO_OLD, notes: ['lane.sh answer --by afk']});
  items.push({label: 'withdrawn or dismissed today', value: some ? `${sum('withdrawn')}${partOf(ans, total)}` : TOO_OLD, notes: ['lane.sh withdraw, [x] in the panel, a merge']});

  // 6. the longest-running node now (the current state: complete for the lanes in view)
  let longest: {lane: Lane; node: GraphNode; ms: number} | null = null;
  let noStart = 0;
  for (const l of lanes) {
    for (const n of l.nodes) {
      if (n.status !== 'running') continue;
      const t = n.started_at ? Date.parse(n.started_at) : NaN;
      if (!Number.isFinite(t)) { noStart += 1; continue; }
      if (!longest || nowMs - t > longest.ms) longest = {lane: l, node: n, ms: nowMs - t};
    }
  }
  items.push({
    label: 'longest-running node now',
    value: longest ? `${longest.lane.lane} · ${longest.node.node} ${duration(longest.node.started_at, snap.now) || '0m'}` : 'none running',
    notes: ['nodes running now, from started_at', ...(noStart ? [`${plural(noStart, 'running node')} with no start time recorded`] : [])],
  });

  // 7. open retries
  const retried = lanes.filter((l) => l.section !== 'done' && l.section !== 'closed')
    .flatMap((l) => l.nodes.filter((n) => n.retries > 0).map((n) => ({l, n})));
  items.push({
    label: 'open retries',
    value: retried.length ? `${plural(retried.length, 'node')}, ↺${retried.reduce((k, r) => k + r.n.retries, 0)}` : '0',
    notes: ['nodes[].retries of lanes not DONE or CLOSED'],
    detail: retried.slice(0, 5).map((r) => `${r.l.lane} · ${r.n.node} ↺${r.n.retries}`).concat(retried.length > 5 ? [`+${retried.length - 5} more`] : []),
  });

  // 8. failed checks (the facts cache; the panel calls no gh)
  const failed: string[] = [];
  let pending = 0;
  for (const l of lanes) {
    for (const p of l.prs) {
      if (Array.isArray(p.checks)) {
        for (const c of p.checks as readonly Check[]) {
          const v = checkVerdict(c);
          if (v === 'failed') failed.push(`${l.lane} #${p.number} ${c.name ?? c.context ?? '?'}`);
          else if (v === 'pending') pending += 1;
        }
      } else if (p.checks === 'fail') failed.push(`${l.lane} #${p.number} (roll-up)`);
      else if (p.checks === 'pending') pending += 1;
    }
  }
  items.push({
    label: 'failed checks',
    value: `${failed.length}`,
    color: failed.length ? 'red' : undefined,
    notes: [`pull request checks of the GitHub facts cache, ${factsStatus(lanes, snap.now)}`,
      ...(pending ? [`${plural(pending, 'pending check')} not counted`] : [])],
    detail: failed.slice(0, 5).concat(failed.length > 5 ? [`+${failed.length - 5} more`] : []),
  });

  // 9. node runs started an hour, the last 12 hours
  const b = hourlyBuckets(lanes);
  items.push({
    label: 'node runs started an hour, last 12 h',
    value: b ? `${sparkline(b.counts)} ${b.counts.reduce<number>((n, c) => n + (c ?? 0), 0)}${b.lanes < total ? ` (${b.lanes} of ${total} lanes)` : ''}` : TOO_OLD,
    notes: b ? [`from ${hhmm(b.hourStart - 11 * 3600)} to now, every run in the lane histories`,
      ...(b.counts.some((c) => c === null) ? ['▒ an hour that a lane\'s view does not cover, or splits at a clock change'] : [])] : [],
  });
  return items;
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
    out.push(...fitSegs([seg(`${it.label} `.padEnd(labelW), 'fg', true), seg(it.value, it.color ?? (it.value.startsWith('n/a') ? 'amber' : 'fg'))], width, 2));
    for (const d of it.detail ?? []) out.push(...fitSegs([seg(`  ${d}`, 'grey')], width, 4));
    for (const n of it.notes) out.push(...fitSegs([seg(`  ${n}`, 'dim')], width, 4));
  }
  return out;
}

// ---- the slow-node mark ----

export interface Slow {
  /** How long the node runs now, in seconds. */
  readonly runS: number;
  /** The median of the earlier runs of the same node name in the lanes shown. */
  readonly medianS: number;
  readonly samples: number;
  /** Some lane kept only its last 10 runs of that node: the median is of those. */
  readonly limited: boolean;
}

/**
 * A running node that runs over twice the median of the same node name's earlier
 * runs in the lanes shown, with at least 3 of them (from runs: the last 10 a node
 * keeps); else null.
 */
export function slowNode(lane: Lane, node: GraphNode, peers: readonly Lane[], now: string): Slow | null {
  if (node.status !== 'running' || !node.started_at) return null;
  const runS = (Date.parse(now) - Date.parse(node.started_at)) / 1000;
  if (!Number.isFinite(runS)) return null;
  const pool = peers.includes(lane) ? peers : [...peers, lane];
  const samples: number[] = [];
  let limited = false;
  for (const l of pool) {
    for (const n of l.nodes) {
      if (n.node !== node.node || !n.runs) continue;
      if ((n.runs_total ?? 0) > n.runs.length) limited = true;
      for (const r of n.runs) {
        if (!r.s || !r.e) continue;
        const d = (Date.parse(r.e) - Date.parse(r.s)) / 1000;
        if (Number.isFinite(d) && d >= 0) samples.push(d);
      }
    }
  }
  const m = median(samples);
  if (m === null || runS <= 2 * m) return null;
  return {runS, medianS: m, samples: samples.length, limited};
}

