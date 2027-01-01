// The ONE list of open requests of a lane: every recorded question that waits for the user, then
// every independent live ask of an agent, then (an older view.json without asks) the lane's one
// question line. Display, the live marker, answer, dismiss and [start] all read this list and
// nothing else, so no request hides another and none takes another's identity. Pure.

import {laneKey, shortTitle, waitsForUser} from './derive.js';
import {cleanText} from './clean.js';
import type {FileRef} from './file-refs.js';
import {clockText} from './stats.js';
import type {Block, Lane, LiveAsk, UiAsk} from './types.js';

/** A request's identity: a recorded question by id, a live ask by its node, agent and generation, a ui-design
 * hub decision by its card id and ask time (with its hub page), an agent that waits in its own pane by its node,
 * agent and generation, or the old line. */
export type RequestRef =
  | {readonly kind: 'question'; readonly id: number}
  | {readonly kind: 'live'; readonly node: string; readonly agent: string; readonly gen: string}
  | {readonly kind: 'ui'; readonly id: string; readonly created: number; readonly url: string}
  | {readonly kind: 'block'; readonly node: string; readonly agent: string; readonly gen: string}
  | {readonly kind: 'line'};

/** A request that an answer can settle: never an agent that waits in its own pane, so no answer box and no answer can be of one. */
export type AnswerRef = Exclude<RequestRef, {readonly kind: 'block'}>;

export interface OpenRequest {
  readonly ref: RequestRef;
  /** The node that asks ('' when unknown) and its agent ('' for a recorded question). */
  readonly node: string;
  readonly agent: string;
  /** A few words for a title row; the full text (every line of a recorded question). */
  readonly title: string;
  readonly text: string;
  readonly since: string | null;
  /** The files it is about and its answer options: the open buttons (model/file-refs.ts). */
  readonly files?: readonly FileRef[];
  readonly options?: readonly string[];
  /** The ui-design hub card a live ask waits on (hubCardOf): its title is the question, its decision page opens first. */
  readonly hub?: {readonly title: string; readonly url: string};
}

/** A short stable hash (FNV-1a, 32 bits, base 36). */
function hash(s: string): string {
  let h = 0x811c9dc5;
  for (let i = 0; i < s.length; i += 1) h = Math.imul(h ^ s.charCodeAt(i), 0x01000193) >>> 0;
  return h.toString(36);
}

/** A live ask's generation: the view's, else (an older view.json) a hash of its text. Successive asks
 * of one agent differ in it, so an answered ask never hides the agent's next one. */
export function askGen(a: LiveAsk): string {
  return a.gen || `t${hash(a.text)}`;
}

/** "question:7", "live:impl:claude-x-impl:<gen>", "line": the same request gives the same key. */
export function refKey(ref: RequestRef): string {
  return ref.kind === 'question' ? `question:${ref.id}` : ref.kind === 'ui' ? `ui:${ref.id}:${ref.created}` : ref.kind === 'live' || ref.kind === 'block' ? `${ref.kind}:${ref.node}:${ref.agent}:${ref.gen}` : 'line';
}

/** The addressed-map key of a live ask of the lane. */
export function liveAskKey(lane: Lane, a: LiveAsk): string {
  return `live-ask:${laneKey(lane)}:${a.node}:${a.agent}:${askGen(a)}`;
}

/** The addressed-map key of an agent of the lane that waits in its own pane. */
export function blockKey(lane: Lane, b: Block): string {
  return `block:${laneKey(lane)}:${b.node}:${b.agent}:${b.gen}`;
}

/** The key of a request in the addressed map, or null when no command can address it (the old line). */
export function addressedRequestKey(lane: Lane, ref: RequestRef): string | null {
  if (ref.kind === 'question') return `lane-question:${laneKey(lane)}:${ref.id}`;
  if (ref.kind === 'live') return `live-ask:${laneKey(lane)}:${ref.node}:${ref.agent}:${ref.gen}`;
  return null;
}

/** A live ask's line: "impl (claude-x) asks: Which port?". */
export function liveLine(node: string, agent: string, text: string): string {
  return `${node}${agent ? ` (${agent})` : ''} asks: ${text}`;
}

/** The page of one hub decision: the hub address and /decision/<id> (ui-design hub-handler.sh). */
export function decisionUrl(u: UiAsk): string {
  return /\/decision\//.test(u.url) ? u.url : `${u.url.replace(/\/+$/, '')}/decision/${encodeURIComponent(u.id)}`;
}

/** The hub card a live ask waits on: the card its text names (/decision/<id>), else, for an ask that is only
 * a path (a report), the lane's newest card; undefined without one. */
export function hubCardOf(lane: Lane, a: LiveAsk): UiAsk | undefined {
  const cards = lane.ui_asks ?? [];
  const named = cards.find((u) => a.text.includes(`/decision/${u.id}`) || a.text.includes(`/decision/${encodeURIComponent(u.id)}`));
  if (named) return named;
  const text = a.text.trim().replace(/^a question, written in (?=\S)/, '');
  return /^(?:\/|[A-Za-z]:[\\/])\S*$/.test(text) ? cards.at(-1) : undefined;
}

/** The words of an agent that waits in its own pane: its title and its lines. The last refused action is not always the cause of the stop, so it is only named as the last one. */
function blockWords(b: Block): {readonly title: string; readonly lines: readonly string[]} {
  const action = cleanText(b.action);
  const reason = cleanText(b.reason);
  if (b.kind === 'dialog') return {title: `${b.node}: waits on its screen`, lines: ['Go there. Read the dialog.']};
  if (b.kind === 'permission') return {title: `${b.node}: waits for your approval`, lines: [...(action ? [action] : []), 'Go there. Answer the prompt yourself.']};
  const why = !b.judged ? ['The check gave no answer. Nobody judged the action.'] : !reason ? [] : [`${reason.startsWith('[') ? 'Rule' : 'Reason'}: ${reason}`];
  return {title: `${b.node}: an action was refused`, lines: [`Last refused action${b.at ? `, ${clockText(b.at, false)}` : ''} (${b.count} of ${b.count}):`, action, ...why, 'The engine tells the agent to leave it out.']};
}

/** Whether an engine line (view.json attention) says what an item of blocks says already. */
export function saidByBlock(lane: Pick<Lane, 'blocks'>, line: string): boolean {
  return (lane.blocks ?? []).some((b) => line.startsWith(`${b.node}: ${b.agent} is blocked, `) || line.startsWith(`${b.node}: ${b.agent}: an action was refused `));
}

/** The requests that an answer can settle: not an agent that waits in its own pane, where only the user acts. */
export function answerable(lane: Lane): (OpenRequest & {readonly ref: AnswerRef})[] {
  return openRequests(lane).filter((r): r is OpenRequest & {readonly ref: AnswerRef} => r.ref.kind !== 'block');
}

/** What the panel says for a key that an item of blocks does not take. */
export const PANE_ONLY = 'only you can do this, in its pane: f goes there';

/** Every open request of the lane, in this order: recorded questions, live asks, agents that wait in their own pane, ui-design hub decisions, the old line. */
export function openRequests(lane: Lane): OpenRequest[] {
  const out: OpenRequest[] = [];
  const waiting = lane.questions.filter(waitsForUser);
  for (const q of waiting) {
    // an older view without the question's text: its one question line is that text
    const text = q.text ?? (waiting.length === 1 && lane.questions.length === 1 ? lane.question : '');
    out.push({ref: {kind: 'question', id: q.id}, node: q.node, agent: '', title: shortTitle(q.title, text), text, since: q.asked_at ?? null,
      ...(q.files?.length ? {files: q.files} : {}), ...(q.options ? {options: q.options} : {})});
  }
  for (const a of lane.asks ?? []) {
    // an ask that waits on a hub card: the card's title is its question, not the report's path
    const card = hubCardOf(lane, a);
    const hub = card ? {title: card.title || card.id, url: decisionUrl(card)} : undefined;
    const line = liveLine(a.node, a.agent, hub ? hub.title : a.text);
    out.push({ref: {kind: 'live', node: a.node, agent: a.agent, gen: askGen(a)}, node: a.node, agent: a.agent, title: shortTitle(undefined, line), text: a.text, since: null,
      ...(a.files?.length ? {files: a.files} : {}), ...(hub ? {hub} : {})});
  }
  // a refused action, an open permission prompt or another dialog: the user acts in the agent's pane ([focus])
  for (const b of lane.section === 'closed' ? [] : lane.blocks ?? []) {
    const {title, lines} = blockWords(b);
    out.push({ref: {kind: 'block', node: b.node, agent: b.agent, gen: b.gen}, node: b.node, agent: b.agent, title, text: lines.join('\n'), since: b.at || null});
  }
  // a ui-design hub decision an agent waits on: the user picks on its decision page ([open])
  for (const u of lane.ui_asks ?? []) {
    const name = u.title || u.id;
    const url = decisionUrl(u);
    out.push({ref: {kind: 'ui', id: u.id, created: u.created, url}, node: '', agent: '', title: `UI decision: ${name}`,
      text: `${name} waits on the decision hub: ${url}`, since: u.created ? new Date(u.created * 1000).toISOString() : null});
  }
  // an older view (no asks list) carries an agent's live ask only in its one question line, marked
  // question_live, and only when no recorded question fills the line; a line that is not live is the
  // lane's own reason (stuck, a blocked node): shown, started from the lane head, never a request
  if (lane.questions.length === 0 && lane.asks === undefined && lane.question_live && lane.question) {
    out.push({ref: {kind: 'line'}, node: '', agent: '', title: shortTitle(undefined, lane.question), text: lane.question, since: null});
  }
  return out;
}

/** The request of a lane with this identity, or undefined when it is gone. */
export function findRequest(lane: Lane, ref: RequestRef): OpenRequest | undefined {
  const k = refKey(ref);
  return openRequests(lane).find((r) => refKey(r.ref) === k);
}

/** The text a request shows on one line: a live ask with its node and agent, an agent that waits in its pane by its title, else its first line. */
export function requestLine(r: OpenRequest): string {
  return r.ref.kind === 'live' ? liveLine(r.node, r.agent, r.text) : r.ref.kind === 'block' ? r.title : (r.text.split('\n')[0] ?? '');
}

/** Whether an agent asks live: a live ask in the list; an older view: its question_live flag. */
export function hasLiveRequest(lane: Lane): boolean {
  return openRequests(lane).some((r) => r.ref.kind === 'live') || (lane.asks === undefined && lane.question_live);
}

/** The lane's question line when it carries no open request: the engine's reason (stuck, blocked), or ''. */
export function laneReason(lane: Lane): string {
  return openRequests(lane).length === 0 ? lane.question : '';
}
