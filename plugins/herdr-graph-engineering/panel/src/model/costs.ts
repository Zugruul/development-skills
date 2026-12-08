// The observability tab's costs sub-tab: one lane's estimated cost and token spend per node run,
// in run order up to DONE, the orchestrator's share, and the total of every lane shown. The numbers
// come from view.json "costs" (scripts/costs.sh reads the agents' transcripts); every $ is an
// estimate from a dated price table, and a run whose transcript cannot be read is unknown, never $0.

import type {CostRun, LaneCosts, Tokens} from './types.js';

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

/** All tokens of a count: input, output, cache read and cache write. */
export const allTokens = (t: Tokens): number => t.input + t.output + t.cache_read + t.cache_write;
/** A run's round as shown: "r2", or '' for the first. */
export const roundOf = (r: CostRun): string => (r.n > 0 ? `r${r.n}` : '');

/** A run's cost as shown: "?" unknown, "$1.20+?" with a model of no price or an agent not read. */
export function runCost(r: CostRun): string {
  if (r.unknown || r.cost === null) return '?';
  if (r.unpriced.length && r.cost === 0) return '?';
  return `${usd(r.cost)}${r.unpriced.length || r.partial ? '+?' : ''}`;
}

/** "↻ to ⇄ from ×N = value (P%)": one per graph loop that ran more than once (a retry edge that fired).
 * A run not known (unknown: no value) makes it "value+?"; with no known run it is "?", never $0. */
export function loopLines(c: LaneCosts, value: (r: CostRun) => number | null, show: (v: number) => string, of: number): string[] {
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
