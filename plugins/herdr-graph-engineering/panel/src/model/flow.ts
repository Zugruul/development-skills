// The lane flow (panel-ux PR 6): a lane's whole state machine, from its first node to MERGED and
// DONE, with a dim slot for a later "deployed" step. flowOf is a pure function of one view.json
// entry and now: the stations (graph nodes in needs order, then the post-PR steps), the loops
// (one per retry edge, counted only from the retries the engine recorded: loops[].taken), the
// forks, where the lane is now and where it heads. model/flow-tall.ts and model/flow-wide.ts
// draw it; model/time-lines.ts draws its time view. Nothing here reads a file or runs a process.
//
// Unknown is a state, not a blank: a time the source does not keep says "? no time recorded",
// failed facts say "? PR facts unknown: <error>" on every post-PR station, a bounded list says
// what it omits, and an older view.json without these fields says "n/a: engine too old".

import {duration, fit} from './derive.js';
import {fitSegs, seg, type ColorName, type Line, type Seg} from './lines.js';
import {clockText, hhmm, spansDay} from './stats.js';
import type {FlowCheck, FlowPost, GraphNode, Lane, Run, StateSpan} from './types.js';
import {tallLines} from './flow-tall.js';
import {wideLines, wideFitsFlow, wideMinWidth} from './flow-wide.js';
import type {MapLayout} from '../source/ui-state.js';

export type StationStatus = 'done' | 'now' | 'next' | 'ahead' | 'failed' | 'changes' | 'skipped' | 'closed' | 'unknown' | 'slot';

/** The lane states as the map groups its stations (the ruler, the tall map's headings). */
export type Phase = 'PLANNING' | 'WORKING' | 'LANDABLE' | 'MERGED' | 'DONE' | 'DEPLOYED';
export const PHASES: readonly Phase[] = ['PLANNING', 'WORKING', 'LANDABLE', 'MERGED', 'DONE', 'DEPLOYED'];

export interface Station {
  /** The node name, or post:<step> for a post-PR step. */
  readonly id: string;
  readonly name: string;
  readonly kind: 'node' | 'post';
  readonly status: StationStatus;
  readonly node?: GraphNode;
  /** Its short state: ×4, 2/3, you, patch, ? … */
  readonly label: string;
  /** The kept rounds of a node, oldest first (view.json runs, at most 10). */
  readonly rounds: readonly Run[];
  /** Every round of the node in the history (runs_total). */
  readonly roundsTotal: number;
  /** What Enter opens: a node's ref (file or URL), the PR, a check's details. "" when none. */
  readonly target: string;
  readonly phase: Phase;
  /** The column of a graph node in a fork (its longest needs path); post-PR steps follow. */
  readonly depth: number;
}

export interface FlowLoop {
  readonly from: string;
  readonly to: string;
  readonly fromIdx: number;
  readonly toIdx: number;
  /** review: amber, above the track; gate: red, below it. */
  readonly kind: 'review' | 'gate';
  readonly taken: number;
  readonly pending: boolean;
  readonly stopped: {readonly at: string; readonly max: number} | null;
}

export interface Fork {
  readonly from: string;
  readonly branches: readonly string[];
  /** The first node that needs every branch, or null. */
  readonly join: string | null;
}

export interface FlowModel {
  readonly stations: readonly Station[];
  readonly loops: readonly FlowLoop[];
  readonly forks: readonly Fork[];
  /** One line each: what runs now, what the next step waits for, the engine's why. */
  readonly now: string;
  readonly next: string;
  readonly why: string;
  readonly states: readonly StateSpan[];
  readonly statesTotal: number;
  /** An older view.json: no loop counts, no post-PR steps. */
  readonly old: boolean;
  /** "as of hh:mm" while the GitHub facts are stale, else "". */
  readonly asOf: string;
  /** The facts read failed: the reason, else "". */
  readonly factsError: string;
}

export const OLD_ENGINE = 'n/a: engine too old';
export const NO_TIME = '? no time recorded';

/** The colour and mark of a station status, one table for both maps. */
export const STATUS_MARK: Readonly<Record<StationStatus, {readonly mark: string; readonly color: ColorName}>> = {
  done: {mark: '●', color: 'green'},
  now: {mark: '●', color: 'amber'},
  next: {mark: '○', color: 'blue'},
  ahead: {mark: '○', color: 'dim'},
  failed: {mark: '●', color: 'red'},
  changes: {mark: '●', color: 'amber'},
  skipped: {mark: '–', color: 'dim'},
  closed: {mark: '✗', color: 'red'},
  unknown: {mark: '?', color: 'dim'},
  slot: {mark: '○', color: 'dim'},
};

/** A round's mark: ✓ green pass, ✗ amber changes, ✗ red fail. */
export function roundMark(r: Run): {readonly mark: string; readonly color: ColorName} {
  switch (r.result) {
    case 'pass': case 'done': return {mark: '✓', color: 'green'};
    case 'changes': return {mark: '✗', color: 'amber'};
    case 'fail': case 'failed': return {mark: '✗', color: 'red'};
    case 'running': return {mark: '⟳', color: 'blue'};
    case 'skipped': return {mark: '–', color: 'dim'};
    default: return {mark: '?', color: 'grey'};
  }
}

const SUCCESS = new Set(['SUCCESS', 'NEUTRAL', 'SKIPPED']);
const FAILURE = new Set(['FAILURE', 'TIMED_OUT', 'CANCELLED', 'ACTION_REQUIRED', 'STARTUP_FAILURE', 'ERROR']);

/** A check as pass, fail or pending: a CheckRun by its conclusion, a status context by its state. */
export function checkTone(c: FlowCheck): 'pass' | 'fail' | 'pending' {
  const v = (c.conclusion ?? '').toUpperCase() || (c.state ?? '').toUpperCase();
  if (SUCCESS.has(v)) return 'pass';
  if (FAILURE.has(v)) return 'fail';
  return 'pending';
}

/**
 * The CI verdict of the head commit. The rollup state (ci_state, over every check) decides; without it
 * (an older cache) the checks in view.json decide only when a total proves them all: a cut list, or one
 * with no total, with no failure or pending check in it is unknown, never a pass.
 */
export function ciVerdict(p: FlowPost): {readonly tone: 'pass' | 'fail' | 'pending' | 'unknown' | 'none'; readonly note: string} {
  const rs = (p.ci_state ?? '').toUpperCase();
  if (rs === 'FAILURE' || rs === 'ERROR') return {tone: 'fail', note: `rollup ${rs}`};
  if (rs === 'PENDING' || rs === 'EXPECTED') return {tone: 'pending', note: `rollup ${rs}`};
  if (rs === 'SUCCESS') return {tone: 'pass', note: `rollup ${rs}`};
  if (!p.checks.length) return {tone: 'none', note: ''};
  const tones = p.checks.map(checkTone);
  if (tones.includes('fail')) return {tone: 'fail', note: ''};
  if (tones.includes('pending')) return {tone: 'pending', note: ''};
  // only a total that covers the list proves it whole
  if (p.checks_total === null) return {tone: 'unknown', note: 'CI state unknown: no rollup, no total'};
  if (p.checks_total > p.checks.length) return {tone: 'unknown', note: 'CI state unknown: no rollup'};
  return {tone: 'pass', note: ''};
}

/** Graph nodes in needs order (a topological order; ties in graph order). A cycle cannot exist (the pattern check refuses it); its nodes would follow in graph order. */
function needsOrder(nodes: readonly GraphNode[]): GraphNode[] {
  const placed = new Set<string>();
  const names = new Set(nodes.map((n) => n.node));
  const out: GraphNode[] = [];
  while (out.length < nodes.length) {
    const n = nodes.find((x) => !placed.has(x.node) && x.needs.every((p) => placed.has(p) || !names.has(p)));
    const pick = n ?? nodes.find((x) => !placed.has(x.node));
    if (!pick) break;
    placed.add(pick.node);
    out.push(pick);
  }
  return out;
}

function depthsOf(nodes: readonly GraphNode[]): Map<string, number> {
  const d = new Map<string, number>();
  for (const n of needsOrder(nodes)) d.set(n.node, n.needs.reduce((m, p) => Math.max(m, (d.get(p) ?? -1) + 1), 0));
  return d;
}

function nodeStatus(n: GraphNode): StationStatus {
  switch (n.status) {
    case 'starting': case 'running': case 'blocked': return 'now';
    case 'done': return n.result === 'changes' ? 'changes' : 'done';
    case 'failed': return 'failed';
    case 'skipped': return 'skipped';
    case 'waiting': return 'ahead';
    // a status this panel does not know (a newer engine) draws as ?, never a crash
    default: return 'unknown';
  }
}

/** A node's short label: its running time, retries, a pending retry or a limit stop. */
function nodeLabel(n: GraphNode, now: string): string {
  const parts: string[] = [];
  // a step node: its run mode first (references/steps.md)
  if (typeof n.mode === 'string' && n.mode) parts.push(n.mode);
  if (n.status === 'running' || n.status === 'blocked') parts.push(duration(n.started_at, now) || '<1m');
  if (n.status === 'blocked') parts.push('you');
  // an agent that is done but runs a shell of its own (view.json background): it still works
  if (n.background === true) parts.push('background');
  if (n.retries) parts.push(`↺${n.retries}`);
  return parts.join(' ');
}

/** What a loop's source row says beside its count: a retry the engine has not run yet, a limit stop. */
export function loopNote(l: FlowLoop): string {
  return [l.pending ? 'retry pending' : '', l.stopped ? `limit ${l.stopped.max} reached · waits for you` : ''].filter(Boolean).join(' · ');
}

const POST_STEPS = ['pr', 'ci', 'reviews', 'ready', 'queue', 'bump', 'merge', 'done', 'deployed'] as const;
type PostStep = typeof POST_STEPS[number];
const POST_NAME: Readonly<Record<PostStep, string>> = {pr: 'PR', ci: 'CI', reviews: 'reviews', ready: 'ready', queue: 'queue', bump: 'bump', merge: 'merge', done: 'done', deployed: 'deployed'};
const POST_PHASE: Readonly<Record<PostStep, Phase>> = {pr: 'LANDABLE', ci: 'LANDABLE', reviews: 'LANDABLE', ready: 'LANDABLE', queue: 'LANDABLE', bump: 'LANDABLE', merge: 'MERGED', done: 'DONE', deployed: 'DEPLOYED'};

/** The post-PR stations, each with its status, label and target, from view.json flow.post. */
function postStations(lane: Lane, depth0: number): Station[] {
  const post = lane.flow?.post;
  if (!post) return [];
  const pr = post.pr;
  const merged = pr?.state === 'MERGED' || lane.section === 'merged' || lane.section === 'done';
  const err = post.error ?? '';
  const out: Station[] = [];
  const make = (step: PostStep, status: StationStatus, label: string, target = pr?.url ?? ''): void => {
    out.push({id: `post:${step}`, name: POST_NAME[step], kind: 'post', status, label, rounds: [], roundsTotal: 0, target, phase: POST_PHASE[step], depth: depth0 + out.length});
  };
  for (const step of POST_STEPS) {
    if (step === 'deployed') { make(step, 'slot', 'later', ''); continue; }
    if (step === 'done') { make(step, lane.section === 'done' ? 'done' : lane.section === 'closed' ? 'ahead' : merged ? 'next' : 'ahead', ''); continue; }
    if (err && !(merged && step === 'merge')) { make(step, 'unknown', `? PR facts unknown: ${err}`); continue; }
    if (!pr) { make(step, 'ahead', step === 'pr' ? 'no PR yet' : ''); continue; }
    switch (step) {
      case 'pr': make(step, 'done', `#${pr.number}${pr.draft ? ' draft' : ''}`); break;
      case 'ci': {
        const ok = post.checks.map(checkTone).filter((x) => x === 'pass').length;
        const total = post.checks_total ?? post.checks.length;
        const cut = post.checks_total !== null && post.checks_total > post.checks.length ? ` · checks ${post.checks.length} of ${post.checks_total}` : '';
        const failed = post.checks.find((c) => checkTone(c) === 'fail');
        const v = ciVerdict(post);
        const status: StationStatus = merged ? 'done' : v.tone === 'fail' ? 'failed' : v.tone === 'pending' ? 'now' : v.tone === 'pass' ? 'done' : 'unknown';
        const note = v.tone === 'unknown' ? ` · ${v.note}` : '';
        make(step, status, post.checks.length ? `${ok}/${total}${cut}${note}` : v.tone === 'none' ? '? no checks' : v.note, failed?.url || (pr.url ? `${pr.url}/checks` : ''));
        break;
      }
      case 'reviews': {
        const r = post.reviews;
        const th = post.threads;
        // not read: unknown; no total, or more than were read: a lower bound
        const who = !r ? '' : r.reviews_fetched === null || r.reviewers_total === null ? '? reviews not read'
          : `${r.reviews_total === null || r.reviews_total > r.reviews_fetched ? '≥ ' : ''}${r.reviewers_total} reviewer${r.reviewers_total === 1 ? '' : 's'}`;
        // threads past the ones read may be open: the count is a lower bound, also at 0
        const open = th ? `${th.total > th.fetched ? '≥ ' : ''}${th.unresolved}/${th.total} open` : '';
        const status: StationStatus = merged || r?.decision === 'APPROVED' ? 'done' : r?.decision === 'CHANGES_REQUESTED' ? 'changes' : 'ahead';
        make(step, status, [r?.decision ? r.decision.toLowerCase().replace(/_/g, ' ') : '', who, open].filter(Boolean).join(' · '));
        break;
      }
      case 'ready': {
        const rd = post.ready;
        const draft = rd?.draft ?? pr.draft;
        make(step, merged || !draft ? 'done' : 'ahead', draft ? (rd?.waits === 'user' ? 'you' : rd?.waits === 'engine' ? 'engine' : 'draft') : '');
        break;
      }
      case 'queue': make(step, merged ? 'done' : post.queue ? 'now' : 'ahead', post.queue ? `${post.queue.pos}/${post.queue.of} now` : ''); break;
      case 'bump': {
        const b = post.bump;
        make(step, b?.state === 'done' || merged ? 'done' : b?.state === 'pending' ? 'ahead' : 'skipped', b?.level ?? (b?.state === 'n/a' ? 'n/a' : ''));
        break;
      }
      case 'merge': make(step, merged ? 'done' : 'ahead', merged ? '' : post.merge?.auto ? 'auto' : 'you'); break;
    }
  }
  return out;
}

function phaseOfNode(n: GraphNode): Phase {
  return n.plan === true || n.role === 'planner' ? 'PLANNING' : 'WORKING';
}

const NEXT_STATION: Readonly<Record<string, string>> = {pr: 'post:pr', ci: 'post:ci', reviews: 'post:reviews', ready: 'post:ready', queue: 'post:queue', bump: 'post:bump', merge: 'post:merge', done: 'post:done'};

/** The next step's name as the map shows it: a post-PR step by its station name (PR, CI, ...); a graph node, or a step from an older engine with no kind, as sent. */
function nextName(ns: NonNullable<Lane['next_step']>): string {
  return ns.kind === 'post' ? (POST_NAME as Readonly<Record<string, string>>)[ns.station] ?? ns.station : ns.station;
}

/** Why a LANDABLE lane has not merged yet, in one line: "waiting: <step>: <what it waits for>", from the
 *  engine's next step (view.json next_step), else the merge check's reason (waiting_merge). "" for any other lane. */
export function waitingText(lane: Lane): string {
  if (lane.section !== 'landable') return '';
  if (lane.next_step?.waits_for) return `waiting: ${nextName(lane.next_step)}: ${lane.next_step.waits_for}`;
  return lane.waiting_merge ? `waiting: ${lane.waiting_merge}` : '';
}

/** The lane flow of one view.json entry. */
export function flowOf(lane: Lane, now: string): FlowModel {
  const order = needsOrder(lane.nodes);
  const depths = depthsOf(lane.nodes);
  const old = !lane.flow;
  let stations: Station[] = order.map((n) => ({
    id: n.node, name: n.node, kind: 'node' as const, status: nodeStatus(n), node: n, label: nodeLabel(n, now),
    rounds: n.runs ? [...n.runs].reverse() : [], roundsTotal: n.runs_total ?? n.runs?.length ?? 0, target: n.ref,
    phase: phaseOfNode(n), depth: depths.get(n.node) ?? 0,
  }));
  const depth0 = stations.reduce((m, s) => Math.max(m, s.depth + 1), 0);
  stations = [...stations, ...postStations(lane, depth0)];

  // a closed lane: ✗ closed where it stopped, the rest of the track dim
  if (lane.section === 'closed') {
    const at = stations.findIndex((s) => !['done', 'skipped'].includes(s.status));
    stations = stations.map((s, i) => (i === at ? {...s, status: 'closed', label: '✗ closed'} : i > at && at >= 0 && s.status !== 'slot' ? {...s, status: 'ahead'} : s));
  } else {
    // next: the engine's next step, else the first station ahead after the last done or running one
    // the engine names a graph node (kind node) or a post-PR step (kind post) apart: a node may be
    // named pr (fast, hotfix). An older engine sends no kind: an unmet node of that name wins.
    const ns = lane.next_step;
    const asNode = ns?.station && (ns.kind === 'node' || (ns.kind === undefined && stations.some((s) => s.kind === 'node' && s.id === ns.station && !['done', 'skipped'].includes(s.status))));
    const want = !ns?.station ? '' : asNode ? ns.station : NEXT_STATION[ns.station] ?? ns.station;
    const named = want ? stations.findIndex((s) => s.id === want && (asNode ? s.kind === 'node' : s.kind === 'post' || !NEXT_STATION[ns!.station])) : -1;
    // a named station that runs or failed keeps its status: it is the next step, nothing else is marked
    let at = named >= 0 && ['ahead', 'unknown'].includes(stations[named]!.status) ? named : -1;
    if (named < 0 && at < 0 && !stations.some((s) => s.status === 'next')) {
      const last = stations.reduce((m, s, i) => (['done', 'now', 'skipped', 'changes', 'failed'].includes(s.status) ? i : m), -1);
      at = stations.findIndex((s, i) => i > last && s.status === 'ahead');
      if (lane.section === 'queued') at = stations.findIndex((s) => s.status === 'ahead');
    }
    if (at >= 0) stations = stations.map((s, i) => (i === at ? {...s, status: 'next'} : s));
  }

  const idx = new Map(stations.map((s, i) => [s.id, i]));
  const loops: FlowLoop[] = [];
  for (const n of order) {
    for (const l of n.loops ?? []) {
      const kind = n.role === 'gate' ? 'gate' : /review/.test(n.role ?? '') ? 'review' : l.on === 'fail' ? 'gate' : 'review';
      loops.push({from: n.node, to: l.to, fromIdx: idx.get(n.node) ?? -1, toIdx: idx.get(l.to) ?? -1, kind, taken: l.taken, pending: l.pending, stopped: l.stopped});
    }
  }

  const forks: Fork[] = [];
  for (const n of order) {
    const branches = order.filter((x) => x.needs.includes(n.node)).map((x) => x.node);
    if (branches.length < 2) continue;
    const join = order.find((x) => branches.every((b) => x.needs.includes(b)))?.node ?? null;
    forks.push({from: n.node, branches, join});
  }

  const running = order.filter((n) => n.status === 'running' || n.status === 'blocked');
  const postNow = stations.filter((s) => s.kind === 'post' && s.status === 'now');
  const nowText = lane.section === 'closed' ? 'closed'
    : lane.section === 'done' ? 'done'
    : running.length ? running.map((n) => `${n.node}${n.agent ? ` (${n.agent}, ${n.background ? 'running (background)' : n.live || 'gone'})` : ''} ${duration(n.started_at, now) || '<1m'}${n.progress ? ` · ${n.progress}` : ''}`).join('; ')
    : postNow.length ? postNow.map((s) => `${s.name} ${s.label}`).join('; ')
    : lane.section === 'queued' ? 'queued' : lane.section === 'merged' ? 'merged: the engine releases its agents' : `nothing runs · ${lane.section}`;
  const nextSt = stations.find((s) => s.status === 'next');
  const next = lane.section === 'queued' && lane.start ? `waits for: ${lane.start.text || lane.start.after}`
    : lane.section === 'closed' ? 'nothing: the lane is closed'
    : lane.section === 'done' ? (lane.flow ? 'deployed: no source yet (a later step)' : 'nothing')
    : lane.next_step ? `${nextSt?.name ?? nextName(lane.next_step)}: ${lane.next_step.waits_for}`
    : lane.section === 'merged' ? 'done: the engine releases its agents'
    : nextSt ? `${nextSt.name}${nextSt.label ? ` (${nextSt.label})` : ''}` : old ? OLD_ENGINE : 'nothing left';
  const gh = lane.gh;
  const asOf = gh?.stale_since && gh.ok_at ? `as of ${hhmm(gh.ok_at)}` : '';
  return {
    stations, loops, forks, now: nowText, next, why: lane.why ?? '', states: lane.flow?.states ?? [], statesTotal: lane.flow?.states_total ?? 0,
    old, asOf, factsError: lane.flow?.post.error ?? '',
  };
}

// ---- memo: one flow per lane slice and now (a 30-node lane renders well under 10 ms; this keeps a scroll free) ----

const memo = new WeakMap<Lane, {readonly now: string; readonly flow: FlowModel}>();

/** flowOf, memoised by the lane object (one parse of view.json gives one object) and now. */
export function flowFor(lane: Lane, now: string): FlowModel {
  const hit = memo.get(lane);
  if (hit && hit.now === now) return hit.flow;
  const flow = flowOf(lane, now);
  memo.set(lane, {now, flow});
  return flow;
}

/** Whether the map is drawn wide: auto when the wide map fits (a detail at least 100 columns wide and every station at a spacing of at least 8 columns); tall and wide force one. */
export function wideFits(lane: Lane, width: number, layout: MapLayout = 'auto'): boolean {
  return useWide(flowOf(lane, new Date(0).toISOString()), width, layout);
}

function useWide(f: FlowModel, width: number, layout: MapLayout): boolean {
  return layout === 'auto' ? wideFitsFlow(f, width) : layout === 'wide';
}

/** The map of the graph tab: by the layout (auto: the wide track map when it fits, else the tall map, V1b-xn). A forced wide map in a narrow detail cuts its lines at the width. */
export function mapLines(lane: Lane, now: string, width: number, height: number, cursor = -1, layout: MapLayout = 'auto'): Line[] {
  const f = flowFor(lane, now);
  if (!useWide(f, width, layout)) return tallLines(lane, f, now, width, height, cursor).lines;
  const drawn = Math.max(width, wideMinWidth(f));
  const lines = wideLines(lane, f, now, drawn, cursor);
  if (drawn === width) return lines;
  // a detail too narrow for the wide map (layout wide): every line cut at the width, the map │ time switch kept at its right edge
  const out = lines.map((l) => clipLine(l, width));
  const first = clipLine(lines[0] ?? [], Math.max(0, width - 11));
  const used = first.reduce((k, s) => k + s.text.length, 0);
  out[0] = [...first, seg(' '.repeat(Math.max(0, width - used - 10))), ...viewSwitch('map')];
  return out;
}

/** A line cut at `width` columns: the wide map in a detail too narrow for it is cut, never wrapped. */
function clipLine(line: Line, width: number): Line {
  const out: Seg[] = [];
  let used = 0;
  for (const s of line) {
    if (used >= width) break;
    const text = s.text.slice(0, width - used);
    out.push(text.length === s.text.length ? s : {...s, text});
    used += text.length;
  }
  return out;
}

/** The line of each station in the map as drawn (the station cursor keeps its row in view). */
export function stationLine(lane: Lane, now: string, width: number, height: number, cursor: number, layout: MapLayout = 'auto'): number {
  const f = flowFor(lane, now);
  if (useWide(f, width, layout)) return 0;
  return tallLines(lane, f, now, width, height, cursor).rowOf.get(cursor) ?? 0;
}

// ---- popups: w (why) and l (the kept rounds of a node) ----

/** The l popup's title: what it shows of the node's rounds and what it omits. */
export function roundsTitle(st: Station): string {
  const kept = st.rounds.length;
  const total = Math.max(st.roundsTotal, kept);
  if (!kept) return `${st.name}: no rounds recorded`;
  const first = st.rounds[0]?.n ?? total - kept + 1;
  const last = st.rounds[kept - 1]?.n ?? total;
  const omitted = total - kept;
  return `rounds ${first}–${last} of ${total}${omitted > 0 ? ` · ${omitted} earlier round${omitted === 1 ? '' : 's'} not in view.json` : ''}`;
}

/** The l popup's lines: each kept round with its time, result and cause, the loops of the node, and [open lane history]. */
export function roundsLines(lane: Lane, st: Station, width: number): Line[] {
  const out: Line[] = [];
  const total = Math.max(st.roundsTotal, st.rounds.length);
  // the shown times carry their date when they cover more than 24 h
  const long = spansDay([...st.rounds.map((r) => r.s), ...(st.node?.loops ?? []).flatMap((l) => [l.last_at, l.stopped?.at])]);
  const stamp = (t: string): string => clockText(t, long);
  st.rounds.forEach((r, i) => {
    const n = r.n ?? total - st.rounds.length + i + 1;
    const m = roundMark(r);
    out.push(...fitSegs([seg(`${m.mark} `, m.color), seg(`round ${n}, ${r.s ? stamp(r.s) : '?'}: ${r.result}${r.cause ? ` ${r.cause}` : ''}`)], width, 2));
  });
  if (!st.rounds.length) out.push([seg('no rounds recorded for this station', 'grey')]);
  const loops = st.node?.loops;
  if (loops) {
    for (const l of loops) {
      const words = `↺ ${st.name} → ${l.to}${l.on ? ` on ${l.on}` : ''}: ${l.taken} retr${l.taken === 1 ? 'y' : 'ies'} recorded${l.last_at ? `, the last ${stamp(l.last_at)}` : ''}`
        + (l.pending ? ' · retry pending' : '') + (l.stopped ? ` · limit ${l.stopped.max} reached ${stamp(l.stopped.at)} · waits for you` : '');
      out.push(...fitSegs([seg(words, l.stopped ? 'red' : 'grey')], width, 2));
    }
  } else if (st.node?.retry) {
    out.push(...fitSegs([seg(`↺ ${st.name} → ${st.node.retry.to}: ${OLD_ENGINE}`, 'amber')], width, 2));
  }
  out.push([], lane.lane_file ? [{text: '[open lane history]', color: 'blue', open: lane.lane_file}] : [seg(`[open lane history]: ${OLD_ENGINE}`, 'dim')]);
  return out;
}

/** The w popup's lines: the engine's why line in full, what the merge waits for, and the next step. */
export function whyLines(lane: Lane, width: number): Line[] {
  const out: Line[] = [];
  out.push(...fitSegs([seg(lane.why ?? OLD_ENGINE, lane.why ? undefined : 'amber')], width));
  const waits = lane.flow?.post.merge?.waits || lane.waiting_merge || '';
  if (waits) out.push([], ...fitSegs([seg('merge waits: ', 'grey'), seg(waits)], width, 2));
  if (lane.next_step) out.push([], ...fitSegs([seg('next: ', 'grey'), seg(`${nextName(lane.next_step)}: ${lane.next_step.waits_for}`, 'blue')], width, 2));
  return out;
}

/** The l popup of the station at `cursor`: its title and lines. */
export function roundsPopup(lane: Lane, now: string, cursor: number, width: number): {readonly title: string; readonly lines: Line[]} {
  const st = stationAt(lane, now, cursor);
  if (!st) return {title: 'no station', lines: []};
  return {title: `${st.name}: ${roundsTitle(st)}`, lines: roundsLines(lane, st, width)};
}

/** The map │ time switch, the last 10 columns of a line: a click on a name shows that view. */
export function viewSwitch(active: 'map' | 'time'): Seg[] {
  return [{text: 'map', color: 'blue', bold: active === 'map', inverse: active === 'map', view: 'map'}, seg(' │ ', 'dim'), {text: 'time', color: 'blue', bold: active === 'time', inverse: active === 'time', view: 'time'}];
}

/** The view the switch at the right edge of a line of `width` columns names at column `col` (0-based in the line). */
export function switchAt(col: number, width: number): 'map' | 'time' | null {
  if (col >= width - 10 && col < width - 7) return 'map';
  if (col >= width - 4 && col < width) return 'time';
  return null;
}

/** The station under the cursor, clamped. */
export function stationAt(lane: Lane, now: string, cursor: number): Station | undefined {
  const s = flowFor(lane, now).stations;
  return s[Math.max(0, Math.min(cursor, s.length - 1))];
}

/** A time span as "1h 20m" (from, to or now); "" when unknown. */
export function spanTime(s: StateSpan, now: string): string {
  return duration(s.since, s.until ?? now);
}

export {fit};
