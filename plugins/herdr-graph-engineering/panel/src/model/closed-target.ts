// Which live orchestrator gets a CLOSED request: from view.json orchestrators (the agents named graph
// or graph-N that were live when the engine wrote the view), never from the CLOSED lanes, so it works
// with 0 CLOSED lanes and skips a stopped orchestrator.

import type {Lane, Orchestrator} from './types.js';

/**
 * The candidates in order: the orchestrator in the panel's own Herdr tab, then the owner of the
 * newest CLOSED lane (when it is live), then the others by name. Each name once.
 */
export function closedTargets(lanes: readonly Lane[], panelTab: string): readonly string[] {
  const live = new Map<string, Orchestrator>();
  for (const l of lanes) for (const o of l.orchestrators ?? []) if (!live.has(o.name)) live.set(o.name, o);
  const out: string[] = [];
  const add = (name: string | undefined): void => {
    if (name && live.has(name) && !out.includes(name)) out.push(name);
  };
  if (panelTab) add([...live.values()].find((o) => o.tab === panelTab)?.name);
  const newest = lanes.filter((l) => l.section === 'closed').sort((a, b) => (b.closed ?? '').localeCompare(a.closed ?? ''))[0];
  add(newest?.owner);
  for (const name of [...live.keys()].sort()) add(name);
  return out;
}
