// The tall map of the lane flow (panel-ux PR 6, the user's pick V1b-xn): used in any detail area
// narrower than the wide map needs. Top to bottom: the lane name, state, PR and the map │ time
// switch; ▶ now and ▷ next (one line each, never dropped); the lane states as headings with
// their duration; one row a station with its mark in column 3, its name, and on the right the
// result of each kept round, oldest first (at most 8, "+n" first when the history has more);
// loops as brackets in a 3-column left gutter (┌▶ on the target row, └n on the source row,
// where n is the number of retries recorded on that edge); the CI checks of the head commit,
// the why line and a two-row legend. A short pane drops the why line, then the CI line, then
// folds the legend, then folds each finished lane state to one line.

import {duration, fit, seconds} from './derive.js';
import {fitSegs, MARK_SEG, seg, type ColorName, type Line, type Seg} from './lines.js';
import {conflictNums, flagNumbers, withMarks} from './pr-mark.js';
import {checkTone, ciVerdict, loopNote, OLD_ENGINE, PHASES, waitingText, type FlowLoop, type FlowModel, type Phase, type Station} from './flow.js';
import {isPaused} from './pause.js';
import {viewSwitch, roundMark, STATUS_MARK} from './flow-cells.js';
import {SECTION_COLOR} from './tones.js';
import {spinnerCell} from './look-cells.js';
import type {FlowCheck, Lane, Section, StateSpan} from './types.js';

const MARKS = 8;
/** The failing names a running gate shows under its row, as the node list did. */
const GATE_NAMES = 5;
const GUTTER = 3;

/** The lane states each phase heading covers, for its duration. */
const PHASE_STATES: Readonly<Record<Phase, readonly string[]>> = {
  PLANNING: ['planning'], WORKING: ['working', 'reviewing'], LANDABLE: ['landable'], MERGED: ['merged'], DONE: ['done'], DEPLOYED: [],
};

export function phaseName(p: Phase, states: readonly StateSpan[]): string {
  return p === 'WORKING' && states.some((s) => s.state === 'reviewing') ? 'WORKING ⇄ REVIEWING' : p;
}

/** How long the lane was in the states of a phase, over the kept spans; "" when none is kept. */
export function phaseTime(p: Phase, states: readonly StateSpan[], now: string): string {
  let ms = 0;
  for (const s of states) {
    if (!PHASE_STATES[p].includes(s.state) || !s.since) continue;
    const d = Date.parse(s.until ?? now) - Date.parse(s.since);
    if (Number.isFinite(d) && d > 0) ms += d;
  }
  return ms > 0 ? duration(new Date(0).toISOString(), new Date(ms).toISOString()) : '';
}

/** The section the maps mark as the current one: of a paused lane, the state it was paused in. */
export function phaseSection(lane: Lane): Section {
  return lane.section === 'paused' ? (lane.state ?? 'working') as Section : lane.section;
}

/** The heading of the phase a lane is in: "WORKING 2h 05m"; on a paused lane "PAUSED (was WORKING 2h 05m)". */
export function currentTitle(lane: Lane, name: string): string {
  return isPaused(lane) ? `PAUSED (was ${name})` : name;
}

/** The phase the lane is in now (the colour of its heading). */
function currentPhase(section: Section): Phase | null {
  switch (section) {
    case 'planning': return 'PLANNING';
    case 'working': case 'reviewing': case 'needs': case 'paused': return 'WORKING';
    case 'landable': return 'LANDABLE';
    case 'merged': return 'MERGED';
    case 'done': return 'DONE';
    default: return null;
  }
}

/** A check's mark and its time: a duration only from its recorded times. */
export function checkWords(c: FlowCheck, now: string): {readonly mark: string; readonly color: ColorName; readonly time: string} {
  const tone = checkTone(c);
  const queued = !c.started_at && !c.created_at && tone === 'pending';
  const mark = tone === 'pass' ? '✓' : tone === 'fail' ? '✗' : queued ? '○' : '⟳';
  const color: ColorName = tone === 'pass' ? 'green' : tone === 'fail' ? 'red' : queued ? 'dim' : 'blue';
  let time = '';
  if (c.started_at && (c.completed_at || tone === 'pending')) {
    const s = Math.round((Date.parse(c.completed_at ?? now) - Date.parse(c.started_at)) / 1000);
    time = Number.isFinite(s) && s >= 0 ? seconds(s) : '';
  } else if (queued) time = 'queued';
  else if (!c.created_at) time = '? no time recorded';
  return {mark, color, time};
}

interface Row {
  readonly segs: readonly Seg[];
  /** The station drawn on this row, else -1. */
  readonly station: number;
  /** Rows of a station's notes stay with it; a gutter is drawn on every row. */
}

interface Built {
  readonly lines: Line[];
  readonly rowOf: Map<number, number>;
}

interface Opts {
  readonly why: boolean;
  readonly ci: boolean;
  readonly legend: 'full' | 'folded';
  readonly fold: ReadonlySet<Phase>;
}

/** The right side of a station row: +n, then the marks of the last 8 kept rounds, oldest first. */
function roundSegs(st: Station): Seg[] {
  if (st.kind !== 'node' || !st.rounds.length) return [];
  const shown = st.rounds.slice(-MARKS);
  const more = Math.max(st.roundsTotal, st.rounds.length) - shown.length;
  const out: Seg[] = more > 0 ? [seg(`+${more} `, 'dim')] : [];
  for (const r of shown) {
    const m = roundMark(r);
    out.push(seg(m.mark, m.color));
  }
  return out;
}

const segsWidth = (segs: readonly Seg[]): number => segs.reduce((n, s) => n + s.text.length, 0);

function stationRow(st: Station, i: number, width: number, cursor: number): readonly Seg[] {
  const m = STATUS_MARK[st.status];
  const right = roundSegs(st);
  const rw = segsWidth(right);
  const lead = GUTTER + 2; // gutter, mark, space or cursor
  const next = st.status === 'next' ? '▸ next' : '';
  const label = [next, st.label].filter(Boolean).join(' ');
  const room = Math.max(1, width - lead - (rw ? rw + 1 : 0));
  const name = fit(st.name, Math.max(1, Math.min(room, Math.max(4, room - (label ? Math.min(label.length, Math.floor(room / 2)) + 1 : 0)))));
  const labelRoom = room - name.length - 1;
  const lab = label && labelRoom > 0 ? ` ${fit(label, labelRoom)}` : '';
  const color: ColorName | undefined = st.status === 'next' ? 'blue' : st.status === 'ahead' || st.status === 'slot' || st.status === 'skipped' ? 'dim' : undefined;
  const pad = ' '.repeat(Math.max(0, width - lead - name.length - lab.length - rw));
  const plain: Seg[] = [
    // the Look's motion spinner: the now station's mark turns while it runs
    seg(st.status === 'now' ? spinnerCell() ?? m.mark : m.mark, m.color),
    seg(i === cursor ? '›' : ' ', 'blue', true),
    {...seg(name, color, st.status === 'now' || i === cursor)},
    seg(lab, st.label.startsWith('?') ? 'dim' : color ?? 'grey'),
    seg(pad),
    ...right,
  ];
  const body = st.conflict ? withMarks(flagNumbers(plain, [st.conflict]), width, MARK_SEG) : plain;
  // the now row is inverted (the gutter stays as it is)
  return st.status === 'now' ? body.map((s) => ({...s, inverse: true, color: s.color === 'grey' || s.color === 'dim' ? undefined : s.color})) : body;
}

/** One line for a finished lane state: ✓ PLANNING 1h20m · plan ✓✓✓✓ · review ✗✗✗✓. */
function foldedPhase(p: Phase, stations: readonly Station[], f: FlowModel, now: string, width: number): Seg[] {
  const parts = stations.map((s) => `${s.name} ${s.rounds.slice(-MARKS).map((r) => roundMark(r).mark).join('')}`.trim());
  return [seg(fit(`${' '.repeat(GUTTER)}✓ ${phaseName(p, f.states)} ${phaseTime(p, f.states, now)} · ${parts.join(' · ')}`, width), 'green')];
}

function build(lane: Lane, f: FlowModel, now: string, width: number, cursor: number, o: Opts): Built {
  const head: Line[] = [];
  const sw: Seg[] = viewSwitch('map');
  const pr = lane.flow?.post.pr ?? null;
  const left = `${lane.lane} · ${lane.section}${pr ? ` · #${pr.number}` : lane.prs[0] ? ` · #${lane.prs[0].number}` : ''}`;
  const title: Line = [seg(fit(left, Math.max(1, width - 11)), SECTION_COLOR[lane.section], true), seg(' '.repeat(Math.max(1, width - Math.min(left.length, width - 11) - 10))), ...sw];
  head.push(withMarks(flagNumbers(title, conflictNums(pr ? [pr] : lane.prs.slice(0, 1))), width, MARK_SEG));
  head.push([seg(fit(`▶ now ${f.now}`, width), 'amber')]);
  head.push([seg(fit(`▷ next ${f.next}`, width), 'blue')]);
  const waiting = waitingText(lane);
  if (waiting) head.push([seg(fit(waiting, width), 'amber')]);
  if (f.old) head.push(...fitSegs([seg(`${OLD_ENGINE} · no loop counts, no post-PR steps`, 'amber')], width));

  const rows: Row[] = [];
  const cur = currentPhase(phaseSection(lane));
  for (const p of PHASES) {
    const idx = f.stations.map((s, i) => ({s, i})).filter((x) => x.s.phase === p);
    if (!idx.length) continue;
    if (o.fold.has(p)) { rows.push({segs: foldedPhase(p, idx.map((x) => x.s), f, now, width), station: -1}); continue; }
    const time = phaseTime(p, f.states, now);
    const asOf = p === 'LANDABLE' && f.asOf ? ` · ${f.asOf}` : '';
    const name = `${phaseName(p, f.states)}${time ? ` ${time}` : ''}`;
    const title = `${' '.repeat(GUTTER)}${p === cur ? currentTitle(lane, name) : name}${asOf} `;
    rows.push({segs: [seg(fit(title, width), p === cur ? SECTION_COLOR[lane.section] : 'grey', p === cur), seg('─'.repeat(Math.max(0, width - title.length)), 'dim')], station: -1});
    for (const {s, i} of idx) {
      rows.push({segs: stationRow(s, i, width, cursor), station: i});
      const sub = ' '.repeat(GUTTER + 2);
      const n = s.node;
      if (n?.gate && (s.status === 'now' || s.status === 'paused')) {
        const g = n.gate;
        rows.push(...fitSegs([seg(`${sub}gate ${g.ok} ok · ${g.fail} fail${g.elapsedS !== null ? ` · ${seconds(g.elapsedS)}` : ''}${g.busy ? ' · quiet, using the CPU' : ''}${g.last ? ` · last: ${g.last}` : ''}`, g.fail > 0 ? 'amber' : 'grey')], width, sub.length).map((l) => ({segs: [...l], station: -1})));
        for (const name of g.failedNames.slice(0, GATE_NAMES)) rows.push({segs: [seg(fit(`${sub}✗ ${name}`, width), 'red')], station: -1});
        if (g.failedNames.length > GATE_NAMES) rows.push({segs: [seg(`${sub}… ${g.failedNames.length - GATE_NAMES} more`, 'dim')], station: -1});
      }
      for (const l of f.loops.filter((x) => x.from === s.id)) {
        const note = loopNote(l);
        if (note) rows.push({segs: [seg(fit(`${sub}${note}`, width), l.stopped ? 'red' : 'amber')], station: -1});
      }
      const rv = lane.flow?.post.reviews;
      if (s.id === 'post:reviews' && rv && rv.reviews_total !== null && rv.reviews_fetched !== null && rv.reviews_total > rv.reviews_fetched) {
        rows.push(...fitSegs([seg(`${sub}from the last ${rv.reviews_fetched} of ${rv.reviews_total} reviews · ≥ ${rv.reviewers_total ?? 0} reviewers`, 'dim')], width, sub.length).map((l) => ({segs: [...l], station: -1})));
      }
    }
  }

  // the gutter: one bracket per loop whose two rows are drawn, outer ones in column 0
  const rowOf = new Map<number, number>();
  rows.forEach((r, k) => { if (r.station >= 0) rowOf.set(r.station, k); });
  const gutter: {ch: string; color?: ColorName}[][] = rows.map(() => [{ch: ' '}, {ch: ' '}, {ch: ' '}]);
  const placed: {l: FlowLoop; a: number; b: number; t: number; s: number; col: number}[] = [];
  const cand = f.loops.map((l) => ({l, t: rowOf.get(l.toIdx), s: rowOf.get(l.fromIdx)}))
    .filter((x): x is {l: FlowLoop; t: number; s: number} => x.t !== undefined && x.s !== undefined && x.t !== x.s)
    .map((x) => ({...x, a: Math.min(x.t, x.s), b: Math.max(x.t, x.s)}))
    .sort((x, y) => (y.b - y.a) - (x.b - x.a));
  for (const c of cand) {
    const col = [0, 1].find((k) => !placed.some((p) => p.col === k && !(c.b < p.a || c.a > p.b)));
    if (col === undefined) continue;
    placed.push({...c, col});
  }
  const colorOf = (l: FlowLoop): ColorName => (l.stopped ? 'red' : l.taken === 0 ? 'dim' : l.kind === 'review' ? 'amber' : 'red');
  for (const p of placed) {
    const color = colorOf(p.l);
    for (let k = p.a; k <= p.b; k++) {
      const cell = gutter[k]?.[p.col];
      if (!cell) continue;
      cell.color = color;
      cell.ch = k === p.t ? (p.t < p.s ? '┌' : '└') : k === p.s ? (p.s > p.t ? '└' : '┌') : p.l.pending ? '┆' : '│';
    }
  }
  for (const p of placed) {
    const color = colorOf(p.l);
    const t = gutter[p.t];
    if (t) {
      if (p.col === 1 && t[0]?.ch === '┌') t[1] = {ch: '┬', color};
      if (p.col === 0 && t[1]?.ch === ' ') t[1] = {ch: '─', color};
      t[2] = {ch: '▶', color};
    }
  }
  for (const p of placed) {
    const color = colorOf(p.l);
    const s = gutter[p.s];
    const count = String(p.l.taken);
    if (s && count.length === 1 && s[p.col + 1]?.ch === ' ') s[p.col + 1] = {ch: count, color};
    else if (s && count.length === 1 && p.col === 0 && s[1]?.ch === '─') s[1] = {ch: count, color};
    // a pending retry with no row between its ends still shows its dashed mark
    if (s && p.l.pending && p.b - p.a === 1 && s[2]?.ch === ' ') s[2] = {ch: '┆', color};
  }

  const body: Line[] = rows.map((r, k) => {
    const g = gutter[k] ?? [];
    const gsegs = g.map((c) => seg(c.ch, c.color));
    // a heading or a folded line already starts with the gutter's blank columns
    const rest = r.station >= 0 ? r.segs : (() => {
      const first = r.segs[0];
      return first ? [{...first, text: first.text.slice(GUTTER)}, ...r.segs.slice(1)] : [];
    })();
    return [...gsegs, ...rest];
  });

  const foot: Line[] = [];
  const checks = lane.flow?.post.checks ?? [];
  if (o.ci && checks.length) {
    const segs: Seg[] = [seg('CI ', 'grey')];
    for (const c of checks) {
      const w = checkWords(c, now);
      segs.push(seg(`${w.mark} `, w.color), seg(`${c.name}${w.time ? ` ${w.time}` : ''}  `, w.time.startsWith('?') ? 'dim' : undefined));
    }
    // the rollup over every check (the list is bounded), or why the state is unknown
    const v = lane.flow ? ciVerdict(lane.flow.post) : null;
    segs.push(seg(`${v?.note ? `· ${v.note} ` : ''}· head commit only`, 'dim'));
    foot.push(...fitSegs(segs, width, 3).slice(0, 2));
  }
  if (o.why && f.why) foot.push([seg('why ', 'grey'), seg(fit(f.why, Math.max(1, width - 4)))]);
  if (o.legend === 'full') {
    foot.push(
      [seg('legend ', 'grey'), seg('●', 'green'), seg(' done '), seg('●', 'amber'), seg(' now '), seg('○', 'blue'), seg(' next '), seg('✓', 'green'), seg(' pass '), seg('✗', 'amber'), seg(' changes '), seg('✗', 'red'), seg(' fail')].reduce<Seg[]>((acc, s) => (segsWidth(acc) + s.text.length <= width ? [...acc, s] : acc), []),
      [seg(fit('┌▶ loop target · └n retries recorded · ┆ retry pending · +n rounds not shown', width), 'dim')],
    );
  } else foot.push([seg('? legend', 'dim')]);
  const lines = [...head, ...body, ...(foot.length ? [[] as Line] : []), ...foot];
  return {lines, rowOf: new Map([...rowOf].map(([st, k]) => [st, k + head.length]))};
}

/** The tall map's lines for a width and a height, dropping in the plan's order until it fits; and the line of each station. */
export function tallLines(lane: Lane, f: FlowModel, now: string, width: number, height: number, cursor: number): Built {
  const w = Math.max(20, width);
  const fold = new Set<Phase>();
  const steps: Opts[] = [
    {why: true, ci: true, legend: 'full', fold},
    {why: false, ci: true, legend: 'full', fold},
    {why: false, ci: false, legend: 'full', fold},
    {why: false, ci: false, legend: 'folded', fold},
  ];
  let out = build(lane, f, now, w, cursor, steps[0] as Opts);
  for (const o of steps) {
    out = build(lane, f, now, w, cursor, o);
    if (out.lines.length <= height) return out;
  }
  // then each finished lane state folds to one line, the first first (a station under the cursor stays open)
  const finished = PHASES.filter((p) => {
    const st = f.stations.map((s, i) => ({s, i})).filter((x) => x.s.phase === p);
    return st.length > 0 && st.every((x) => ['done', 'skipped'].includes(x.s.status)) && !st.some((x) => x.i === cursor);
  });
  for (const p of finished) {
    fold.add(p);
    out = build(lane, f, now, w, cursor, {why: false, ci: false, legend: 'folded', fold: new Set(fold)});
    if (out.lines.length <= height) break;
  }
  return out;
}
