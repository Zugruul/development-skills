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
import {checkTone, ciVerdict, flowFor, NO_TIME} from './flow.js';
import {checkWords} from './flow-tall.js';
import {isPaused} from './pause.js';
import {fitSegs, MARK_SEG, seg, type ColorName, type Line, type Seg} from './lines.js';
import {conflictNums, flagNumbers, withMarks} from './pr-mark.js';
import {clockText, laneOverDay, slowNode, spansDay, type Slow} from './stats.js';
import {STATUS_COLOR} from './tones.js';
import type {GraphNode, Lane, Run} from './types.js';

const RESULT_COLOR: Readonly<Record<string, ColorName>> = {
  pass: 'green', done: 'green', fail: 'red', failed: 'red', changes: 'amber', running: 'blue', paused: 'amber', skipped: 'dim', unknown: 'grey',
};

/** A node's runs, oldest first: the engine's runs, or (an older view) the last run from started_at and ended_at. */
function runsOf(n: GraphNode): Run[] {
  if (n.runs) return [...n.runs].reverse();
  if (!n.started_at) return [];
  const result = n.status === 'paused' ? 'paused' : n.status === 'running' || n.status === 'blocked' ? 'running' : n.status === 'done' ? n.result || 'done' : n.status;
  return [{s: n.started_at, e: n.ended_at ?? null, result}];
}

const ms = (iso: string | null | undefined): number => (iso ? Date.parse(iso) : NaN);

/** A run with no end record that is still the node's run: it runs, or its lane is paused. */
const isOpen = (r: Run): boolean => r.result === 'running' || r.result === 'paused';

/** A run's end: its end record, now while it is open, else NaN (no end record: the end is unknown). */
const endOf = (r: Run, nowMs: number): number => (Number.isFinite(ms(r.e)) ? ms(r.e) : isOpen(r) ? nowMs : NaN);

/** One mark on the axis: a bar (█, ▀) or a point (●, ?, ·) from cell `from` to `to`. */
interface Mark {
  readonly from: number;
  readonly to: number;
  readonly ch: string;
  readonly color: ColorName;
}

interface Cell {
  ch: string;
  color?: ColorName;
  inverse?: boolean;
}

/** The marks of one node's runs on the lane's axis [t0, t0 + span] in `width` cells, oldest first; a later run draws over an earlier one. */
function runMarks(runs: readonly Run[], t0: number, span: number, width: number, nowMs: number, waiting: boolean): Mark[] {
  const out: Mark[] = [];
  if (waiting && !runs.length) out.push({from: 0, to: 1, ch: '·', color: 'dim'});
  for (const r of runs) {
    const s = ms(r.s);
    if (!Number.isFinite(s)) continue;
    const e = endOf(r, nowMs);
    const a = Math.max(0, Math.min(width - 1, Math.floor(((s - t0) / span) * width)));
    // no end record: one ? cell at its start, never a bar to now
    if (!Number.isFinite(e)) {
      out.push({from: a, to: a + 1, ch: '?', color: 'grey'});
      continue;
    }
    const b = Math.max(a + 1, Math.min(width, Math.ceil(((e - t0) / span) * width)));
    out.push({from: a, to: b, ch: '█', color: RESULT_COLOR[r.result] ?? 'grey'});
  }
  return out;
}

/** The cells of one row of `width` cells with the marks drawn; a later mark draws over an earlier one. */
function drawMarks(width: number, marks: readonly Mark[]): Cell[] {
  const row: Cell[] = Array.from({length: width}, () => ({ch: ' '}));
  for (const m of marks) for (let i = m.from; i < Math.max(m.from + 1, m.to); i++) if (i >= 0 && i < width) row[i] = {ch: m.ch, color: m.color};
  return row;
}

/**
 * Writes `text` into the row: inside the anchor bar, in reverse video on the bar's colour; else
 * just after the anchor; else just before it. False when it has no room there: the caller puts
 * it on a line of its own.
 */
function placeText(row: Cell[], anchor: Mark | undefined, text: string, color: ColorName): boolean {
  const chars = [...text];
  const n = chars.length;
  const free = (a: number, b: number): boolean => a >= 0 && b <= row.length && row.slice(a, b).every((c) => c.ch === ' ');
  const put = (at: number, c: Omit<Cell, 'ch'>): void => chars.forEach((ch, i) => { row[at + i] = {ch, ...c}; });
  if (!anchor) {
    if (!free(0, n)) return false;
    put(0, {color});
    return true;
  }
  const len = anchor.to - anchor.from;
  if ((anchor.ch === '█' || anchor.ch === '▀') && len >= n) {
    put(anchor.from + (len > n ? 1 : 0), {color: anchor.color, inverse: true});
    return true;
  }
  if (free(anchor.to, anchor.to + 1 + n)) { put(anchor.to + 1, {color}); return true; }
  if (free(anchor.from - 1 - n, anchor.from)) { put(anchor.from - 1 - n, {color}); return true; }
  return false;
}

/** The row's cells as segments, one segment per run of the same colour. */
function cellSegs(row: readonly Cell[]): Seg[] {
  const out: Seg[] = [];
  for (const c of row) {
    const last = out[out.length - 1];
    if (last && last.color === c.color && !!last.inverse === !!c.inverse) out[out.length - 1] = {...last, text: last.text + c.ch};
    else out.push(c.inverse ? {...seg(c.ch, c.color), inverse: true} : seg(c.ch, c.color));
  }
  return out;
}

/** The rows of the lane flow beside the nodes, for the label column. */
const FLOW_ROWS = ['states', 'PR', 'CI', 'reviews', 'decision', 'threads', 'ready', 'queue', 'bump', 'merge', 'deployed'];

/** The longest start `name` shares with another check name, cut back to a space or a /: the part that does not tell them apart. */
function sharedStart(name: string, names: readonly string[]): string {
  let best = '';
  for (const o of names) {
    if (o === name) continue;
    let i = 0;
    while (i < name.length && name[i] === o[i]) i++;
    const p = name.slice(0, i);
    const cut = Math.max(p.lastIndexOf(' '), p.lastIndexOf('/'));
    if (cut + 1 > best.length) best = p.slice(0, cut + 1);
  }
  return best;
}

/**
 * A check's label of at most `w` columns: the whole name when it fits; else its end, when the end
 * still holds the part that differs from the other checks; else that part, cut at its end. Rows of
 * checks that share a long start (GitHub's "workflow / job (os)") stay distinct.
 */
function checkLabel(name: string, names: readonly string[], w: number): string {
  if (name.length <= w) return name;
  const shared = sharedStart(name, names);
  if (!shared) return fit(name, w);
  if (name.length - (w - 1) <= shared.length) return `…${name.slice(name.length - (w - 1))}`;
  return fit(`…${name.slice(shared.length)}`, w);
}

/** How long the node's latest run took (ended) or takes (now); 'end unknown' with no end record; '' for none. */
function lastRunTime(runs: readonly Run[], now: string): string {
  const r = runs[runs.length - 1];
  if (!r?.s) return '';
  if (!r.e && !isOpen(r)) return 'end unknown';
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
  // the lane flow (PR 6) puts its own recorded times on the axis: the kept state spans, the PR, the checks, the reviews, the post lines
  const flowTimes = lane.flow ? flowAxisTimes(lane) : [];
  const keptStates = lane.flow?.states ?? [];
  const cutStates = (lane.flow?.states_total ?? 0) > keptStates.length;
  // a cut state list: the axis starts at the oldest kept span
  const firstKept = cutStates ? ms(keptStates[0]?.since) : NaN;
  const all0 = [...starts, ...flowTimes];
  const t0 = Number.isFinite(firstKept) ? firstKept : all0.length ? Math.min(...all0) : nowMs;
  const t1 = open ? nowMs : Math.max(t0, ...starts, ...ends, ...flowTimes);
  const span = Math.max(1000, t1 - t0);
  const head = all0.length
    ? `span ${duration(new Date(t0).toISOString(), new Date(t1).toISOString()) || '<1m'} · from ${clockText(t0, laneOverDay(lane, now) || spansDay([t0, t1]))}${open ? ' · │ now' : ''}`
    : 'span: no node has run yet';
  out.push(...fitSegs([seg(head, 'grey')], width, 2));
  if (lane.nodes.some((n) => n.runs === undefined)) {
    out.push(...fitSegs([seg('n/a: engine too old · the last run of each node only', 'amber')], width, 2));
  }
  out.push([]);

  // the label column fits the longest label (a node, a flow row, a check), up to 45% of the width, never below the old minimum
  const perCheck = !!lane.flow && width >= 70;
  const labels = [...lane.nodes.map((n) => n.node.length), ...(lane.flow ? FLOW_ROWS.map((r) => r.length) : []),
    ...(perCheck ? (lane.flow?.post.checks ?? []).map((c) => c.name.length + 1) : [])];
  const nameW = Math.min(Math.max(lane.flow ? 7 : 4, ...labels), Math.max(6, Math.floor(width * 0.45)));
  const slow = new Map<string, Slow>();
  for (const {n} of rows) {
    const s = slowNode(lane, n, peers, now);
    if (s) slow.set(n.node, s);
  }
  const tails = rows.map(({n, runs}) => [lastRunTime(runs, now), n.retries ? `↺${n.retries}` : '', slow.has(n.node) ? '⏱' : ''].filter(Boolean).join(' '));
  const lead = 2 + nameW + 1; // mark, space, name, space
  // the bars start right after the label column and take the rest of the line, up to the now column
  const barW = Math.max(4, width - lead - 1);
  const sub = ' '.repeat(lead);

  rows.forEach(({n, runs}, i) => {
    const tail = tails[i] ?? '';
    const marks = runMarks(runs, t0, span, barW, nowMs, n.status === 'waiting');
    const cells = drawMarks(barW, marks);
    // the time goes inside its run's bar, else just beside it; a second line only when the row has no room
    const placed = !tail || placeText(cells, marks[marks.length - 1], tail, slow.has(n.node) ? 'amber' : 'grey');
    out.push([
      seg(`${nodeMark(n)} `, STATUS_COLOR[n.status]),
      seg(fit(n.node, nameW).padEnd(nameW + 1), undefined, true),
      ...cellSegs(cells),
      seg(open ? '│' : ' ', 'dim'),
    ]);
    if (!placed) out.push(...fitSegs([seg(`${sub}${tail}`, 'grey')], width, lead));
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
  if (lane.flow) {
    const axis: Axis = {t0, span, barW, lead, nameW, nowMs, open, width};
    // the band of lane states goes on top, under the span line; the post-PR rows under the nodes
    const top = out.findIndex((l) => l.length === 0);
    out.splice(top < 0 ? out.length : top, 0, ...stateBand(lane, axis));
    out.push(...postRows(lane, now, axis));
  }
  return out;
}

// ---- the lane flow on the time axis (panel-ux PR 6): a mark only at a recorded time ----

interface Axis {
  readonly t0: number;
  readonly span: number;
  readonly barW: number;
  readonly lead: number;
  readonly nameW: number;
  readonly nowMs: number;
  readonly open: boolean;
  readonly width: number;
}

/** Every time the flow recorded: state spans, the PR's opening and merge, check times, reviews and post lines. */
function flowAxisTimes(lane: Lane): number[] {
  const f = lane.flow;
  if (!f) return [];
  const p = f.post;
  const t = [
    ...f.states.flatMap((s) => [s.since, s.until]),
    p.pr?.opened_at, p.pr?.merged_at,
    ...p.checks.flatMap((c) => [c.started_at, c.completed_at, c.created_at]),
    ...(p.reviews?.by ?? []).map((b) => b.at),
    ...p.events.map((e) => e.at),
  ];
  return t.map((x) => ms(x)).filter(Number.isFinite);
}

const col = (a: Axis, t: number): number => Math.max(0, Math.min(a.barW - 1, Math.floor(((t - a.t0) / a.span) * a.barW)));

/** One row: a name, then marks on the axis (bars and points) with the tail text inside or beside the last one, then the now column. */
function axisRow(a: Axis, name: string, marks: readonly Mark[], tail: string, tailColor: ColorName = 'grey'): Line[] {
  const row = drawMarks(a.barW, marks);
  // the anchor is the latest mark: the one that starts last
  const anchor = [...marks].sort((x, y) => x.from - y.from).pop();
  const placed = !tail || placeText(row, anchor, tail, tailColor);
  const out: Line[] = [[seg('  '), seg(fit(name, a.nameW).padEnd(a.nameW + 1), 'grey'), ...cellSegs(row), seg(a.open ? '│' : ' ', 'dim')]];
  if (!placed) {
    // under the row, from column 4: a narrow pane keeps the tail readable
    const hang = Math.min(a.lead, 4);
    out.push(...fitSegs([seg(`${' '.repeat(hang)}${tail}`, tailColor)], a.width, hang));
  }
  return out;
}

const STATE_COLOR: Readonly<Record<string, ColorName>> = {
  queued: 'cyan', planning: 'blue', working: 'amber', reviewing: 'purple', landable: 'green', merged: 'purple', done: 'green', closed: 'grey', paused: 'amber',
};

/** The band of lane states from flow.states (the last 20 spans), each span on the axis from its start; "◂ n earlier states" when cut. */
function stateBand(lane: Lane, a: Axis): Line[] {
  const f = lane.flow;
  if (!f || !f.states.length) return [];
  const out: Line[] = [];
  const cut = f.states_total - f.states.length;
  if (cut > 0) out.push(...fitSegs([seg(`◂ ${cut} earlier state${cut === 1 ? '' : 's'} (the band shows the last ${f.states.length})`, 'dim')], a.width, 2));
  const cells = f.states.map((s) => {
    const from = ms(s.since);
    const to = s.until ? ms(s.until) : a.nowMs;
    if (!Number.isFinite(from)) return null;
    return {from: col(a, from), to: Number.isFinite(to) ? Math.max(col(a, from) + 1, Math.ceil(((to - a.t0) / a.span) * a.barW)) : col(a, from) + 1, ch: '▀', color: STATE_COLOR[s.state] ?? 'grey'};
  }).filter((c): c is Mark => c !== null);
  const last = f.states[f.states.length - 1];
  out.push(...axisRow(a, 'states', cells, last ? `${last.until ? last.state : isPaused(lane) ? `paused (was ${last.state})` : `${last.state} now`}` : ''));
  // the names of the states, in their colours, so the band reads without a legend
  const names = [...new Set(f.states.map((s) => s.state))];
  out.push(...fitSegs(names.flatMap((n) => [seg('▀ ', STATE_COLOR[n] ?? 'grey'), seg(`${n}  `, 'dim')]), a.width - a.lead).map((l) => [seg(' '.repeat(a.lead)), ...l]));
  return out;
}

/** The rows of the post-PR steps: PR, the checks of the head commit, reviews, ready, queue, bump, merge, deployed. */
function postRows(lane: Lane, now: string, a: Axis): Line[] {
  const f = lane.flow;
  if (!f) return [];
  const p = f.post;
  // every time on these rows carries its date when the lane has lived over 24 h
  const long = laneOverDay(lane, now);
  const stamp = (t: string): string => clockText(t, long);
  const out: Line[] = [[]];
  const point = (iso: string | null | undefined, color: ColorName): Mark[] => {
    const t = ms(iso);
    return Number.isFinite(t) ? [{from: col(a, t), to: col(a, t) + 1, ch: '●', color}] : [];
  };
  const event = (kind: string): string | null => [...p.events].reverse().find((e) => e.kind === kind)?.at ?? null;
  if (p.error) {
    out.push(...fitSegs([seg(`? PR facts unknown: ${p.error}`, 'dim')], a.width, 2));
  } else if (!p.pr) {
    out.push(...axisRow(a, 'PR', [], 'no PR yet', 'dim'));
  } else {
    const pr = p.pr;
    out.push(...axisRow(a, 'PR', [...point(pr.opened_at, 'blue'), ...point(pr.merged_at, 'purple')],
      `#${pr.number} ${pr.state.toLowerCase()}${pr.opened_at ? ` ${stamp(pr.opened_at)}` : ` ${NO_TIME}`} · checks: head commit only`).map((l) => withMarks(flagNumbers(l, conflictNums([pr])), a.width, MARK_SEG)));
    // CI: one row a check; a narrow pane merges them into one row
    const total = p.checks_total ?? p.checks.length;
    const cut = p.checks_total !== null && p.checks_total > p.checks.length ? ` · checks ${p.checks.length} of ${p.checks_total}` : '';
    // the rollup over every check, or why the state is unknown
    const verdict = ciVerdict(p);
    const vnote = verdict.note ? ` · ${verdict.note}` : '';
    if (a.width < 70 && p.checks.length) {
      const startsAt = p.checks.map((c) => ms(c.started_at ?? c.created_at)).filter(Number.isFinite);
      const endsAt = p.checks.map((c) => ms(c.completed_at ?? c.created_at)).filter(Number.isFinite);
      const unknown = p.checks.some((c) => !c.started_at && !c.created_at);
      const ok = p.checks.filter((c) => checkTone(c) === 'pass').length;
      const fail = verdict.tone === 'fail';
      const cells = startsAt.length ? [{from: col(a, Math.min(...startsAt)), to: Math.ceil(((Math.max(...endsAt, ...(p.checks.some((c) => checkTone(c) === 'pending' && c.started_at) ? [a.nowMs] : [])) - a.t0) / a.span) * a.barW), ch: '█', color: (fail ? 'red' : 'green') as ColorName}] : [];
      out.push(...axisRow(a, 'CI', cells, `${ok}/${total}${cut}${vnote}${unknown ? ' · ?' : ''}`));
    } else {
      out.push(...axisRow(a, 'CI', [], `${p.checks.filter((c) => checkTone(c) === 'pass').length}/${total}${cut}${vnote}`));
      const names = p.checks.map((c) => c.name);
      for (const c of p.checks) {
        const w = checkWords(c, now);
        const s = ms(c.started_at);
        const e = c.completed_at ? ms(c.completed_at) : checkTone(c) === 'pending' && Number.isFinite(s) ? a.nowMs : NaN;
        const cells = Number.isFinite(s) && Number.isFinite(e)
          ? [{from: col(a, s), to: Math.max(col(a, s) + 1, Math.ceil(((e - a.t0) / a.span) * a.barW)), ch: '█', color: w.color}]
          : point(c.created_at, w.color);
        const tail = !c.started_at && !c.created_at && checkTone(c) === 'pending' ? '○ queued · no start time'
          : c.created_at && !c.started_at ? `${w.mark} ${c.state.toLowerCase()} · one time (created)` : `${w.mark} ${w.time}`;
        out.push(...axisRow(a, ` ${checkLabel(c.name, names, a.nameW - 1)}`, cells, tail, tail.startsWith('○') || tail.includes('?') ? 'dim' : 'grey'));
      }
    }
    // reviews: a point at each recorded review; the decision with its post line, else no time recorded
    const rv = p.reviews;
    if (rv) {
      const unread = rv.reviews_fetched === null;
      const capped = rv.reviews_total !== null && rv.reviews_fetched !== null && rv.reviews_total > rv.reviews_fetched;
      const who = rv.by.map((b) => `${b.login} ${b.state.toLowerCase()}`).join(', ');
      // not read: unknown; a list read with no total: its count may be short
      // names beyond the 10 in by: said, never dropped in silence
      const moreWho = rv.reviewers_total !== null && rv.reviewers_total > rv.by.length ? ` +${rv.reviewers_total - rv.by.length} more reviewers` : '';
      const tail = unread ? '? reviews not read' : !who ? 'no review yet' : `${who}${moreWho}${rv.reviews_total === null ? ' · total unknown' : ''}`;
      // a point at each recorded review (events); an older view.json has only the latest review of each reviewer
      const drawn = rv.events ?? rv.by;
      out.push(...axisRow(a, 'reviews', drawn.flatMap((b) => point(b.at, b.state === 'APPROVED' ? 'green' : b.state === 'CHANGES_REQUESTED' ? 'amber' : 'blue')),
        tail, who ? 'grey' : 'dim'));
      if (capped) out.push(...fitSegs([seg(`${' '.repeat(a.lead)}from the last ${rv.reviews_fetched} of ${rv.reviews_total} reviews · ≥ ${rv.reviewers_total ?? 0} reviewers`, 'dim')], a.width, a.lead));
      // fewer points than fetched reviews: say how many are drawn
      const known = rv.reviews_fetched ?? 0;
      if (!unread && drawn.length < known) {
        out.push(...fitSegs([seg(`${' '.repeat(a.lead)}${drawn.length} of ${known} fetched reviews drawn${rv.events ? '' : ' · the latest of each reviewer only (engine too old)'}`, 'dim')], a.width, a.lead));
      }
      if (rv.decision) {
        const at = event('review-decision');
        out.push(...axisRow(a, 'decision', point(at, 'purple'), `${rv.decision.toLowerCase().replace(/_/g, ' ')}${at ? ` ${stamp(at)} (seen)` : ` · ${NO_TIME}`}`, at ? 'grey' : 'dim'));
      }
      if (p.threads) out.push(...axisRow(a, 'threads', [], `${p.threads.total > p.threads.fetched ? '≥ ' : ''}${p.threads.unresolved} of ${p.threads.total} unresolved · now`, 'dim'));
    }
    // ready: a point at the engine-seen post line; a ready PR with none says so; a draft says what it waits for
    const readyAt = event('ready');
    const draft = p.ready?.draft ?? pr.draft;
    out.push(...axisRow(a, 'ready', point(readyAt, 'green'),
      readyAt ? `ready ${stamp(readyAt)} (seen)` : draft ? `draft · waits for ${p.ready?.waits === 'engine' ? 'the engine' : p.ready?.waits === 'user' ? 'you' : 'nobody yet'} · now` : `ready · ${NO_TIME}`, readyAt ? 'grey' : 'dim'));
    // current states with no history: text with "now", never on the axis
    out.push(...axisRow(a, 'queue', point(event('queued'), 'cyan'), p.queue ? `${p.queue.pos}/${p.queue.of} · now` : event('queued') ? `queued ${stamp(event('queued') as string)} (seen)` : 'not queued · now', 'dim'));
    out.push(...axisRow(a, 'bump', point(event('bumped'), 'green'), p.bump ? `${p.bump.state}${p.bump.level ? ` ${p.bump.level}` : ''} · now` : NO_TIME, 'dim'));
    out.push(...axisRow(a, 'merge', point(pr.merged_at ?? event('merged'), 'purple'),
      pr.merged_at ? `merged ${stamp(pr.merged_at)}` : `${p.merge?.auto ? 'auto-merge on' : 'waits for you'}${p.merge?.waits ? ` · ${p.merge.waits}` : ''}`, pr.merged_at ? 'grey' : 'dim'));
  }
  out.push(...axisRow(a, 'deployed', [], 'a later step: no source yet', 'dim'));
  const next = flowFor(lane, now).next;
  if (lane.section !== 'done' && lane.section !== 'closed') out.push(...fitSegs([seg(`▸ next: ${next}`, 'blue')], a.width, 2));
  return out;
}
