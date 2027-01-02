// The items [N address all] sends: every open NEEDS YOU item that [start] hands to an orchestrator, with that
// orchestrator. The one list behind the button on the NEEDS YOU header (model/rows.ts), the count on the next
// move card (state/context.ts) and the messages (state/update.ts addressAllOf), so they always agree. Pure.
// Data module (panel/module-kinds.txt): it imports only data modules.

import {shortTitle} from './derive.js';
import {openRequests, type OpenRequest} from './requests.js';
import type {StartItem} from './start-message.js';
import type {Lane, OrchestratorNeed} from './types.js';

/** An item and the orchestrator that owns it; '' when none does. */
export interface OwnedItem {
  readonly item: StartItem;
  readonly owner: string;
}

/** The item of an orchestrator's entry, as its [start] sends it. */
export function needItem(n: OrchestratorNeed, lanes: Iterable<Lane>): OwnedItem {
  const l = n.lane ? [...lanes].find((x) => x.lane === n.lane && (!n.repo || x.root === n.repo || x.repo === n.repo)) ?? null : null;
  return {owner: n.orchestrator ?? n.session, item: {kind: 'session-need', id: n.id, session: n.session, lane: l, ...(n.lane ? {laneName: n.lane} : {}), ...(n.repo ? {repo: n.repo} : {}),
    title: shortTitle(n.title, n.text), text: n.text, since: n.at ?? null, files: n.files}};
}

/** The item of an open request of a lane, as its [start] sends it; null for one that only the user settles: a decision on the ui-design hub, an agent that waits in its own pane. */
export function requestItem(l: Lane, r: OpenRequest): OwnedItem | null {
  const owner = l.owner;
  switch (r.ref.kind) {
    case 'ui': case 'block': return null;
    case 'question': return {owner, item: {kind: 'lane-question', id: r.ref.id, lane: l, title: r.title, text: r.text, since: r.since, files: r.files}};
    case 'live': return {owner, item: {kind: 'live-ask', id: null, node: r.node, agent: r.agent, gen: r.ref.gen, lane: l, title: r.title, text: r.text, since: r.since, files: r.files}};
    case 'line': return {owner, item: {kind: 'lane-needs', id: null, lane: l, title: l.lane, text: r.text, since: l.state_since}};
  }
}

/** The item of a NEEDS YOU lane with no open request: the lane's own reasons (a blocked node, manual, a note). */
export function laneItem(l: Lane): OwnedItem {
  return {owner: l.owner, item: {kind: 'lane-needs', id: null, lane: l, title: l.lane, text: [l.question, ...l.attention].filter(Boolean).join('\n'), since: l.state_since}};
}

/**
 * Whether only the user can settle an orchestrator's entry: a panel alert, a prepared terminal, or a prompt with
 * [send]. A grouped entry has prompts too, but its title has [start]: its orchestrator works through them.
 */
export function onlyUser(n: OrchestratorNeed): boolean {
  return n.alert !== undefined || n.terminal !== undefined || (n.prompts.length > 0 && !n.group);
}

/** Every item that an orchestrator can address, in list order: its entries, then the requests of each lane that waits (also one that asks while it stands in another section; not CLOSED). */
export function addressItems(needs: readonly OrchestratorNeed[], lanes: Iterable<Lane>): OwnedItem[] {
  const all = [...lanes];
  const out = needs.filter((n) => !onlyUser(n)).map((n) => needItem(n, all));
  for (const l of all) {
    if (l.section === 'closed') continue;
    const reqs = openRequests(l);
    if (!reqs.length && l.section === 'needs') out.push(laneItem(l));
    for (const r of reqs) {
      const it = requestItem(l, r);
      if (it) out.push(it);
    }
  }
  return out;
}

/** How many items [N address all] sends now: those with an orchestrator. 0: the button does not show. */
export function addressCount(needs: readonly OrchestratorNeed[], lanes: Iterable<Lane>): number {
  return addressItems(needs, lanes).filter((x) => x.owner !== '').length;
}
