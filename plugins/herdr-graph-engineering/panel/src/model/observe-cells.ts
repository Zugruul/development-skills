// The observability tab drawn in terminal cells: the sub-tab row, and the lines of the metrics,
// timeline, audit, events, charts and costs sub-tabs. What they show (the runs and their times, the
// audit entries and who decided, the lane's notifications) is data: model/observe.ts.

import {duration, seconds, waitsForUser} from './derive.js';
import {DEFAULT_STYLE} from './chart-style.js';
import {drawLook} from './look-cells.js';
import {fitSegs, seg, type ColorName, type Line, type Seg} from './lines.js';
import type {ReportDoc} from './report-doc.js';
import {clockText, hhmm, median} from './stats.js';
import {timeLines} from './time-lines.js';
import {costsLines} from './costs-cells.js';
import type {Lane} from './types.js';
import {AUDIT_FILTERS, auditEntries, laneEvents, ms, OBS_TABS, plural, runCoverage, runSeconds, runsOldest, TOO_OLD, whoDecided, type AuditFilter, type ObsTab} from './observe.js';

// one spark glyph set for the data pane's charts and the control screen (model/chart-style.ts)
const SPARK = DEFAULT_STYLE.spark;

/** The spark marks style's ↓min ↑max of a spark's known values (the control screen's sparks have no thresholds); '' when none is known. */
export function sparkMarks(values: readonly (number | null)[], fmt: (v: number) => string = String): string {
  const known = values.filter((v): v is number => v !== null && Number.isFinite(v));
  return known.length ? ` ↓${fmt(Math.min(...known))} ↑${fmt(Math.max(...known))}` : '';
}

/** Whether the spark marks style is on (the Look, model/look-cells.ts). */
export const marksOn = (): boolean => drawLook().spark === 'marks';

/** A sparkline of values, one cell each; null is an unknown cell (▒). */
export function spark(values: readonly (number | null)[]): string {
  const max = Math.max(0, ...values.map((v) => v ?? 0));
  return values.map((v) => (v === null ? '▒' : v === 0 || max === 0 ? SPARK[0] : SPARK[Math.max(1, Math.round((v / max) * (SPARK.length - 1)))])).join('');
}

/** One cell group of the sub-tab row: its exact text, the sub-tab a click shows, whether it is shown now. */
export interface ObsSegment {
  readonly text: string;
  readonly obs: ObsTab;
  readonly active: boolean;
}

/** The sub-tab row as drawn: full names when they fit, else the shown one in full and 3 letters for the others, else 3 letters. */
export function obsSegments(tab: ObsTab, width: number): ObsSegment[] {
  const mk = (t: ObsTab, short: boolean): ObsSegment => ({text: ` ${short ? t.slice(0, 3) : t} `, obs: t, active: t === tab});
  const forms: ObsSegment[][] = [
    OBS_TABS.map((t) => mk(t, false)),
    OBS_TABS.map((t) => mk(t, t !== tab)),
    OBS_TABS.map((t) => mk(t, true)),
  ];
  const cells = (f: readonly ObsSegment[]): number => f.reduce((n, s) => n + s.text.length, 0);
  return forms.find((f) => cells(f) <= width) ?? (forms.at(-1) as ObsSegment[]);
}

/** What the observability tab needs besides the lane. */
export interface ObserveOpts {
  readonly obsTab?: ObsTab;
  readonly auditFilter?: AuditFilter;
  /** The notification log as read (events.jsonl, its last bytes); null: not read yet. */
  readonly events?: ReportDoc | null;
  /** The lanes shown (the time view's slow-node median). */
  readonly peers?: readonly Lane[];
}

/** A heading, its source and coverage under it in dim, then its lines. */
function block(title: string, source: string, body: readonly Line[], width: number): Line[] {
  return [[], ...fitSegs([seg(title, 'fg', true)], width, 2), ...fitSegs([seg(`  ${source}`, 'dim')], width, 4), ...body];
}

const row = (k: string, v: string, width: number, color?: ColorName, keyW = 14): Line[] =>
  fitSegs([seg(`  ${k.length >= keyW ? `${k} ` : k.padEnd(keyW)}`, 'grey'), seg(v, color ?? (v.startsWith('n/a') ? 'amber' : undefined))], width, keyW + 2);

// ---- metrics ----

function metricsLines(lane: Lane, now: string, width: number): Line[] {
  const nowMs = Date.parse(now);
  const out: Line[] = fitSegs([seg('This lane\'s numbers. Each says its source and how much of it is counted. M: the numbers of every lane.', 'grey')], width, 2);
  const keyW = Math.min(16, Math.max(8, ...lane.nodes.map((n) => n.node.length + 1)));

  // node run times
  const hasRuns = lane.nodes.some((n) => n.runs !== undefined);
  const runRows: Line[] = hasRuns ? lane.nodes.flatMap((n) => {
    const secs = runsOldest(n).map((r) => runSeconds(r, nowMs)).filter((v): v is number => v !== null);
    if (!n.runs?.length) return row(n.node, 'no run yet', width, 'dim', keyW);
    // the latest run's own time (runs[0]), before unknown ends are filtered out: an unknown end stays unknown
    const latest = n.runs[0];
    const last = latest ? runSeconds(latest, nowMs) : null;
    const med = median(secs);
    const words = [`last ${last === null ? 'end unknown' : seconds(last)}`, med === null ? 'median n/a (under 3)' : `median ${seconds(Math.round(med))}`,
      secs.length ? `max ${seconds(Math.max(...secs))}` : '', runCoverage(n)].filter(Boolean);
    return row(n.node, words.join(' · '), width, undefined, keyW);
  }) : row('runs', TOO_OLD, width);
  out.push(...block('Node run times', 'nodes[].runs: the last 10 runs of each node, from the lane history; the total from runs_total', runRows, width));

  // retries
  const retryRows: Line[] = [];
  for (const n of lane.nodes) {
    const loops = n.loops ?? [];
    const taken = loops.reduce((k, l) => k + l.taken, 0);
    if (!n.retries && !taken) continue;
    const edges = loops.map((l) => `→${l.to} on ${l.on}: ${l.taken}${l.stopped ? ` (stopped at ${l.stopped.max})` : ''}${l.pending ? ' (asked)' : ''}`);
    retryRows.push(...row(n.node, [`↺${n.retries}`, ...edges].join(' · '), width, n.retries ? 'amber' : undefined, keyW));
  }
  if (!retryRows.length) retryRows.push(...row('retries', '0', width, undefined, keyW));
  const hasLoops = lane.nodes.some((n) => n.loops !== undefined);
  out.push(...block('Retries', `nodes[].retries; each retry edge from nodes[].loops (lane.sh retry lines of the history)${hasLoops ? '' : `; edges ${TOO_OLD}`}`, retryRows, width));

  // waits for the user
  const open = lane.questions.filter((q) => waitsForUser(q) && q.kind !== 'close' && q.kind !== 'advice');
  const waitRows: Line[] = open.length ? open.flatMap((q) => row(`#${q.id} ${q.node || 'lane'}`, `${q.asked_at ? `put to you ${duration(q.asked_at, now) || '0m'} ago` : `recorded ${duration(q.at ?? null, now) || '?'} ago, not put to you yet`} · ${q.title ?? ''}`, width, 'amber', keyW))
    : row('open', 'nothing waits for you', width, 'green', keyW);
  out.push(...block('Waits for you', 'the open questions of the lane file that wait for the user (questions[].waits); complete', waitRows, width));

  // answers today
  const a = lane.answer_stats;
  const ansRows: Line[] = a ? [
    ...row('by you', String(a.answered_user), width, undefined, keyW),
    ...row('by orchestrator', String(a.answered_afk), width, undefined, keyW),
    ...(a.answered_unknown ? row('no author', `${a.answered_unknown} (before lane.sh answer --by)`, width, 'grey', keyW) : []),
    ...row('withdrawn', String(a.withdrawn), width, undefined, keyW),
    ...row('median wait', a.wait_total !== undefined && a.wait_total > a.wait_s_user.length ? 'n/a (incomplete)' : ((m) => (m === null ? 'n/a (under 3 values)' : seconds(Math.round(m))))(median(a.wait_s_user)), width, undefined, keyW),
  ] : row('answers', TOO_OLD, width, undefined, keyW);
  out.push(...block('Answers today', `answer_stats: every question of the lane file answered since ${lane.stats_window ? hhmm(lane.stats_window.day_start) : 'local midnight'}; who from answered_by`, ansRows, width));

  // gate times
  const gates = lane.nodes.filter((n) => n.gate || n.role === 'gate');
  const gateRows: Line[] = gates.length ? gates.flatMap((n) => {
    const g = n.gate;
    const secs = runsOldest(n).map((r) => runSeconds(r, nowMs)).filter((v): v is number => v !== null);
    const words = [g ? `${g.ok} ok, ${g.fail} fail` : '', g?.elapsedS !== null && g?.elapsedS !== undefined ? `${g.finished ? 'took' : 'runs'} ${seconds(g.elapsedS)}` : '',
      secs.length ? `runs ${secs.map((s) => seconds(s)).join(', ')}` : '', runCoverage(n)].filter(Boolean);
    return row(n.node, words.join(' · '), width, g && g.fail > 0 ? 'amber' : undefined, keyW);
  }) : row('gates', 'no gate node in this graph', width, 'dim', keyW);
  out.push(...block('Gate times', 'the gate heartbeat (nodes[].gate: counts so far, no total) and the gate node\'s kept runs', gateRows, width));

  // review rounds
  const reviewers = lane.nodes.filter((n) => n.role === 'reviewer' || /review/.test(n.node));
  const r = lane.review;
  const revRows: Line[] = [];
  for (const n of reviewers) revRows.push(...row(n.node, `${n.runs_total ?? n.runs?.length ?? 0} rounds run · last ${n.result || n.status}`, width, undefined, keyW));
  if (r) revRows.push(...row('last summary', `${r.node || 'review'}${r.round !== null ? ` round ${r.round}` : ''}: ${r.verdict || '?'}, ${r.findings.length} findings`, width, undefined, keyW));
  if (!revRows.length) revRows.push(...row('reviews', 'no review node in this graph', width, 'dim', keyW));
  out.push(...block('Review rounds', 'the review nodes\' runs_total (one run a round) and the newest review summary (view.json review)', revRows, width));

  // time in each lane state
  const f = lane.flow;
  const stateRows: Line[] = [];
  if (f) {
    const per = new Map<string, number>();
    for (const sp of f.states) {
      const d = (ms(sp.until ?? now) - ms(sp.since)) / 1000;
      if (Number.isFinite(d) && d >= 0) per.set(sp.state, (per.get(sp.state) ?? 0) + Math.round(d));
    }
    for (const [st, s] of per) stateRows.push(...row(st, seconds(s), width, undefined, keyW));
    if (!per.size) stateRows.push(...row('states', 'no state span recorded', width, 'dim', keyW));
  } else stateRows.push(...row('states', TOO_OLD, width, undefined, keyW));
  const spans = f ? (f.states_total > f.states.length ? `${f.states.length} of ${f.states_total} spans` : plural(f.states.length, 'span')) : '';
  out.push(...block('Time in each lane state', `flow.states: the state lines of the lane history${spans ? `, ${spans}` : ''}`, stateRows, width));

  // decisions
  const ds = lane.decisions;
  const decRows: Line[] = ds ? [
    ...row('by orchestrator', String(ds.filter((d) => whoDecided(d) === 'orch').length), width, undefined, keyW),
    ...row('by the engine', String(ds.filter((d) => whoDecided(d) === 'engine').length), width, undefined, keyW),
  ] : row('decisions', TOO_OLD, width, undefined, keyW);
  const dcov = ds && (lane.decisions_total ?? ds.length) > ds.length ? `, the last ${ds.length} of ${lane.decisions_total}` : '';
  out.push(...block('Decisions without you', `decide.sh records of the session files${dcov}; the audit sub-tab lists them`, decRows, width));
  return out;
}

const WHO_COLOR: Readonly<Record<string, ColorName>> = {user: 'green', orch: 'purple', engine: 'blue', agent: 'cyan'};

/** "12-03 07:01": a history time as month-day and local hour. */
function stamp(at: string): string {
  const d = new Date(at);
  if (!at || Number.isNaN(d.getTime())) return '           ';
  return clockText(at, true);
}

function auditLines(lane: Lane, width: number, filter: AuditFilter): Line[] {
  const all = auditEntries(lane);
  const count = (f: AuditFilter): number => (f === 'all' ? all.length : all.filter((e) => e.kind === f).length);
  const chips: Seg[] = [seg('filter ', 'grey')];
  for (const f of AUDIT_FILTERS) {
    const s: Seg = {...seg(`[${f} ${count(f)}]`, f === filter ? 'fg' : 'blue', f === filter), inverse: f === filter, filter: f};
    chips.push(s, seg(' '));
  }
  const out: Line[] = [...fitSegs(chips, width, 2)];
  const total = lane.history_total;
  const cov = lane.audit
    ? `history: ${total !== undefined && total > lane.audit.length ? `the last ${lane.audit.length} of ${total} lines` : plural(lane.audit.length, 'line')} of the lane file`
    : `history: ${TOO_OLD}: only the last ${lane.recent.length} lines`;
  const dcov = lane.decisions ? `decide.sh records: ${(lane.decisions_total ?? 0) > lane.decisions.length ? `the last ${lane.decisions.length} of ${lane.decisions_total}` : lane.decisions.length} (session files)` : `decide.sh records: ${TOO_OLD}`;
  out.push(...fitSegs([seg(`${cov} · ${dcov} · newest first · < > or a click: filter`, 'dim')], width, 2), []);
  const shown = all.filter((e) => filter === 'all' || e.kind === filter);
  if (!shown.length) out.push([seg(`nothing under ${filter}`, 'grey')]);
  for (const e of shown) {
    const who = e.who ? e.who.padEnd(6) : '      ';
    out.push(...fitSegs([seg(`${stamp(e.at)} `, 'dim'), seg(who, WHO_COLOR[e.who] ?? 'dim'), seg(` ${e.text}`, e.kind === 'state' ? 'cyan' : e.kind === 'merges' ? 'green' : undefined)], width, 19));
  }
  return out;
}

const EVENT_COLOR: Readonly<Record<string, ColorName>> = {opened: 'amber', delivered: 'blue', reminder: 'red', acked: 'green', closed: 'grey'};

function eventsLines(lane: Lane, width: number, doc: ReportDoc | null | undefined): Line[] {
  const out: Line[] = fitSegs([seg('Notifications (events.jsonl): what was sent to the orchestrator and to you about this lane. They are not lane facts; the audit sub-tab holds those.', 'grey')], width, 2);
  if (!doc) return [...out, [], ...fitSegs([seg('the event log is not read here (no log path: mock data)', 'grey')], width, 2)];
  if (doc.state === 'reading') return [...out, [], ...fitSegs([seg('reading the event log …', 'grey')], width, 2)];
  if (doc.state === 'error') return [...out, [], ...fitSegs([seg(doc.reason === 'no such file' ? 'no event log yet: nothing was notified' : `could not read the event log: ${doc.reason}`, doc.reason === 'no such file' ? 'grey' : 'red')], width, 2)];
  const evs = laneEvents(doc.text, lane);
  out.push(...fitSegs([seg(`${plural(evs.length, 'notification')} of this lane in ${doc.cut ? 'the newest part of the log (older lines and events.jsonl.1 not read)' : 'the log (events.jsonl.1 not read)'} · newest first`, 'dim')], width, 2), []);
  if (!evs.length) out.push(...fitSegs([seg('no notification of this lane in the log', 'grey')], width, 2));
  for (const e of evs.slice(0, 200)) {
    const words = [e.node || 'lane', e.reason, e.reminders ? `reminder ${e.reminders}` : '', e.ref].filter(Boolean).join(' · ');
    out.push(...fitSegs([seg(`${stamp(e.time)} `, 'dim'), seg(e.kind.padEnd(10), EVENT_COLOR[e.kind] ?? 'grey'), seg(words)], width, 22));
  }
  if (evs.length > 200) out.push([seg(`… ${evs.length - 200} older notifications not shown`, 'dim')]);
  return out;
}

/** A horizontal bar of `v` out of `max` in `cells` cells: at least one cell for any value above 0. */
export function bar(v: number, max: number, cells: number): string {
  if (v <= 0 || max <= 0 || cells <= 0) return '';
  return '█'.repeat(Math.max(1, Math.round((v / max) * cells)));
}

function chartsLines(lane: Lane, now: string, width: number): Line[] {
  const nowMs = Date.parse(now);
  const keyW = Math.min(16, Math.max(8, ...lane.nodes.map((n) => n.node.length + 1)));
  const out: Line[] = fitSegs([seg('Small charts of this lane. Each says its source.', 'grey')], width, 2);
  if (!lane.nodes.some((n) => n.runs !== undefined)) return [...out, [], [seg(`run charts ${TOO_OLD} (no nodes[].runs)`, 'amber')]];

  // run time per node: the last run as a bar
  const last = lane.nodes.map((n) => {
    const r = n.runs?.[0];
    return {n, s: r ? runSeconds(r, nowMs) : null};
  });
  const maxLast = Math.max(0, ...last.map((x) => x.s ?? 0));
  const cells = Math.max(4, width - keyW - 12);
  const perNode: Line[] = last.map(({n, s}) => [seg(`  ${n.node.padEnd(keyW)}`, 'grey'), seg(s === null ? (n.runs?.length ? '?' : '·') : bar(s, maxLast, cells), s === null ? 'grey' : 'blue'),
    seg(s === null ? (n.runs?.length ? ' end unknown' : ' no run') : ` ${seconds(s)}`, 'dim')]);
  out.push(...block('Run time per node (its last run)', 'nodes[].runs[0]: from its running line to its end line', perNode, width));

  // run time per round: each node's kept runs, oldest first
  const perRound: Line[] = lane.nodes.filter((n) => (n.runs?.length ?? 0) > 0).map((n) => {
    const secs = runsOldest(n).map((r) => runSeconds(r, nowMs));
    const known = secs.filter((v): v is number => v !== null);
    const range = !known.length ? '' : marksOn() ? `,${sparkMarks(known, seconds)}` : `, ${seconds(Math.min(...known))} to ${seconds(Math.max(...known))}`;
    return [seg(`  ${n.node.padEnd(keyW)}`, 'grey'), seg(spark(secs), 'cyan'), seg(` ${runCoverage(n)}${range}`, 'dim')];
  });
  if (!perRound.length) perRound.push([seg('  no run yet', 'dim')]);
  out.push(...block('Run time per round (oldest to newest)', 'nodes[].runs: the last 10 runs of each node; ▒ a run with no end record', perRound, width));

  // runs started an hour
  const h = lane.runs_hourly;
  out.push(...block('Node runs started an hour, last 12 h', 'runs_hourly: every run in the lane history', h ? [[seg('  '), seg(spark(h), 'cyan'), ...(marksOn() ? [seg(sparkMarks(h), 'grey')] : []), seg(` ${h.reduce((a, b) => a + b, 0)} runs${lane.stats_window ? `, from ${hhmm(lane.stats_window.hour_start - 11 * 3600)}` : ''}`, 'dim')]] : [[seg(`  ${TOO_OLD}`, 'amber')]], width));

  // time per lane state
  const f = lane.flow;
  if (f && f.states.length) {
    const per = new Map<string, number>();
    for (const sp of f.states) {
      const d = (ms(sp.until ?? now) - ms(sp.since)) / 1000;
      if (Number.isFinite(d) && d >= 0) per.set(sp.state, (per.get(sp.state) ?? 0) + d);
    }
    const max = Math.max(0, ...per.values());
    const lines: Line[] = [...per].map(([st, s]) => [seg(`  ${st.padEnd(keyW)}`, 'grey'), seg(bar(s, max, cells), 'purple'), seg(` ${seconds(Math.round(s))}`, 'dim')]);
    out.push(...block('Time in each lane state', 'flow.states: the state lines of the lane history', lines, width));
  }
  return out;
}

// ---- the tab ----

/** The observability tab's body lines for the shown sub-tab (the sub-tab row is drawn above them). */
export function observeLines(lane: Lane, now: string, width: number, opts: ObserveOpts = {}): Line[] {
  switch (opts.obsTab ?? 'metrics') {
    case 'metrics': return metricsLines(lane, now, width);
    case 'timeline': return [...fitSegs([seg('The time view of the graph tab (t there shows the same).', 'grey')], width, 2), [], ...timeLines(lane, now, width, opts.peers ?? [])];
    case 'audit': return auditLines(lane, width, opts.auditFilter ?? 'all');
    case 'events': return eventsLines(lane, width, opts.events);
    case 'charts': return chartsLines(lane, now, width);
    case 'costs': return costsLines(lane, width, opts.peers ?? []);
  }
}
