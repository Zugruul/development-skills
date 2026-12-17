// A paused lane as the panel shows it: why it is paused, who paused it, what ends the pause, and the one
// text of a node that ran when the pause came. Display only: the state, the engine's moves and the counts
// do not read it. Pure. Data module (panel/module-kinds.txt): it imports only data modules.

import {duration} from './derive.js';
import type {GraphNode, Lane, Run} from './types.js';

/** Whether the lane is paused; a closed lane is not, whatever its file still holds. */
export function isPaused(lane: Lane): boolean {
  return lane.section === 'paused' || (lane.paused !== undefined && lane.section !== 'closed');
}

/** The texts the engine stores when nobody gave a reason (lane.sh pause; the second one is of an older engine). */
const NO_REASON: readonly string[] = ['', 'no reason given', 'paused by the user'];
/** The pauses that are the user's own (lane.sh restore, a declined cleanup); an older engine stored "user" for every pause. */
const BY_USER = /^(restored|kept) by the user$/;
const PARKED = /^epic (\S+) is parked$/;

/** The reason on one line, or '' when none is stored. */
export function pauseReason(lane: Lane): string {
  const text = (lane.paused?.text ?? '').replace(/\s+/g, ' ').trim();
  return NO_REASON.includes(text) ? '' : text;
}

/** "paused: <reason>": the pause of a list row. */
export function pauseLine(lane: Lane): string {
  return `paused: ${pauseReason(lane) || 'reason not given'}`;
}

export interface PauseFacts {
  /** How long it is paused; '' when the time is not known. */
  readonly age: string;
  /** Who paused it, as words; '' when the data does not say it. */
  readonly by: string;
  readonly reason: string;
  /** What ends the pause. */
  readonly goesOn: string;
}

/** What the details say of a pause. */
export function pauseFacts(lane: Lane, now: string): PauseFacts {
  const p = lane.paused;
  const text = pauseReason(lane);
  const epic = PARKED.exec(text)?.[1];
  const until = p?.until?.lane || p?.until?.pr;
  return {
    age: duration(p?.at, now),
    by: epic ? 'its epic is parked' : p?.by === 'orchestrator' ? 'by the orchestrator' : p?.by === 'user' && BY_USER.test(text) ? 'by the user' : '',
    reason: text || 'not given',
    goesOn: epic ? `when epic ${epic} is opened again` : until ? `when ${until} merges and someone resumes it` : 'when someone resumes it',
  };
}

/** Whether the agent of a node still works: a fact of its own, beside the pause. */
const agentWorks = (n: GraphNode): boolean => n.live === 'working' || n.background === true;

/** The status of a node as words: a node that ran when the lane was paused says so, never that it runs. */
export function statusText(n: GraphNode): string {
  return n.status === 'paused' ? `paused (was running)${agentWorks(n) ? ' · agent works' : ''}` : n.status;
}

/** A node's result: the one of the run that is shown, or "last run: fail" while that run has not ended. '' for none. */
export function resultText(n: GraphNode): string {
  if (!n.result) return '';
  return ['starting', 'running', 'waiting', 'paused'].includes(n.status) ? `last run: ${n.result}` : n.result;
}

/** The agents that still work on a paused lane: "sketch (agent works)"; '' for none. */
export function worksText(lane: Lane): string {
  return lane.nodes.filter((n) => n.status === 'paused' && agentWorks(n)).map((n) => `${n.node} (agent works)`).join('; ');
}

const stopped = (n: GraphNode): GraphNode => {
  if (n.status !== 'running' && n.status !== 'starting') return n;
  const runs = n.runs?.map((r): Run => (r.result === 'running' ? {...r, result: 'paused'} : r));
  // the engine's progress words of a running node: a gate keeps its counts, the rest says only that it works
  const progress = n.gate ? n.progress.replace(/^running /, 'gate ran ') : /^(working|watching): /.test(n.progress) ? '' : n.progress;
  return {...n, status: 'paused', progress, ...(runs ? {runs} : {})};
};

const memo = new WeakMap<Lane, Lane>();

/** The lane as every view draws it: of a paused lane, each running node and its open run has the status 'paused'. Any other lane is the same object. */
export function shownLane(lane: Lane): Lane {
  if (!isPaused(lane)) return lane;
  const hit = memo.get(lane);
  if (hit) return hit;
  const shown: Lane = {...lane, nodes: lane.nodes.map(stopped), ...(lane.why !== undefined ? {why: lane.why.replace(/\((running|starting)\)/g, '(was running)')} : {})};
  memo.set(lane, shown);
  memo.set(shown, shown);
  return shown;
}
