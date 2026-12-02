// A detail tab as lines (model/lines.ts): every word of the lane's graph,
// question, goal, activity and facts, wrapped to the width. DetailView shows
// a window of them and scrolls; nothing is cut.

import {duration, fit, nodeMark, nodeTime, prLabel, prTone, seconds, splitRecent} from './derive.js';
import {hasLiveRequest, laneReason, openRequests, requestLine} from './requests.js';
import {fitSegs, seg, type Line, type Seg} from './lines.js';
import {PR_COLOR, STATUS_COLOR} from './tones.js';
import type {GateView, GraphNode, Lane} from './types.js';
import type {DetailTab} from '../state/intent.js';
import {reportFiles} from './targets.js';
import {bannerLines} from './approval.js';
import {slowNode} from './stats.js';
import {timeLines} from './time-lines.js';

/** The graph tab's view (key t): its node list, or the time view (model/time-lines.ts). */
export type GraphView = 'nodes' | 'time';

/** What a detail tab needs besides the lane: the graph tab's view, and the lanes shown (the slow-node median). */
export interface DetailOpts {
  readonly graphView?: GraphView;
  readonly peers?: readonly Lane[];
  /** The report tab's approval banner: real paths (source/real-paths.ts) and the effects' marks. */
  readonly real?: ReadonlyMap<string, string>;
  readonly pending?: ReadonlyMap<string, unknown>;
  readonly outcomes?: ReadonlyMap<string, {readonly ok: boolean}>;
}

/** Depth of each node from its needs, for the indent; a cycle is drawn flat. */
export function depths(nodes: readonly GraphNode[]): Map<string, number> {
  const d = new Map<string, number>();
  const of = (n: GraphNode, seen: Set<string>): number => {
    const known = d.get(n.node);
    if (known !== undefined) return known;
    if (seen.has(n.node)) return 0;
    seen.add(n.node);
    const parents = n.needs.map((p) => nodes.find((x) => x.node === p)).filter((x): x is GraphNode => Boolean(x));
    const v = parents.length ? Math.max(...parents.map((p) => of(p, seen))) + 1 : 0;
    d.set(n.node, v);
    return v;
  };
  for (const n of nodes) of(n, new Set());
  return d;
}

/** The tree indent of a node: 2 columns a level, at most a quarter of the width; deeper levels show ┄. */
export function indentFor(depth: number, width: number): string {
  const cap = Math.max(1, Math.floor(width / 8));
  return depth <= cap ? '  '.repeat(depth) : `${'  '.repeat(cap - 1)}┄ `;
}

const GATE_NAMES_SHOWN = 5;

/** A gate: one line of counts, time and the last log line, then up to 5 failing names. No bar: the engine gives no total. */
function gateLines(g: GateView, sub: string, width: number): Line[] {
  const words = [`${g.ok} ok`, `${g.fail} fail`];
  const t = seconds(g.elapsedS);
  if (t) words.push(t);
  if (g.finished && g.exit !== null) words.push(`exit ${g.exit}`);
  if (g.busy) words.push('quiet, using the CPU');
  if (g.last) words.push(`last: ${g.last}`);
  const out = fitSegs([seg(sub), seg(words.join(' · '), g.fail > 0 ? 'amber' : 'grey')], width, sub.length);
  for (const name of g.failedNames.slice(0, GATE_NAMES_SHOWN)) out.push(...fitSegs([seg(`${sub}✗ ${name}`, 'red')], width, sub.length + 2));
  const more = g.failedNames.length - GATE_NAMES_SHOWN;
  if (more > 0) out.push([seg(`${sub}… ${more} more`, 'dim')]);
  return out;
}

function nodeLines(n: GraphNode, depth: number, now: string, width: number, slow = false): Line[] {
  const pad = indentFor(depth, width);
  const sub = pad + '    ';
  const t = n.status === 'waiting' ? '' : nodeTime(n, now);
  const head: Seg[] = [
    seg(pad + (depth ? '└ ' : ''), 'dim'),
    seg(`${nodeMark(n)} `, STATUS_COLOR[n.status]),
    seg(n.node, undefined, true),
    seg(`  ${n.status}${n.result ? `: ${n.result}` : ''}${t ? `  ${t}` : ''}${n.retries ? `  ↺${n.retries}` : ''}`, 'grey'),
  ];
  // over twice the median of earlier runs of the same node name (model/stats.ts slowNode); t shows why
  if (slow) head.push(seg('  ⏱', 'amber'));
  if (n.agent) head.push(seg(`  ${n.agent} (${n.live || 'gone'})`, 'dim'));
  const out = fitSegs(head, width, sub.length);
  if (n.gate) out.push(...gateLines(n.gate, sub, width));
  if (n.retry) out.push(...fitSegs([seg(`${sub}↺ ${n.node}→${n.retry.to} on ${n.retry.on}`, 'dim')], width, sub.length));
  if (n.when) out.push(...fitSegs([seg(`${sub}if ${n.when}`, 'dim')], width, sub.length));
  if (n.progress) out.push(...fitSegs([seg(`${sub}${n.progress}`, 'grey')], width, sub.length));
  if (n.ref) out.push(...fitSegs([seg(`${sub}${n.ref}`, 'blue')], width, sub.length));
  return out;
}

/** The goal line on top, then the question in full, then the graph: the question is never below a long graph. */
function graphLines(lane: Lane, now: string, width: number, opts: DetailOpts = {}): Line[] {
  const out: Line[] = [];
  if (lane.goal) out.push(...fitSegs([seg(`◎ ${lane.goal.node}: ${lane.goal.text}`, 'cyan')], width, 2), []);
  const requests = openRequests(lane);
  if (requests.length) {
    out.push([seg(`${requests.length > 1 ? `Questions (${requests.length})` : 'Question'}${hasLiveRequest(lane) ? ' (live, a: answer)' : ''}`, 'red', true)]);
    for (const r of requests) {
      // each request in full, with its identity: a live ask names its node and agent
      const [first = '', ...rest] = (r.ref.kind === 'live' ? requestLine(r) : r.text).split('\n');
      const lead = requests.length > 1 ? '? ' : '';
      out.push(...fitSegs([seg(`${lead}${first}`, 'red')], width, lead.length));
      for (const line of rest) out.push(...(line.trim() ? fitSegs([seg(`${' '.repeat(lead.length)}${line}`, 'grey')], width, lead.length) : [[]]));
    }
    out.push([]);
  } else if (laneReason(lane)) {
    out.push([seg('Needs you', 'red', true)], ...fitSegs([seg(laneReason(lane), 'red')], width), []);
  }
  if (opts.graphView === 'time') return [...out, ...timeLines(lane, now, width, opts.peers ?? [])];
  const d = depths(lane.nodes);
  const peers = opts.peers ?? [];
  for (const n of lane.nodes) out.push(...nodeLines(n, d.get(n.node) ?? 0, now, width, slowNode(lane, n, peers, now) !== null));
  return out;
}

/**
 * The lane's report files, one line each (a click, or ↑↓ and Enter, opens one): the node, then the path.
 * The file at `cursor` (the detail's keyboard cursor; -1: none) shows › and its path in inverse.
 */
function reportLines(lane: Lane, width: number, cursor: number, opts: DetailOpts): Line[] {
  const files = reportFiles(lane);
  // the approval banners first (model/approval.ts): the same lines a click is tested against
  const banner: Line[] = bannerLines(lane, width, opts.real ?? NO_REAL, opts.pending ?? NO_MARKS, opts.outcomes ?? NO_MARKS).map((b): Line => {
    if (!b.buttons) return b.text ? [seg(b.text, b.tone, b.bold)] : [];
    const out: Seg[] = [];
    let x = 0;
    for (const p of b.buttons) {
      if (p.from > x) out.push(seg(' '.repeat(p.from - x)));
      out.push(seg(p.text, p.text.includes('✗') ? 'red' : p.text.includes('✓') ? 'green' : 'blue'));
      x = p.to;
    }
    return out;
  });
  if (!files.length) return [...banner, [seg('No report file recorded yet.', 'grey')]];
  const pad = Math.min(12, Math.max(...files.map((f) => f.node.length)) + 2);
  const at = cursor < 0 ? -1 : Math.min(cursor, files.length - 1);
  return [
    ...banner,
    [seg(`${files.length} report file${files.length === 1 ? '' : 's'} · ${at < 0 ? 'a click opens one' : '↑↓ Enter or a click opens one'}`, 'grey')],
    [],
    // one line a file, so a click maps to its file (model/targets.ts)
    ...files.map((f, i): Line => {
      const node = seg(fit(f.node, pad - 1).padEnd(pad), 'grey');
      const path = seg(fit(f.path, Math.max(1, width - pad)), 'blue');
      return i === at ? [seg(`›${fit(f.node, Math.max(1, pad - 2)).padEnd(pad - 1)}`, 'fg'), {...path, inverse: true}] : [node, path];
    }),
  ];
}

function activityLines(lane: Lane, width: number): Line[] {
  if (!lane.recent.length) return [[seg('No activity recorded.', 'grey')]];
  return [...lane.recent].reverse().flatMap((line) => {
    const {time, text} = splitRecent(line);
    return fitSegs([seg(`${time || '     '} `, 'dim'), seg(text)], width, 6);
  });
}

function infoLines(lane: Lane, now: string, width: number): Line[] {
  const fact = (k: string, v: string, color?: Parameters<typeof seg>[1]): Line[] =>
    fitSegs([seg(k.padEnd(8), 'grey'), seg(v, color)], width, 8);
  const out: Line[] = [
    ...fact('state', `${lane.section} for ${duration(lane.state_since, now) || '?'}`),
    ...fact('pattern', lane.pattern_name),
    ...fact('branch', lane.branch),
    ...fact('repo', lane.repo),
    ...fact('owner', lane.owner),
  ];
  for (const p of lane.prs) out.push(...fact('PR', `${prLabel(p)}  ${p.url}${p.error ? `  (${p.error})` : ''}`, PR_COLOR[prTone(p)]));
  for (const a of lane.attention) out.push(...fact('!', a, 'amber'));
  out.push([], [seg('idea', 'grey')], ...fitSegs([seg(`  ${lane.idea}`)], width, 2));
  return out;
}

const NO_REAL: ReadonlyMap<string, string> = new Map<string, string>();
const NO_MARKS: ReadonlyMap<string, never> = new Map<string, never>();

export function detailLines(lane: Lane, tab: DetailTab, now: string, width: number, fileCursor = -1, opts: DetailOpts = {}): Line[] {
  switch (tab) {
    case 'graph': return graphLines(lane, now, width, opts);
    case 'report': return reportLines(lane, width, fileCursor, opts);
    case 'activity': return activityLines(lane, width);
    case 'info': return infoLines(lane, now, width);
  }
}
