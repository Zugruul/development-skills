// The next move card and the next-by-kind keys (n b e d), as data. The moves come from the snapshot,
// never from the drawn rows, so a folded lane or a folded group loses nothing. Pure.
// Data module (panel/module-kinds.txt): it imports only data modules.

import {failingTag, laneKey, prTone, SECTION_ORDER, shortTitle, type PrTone} from './derive.js';
import {cardDismissed, cardId, failingPrs, laneAsks, laneFailed, laneNext, prFailing, unhandled, WANTED_LABEL} from './lane-next.js';
import {approvalBanners, approvalOf, optionButtons} from './approval.js';
import {PANE_LINK} from './markdown.js';
import {answerable, openRequests, refKey, requestLine, type OpenRequest, type RequestRef} from './requests.js';
import {defaultFolded, ID_SEP, isFoldedNeeds, laneMatches, rowLaneKey, titleRowId, WAITING_MARK, type Dismiss, type Row} from './row-model.js';
import {terminalRowId} from './terminals.js';
import {handTarget, markedLabel, needsTarget, sendTarget, startTarget, waits, type Button} from './targets.js';
import {buttonOff} from './button-state.js';
import {fileButtonList} from './file-refs.js';
import {waitingText} from './flow.js';
import {closableMonitor} from './monitor.js';
import {closableIngest} from './ingest.js';
import {needsUser, stepStopped} from './reason.js';
import {epicRanks} from './epics.js';
import {alertFixKey} from './alert-why.js';
import {checkFailed, checkFailedFiles, checkFailedLine, checkFixKey} from './monitor-check.js';
import type {Lane, OrchestratorNeed, ViewSnapshot} from './types.js';

/** The kinds of the next-by-kind keys: n waiting, b blocked, e failed, d done. */
export type NextKind = 'needs' | 'blocked' | 'failed' | 'done';

/** A lane that waits on the user: in NEEDS YOU, or an agent of it asks something while it stands in another section (paused, landable; not CLOSED). */
export function isWaiting(l: Lane): boolean {
  return l.section === 'needs' || (l.section !== 'closed' && openRequests(l).length > 0);
}

/** A paused lane, or a lane outside NEEDS YOU (and not CLOSED) with a node of status blocked. */
export function isBlocked(l: Lane): boolean {
  if (l.section === 'paused') return true;
  if (l.section === 'needs' || l.section === 'closed') return false;
  return l.nodes.some((n) => n.status === 'blocked');
}

/** A lane, not CLOSED and not in NEEDS YOU, with a failed node or an open PR with a failed check that blocks it (not an ignored one). */
export function isFailed(l: Lane): boolean {
  if (l.section === 'closed' || l.section === 'needs') return false;
  return laneFailed(l);
}

/** A landable, merged or done lane. */
export function isDone(l: Lane): boolean {
  return l.section === 'landable' || l.section === 'merged' || l.section === 'done';
}

export const KIND_TEST: Readonly<Record<NextKind, (l: Lane) => boolean>> = {needs: isWaiting, blocked: isBlocked, failed: isFailed, done: isDone};

/** The footer word of a kind ("blocked 1 of 2 · …") and the line when no lane matches. */
export const KIND_WORD: Readonly<Record<NextKind, string>> = {needs: 'waiting', blocked: 'blocked', failed: 'failed', done: 'done'};
export const KIND_NONE: Readonly<Record<NextKind, string>> = {needs: 'nothing needs you', blocked: 'nothing is blocked', failed: 'nothing failed', done: 'no lane is done'};

/** Why a lane is of its kind, a few words: "paused", "impl blocked", "tests failing", "#820 checks failing", "landable". */
export function kindReason(l: Lane, kind: NextKind): string {
  switch (kind) {
    case 'needs': return 'needs you';
    case 'blocked': {
      if (l.section === 'paused') return 'paused';
      const n = l.nodes.find((x) => x.status === 'blocked');
      return n ? `${n.node} blocked` : 'blocked';
    }
    case 'failed': {
      const tag = failingTag(l, 40);
      if (tag) return tag;
      const p = failingPrs(l)[0];
      return p ? `#${p.number} checks failing` : 'failing';
    }
    case 'done': return l.section;
  }
}

/** A lane head of the list, as the key search sees it: its row index and its lane. */
export interface HeadAt {
  readonly index: number;
  readonly lane: Lane;
}

/**
 * The next lane head of a kind after (delta 1) or before (delta -1) row `from`, wrapping, with its place
 * among the lanes of that kind (1-based) and their count; null when no lane is of that kind.
 */
export function nextOfKind(heads: readonly HeadAt[], from: number, kind: NextKind, delta: 1 | -1): {readonly index: number; readonly lane: Lane; readonly nth: number; readonly count: number} | null {
  const all = heads.filter((h) => KIND_TEST[kind](h.lane));
  if (!all.length) return null;
  const at = delta > 0
    ? all.findIndex((h) => h.index > from)
    : all.findLastIndex((h) => h.index < from);
  const i = at >= 0 ? at : delta > 0 ? 0 : all.length - 1;
  const h = all[i] as HeadAt;
  return {index: h.index, lane: h.lane, nth: i + 1, count: all.length};
}

/** The footer line of a jump: "blocked 1 of 2 · semver-fix · paused", "waiting 1 of 2 · checkout-retry · needs you". */
export function kindLine(kind: NextKind, hit: {readonly lane: Lane; readonly nth: number; readonly count: number}): string {
  return `${KIND_WORD[kind]} ${hit.nth} of ${hit.count} · ${hit.lane.lane} · ${kindReason(hit.lane, kind)}`;
}

// ---- the next move card ----

/** A move by its data: a lane request, an orchestrator need, or a lane (tiers 2-4, and a NEEDS YOU lane with no request). */
export type MoveRef =
  | {readonly kind: 'request'; readonly key: string; readonly ref: RequestRef}
  | {readonly kind: 'need'; readonly session: string; readonly id: number}
  | {readonly kind: 'lane'; readonly key: string};

/** What the move is: it decides the card's buttons (the plan's table 1.3). */
export type MoveKind = 'approval' | 'question' | 'live' | 'block' | 'ui' | 'need-prompt' | 'need' | 'need-group' | 'alert' | 'monitor-check' | 'needs-lane' | 'failed' | 'landable' | 'merged' | 'done';

export interface Move {
  /** Its hand-over was sent and is open (state.handed): the button shows [waiting], the Reason that the orchestrator has it. */
  readonly handed?: boolean;
  readonly ref: MoveRef;
  readonly kind: MoveKind;
  /** 1 waiting, 2 failed, 3 landable, 4 done. */
  readonly tier: 1 | 2 | 3 | 4;
  readonly lane: Lane | null;
  readonly need?: OrchestratorNeed;
  readonly request?: OpenRequest;
  /** Line 1: the lane, or "● <title>" for an orchestrator need; the kind's words; since when (ISO, or null). */
  readonly name: string;
  /** The epic of the lane; missing when it has none. */
  readonly epic?: string;
  readonly label: string;
  readonly since: string | null;
  /** The question or the reason as recorded; the card shows it in plain words (model/reason.ts). */
  readonly text: string;
}

/** The number the orchestrator names a NEEDS YOU item by: "#610" for a session need, "#1" for a lane question; null for any other move and for a panel alert (the panel's own, no orchestrator entry). */
export function moveId(m: Move): string | null {
  if (m.ref.kind === 'need') return m.need?.alert ? null : `#${m.ref.id}`;
  return m.ref.kind === 'request' && m.ref.ref.kind === 'question' ? `#${m.ref.ref.id}` : null;
}

/** The same move gives the same key. */
export function moveKey(ref: MoveRef): string {
  return ref.kind === 'request' ? `request:${ref.key}:${refKey(ref.ref)}` : ref.kind === 'need' ? `need:${ref.session}:${ref.id}` : `lane:${ref.key}`;
}

const LABEL: Readonly<Record<MoveKind, string>> = {
  approval: 'plan approval', question: 'question', live: 'live ask', block: 'in its pane', ui: 'ui decision', 'need-prompt': 'orchestrator', need: 'orchestrator', 'need-group': 'orchestrator', alert: 'panel alert', 'monitor-check': 'failed check',
  'needs-lane': 'needs you', failed: 'failed', landable: 'landable', merged: 'merged', done: 'done',
};

function requestMove(l: Lane, r: OpenRequest): Move {
  const key = laneKey(l);
  const kind: MoveKind = r.ref.kind === 'question' ? (approvalOf(l, r.ref.id) ? 'approval' : 'question') : r.ref.kind === 'ui' || r.ref.kind === 'block' ? r.ref.kind : 'live';
  return {ref: {kind: 'request', key, ref: r.ref}, kind, tier: 1, lane: l, request: r, name: l.lane, label: LABEL[kind], since: r.since, text: requestLine(r) || r.title};
}

function needMove(n: OrchestratorNeed): Move {
  const kind: MoveKind = n.alert ? 'alert' : n.group ? 'need-group' : n.prompts.length ? 'need-prompt' : 'need';
  const title = shortTitle(n.title, n.text);
  return {ref: {kind: 'need', session: n.session, id: n.id}, kind, tier: 1, lane: null, need: n, name: `● ${title}`, label: LABEL[kind], since: n.at ?? null,
    text: n.text.split('\n')[0] ?? ''};
}

/** Line 2 of a merged or done lane: its section; and why, when the settings give it to the engine but the engine stopped. */
function finishedText(l: Lane): string {
  const why = l.finish?.by === 'user' ? l.finish.why : '';
  return why.includes(', but ') ? `${l.section} · ${why}` : l.section;
}

/** A merged or done lane the engine moves on by itself (view.json finish): no move. Missing (an older view): a move. */
export function engineFinishes(l: Lane): boolean {
  return l.finish?.by === 'engine';
}

function laneMove(l: Lane, kind: 'needs-lane' | 'failed' | 'landable' | 'merged' | 'done', tier: 1 | 2 | 3 | 4): Move {
  const text = kind === 'failed' ? kindReason(l, 'failed') : kind === 'landable' ? waitingText(l) || 'landable'
    : kind === 'merged' || kind === 'done' ? finishedText(l) : [l.question, ...l.attention].filter(Boolean)[0] ?? 'needs you';
  return {ref: {kind: 'lane', key: laneKey(l)}, kind, tier, lane: l, name: l.lane, label: LABEL[kind], since: l.state_since, text};
}

/** A failed monitor check of a MONITORING lane (model/monitor-check.ts): its own move, never its lane's card. */
function checkMove(l: Lane, tier: 1 | 2): Move {
  const f = checkFailed(l)!;
  return {ref: {kind: 'lane', key: laneKey(l)}, kind: 'monitor-check', tier, lane: l, name: l.lane, label: LABEL['monitor-check'], since: f.at || l.state_since, text: checkFailedLine(f)};
}

let memo: {snap: ViewSnapshot; filter: string; out: readonly Move[]} | null = null;

/**
 * Every move, in card order: tier 1 the orchestrator needs (only without a filter, as the list) then each
 * open request of each waiting lane, NEEDS YOU first (byEpic: in list order while there are no epics), then the panel alerts; tier 2 failed lanes; tier 3 landable; tier 4
 * merged and done, but those the engine finishes by itself (view.json finish). Only what the user can act on: a lane
 * where the engine, CI, an agent or the orchestrator acts next stays in the list only, until a problem stays unhandled
 * for longer than the stuck limit (model/lane-next.ts laneAsks, unhandled). A lane card the user dismissed is left out
 * while it is about the same thing (cardId). Built from the snapshot, never from the drawn rows. The same snapshot and filter give
 * the same array.
 */
export function moves(snap: ViewSnapshot, filter: string): readonly Move[] {
  if (memo && memo.snap === snap && memo.filter === filter) return memo.out;
  const lanes = SECTION_ORDER.flatMap((s) => snap.lanes.filter((l) => l.section === s && laneMatches(l, filter)));
  const out: Move[] = [];
  const card = (...args: Parameters<typeof laneMove>): void => { if (!cardDismissed(args[0])) out.push(laneMove(...args)); };
  if (!filter) for (const n of snap.needs) if (!n.alert) out.push(needMove(n));
  const ranks = epicRanks(snap.epics);
  for (const l of byEpic(lanes.filter((x) => x.section === 'needs'), ranks)) {
    const reqs = openRequests(l);
    if (reqs.length) for (const r of reqs) out.push(requestMove(l, r));
    else if (needsUser(l) || unhandled(l, snap.now)) card(l, 'needs-lane', 1);
  }
  // an agent that asks always has its [answer], also while its lane stands in another section (paused, landable)
  for (const l of byEpic(lanes.filter((x) => x.section !== 'needs' && isWaiting(x)), ranks)) for (const r of openRequests(l)) out.push(requestMove(l, r));
  // a failed monitor check that needs a decision of the user (model/monitor-check.ts): NEEDS YOU, after the asks
  for (const l of lanes) if (l.section === 'monitoring' && !isFailed(l) && checkFailed(l)?.tier === 'needs' && !cardDismissed(l)) out.push(checkMove(l, 1));
  // a panel alert is information: after everything that waits for an answer
  if (!filter) for (const n of snap.needs) if (n.alert) out.push(needMove(n));
  for (const l of lanes) if (isFailed(l) && laneAsks(l, snap.now)) card(l, 'failed', 2);
  // a failed monitor check the orchestrator acts on: NEXT
  for (const l of lanes) if (l.section === 'monitoring' && !isFailed(l) && checkFailed(l)?.tier === 'next' && !cardDismissed(l)) out.push(checkMove(l, 2));
  for (const l of lanes) if (l.section === 'landable' && !isFailed(l) && laneAsks(l, snap.now)) card(l, 'landable', 3);
  // the engine finishes it, but a step of it stopped (an after-merge assert whose agent is gone): that step is the move, never [move to DONE]
  for (const l of lanes) if ((l.section === 'merged' || l.section === 'done') && !isFailed(l)) {
    if (!engineFinishes(l)) card(l, l.section, 4);
    else if (stepStopped(l)) card(l, 'needs-lane', 4);
  }
  const named = ranks ? out.map((m) => { const epic = m.lane ? ranks.get(laneKey(m.lane))?.name : undefined; return epic ? {...m, epic} : m; }) : out;
  memo = {snap, filter, out: named};
  return named;
}

/** The NEEDS YOU lanes in the order of the card: the emergencies, then epic by epic in the order of the user, then the lanes with no epic; each in list order. */
function byEpic(lanes: readonly Lane[], ranks: ReturnType<typeof epicRanks>): readonly Lane[] {
  if (!ranks) return lanes;
  const at = (l: Lane): number => (l.priority === 'emergency' ? -1 : ranks.get(laneKey(l))?.at ?? Number.MAX_SAFE_INTEGER);
  return [...lanes].sort((a, b) => at(a) - at(b));
}

/** The key of the lane a move belongs to, or null (an orchestrator need). */
export function moveLaneKey(m: Move): string | null {
  return m.ref.kind === 'need' ? null : m.ref.key;
}

/**
 * The NEEDS YOU title row a move has in the list (its id, dismiss, ref, prompt), or null for a lane move.
 * startOf, the dismiss and the marks read it, so the card starts and dismisses what the list would.
 */
export function moveTitleRow(m: Move): Extract<Row, {kind: 'title'}> | null {
  if (m.ref.kind === 'request' && m.request) {
    const r = m.request;
    const dismiss: Dismiss = r.ref.kind === 'question' ? {kind: 'question', key: m.ref.key, id: r.ref.id} : r.ref.kind === 'ui' ? {kind: 'ui', key: m.ref.key, id: r.ref.id, created: r.ref.created}
      : r.ref.kind === 'live' || r.ref.kind === 'block' ? {kind: r.ref.kind, key: m.ref.key, node: r.ref.node, agent: r.ref.agent, gen: r.ref.gen} : {kind: 'none', key: m.ref.key};
    return {kind: 'title', id: titleRowId(m.ref.key, r.ref), key: m.ref.key, title: r.title, text: '', dismiss, ref: r.ref, ...(r.ref.kind === 'ui' ? {open: r.ref.url} : {})};
  }
  if (m.ref.kind === 'need' && m.need) {
    const n = m.need;
    return {kind: 'title', id: `O${n.session}:${n.id}`, title: shortTitle(n.title, n.text), text: '', dismiss: {kind: 'orch', session: n.session, id: n.id, ...(n.alert ? {alert: n.alert} : {})},
      ...(n.prompts[0] !== undefined && !n.group ? {prompt: n.prompts[0]} : {}), ...(n.terminal !== undefined ? {terminal: n.terminal} : {}),
      ...(n.group ? {fold: {key: `G${n.session}:${n.id}`, folded: true}} : {})};
  }
  return null;
}

/** The id of the row the cursor goes to for a move: its title row (tier 1), else its lane's head row. */
export function moveRowId(m: Move): string {
  return moveTitleRow(m)?.id ?? `L${moveLaneKey(m) ?? ''}`;
}

/**
 * The current move: the first rule that matches. 1: the cursor is on a tier 1 title row: that move. 2: on any
 * row of a NEEDS YOU lane: that lane's first move. 3: on any row of a lane that is a tier 2-4 move: that move.
 * 3b: the cursor is on no row of a move (the folded NEEDS YOU header, a working lane, a note): the card's own
 * move (cardMove, set by [‹][›], Shift+← →, n and [show]) while it is still a move. 4: else the first move.
 * -1 when there is no move.
 */
export function currentMove(ms: readonly Move[], row: Row | undefined, cardMove: string | null = null): number {
  if (!ms.length) return -1;
  if (row?.kind === 'title') {
    const at = ms.findIndex((m) => moveRowId(m) === row.id && moveTitleRow(m) !== null);
    if (at >= 0) return at;
  }
  const key = row ? rowLaneKey(row) : null;
  if (key) {
    const first = ms.findIndex((m) => moveLaneKey(m) === key);
    if (first >= 0) return first;
  }
  if (cardMove !== null) {
    const own = ms.findIndex((m) => moveKey(m.ref) === cardMove);
    if (own >= 0) return own;
  }
  return 0;
}

/** The current move on a screen whose cursor is on a lane or on none (the epics screen): the card's own move when it is of that lane, else the lane's first move; with no lane, or a lane with no move, the card's own move, else the first one. -1 when there is none. */
export function currentMoveAt(ms: readonly Move[], key: string | null, cardMove: string | null): number {
  if (!ms.length) return -1;
  const own = cardMove === null ? -1 : ms.findIndex((m) => moveKey(m.ref) === cardMove);
  const first = key === null ? -1 : ms.findIndex((m) => moveLaneKey(m) === key);
  if (first >= 0) return own >= 0 && moveLaneKey(ms[own] as Move) === key ? own : first;
  return Math.max(0, own);
}

/**
 * flipped with the lane unfolded by the fold rule: a lane is folded when flipped.has(key) differs from
 * its section's default. A folded lane's key is deleted (NEEDS YOU) or added (a section folded by
 * default); an open lane's flipped comes back as it is. It never folds a lane.
 */
export function unfolded(flipped: ReadonlySet<string>, lane: Lane): ReadonlySet<string> {
  const key = laneKey(lane);
  const folded = flipped.has(key) !== defaultFolded(lane.section);
  if (!folded) return flipped;
  const next = new Set(flipped);
  if (next.has(key)) next.delete(key); else next.add(key);
  return next;
}

/** The PR the card's bold PR button opens: the lane's first open PR, else its first PR. */
export function movePrUrl(lane: Lane | null): string | undefined {
  return lane ? (lane.prs.find((p) => p.state === 'OPEN') ?? lane.prs[0])?.url : undefined;
}

/** A done lane that x moves to CLOSED from its own rows (update.ts close): a DONE lane, a closable monitor or ingest lane. */
function closesWithX(m: Move): boolean {
  const l = m.lane;
  return m.kind === 'done' && l !== null && (l.section === 'done' || closableMonitor(l) || closableIngest(l));
}

/** The keys of the card's buttons. */
export type CardKey = 'a' | 's' | 'f' | 'o' | 'x' | 'O' | 'w';

/**
 * Whether a key on the epics screen does the act of the card's button (state/epics.ts): on a selected task
 * (`row`: its lane row) as on control, and s and O on the item that the card shows for it (not s on an ingest lane: there it starts the next item); on another row
 * a o O s act on the card, f and x do not.
 */
export function keyActsOnEpics(key: CardKey, row: Row | undefined, m: Move, prUrl?: string): boolean {
  // w opens the why of a lane there (state/epics.ts), never the why of a panel alert
  if (key === 'w') return false;
  if (row) return rowLaneKey(row) === moveLaneKey(m) && (key === 's' ? m.lane?.section !== 'ingestion' : key === 'O' || keyActsOnMove(key, row, m, prUrl));
  return key === 'a' ? m.ref.kind === 'request' : key === 'o' ? prUrl === movePrUrl(m.lane) : key !== 'x' && key !== 'f';
}

/**
 * Whether a key pressed on the cursor row does the same act as the card's button on the card's move
 * (the handlers of update.ts): a answers the move's request on its title row, or on any row of its lane
 * when the lane has one open request; s on its title row, or on any row of a lane whose card hands it over; f on any row of its lane; o on any row of its
 * lane when o opens the same PR as that PR button (prUrl; without it, the bold one); x on a row of a done
 * lane's own, never a title or a note row (there x dismisses or deletes). Only then does the button show its key letter.
 */
export function keyActsOnMove(key: CardKey, row: Row | undefined, m: Move, prUrl?: string): boolean {
  if (!row) return false;
  const lk = moveLaneKey(m);
  const ofLane = lk !== null && rowLaneKey(row) === lk;
  // the folded NEEDS YOU header holds the card's tier 1 move: it counts as that move's title row
  const onTitle = (row.kind === 'title' && moveTitleRow(m)?.id === row.id) || (isFoldedNeeds(row) && m.tier === 1);
  switch (key) {
    case 'a':
      if (m.ref.kind !== 'request') return false;
      return onTitle || (ofLane && m.lane !== null && answerable(m.lane).length === 1);
    case 's': return onTitle || (ofLane && handOver(m) !== null && m.lane?.section !== 'ingestion'); // there s starts the next item
    case 'O': return onTitle || (ofLane && m.lane !== null && openRequests(m.lane).length === 1);
    // on another row of the lane f takes the lane's own agent, not always the one of this item
    case 'f': return m.kind === 'block' || m.need?.terminal !== undefined ? onTitle : ofLane;
    // a panel alert's title: w shows [why], s sends [fix] (state/update.ts startOf)
    case 'w': return onTitle && m.kind === 'alert';
    case 'x': return ofLane && row.kind !== 'title' && row.kind !== 'note' && closesWithX(m);
    case 'o': {
      if (!ofLane || !m.lane) return false;
      const url = row.kind === 'pr' ? row.url : m.lane.prs[0]?.url;
      return url !== undefined && url === (prUrl ?? movePrUrl(m.lane));
    }
  }
}

/** What the card of a failed or landable lane hands to the orchestrator, or null: its button, the lane's key in the pending marks. */
export function handOver(m: Move): {readonly act: 'fix' | 'approve'; readonly label: string; readonly target: string} | null {
  const next = m.lane && (m.kind === 'failed' || m.kind === 'landable') ? laneNext(m.lane) : null;
  if (!m.lane || !next?.wanted) return null;
  return {act: next.wanted === 'fix' ? 'fix' : 'approve', label: WANTED_LABEL[next.wanted], target: handTarget(m.lane)};
}

/** The key of the card's hand-over: its button's, or the [start] of a NEEDS YOU lane with no request; null for another card. */
export function handKey(m: Move): string | null {
  return handOver(m)?.target ?? (m.kind === 'needs-lane' && m.lane ? needsTarget(laneKey(m.lane)) : null);
}

/** The dismiss of a lane card, or null for another move. */
export function cardDismiss(m: Move): Dismiss | null {
  const id = m.ref.kind === 'lane' && m.lane ? cardId(m.lane) : null;
  return m.lane && id !== null ? {kind: 'card', key: laneKey(m.lane), id} : null;
}

/** The colours a card takes: those of its move's section (ui/theme.ts sectionColor), failed in the failed red. */
export type CardColour = 'needs' | 'failed' | 'landable' | 'merged' | 'done';

/** The card colour of a move: tier 1 NEEDS YOU, tier 2 failed, tier 3 landable, tier 4 its lane's section (merged or done). */
export function moveColour(m: Move): CardColour {
  if (m.tier === 1) return 'needs';
  if (m.tier === 2) return 'failed';
  if (m.tier === 3) return 'landable';
  return m.lane?.section === 'merged' ? 'merged' : 'done';
}

/** What a card button does (state/update.ts resolves it against the move, never against the cursor row). */
export type CardAct = 'choose' | 'openHtml' | 'answer' | 'start' | 'fix' | 'why' | 'approve' | 'focus' | 'dismiss' | 'openPr' | 'files' | 'show' | 'step' | 'toDone' | 'toClosed';

export interface CardButton {
  /** As drawn: "[a answer]", "[answer]", "[Approve]", "[dismiss]", with its marks. A narrow card drops it whole, never shortens it. */
  readonly text: string;
  readonly act: CardAct;
  /** An option button (plan approval): never shortened, never dropped. */
  readonly option?: string;
  readonly bold: boolean;
  /** Why it does nothing now (cardOff): it is grey, and a press says this. */
  readonly off?: string;
  /** A PR button: the PR it opens, and its "#943" drawn in the colour of the PR's state. */
  readonly pr?: {readonly url: string; readonly num: string; readonly tone: PrTone; readonly conflict?: true};
  /** [+N more]: the N PRs without a button of their own; it opens the lane view (act show). */
  readonly more?: number;
}

/** The most PR buttons a card shows; the rest are one [+N more]. */
export const CARD_PRS = 3;

/** The [+N more] button of the PRs past the card's PR buttons. */
export function moreButton(n: number): CardButton {
  return {text: `[+${n} more]`, act: 'show', more: n, bold: false};
}

type Marks = ReadonlyMap<string, unknown>;
type Outcomes = ReadonlyMap<string, {readonly ok: boolean; readonly message?: string}>;
export interface ButtonInputs {
  readonly row: Row | undefined;
  /** The epics screen: whether a key there does the act of the card's button; missing: keyActsOnMove with the row. */
  readonly keyActs?: (key: CardKey, m: Move, prUrl?: string) => boolean;
  readonly pending: Marks;
  readonly outcomes: Outcomes;
  readonly real: ReadonlyMap<string, string>;
  /** The hand-overs sent and still open (state.handed): the button shows [waiting]. */
  readonly handed?: Marks;
  /** The armed button of this move (state.cardArmed.act): [dismiss], [approve merge], [mark ready], [move to DONE] or [move to CLOSED] shows [confirm?]. */
  readonly armed?: CardAct | undefined;
}

/** An armed card button ([dismiss], [approve merge], [mark ready], [move to DONE], [move to CLOSED]). */
export const CARD_CONFIRM = '[confirm?]';

/** [fix] of a panel alert once it was sent: until the alert ends. */
export const FIX_ASKED = '[fix asked]';

/** The open buttons of the files a move is about (model/file-refs.ts). */
export function moveFiles(m: Move): Button[] {
  const f = m.kind === 'monitor-check' && m.lane ? checkFailed(m.lane) : null;
  if (f) return fileButtonList(checkFailedFiles(f), undefined);
  return m.need ? fileButtonList(m.need.files, undefined) : fileButtonList(m.request?.files, m.request?.options);
}

/** Why a button of the card does nothing now, or '' (model/button-state.ts): the card draws it grey, and a press says this (state/update.ts cardAct). handed: its hand-over is open. */
export function cardOff(m: Move, act: CardAct, handed = false): string {
  const lane = m.lane;
  switch (act) {
    case 'answer': case 'choose': return buttonOff({act: 'answer', lane, ...(m.ref.kind === 'request' ? {ref: m.ref.ref} : {})});
    case 'focus': return buttonOff({act: 'focus', lane});
    case 'start': return m.kind === 'ui' ? '' : buttonOff({act: 'start', lane, handed});
    case 'fix': return m.kind === 'alert' || m.kind === 'monitor-check' ? '' : buttonOff({act: 'start', lane, handed});
    case 'approve': return buttonOff({act: 'start', lane, handed});
    case 'toDone': return buttonOff({act: 'toDone', lane});
    case 'toClosed': return buttonOff({act: 'close', lane});
    default: return '';
  }
}

/** The card's buttons of a move, each with why it does nothing now, when it does nothing. */
export function moveButtons(m: Move, inp: ButtonInputs): CardButton[] {
  const key = handKey(m);
  const handed = key !== null && inp.handed?.has(key) === true;
  return labelledButtons(m, inp).map((b) => {
    const off = cardOff(m, b.act, handed);
    return off ? {...b, off} : b;
  });
}

/** The card's buttons of a move, first (bold) first, in the order of the plan's table 1.3. */
function labelledButtons(m: Move, inp: ButtonInputs): CardButton[] {
  const lk = moveLaneKey(m);
  const title = moveTitleRow(m);
  const hides = title?.dismiss ?? cardDismiss(m);
  const mark = (label: string, keys: readonly string[]): string => markedLabel(label, keys, inp.pending, inp.outcomes);
  const keyed = (letter: CardKey, word: string, act: CardAct, keys: readonly string[], bold = false, prUrl?: string): CardButton => {
    const on = inp.keyActs ? inp.keyActs(letter, m, prUrl) : keyActsOnMove(letter, inp.row, m, prUrl);
    return {text: mark(on ? `${letter} ${word}` : word, keys), act, bold};
  };
  const plain = (word: string, act: CardAct, keys: readonly string[] = [], bold = false): CardButton => ({text: mark(word, keys), act, bold});
  const answerKeys = m.ref.kind === 'request' && lk ? [`answer:${lk}:${refKey(m.ref.ref)}`] : [];
  const answer = (bold = false): CardButton => keyed('a', 'answer', 'answer', answerKeys, bold);
  const start = (bold = false): CardButton => keyed('s', 'start', 'start', title ? [startTarget(title)] : lk ? [needsTarget(lk)] : [], bold);
  const focus = (bold = false): CardButton => keyed('f', 'focus', 'focus', lk ? [`focus:${lk}`] : [], bold);
  const url = movePrUrl(m.lane);
  // [open PR #943] for the PR the key opens, then [#944] per other PR, at most CARD_PRS; past that [+N more] (the lane view)
  const first = m.lane?.prs.find((p) => p.url === url);
  const prs = first ? [first, ...(m.lane?.prs ?? []).filter((p) => p !== first)] : [];
  const openPr = (bold = false): CardButton[] => {
    const out = prs.slice(0, CARD_PRS).map((p, i): CardButton => {
      const num = `#${p.number}`;
      const b = keyed('o', i ? num : `open PR ${num}`, 'openPr', [`open:${p.url}`], bold && !i, p.url);
      return {...b, pr: {url: p.url, num, tone: prTone(p), ...(p.conflict ? {conflict: true} : {})}};
    });
    return prs.length > CARD_PRS ? [...out, moreButton(prs.length - CARD_PRS)] : out;
  };
  const dismiss = (): CardButton => (inp.armed === 'dismiss' ? {text: CARD_CONFIRM, act: 'dismiss', bold: false} : plain('dismiss', 'dismiss', hides ? [dismissKey(hides)] : []));
  const show = plain('show', 'show');
  // the files the item is about: one button opens them, several open the list of them ([open files])
  const fileButtonsOf = moveFiles(m);
  const one = fileButtonsOf.length === 1 ? fileButtonsOf[0] : undefined;
  const files: CardButton[] = !fileButtonsOf.length ? []
    : [keyed('O', one ? one.text.slice(1, -1) : 'open files', 'files', one?.intent.type === 'openFiles' ? [filesTarget(one.intent.paths)] : [])];
  // [move to DONE] (no key: no list key marks a merged lane done) and [move to CLOSED] (x, where x closes): bold; armed [confirm?]
  const toDone = (): CardButton => (inp.armed === 'toDone' ? {text: CARD_CONFIRM, act: 'toDone', bold: true} : plain('move to DONE', 'toDone', lk ? [`done:${lk}`] : [], true));
  const toClosed = (): CardButton => (inp.armed === 'toClosed' ? {text: CARD_CONFIRM, act: 'toClosed', bold: true} : keyed('x', 'move to CLOSED', 'toClosed', lk ? [`close:${lk}`] : [], true));
  // [fix] (a hand-over to the orchestrator), [approve merge] or [mark ready] (the same, after a second press); none when the lane moves on by itself
  const over = handOver(m);
  const hand = (): CardButton[] => (!over ? [] : inp.handed?.has(over.target) ? [{text: WAITING_MARK, act: over.act, bold: true}]
    : inp.armed === over.act ? [{text: CARD_CONFIRM, act: over.act, bold: true}] : [keyed('s', over.label, over.act, [over.target], true)]);
  switch (m.kind) {
    case 'approval': {
      const id = m.ref.kind === 'request' && m.ref.ref.kind === 'question' ? m.ref.ref.id : -1;
      const lane = m.lane as Lane;
      const options = optionButtons(lane, id, inp.pending, inp.outcomes).map((b): CardButton => ({text: b.text, act: 'choose', option: b.intent.type === 'choose' ? b.intent.label : '', bold: true}));
      const html = approvalBanners(lane, inp.real).some((b) => b.id === id) ? [plain('open HTML', 'openHtml')] : [];
      return [...options, ...html, ...files, answer(), start(), dismiss()];
    }
    case 'question': return [answer(true), ...files, start(), focus(), dismiss()];
    // an ask that waits on a hub card: [O open decision] opens its decision page; its report stays the Reason's link
    case 'live': return [answer(true), ...(m.request?.hub ? [keyed('O', 'open decision', 'files', [])] : files), focus(), start(), ...(title?.dismiss.kind === 'live' ? [dismiss()] : [])];
    // an agent that waits in its own pane: [focus] goes to it, [dismiss] hides the item (the panel sends and answers nothing)
    case 'block': return [keyed('f', 'focus', 'focus', m.request ? [`open:${PANE_LINK}${m.request.agent}`] : [], true), dismiss()];
    // a ui-design hub decision: [open] (its decision page; s, as [start] elsewhere) and [dismiss], nothing else
    case 'ui': return [keyed('s', 'open', 'start', [], true), dismiss()];
    case 'need-prompt': {
      // a queued prompt reads [waiting], as in the list: a press cancels it
      const send = title ? sendTarget(title) ?? '' : '';
      const queued = !inp.pending.has(send) && waits(inp.outcomes.get(send));
      return [queued ? {text: WAITING_MARK, act: 'start', bold: true} : keyed('s', 'send', 'start', [send], true), ...files, dismiss()];
    }
    // a prepared terminal: [focus] opens or shows its pane; no orchestrator can do it
    case 'need': if (m.need?.terminal !== undefined) return [keyed('f', 'focus', 'focus', [`${terminalRowId({id: m.need.terminal})}${ID_SEP}show`], true), ...files, dismiss()];
    // falls through
    case 'need-group': return [keyed('s', 'start', 'start', title ? [startTarget(title)] : [], true), ...files, dismiss()];
    // a panel alert: [why] shows its facts, [fix] asks an orchestrator (once: then [fix asked] until the alert ends), [dismiss]
    case 'alert': {
      const fk = m.need ? alertFixKey(m.need) : '';
      return [keyed('w', 'why', 'why', []), inp.handed?.has(fk) ? {text: FIX_ASKED, act: 'fix', bold: false} : keyed('s', 'fix', 'fix', [fk]), dismiss()];
    }
    // a failed monitor check: [why] shows the report's summary, [fix] sends its one safe recovery (once: then [fix asked] while it lasts), [open report], [dismiss]
    case 'monitor-check': {
      const f = m.lane ? checkFailed(m.lane) : null;
      const fk = f && m.lane ? checkFixKey(m.lane, f) : '';
      return [plain('why', 'why'), inp.handed?.has(fk) ? {text: FIX_ASKED, act: 'fix', bold: false} : plain('fix', 'fix', [fk], true), ...files, dismiss()];
    }
    case 'needs-lane': return [lk && inp.handed?.has(needsTarget(lk)) ? {text: WAITING_MARK, act: 'start', bold: true} : start(true), focus(), show, dismiss()];
    case 'failed': return [...hand(), focus(), ...(m.lane?.prs.some(prFailing) ? openPr() : []), show, dismiss()];
    case 'landable': return [...hand(), ...openPr(), show, dismiss()];
    case 'merged': return [toDone(), ...openPr(), show, dismiss()];
    case 'done': return [toClosed(), ...openPr(), show, dismiss()];
  }
}

/** The pending/outcome key of an open of files (state/update.ts effectTarget, the same key). */
export const filesTarget = (paths: readonly string[]): string => `files:${paths.join('\n')}`;

/** The pending/outcome key of a dismiss (state/update.ts dismissTarget, the same key). */
function dismissKey(d: Dismiss): string {
  return d.kind === 'orch' ? `need:${d.session}:${d.id}` : d.kind === 'question' ? `question:${d.key}:${d.id}` : d.kind === 'ui' ? `ui:${d.key}:${d.id}:${d.created}` : d.kind === 'live' || d.kind === 'block' ? `${d.kind}:${d.key}:${d.node}:${d.agent}:${d.gen}` : d.kind === 'card' ? `card:${d.key}:${d.id}` : `none:${d.key}`;
}

/** "5m", "2h", "3d" since an ISO time, from the snapshot's now; '' without one. */
export function ageText(since: string | null, now: string): string {
  if (!since) return '';
  const s = (Date.parse(now) - Date.parse(since)) / 1000;
  if (!Number.isFinite(s)) return '';
  if (s < 60) return '<1m';
  if (s < 3600) return `${Math.floor(s / 60)}m`;
  if (s < 86400) return `${Math.floor(s / 3600)}h`;
  return `${Math.floor(s / 86400)}d`;
}

/**
 * The lanes that go on without the user, for the empty card: an agent works, or the engine, CI or the orchestrator
 * acts next. A lane under NEEDS YOU or with a problem is one too, as the card is empty only when none waits on the user.
 */
export function workingLanes(snap: ViewSnapshot): string[] {
  return snap.lanes.filter((l) => ['planning', 'working', 'reviewing', 'landable', 'needs'].includes(l.section) && !cardDismissed(l)).map((l) => l.lane);
}
