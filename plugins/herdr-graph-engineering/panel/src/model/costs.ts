// The observability tab's costs sub-tab: one lane's estimated cost and token spend per node run,
// in run order up to DONE, the orchestrator's share, and the total of every lane shown. The numbers
// come from view.json "costs" (scripts/costs.sh reads the agents' transcripts); every $ is an
// estimate from a dated price table, and a run whose transcript cannot be read is unknown, never $0.

import {fitSegs, seg, type Line, type Seg} from './lines.js';
import {hhmm} from './stats.js';
import type {CostRun, Lane, LaneCosts, Tokens} from './types.js';

/** US dollars, 2 decimals ("$0.00" for a cost under half a cent). */
export function usd(v: number): string {
  return `$${(Math.round(v * 100) / 100).toFixed(2)}`;
}

/** A token count in few cells: 950, 12.3k, 4.5M. */
export function tokens(v: number): string {
  if (v < 1000) return String(Math.round(v));
  if (v < 1e6) return `${(v / 1000).toFixed(v < 1e4 ? 1 : 0)}k`;
  return `${(v / 1e6).toFixed(v < 1e7 ? 1 : 0)}M`;
}

const allTokens = (t: Tokens): number => t.input + t.output + t.cache_read + t.cache_write;
const runName = (r: CostRun, runs: readonly CostRun[]): string => (runs.filter((x) => x.node === r.node).length > 1 && r.n > 0 ? `${r.node} ${r.n}` : r.node);

/** A run's cost as shown: "?" unknown, "$1.20+?" with a model of no price or an agent not read. */
function runCost(r: CostRun): string {
  if (r.unknown || r.cost === null) return '?';
  if (r.unpriced.length && r.cost === 0) return '?';
  return `${usd(r.cost)}${r.unpriced.length || r.partial ? '+?' : ''}`;
}

/** The chain of runs in order, wrapped: "plan $3.00 → review $1.00 → plan 2 $4.00". */
function chain(runs: readonly CostRun[], value: (r: CostRun) => string, width: number): Line[] {
  const segs: Seg[] = [seg('  ')];
  runs.forEach((r, i) => {
    if (i > 0) segs.push(seg(' → ', 'dim'));
    segs.push(seg(`${runName(r, runs)} `, 'grey'), seg(value(r), r.unknown ? 'amber' : 'fg'));
  });
  return fitSegs(segs, width, 2);
}

const kv = (k: string, v: string, width: number, color?: 'amber' | 'fg' | 'dim' | 'green', keyW = 14): Line[] =>
  fitSegs([seg(`  ${k.length >= keyW ? `${k} ` : k.padEnd(keyW)}`, 'grey'), seg(v, color)], width, keyW + 2);

function heading(title: string, source: string, width: number): Line[] {
  return [[], ...fitSegs([seg(title, 'fg', true)], width, 2), ...fitSegs([seg(`  ${source}`, 'dim')], width, 4)];
}

/** The sum of every lane shown that has a cost cache: agents and the orchestrator's share. */
function allLanes(peers: readonly Lane[], width: number): Line[] {
  const withCosts = peers.filter((l) => l.costs);
  const out = heading('All lanes', 'the lanes shown that have costs; agents and each lane\'s orchestrator share', width);
  if (!withCosts.length) return [...out, ...fitSegs([seg('  no lane has costs yet', 'dim')], width, 2)];
  const cost = withCosts.reduce((a, l) => a + (l.costs?.total.withOrchestrator.cost ?? 0), 0);
  const tok = withCosts.reduce((a, l) => a + allTokens(l.costs?.total.withOrchestrator.tokens ?? {input: 0, output: 0, cache_read: 0, cache_write: 0}), 0);
  const unknown = withCosts.filter((l) => l.costs?.total.unknown).length;
  return [...out,
    ...kv(`${withCosts.length} lane${withCosts.length === 1 ? '' : 's'}`, `${unknown ? 'at least ' : ''}${usd(cost)} estimate`, width, unknown ? 'amber' : 'fg'),
    ...kv('tokens', tokens(tok), width),
    ...(unknown ? kv('unknown', `${unknown} lane${unknown === 1 ? ' has' : 's have'} a run not read`, width, 'amber') : [])];
}

/** The costs sub-tab's lines: Cost (per run, orchestrator, total), Tokens (the same chain), All lanes. */
export function costsLines(lane: Lane, width: number, peers: readonly Lane[] = []): Line[] {
  const c: LaneCosts | undefined = lane.costs;
  const intro = fitSegs([seg('Estimated spend of this lane up to DONE, from the agents\' transcripts (read only). Every $ is an estimate.', 'grey')], width, 2);
  if (!c) {
    return [...intro, [], ...fitSegs([seg('No costs yet. The engine loop collects them every 5 min; now: ', 'amber'), seg(`costs.sh collect --lane ${lane.lane}`, 'fg')], width, 2), ...allLanes(peers, width)];
  }
  const out: Line[] = [...intro, ...fitSegs([seg(`  prices of ${c.prices.date || '?'}: ${c.prices.source || 'references/prices.json'}; as of ${c.at ? hhmm(Date.parse(c.at) / 1000) : '?'}${c.until ? `, up to DONE at ${hhmm(Date.parse(c.until) / 1000)}` : ', lane not DONE yet'}`, 'dim')], width, 4)];
  const runs = c.runs;
  const o = c.orchestrator;
  const unknownRuns = runs.filter((r) => r.unknown);
  const unpriced = [...new Set([...c.total.unpriced, ...o.lane.unpriced])];
  const atLeast = c.total.unknown || unpriced.length > 0 ? 'at least ' : '';

  // Cost
  out.push(...heading('Cost', 'tokens x the price of the model, per node run in order', width));
  if (runs.length) out.push(...chain(runs, runCost, width));
  else out.push(...fitSegs([seg('  no agent run yet', 'dim')], width, 2));
  out.push(...kv('agents', `${atLeast}${usd(c.total.cost)}`, width, atLeast ? 'amber' : 'fg'));
  out.push(...kv('orchestrator', o.sessions ? `${usd(o.lane.cost)} (${o.lane.messages} messages name this lane)` : 'unknown: no orchestrator session found', width, o.sessions ? 'fg' : 'amber'));
  out.push(...kv('total', `${atLeast}${usd(c.total.withOrchestrator.cost)}`, width, atLeast ? 'amber' : 'green'));
  if (o.sessions) out.push(...kv('shared', `${usd(o.shared.cost)} not split: orchestrator messages of this time that name no lane`, width, 'dim'));
  for (const r of unknownRuns) {
    const why = c.missing.find((m) => m.node === r.node)?.why ?? 'its transcript was not read';
    out.push(...kv(`? ${runName(r, runs)}`, `${r.kind || 'agent'}: ${why}`, width, 'amber'));
  }
  if (unpriced.length) out.push(...kv('no price', `${unpriced.join(', ')}: tokens counted, cost not (add it to references/prices.json)`, width, 'amber'));
  if (c.afterDone.cost > 0 || allTokens(c.afterDone.tokens) > 0) out.push(...kv('after DONE', `${usd(c.afterDone.cost)} not counted`, width, 'dim'));

  // Tokens
  out.push(...heading('Tokens', 'input · output · cache read · cache write, per node run in order', width));
  if (runs.length) out.push(...chain(runs, (r) => (r.unknown ? '?' : tokens(allTokens(r.tokens))), width));
  const keyW = Math.min(16, Math.max(8, ...runs.map((r) => runName(r, runs).length + 1)));
  const tokLine = (t: Tokens): string => `${tokens(t.input)} · ${tokens(t.output)} · ${tokens(t.cache_read)} · ${tokens(t.cache_write)}`;
  for (const r of runs) out.push(...kv(runName(r, runs), r.unknown ? '?' : tokLine(r.tokens), width, r.unknown ? 'amber' : undefined, keyW));
  if (o.sessions) out.push(...kv('orchestrator', tokLine(o.lane.tokens), width, undefined, keyW));
  out.push(...kv('total', tokLine(c.total.withOrchestrator.tokens), width, 'green', keyW));

  out.push(...allLanes(peers, width));
  return out;
}
