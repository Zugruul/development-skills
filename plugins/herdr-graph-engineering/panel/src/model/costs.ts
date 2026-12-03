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
const roundOf = (r: CostRun): string => (r.n > 0 ? `r${r.n}` : '');

/** A run's cost as shown: "?" unknown, "$1.20+?" with a model of no price or an agent not read. */
function runCost(r: CostRun): string {
  if (r.unknown || r.cost === null) return '?';
  if (r.unpriced.length && r.cost === 0) return '?';
  return `${usd(r.cost)}${r.unpriced.length || r.partial ? '+?' : ''}`;
}

/** One line of a bar section: a node run (name, round), rest or the orchestrator; amount null is unknown (no bar). */
interface BarRow {
  readonly name: string;
  readonly round: string;
  readonly value: string;
  readonly amount: number | null;
  readonly glyph: '█' | '▒';
}

const BAR_MAX = 40;

/** Cut a line at the width: never wrap. */
function cut(segs: readonly Seg[], width: number): Line {
  const out: Seg[] = [];
  let room = Math.max(0, width);
  for (const s of segs) {
    if (room <= 0) break;
    const text = s.text.slice(0, room);
    out.push({...s, text});
    room -= text.length;
  }
  return out;
}

/** The option C section: a header with the total, one line per row with a bar scaled to the widest row, the loop lines. */
function barSection(title: string, total: string, totalColor: 'amber' | 'green', rows: readonly BarRow[], loops: readonly string[], width: number): Line[] {
  const nameW = Math.min(16, Math.max(...rows.map((r) => r.name.length), 4));
  const roundW = Math.max(0, ...rows.map((r) => r.round.length));
  const valW = Math.max(...rows.map((r) => r.value.length), 1);
  const prefixW = nameW + 1 + roundW + 2 + valW + 2;
  const room = Math.max(0, Math.min(BAR_MAX, width - prefixW));
  const top = Math.max(0, ...rows.map((r) => r.amount ?? 0));
  const head = `${title}  `;
  const tot = `total ${total}`;
  const out: Line[] = [[], cut([seg(head.padEnd(Math.max(head.length, Math.min(width, prefixW + room) - tot.length)), 'fg', true), seg(tot, totalColor, true)], width)];
  for (const r of rows) {
    const len = r.amount === null || top <= 0 || r.amount <= 0 ? 0 : Math.max(1, Math.round((r.amount / top) * room));
    out.push(cut([
      seg(`${r.name.slice(0, nameW).padEnd(nameW)} ${r.round.padEnd(roundW)}  `, 'grey'),
      seg(r.value.padStart(valW), r.amount === null ? 'amber' : 'fg'),
      seg(len ? `  ${r.glyph.repeat(len)}` : '', r.glyph === '▒' ? 'dim' : 'cyan'),
    ], width));
  }
  for (const l of loops) out.push(cut([seg(l, 'cyan')], width));
  return out;
}

/** "↻ to ⇄ from ×N = value (P%)": one per graph loop that ran more than once (a retry edge that fired).
 * A run not known (unknown: no value) makes it "value+?"; with no known run it is "?", never $0. */
function loopLines(c: LaneCosts, value: (r: CostRun) => number | null, show: (v: number) => string, of: number): string[] {
  return c.loops.filter((l) => l.fired > 0).map((l) => {
    const runs = c.runs.filter((r) => l.nodes.includes(r.node));
    const known = runs.map(value).filter((v): v is number => v !== null);
    const v = known.reduce((a, x) => a + x, 0);
    const head = `↻ ${l.to} ⇄ ${l.from} ×${l.fired + 1} = `;
    if (!known.length) return `${head}?`;
    const pct = of > 0 ? ` (${Math.round((v / of) * 100)}%)` : '';
    return `${head}${show(v)}${known.length < runs.length ? '+?' : ''}${pct}`;
  });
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

/** The costs sub-tab's lines (option C, "chain with bars"): COST and TOKENS, one line per node run with its round and a bar, rest, the orchestrator, the loops; All lanes. */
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

  // Cost (option C: one line per run with its round, a bar scaled to the widest line)
  const costRows: BarRow[] = runs.map((r) => ({name: r.node, round: roundOf(r), value: runCost(r), amount: runCost(r) === '?' ? null : r.cost, glyph: '█'}));
  const rest = c.rest;
  const hasRest = c.until !== null || rest.messages > 0;
  if (hasRest) costRows.push({name: 'rest', round: '', value: `${usd(rest.cost)}${rest.unpriced.length ? '+?' : ''}`, amount: rest.cost, glyph: '█'});
  costRows.push({name: 'orchestrator', round: '', value: o.sessions ? `~${usd(o.lane.cost)}` : '?', amount: o.sessions ? o.lane.cost : null, glyph: '▒'});
  const total = c.total.withOrchestrator;
  out.push(...barSection('COST (estimate)', atLeast ? `at least ${usd(total.cost)}` : `~${usd(total.cost)}`, atLeast ? 'amber' : 'green', costRows,
    loopLines(c, (r) => (runCost(r) === '?' ? null : r.cost), usd, total.cost), width));
  if (o.sessions) out.push(...kv('orchestrator', `${o.lane.messages} messages name this lane; shared ${usd(o.shared.cost)} not split (messages that name no lane)`, width, 'dim'));
  else out.push(...kv('orchestrator', 'unknown: no orchestrator session found', width, 'amber'));
  for (const r of unknownRuns) {
    const why = c.missing.find((m) => m.node === r.node)?.why ?? 'its transcript was not read';
    out.push(...kv(`? ${r.node} ${roundOf(r)}`.trimEnd(), `${r.kind || 'agent'}: ${why}`, width, 'amber'));
  }
  if (unpriced.length) out.push(...kv('no price', `${unpriced.join(', ')}: tokens counted, cost not (add it to references/prices.json)`, width, 'amber'));
  if (c.afterDone.cost > 0 || allTokens(c.afterDone.tokens) > 0) out.push(...kv('after DONE', `${usd(c.afterDone.cost)} not counted`, width, 'dim'));

  // Tokens (the same lines in tokens: input + output + cache read + cache write), then the per-kind breakdown
  const tokRows: BarRow[] = runs.map((r) => ({name: r.node, round: roundOf(r), value: r.unknown ? '?' : tokens(allTokens(r.tokens)), amount: r.unknown ? null : allTokens(r.tokens), glyph: '█'}));
  if (hasRest) tokRows.push({name: 'rest', round: '', value: tokens(allTokens(rest.tokens)), amount: allTokens(rest.tokens), glyph: '█'});
  tokRows.push({name: 'orchestrator', round: '', value: o.sessions ? tokens(allTokens(o.lane.tokens)) : '?', amount: o.sessions ? allTokens(o.lane.tokens) : null, glyph: '▒'});
  const totalTok = allTokens(total.tokens);
  out.push(...barSection('TOKENS', `${c.total.unknown ? 'at least ' : ''}${tokens(totalTok)}`, c.total.unknown ? 'amber' : 'green', tokRows,
    loopLines(c, (r) => (r.unknown ? null : allTokens(r.tokens)), tokens, totalTok), width));
  out.push(...fitSegs([seg('  input · output · cache read · cache write', 'dim')], width, 4));
  const keyW = Math.min(16, Math.max(8, ...runs.map((r) => `${r.node} ${roundOf(r)}`.length + 1)));
  const tokLine = (t: Tokens): string => `${tokens(t.input)} · ${tokens(t.output)} · ${tokens(t.cache_read)} · ${tokens(t.cache_write)}`;
  for (const r of runs) out.push(...kv(`${r.node} ${roundOf(r)}`.trimEnd(), r.unknown ? '?' : tokLine(r.tokens), width, r.unknown ? 'amber' : undefined, keyW));
  if (hasRest) out.push(...kv('rest', tokLine(rest.tokens), width, undefined, keyW));
  if (o.sessions) out.push(...kv('orchestrator', tokLine(o.lane.tokens), width, undefined, keyW));
  out.push(...kv('total', tokLine(total.tokens), width, 'green', keyW));

  out.push(...allLanes(peers, width));
  return out;
}
