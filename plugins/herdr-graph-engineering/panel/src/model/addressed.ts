// An addressed NEEDS YOU item leaves at once. "Addressed" means its command exited 0 (the outcome
// rule): an answer sent, a question's [x] withdrawn, a need's [x] removed. The panel hides the item
// before the engine records it, drops the entry once the engine agrees, and brings the item back
// with an amber line if it is still open after 10 minutes. Pure; the store holds only the map, in
// memory: after a restart the engine's state shows, which is the truth.

import {duration, laneKey, liveAskLine, waitsForUser} from './derive.js';
import type {Lane, ViewSnapshot} from './types.js';
import type {Effect} from '../state/update.js';

/** Item key → when its command exited 0 (ms) and how it was addressed. */
export type Addressed = ReadonlyMap<string, {readonly at: number; readonly how: string}>;

export const ADDRESSED_TIMEOUT_MS = 10 * 60_000;

/** The item an effect addresses when it exits 0, or null ([start] starts work; it addresses nothing). */
export function addressedKey(e: Effect): string | null {
  switch (e.type) {
    case 'sendAnswer': return e.qid === null ? null : `lane-question:${laneKey(e.lane)}:${e.qid}`;
    case 'dismiss': return e.target.kind === 'orch' ? `session-need:${e.target.session}:${e.target.id}` : `lane-question:${e.target.key}:${e.target.id}`;
    default: return null;
  }
}

/** How the effect addressed its item, for the lane note. */
export function addressedHow(e: Effect): string {
  return e.type === 'sendAnswer' ? 'answered' : 'dismissed';
}

/** "12s" under a minute, else as duration: "10m", "1h 05m". */
const ago = (at: number, now: number): string =>
  now - at < 60_000 ? `${Math.max(0, Math.round((now - at) / 1000))}s` : duration(new Date(at).toISOString(), new Date(now).toISOString());

/** Only the entries whose item is still open in the snapshot: the engine agrees on the others. */
export function reconcile(map: Addressed, snap: ViewSnapshot): Addressed {
  if (!map.size) return map;
  const open = new Set<string>();
  for (const l of snap.lanes) for (const q of l.questions) open.add(`lane-question:${laneKey(l)}:${q.id}`);
  for (const n of snap.needs) open.add(`session-need:${n.session}:${n.id}`);
  const kept = new Map([...map].filter(([k]) => open.has(k)));
  return kept.size === map.size ? map : kept;
}

/** The snapshot as the panel shows it: addressed items hidden, a lane with nothing left moved out of NEEDS YOU. */
export function applyAddressed(snap: ViewSnapshot, map: Addressed, now: number): ViewSnapshot {
  if (!map.size) return snap;
  const live = (k: string): {at: number; how: string} | undefined => {
    const e = map.get(k);
    return e && now - e.at < ADDRESSED_TIMEOUT_MS ? e : undefined;
  };
  const lanes = snap.lanes.map((l) => laneShown(l, map, live, now));
  const needs = snap.needs.filter((n) => !live(`session-need:${n.session}:${n.id}`));
  return {...snap, lanes, needs};
}

function laneShown(l: Lane, map: Addressed, live: (k: string) => {at: number; how: string} | undefined, now: number): Lane {
  const key = (id: number): string => `lane-question:${laneKey(l)}:${id}`;
  const hidden = l.questions.filter((q) => live(key(q.id)));
  const stale = l.questions.filter((q) => map.has(key(q.id)) && !live(key(q.id)));
  if (!hidden.length && !stale.length) return l;
  const questions = l.questions.filter((q) => !live(key(q.id)));
  const attention = [...l.attention, ...stale.map((q) => `answer sent ${ago(map.get(key(q.id))?.at ?? now, now)} ago; still open (the orchestrator has not recorded it)`)];
  if (!hidden.length) return {...l, attention};
  const newest = Math.max(...hidden.map((q) => live(key(q.id))?.at ?? 0));
  const how = live(key(hidden[0]?.id ?? -1))?.how === 'dismissed' ? 'dismissed' : 'answer sent';
  const note = `${how} ${ago(newest, now)} ago`;
  // the lane leaves NEEDS YOU only when nothing else needs the user: no other waiting question, no
  // live ask of an agent (asks[]; an older view: question_live), no agent blocked on its screen,
  // no node blocked except by a hidden question (lane.sh ask blocks its own node), no manual intervention
  const askedNodes = new Set(hidden.map((q) => q.node).filter((n) => n !== ''));
  const liveAsk = (l.asks?.length ?? 0) > 0 || l.question_live;
  const otherReason = questions.some(waitsForUser) || l.manual || liveAsk
    || l.nodes.some((n) => n.live === 'blocked' || (n.status === 'blocked' && !askedNodes.has(n.node)));
  const section = l.section === 'needs' && !otherReason ? l.base_section ?? 'working' : l.section;
  // the question line as the engine would write it now: the remaining recorded questions first,
  // else the live asks (an older view without asks: its line was already the live ask), never an answered one
  const waiting = questions.filter(waitsForUser);
  const asks = l.asks ?? [];
  const question = waiting.length > 0 ? waiting.map((x) => (x.text ?? '').split('\n')[0] ?? '').join(' | ')
    : asks.length > 0 ? asks.map(liveAskLine).join('; ')
    : l.question_live ? l.question : '';
  const questionLive = waiting.length === 0 && (asks.length > 0 || l.question_live);
  return {...l, questions, attention, section, addressedNote: note, question, question_live: questionLive};
}
