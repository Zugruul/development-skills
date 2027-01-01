// An addressed NEEDS YOU item leaves at once. "Addressed" means its command exited 0 (the outcome
// rule): an answer sent, a question's [x] withdrawn, a need's [x] removed. The panel hides the item
// before the engine records it, drops the entry once the engine agrees, and brings the item back
// with an amber line if it is still open after 10 minutes. Pure; the store holds only the map, in
// memory: after a restart the engine's state shows, which is the truth.

import {duration, laneKey, waitsForUser} from './derive.js';
import {cardDismissed, cardId} from './lane-next.js';
import {addressedRequestKey, blockKey, liveAskKey, liveLine, saidByBlock} from './requests.js';
import type {Lane, ViewSnapshot} from './types.js';
import type {Effect} from '../state/update.js';

/** Item key → when its command exited 0 (ms) and how it was addressed. */
export type Addressed = ReadonlyMap<string, {readonly at: number; readonly how: string}>;

export const ADDRESSED_TIMEOUT_MS = 10 * 60_000;

/** The item an effect addresses when it exits 0, or null ([start] starts work; it addresses nothing). */
export function addressedKey(e: Effect): string | null {
  switch (e.type) {
    case 'sendAnswer': return addressedRequestKey(e.lane, e.ref);
    case 'dismiss': return e.target.kind === 'orch' ? `session-need:${e.target.session}:${e.target.id}` : e.target.kind === 'question' ? `lane-question:${e.target.key}:${e.target.id}`
      : e.target.kind === 'live' ? `live-ask:${e.target.key}:${e.target.node}:${e.target.agent}:${e.target.gen}`
      : e.target.kind === 'block' ? `block:${e.target.key}:${e.target.node}:${e.target.agent}:${e.target.gen}`
      : e.target.kind === 'card' ? `card:${e.target.key}:${e.target.id}` : null;
    default: return null;
  }
}

/** How the effect addressed its item, for the lane note. */
export function addressedHow(e: Effect): string {
  // a plan approval option button records its label (the plan's addressed map: answered, dismissed, option <label>)
  return e.type === 'sendAnswer' ? (e.option ? `option ${e.option}` : 'answered') : 'dismissed';
}

/** "12s" under a minute, else as duration: "10m", "1h 05m". */
const ago = (at: number, now: number): string =>
  now - at < 60_000 ? `${Math.max(0, Math.round((now - at) / 1000))}s` : duration(new Date(at).toISOString(), new Date(now).toISOString());

/** Only the entries whose item is still open in the snapshot: the engine agrees on the others. */
export function reconcile(map: Addressed, snap: ViewSnapshot): Addressed {
  if (!map.size) return map;
  const open = new Set<string>();
  for (const l of snap.lanes) {
    for (const q of l.questions) open.add(`lane-question:${laneKey(l)}:${q.id}`);
    for (const a of l.asks ?? []) open.add(liveAskKey(l, a));
    for (const b of l.blocks ?? []) open.add(blockKey(l, b));
    // a dismissed lane card: until the view has it, or the card is about something else
    const card = cardId(l);
    if (card !== null && !cardDismissed(l)) open.add(`card:${laneKey(l)}:${card}`);
  }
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
  const lanes = snap.lanes.map((l) => {
    const card = cardId(l);
    const shown = laneShown(l, map, live, now);
    return card !== null && live(`card:${laneKey(l)}:${card}`) ? {...shown, dismissed_cards: [...(l.dismissed_cards ?? []), card]} : shown;
  });
  const needs = snap.needs.filter((n) => !live(`session-need:${n.session}:${n.id}`));
  return {...snap, lanes, needs};
}

function laneShown(l: Lane, map: Addressed, live: (k: string) => {at: number; how: string} | undefined, now: number): Lane {
  // the lane's addressable requests, by their key in the map: recorded questions, live asks and agents that wait in their own pane
  const qKey = (id: number): string => `lane-question:${laneKey(l)}:${id}`;
  const items = [
    ...l.questions.map((q) => ({key: qKey(q.id), node: q.node})),
    ...(l.asks ?? []).map((x) => ({key: liveAskKey(l, x), node: x.node})),
    ...(l.blocks ?? []).map((b) => ({key: blockKey(l, b), node: b.node})),
  ];
  const hidden = items.filter((i) => live(i.key));
  const stale = items.filter((i) => map.has(i.key) && !live(i.key));
  if (!hidden.length && !stale.length) return l;
  const questions = l.questions.filter((q) => !live(qKey(q.id)));
  const asks = l.asks === undefined ? undefined : l.asks.filter((x) => !live(liveAskKey(l, x)));
  const hiddenBlocks = (l.blocks ?? []).filter((b) => live(blockKey(l, b)));
  const blocks = l.blocks?.filter((b) => !hiddenBlocks.includes(b));
  // the engine's own line of a hidden pane item goes with it
  const attention = [...l.attention.filter((a) => !saidByBlock({blocks: hiddenBlocks}, a)), ...stale.map((i) => `answer sent ${ago(map.get(i.key)?.at ?? now, now)} ago; still open (the orchestrator has not recorded it)`)];
  if (!hidden.length) return {...l, attention};
  const newest = Math.max(...hidden.map((i) => live(i.key)?.at ?? 0));
  const how = live(hidden[0]?.key ?? '')?.how === 'dismissed' ? 'dismissed' : 'answer sent';
  const note = `${how} ${ago(newest, now)} ago`;
  // what is left of the one list of open requests (model/requests.ts): the remaining recorded
  // questions and live asks; an older view without asks keeps its live question line
  const waiting = questions.filter(waitsForUser);
  const oldLive = asks === undefined && l.question_live && questions.length === 0;
  // the lane leaves NEEDS YOU only when nothing else needs the user: no open request, no agent
  // blocked on its screen, no node blocked except by a hidden request, no manual intervention
  const askedNodes = new Set(hidden.map((i) => i.node).filter((n) => n !== ''));
  // a dismissed live ask or pane item: its agent may still wait on its screen; that is what the user hid
  const dismissed = new Set([...(l.asks ?? []).filter((x) => live(liveAskKey(l, x))?.how === 'dismissed'), ...hiddenBlocks].map((x) => x.node));
  const otherReason = waiting.length > 0 || (asks?.length ?? 0) > 0 || oldLive || l.manual || (blocks ?? []).some((b) => b.kind !== 'refused')
    || l.nodes.some((n) => (n.live === 'blocked' && !dismissed.has(n.node)) || (n.status === 'blocked' && !askedNodes.has(n.node)));
  const section = l.section === 'needs' && !otherReason ? l.base_section ?? 'working' : l.section;
  // the question line as the engine would write it now, never an answered request
  const question = waiting.length > 0 ? waiting.map((x) => (x.text ?? '').split('\n')[0] ?? '').join(' | ')
    : (asks?.length ?? 0) > 0 ? (asks ?? []).map((x) => liveLine(x.node, x.agent, x.text)).join('; ')
    : oldLive ? l.question : '';
  const questionLive = waiting.length === 0 && ((asks?.length ?? 0) > 0 || oldLive);
  return {...l, questions, ...(asks === undefined ? {} : {asks}), ...(blocks === undefined ? {} : {blocks}), attention, section, addressedNote: note, question, question_live: questionLive};
}
