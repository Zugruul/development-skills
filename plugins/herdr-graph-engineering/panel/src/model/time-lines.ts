// The time view of the graph tab (key t; panel-ux PR 4): one row a node, its
// runs as bars on one axis scaled to the lane's span, a │ at now while the lane
// is open, the duration, ↺ retries and the gate counts. Each bar is a recorded
// run (view.json nodes[].runs: the last 10, newest first); a node that kept
// fewer than it ran says "+n earlier runs". A run with no end record (unknown) is
// one ? cell at its start and its duration "end unknown": only a run that still
// runs reaches now, and a finished lane's span ends at its last known time.
// An older view.json without runs draws the last run of each node only, and
// says so.

import {duration, fit, nodeMark, seconds} from './derive.js';
import {fitSegs, seg, type ColorName, type Line, type Seg} from './lines.js';
import {hhmm, slowNode, type Slow} from './stats.js';
import {STATUS_COLOR} from './tones.js';
import type {GraphNode, Lane, Run} from './types.js';

const RESULT_COLOR: Readonly<Record<string, ColorName>> = {
  pass: 'green', done: 'green', fail: 'red', failed: 'red', changes: 'amber', running: 'blue', skipped: 'dim', unknown: 'grey',
};

/** A node's runs, oldest first: the engine's runs, or (an older view) the last run from started_at and ended_at. */
function runsOf(n: GraphNode): Run[] {
  if (n.runs) return [...n.runs].reverse();
  if (!n.started_at) return [];
  const result = n.status === 'running' || n.status === 'blocked' ? 'running' : n.status === 'done' ? n.result || 'done' : n.status;
  return [{s: n.started_at, e: n.ended_at ?? null, result}];
}

const ms = (iso: string | null | undefined): number => (iso ? Date.parse(iso) : NaN);

/** A run's end: its end record, now while it still runs, else NaN (no end record: the end is unknown). */
const endOf = (r: Run, nowMs: number): number => (Number.isFinite(ms(r.e)) ? ms(r.e) : r.result === 'running' ? nowMs : NaN);

/** The bar cells of one node on the lane's axis [t0, t1] in `width` cells; a later run draws over an earlier one. */
function barCells(runs: readonly Run[], t0: number, span: number, width: number, nowMs: number, waiting: boolean): Seg[] {
  const cells: {ch: string; color?: ColorName}[] = Array.from({length: width}, () => ({ch: ' '}));
  if (waiting && !runs.length) cells[0] = {ch: '·', color: 'dim'};
  for (const r of runs) {
    const s = ms(r.s);
    if (!Number.isFinite(s)) continue;
    const e = endOf(r, nowMs);
    const a = Math.max(0, Math.min(width - 1, Math.floor(((s - t0) / span) * width)));
    // no end record: one ? cell at its start, never a bar to now
    if (!Number.isFinite(e)) {
      cells[a] = {ch: '?', color: 'grey'};
      continue;
    }
    const b = Math.max(a + 1, Math.min(width, Math.ceil(((e - t0) / span) * width)));
    for (let i = a; i < b; i++) cells[i] = {ch: '█', color: RESULT_COLOR[r.result] ?? 'grey'};
  }
  // one segment per run of cells with the same colour
  const out: Seg[] = [];
  for (const c of cells) {
    const last = out[out.length - 1];
    if (last && last.color === c.color && last.text.endsWith(c.ch)) out[out.length - 1] = {...last, text: last.text + c.ch};
    else out.push(seg(c.ch, c.color));
  }
  return out;
}

/** How long the node's latest run took (ended) or takes (now); 'end unknown' with no end record; '' for none. */
function lastRunTime(runs: readonly Run[], now: string): string {
  const r = runs[runs.length - 1];
  if (!r?.s) return '';
  if (!r.e && r.result !== 'running') return 'end unknown';
  return duration(r.s, r.e ?? now) || '<1m';
}

/** The lane's time view as lines that fit `width`. `peers`: the lanes shown, for the slow-node median. */
export function timeLines(lane: Lane, now: string, width: number, peers: readonly Lane[] = []): Line[] {
  const out: Line[] = [];
  const nowMs = Date.parse(now);
  if (lane.start) {
    out.push(...fitSegs([seg(`waits for: ${lane.start.text || lane.start.after}`, 'amber')], width, 2));
    if (lane.start.error) out.push(...fitSegs([seg(`its start failed: ${lane.start.error}`, 'red')], width, 2));
  }
  const rows = lane.nodes.map((n) => ({n, runs: runsOf(n)}));
  const starts = rows.flatMap((r) => r.runs.map((x) => ms(x.s))).filter(Number.isFinite);
  const open = !['done', 'merged', 'closed'].includes(lane.section) || lane.nodes.some((n) => n.status === 'running');
  // a finished lane ends at its last known time: a run with no end record does not stretch it to now
  const ends = rows.flatMap((r) => r.runs.map((x) => endOf(x, nowMs))).filter(Number.isFinite);
  const t0 = starts.length ? Math.min(...starts) : nowMs;
  const t1 = open ? nowMs : Math.max(t0, ...starts, ...ends);
  const span = Math.max(1000, t1 - t0);
  const head = starts.length
    ? `span ${duration(new Date(t0).toISOString(), new Date(t1).toISOString()) || '<1m'} · from ${hhmm(new Date(t0).toISOString())}${open ? ' · │ now' : ''}`
    : 'span: no node has run yet';
  out.push(...fitSegs([seg(head, 'grey')], width, 2));
  if (lane.nodes.some((n) => n.runs === undefined)) {
    out.push(...fitSegs([seg('n/a: engine too old · the last run of each node only', 'amber')], width, 2));
  }
  out.push([]);

  const nameW = Math.min(Math.max(4, ...lane.nodes.map((n) => n.node.length)), Math.max(6, Math.floor(width / 4)));
  const slow = new Map<string, Slow>();
  for (const {n} of rows) {
    const s = slowNode(lane, n, peers, now);
    if (s) slow.set(n.node, s);
  }
  const tails = rows.map(({n, runs}) => [lastRunTime(runs, now), n.retries ? `↺${n.retries}` : '', slow.has(n.node) ? '⏱' : ''].filter(Boolean).join(' '));
  const tailW = Math.min(14, Math.max(0, ...tails.map((t) => t.length)));
  const lead = 2 + nameW + 1; // mark, space, name, space
  const avail = width - lead - 2; // the now column and a space before the tail
  const inline = avail - tailW >= 8;
  const barW = Math.max(4, inline ? avail - tailW : avail);
  const sub = ' '.repeat(lead);

  rows.forEach(({n, runs}, i) => {
    const tail = tails[i] ?? '';
    const line: Seg[] = [
      seg(`${nodeMark(n)} `, STATUS_COLOR[n.status]),
      seg(fit(n.node, nameW).padEnd(nameW + 1), undefined, true),
      ...barCells(runs, t0, span, barW, nowMs, n.status === 'waiting'),
      seg(open ? '│' : ' ', 'dim'),
    ];
    if (inline && tail) line.push(seg(` ${tail}`, slow.has(n.node) ? 'amber' : 'grey'));
    out.push(line);
    if (!inline && tail) out.push(...fitSegs([seg(`${sub}${tail}`, 'grey')], width, lead));
    if (n.gate) {
      const g = n.gate;
      const words = [`gate ${g.ok} ok · ${g.fail} fail`, seconds(g.elapsedS), g.finished && g.exit !== null ? `exit ${g.exit}` : ''].filter(Boolean).join(' · ');
      out.push(...fitSegs([seg(`${sub}${words}`, g.fail > 0 ? 'amber' : 'grey')], width, lead));
    }
    const more = n.runs && n.runs_total !== undefined ? n.runs_total - n.runs.length : 0;
    if (more > 0) out.push(...fitSegs([seg(`${sub}+${more} earlier run${more === 1 ? '' : 's'}`, 'dim')], width, lead));
    const s = slow.get(n.node);
    if (s) {
      out.push(...fitSegs([seg(`${sub}⏱ slow: ${seconds(Math.round(s.runS))}, over twice the median ${seconds(Math.round(s.medianS))} of ${s.samples} earlier runs of ${n.node}${s.limited ? ' (median of the last 10 runs)' : ''}`, 'amber')], width, lead));
    }
  });
  return out;
}
