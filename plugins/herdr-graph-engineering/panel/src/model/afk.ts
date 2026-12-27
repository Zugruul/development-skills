// AFK in the panel: whether it is on (view-repos.json orchestrators[].afk, src/afk.sh afk_json) and the message
// of [turn off] on the AFK card. The panel never writes the session file: the orchestrator runs
// /herdr-graph-engineering:afk off ("When the user is back" in the settings skill). Pure.
// Data module (panel/module-kinds.txt).

import {closedTargets} from './closed-target.js';
import type {Lane, Orchestrator, RepoFacts} from './types.js';

/** The live orchestrators by name. */
function liveOrchestrators(lanes: readonly Lane[], repos?: RepoFacts): ReadonlyMap<string, Orchestrator> {
  // the same entry closedTargets picks: view-repos.json's list first, then the copy on the lanes (an older engine)
  const live = new Map<string, Orchestrator>();
  for (const o of repos?.orchestrators ?? []) if (!live.has(o.name)) live.set(o.name, o);
  for (const l of lanes) for (const o of l.orchestrators ?? []) if (!live.has(o.name)) live.set(o.name, o);
  return live;
}

/**
 * The live orchestrators whose session has AFK on, in the order of closedTargets (the one in the panel's tab
 * first); none: AFK is off and the card is gone.
 */
export function afkTargets(lanes: readonly Lane[], panelTab: string, repos?: RepoFacts): readonly string[] {
  const live = liveOrchestrators(lanes, repos);
  return closedTargets(lanes, panelTab, repos).filter((name) => live.get(name)?.afk === true);
}

/** The digest lines that need the user, of the orchestrators `names` (afkTargets) together. */
export function afkDigest(lanes: readonly Lane[], names: readonly string[], repos?: RepoFacts): number {
  const live = liveOrchestrators(lanes, repos);
  return names.reduce((n, name) => n + (live.get(name)?.digest ?? 0), 0);
}

/** The message of [turn off]: the orchestrator turns AFK off as the afk off command does. */
export function afkOffMessage(at: string): string {
  return [
    'AFK off request v1',
    `at: ${at}`,
    'The user pressed [turn off] on the AFK card of the graph panel: the user is back.',
    'Do what /herdr-graph-engineering:afk off does: session.sh afk off, show the decide.sh digest, run decide.sh seen.',
    'Follow "When the user is back" in the settings skill.',
  ].join('\n');
}
