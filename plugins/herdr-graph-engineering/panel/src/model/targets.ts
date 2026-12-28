// The buttons and links of the panel as data: what each button does (its Intent), its label with the
// mark of its effect (… while it runs, then ✓ or ✗), which buttons apply to a lane, the report files a
// lane links to, and the keys of the [start] and [send] effects. model/targets-cells.ts places them in
// terminal cells and maps a click to them.

import {platform} from '../platform/index.js';
import {prTone, type PrTone} from './derive.js';
import {closableMonitor} from './monitor.js';
import {closableIngest} from './ingest.js';
import {cardId} from './lane-next.js';
import {answerable, hasLiveRequest, openRequests} from './requests.js';
import type {Lane, ViewSnapshot} from './types.js';
import type {Intent} from '../state/intent.js';
import type {Popup} from '../state/update.js';
import {DISMISS_MARK, OPEN_MARK, SEND_MARK, START_MARK, WAITING_MARK, type Row} from './row-model.js';
import {approvalBanners, optionButtons} from './approval.js';
import {buttonOff, focusTarget} from './button-state.js';

export {focusTarget};

/** Whether the lane holds an open request that an answer settles (model/requests.ts): the graph tab's dot, the a button. */
export function asksUser(lane: Lane | null): boolean {
  if (!lane) return false;
  return answerable(lane).length > 0;
}

/** A report file of a lane: a node's ref that is a file path, joined to the lane root when relative. */
export interface ReportFile {
  readonly node: string;
  readonly path: string;
}

/** Every node ref that is a file path (not a URL, not a commit or a note with spaces), in node order, once each. */
export function reportFiles(lane: Lane): ReportFile[] {
  const seen = new Set<string>();
  const out: ReportFile[] = [];
  for (const n of lane.nodes) {
    const ref = n.ref.trim();
    if (!ref || /^[a-z]+:\/\//i.test(ref) || /\s/.test(ref) || !/[/.]/.test(ref)) continue;
    const path = platform().isAbsolute(ref) ? ref : platform().pathJoin(lane.root, ref);
    if (seen.has(path)) continue;
    seen.add(path);
    out.push({node: n.node, path});
  }
  return out;
}

/** A button of the detail's action bar, with its outcome mark, and what it does. */
export interface Button {
  readonly text: string;
  readonly intent: Intent;
  /** Why it does nothing now (model/button-state.ts buttonOff): it is grey, and a press says this. */
  readonly off?: string;
  /** "#489" in its text, when that pull request conflicts (model/pr-mark.ts). */
  readonly conflict?: string;
  /** The number in its text and the merge status it is coloured by (model/tones.ts PR_COLOR). */
  readonly pr?: {readonly num: string; readonly tone: PrTone};
}

/** A button with the reason it does nothing now, when there is one. */
const withOff = (b: Button, off: string): Button => (off ? {...b, off} : b);

type Marks = ReadonlyMap<string, unknown>;
type Outcomes = ReadonlyMap<string, {readonly ok: boolean}>;

/** "[f focus]" with the state of its effect: "[f focus …]" while it runs, then ✓ (2 s) or ✗; short: "[f …]". */
export function markedLabel(label: string, keys: readonly string[], pending: Marks, outcomes: Outcomes): string {
  if (keys.some((k) => pending.has(k))) return `[${label} …]`;
  const o = keys.map((k) => outcomes.get(k)).find(Boolean);
  return o ? `[${label} ${o.ok ? '✓' : '✗'}]` : `[${label}]`;
}

/** The buttons that apply to the lane, in bar order, each with its key and word and its mark, as the next move card shows them (model/targets-cells.ts actionButtons fits them to a width). */
export function actionList(lane: Lane, narrow: boolean, pending: Marks, outcomes: Outcomes): Button[] {
  const marked = markedLabel;
  const key = `${lane.root}#${lane.lane}`;
  const out: Button[] = [];
  if (asksUser(lane)) {
    const answering = [...pending.keys(), ...outcomes.keys()].filter((k) => k.startsWith(`answer:${key}:`));
    out.push(withOff({text: marked('a answer', answering, pending, outcomes), intent: {type: 'answer'}}, buttonOff({act: 'answer', lane})));
  }
  if (focusTarget(lane)) out.push({text: marked('f focus', [`focus:${key}`], pending, outcomes), intent: {type: 'goTo'}});
  const pr = lane.prs[0];
  if (pr) out.push({text: marked(`o open PR #${pr.number}`, [`open:${pr.url}`], pending, outcomes), intent: {type: 'openPr'}, pr: {num: `#${pr.number}`, tone: prTone(pr)}, ...(pr.conflict ? {conflict: `#${pr.number}`} : {})});
  // a monitor moves between MONITORING, DONE and CLOSED: S names its move; x moves it (from MONITORING,
  // DONE or NEEDS YOU) or a DONE or CLOSED lane to closed. No button reads like closing the view
  const monitor = closableMonitor(lane);
  if (monitor && lane.state === 'monitoring') out.push({text: marked('S stop → done', [`stop:${key}`], pending, outcomes), intent: {type: 'stopMonitor'}});
  const ingest = closableIngest(lane);
  if (ingest && lane.state === 'monitoring') {
    out.push({text: marked('s start next', [`start:ingest:${key}`], pending, outcomes), intent: {type: 'start'}});
    out.push({text: marked('S stop → done', [`stop:${key}`], pending, outcomes), intent: {type: 'stopMonitor'}});
  }
  if (monitor || ingest || lane.section === 'done' || lane.section === 'closed') out.push(withOff({text: marked('x move to closed', [`close:${key}`], pending, outcomes), intent: {type: 'close'}}, buttonOff({act: 'close', lane})));
  if (narrow) out.push({text: '[z zoom]', intent: {type: 'zoom'}});
  return out;
}

const NO_MARKS: ReadonlyMap<string, never> = new Map<string, never>();

const NO_REAL: ReadonlyMap<string, string> = new Map<string, string>();


/** The answer buttons of a plan approval question (model/approval.ts optionButtons). */
export function choiceButtons(lane: Lane, id: number, pending: Marks, outcomes: Outcomes): Button[] {
  return optionButtons(lane, id, pending, outcomes);
}

/** The buttons of a popup's last line. */
export function popupButtons(popup: Popup): Button[] {
  switch (popup.kind) {
    case 'confirm': return [{text: '[Enter yes]', intent: {type: 'submit'}}, {text: '[Esc no]', intent: {type: 'back'}}];
    case 'answer': return popup.sending ? [{text: '[Esc hide]', intent: {type: 'back'}}] : [withOff({text: '[Enter send]', intent: {type: 'submit'}}, buttonOff({act: 'send', draft: popup.draft})), {text: '[Esc cancel]', intent: {type: 'back'}}];
    // an empty text is a request too: the orchestrator proposes
    case 'setup': return popup.sending ? [{text: '[Esc hide]', intent: {type: 'back'}}] : [{text: '[Enter send]', intent: {type: 'submit'}}, {text: '[Esc cancel]', intent: {type: 'back'}}];
    case 'pick': return [{text: '[Enter answer]', intent: {type: 'submit'}}, {text: '[Esc cancel]', intent: {type: 'back'}}];
    case 'files': return [{text: '[Enter open]', intent: {type: 'submit'}}, {text: '[Esc cancel]', intent: {type: 'back'}}];
    case 'outline': return [{text: '[Enter jump]', intent: {type: 'submit'}}, {text: '[Esc cancel]', intent: {type: 'back'}}];
    case 'rounds': return [{text: '[Enter open lane history]', intent: {type: 'submit'}}, {text: '[Esc back]', intent: {type: 'back'}}];
    default: return [];
  }
}

/**
 * The option buttons of an answer popup: only for a plan approval question that passes the whole check,
 * a listed report file whose real path is its ref included (model/approval.ts approvalBanners). Each
 * carries that ref, so the click checks the file again (state/update.ts choose).
 */
export function popupChoices(popup: Popup, lanes: ReadonlyMap<string, Lane> | undefined, real: ReadonlyMap<string, string> | undefined): Button[] {
  if (popup.kind !== 'answer' || popup.ref.kind !== 'question') return [];
  const lane = lanes?.get(popup.key);
  const id = popup.ref.id;
  const banner = lane ? approvalBanners(lane, real ?? NO_REAL).find((b) => b.id === id) : undefined;
  return lane && banner ? optionButtons(lane, id, NO_MARKS, NO_MARKS, banner.ref) : [];
}

/** The NEEDS YOU count of the header and footer: lanes in NEEDS YOU and orchestrator needs. */
export function needCount(snap: ViewSnapshot): number {
  return snap.lanes.filter((l) => l.section === 'needs').length + snap.needs.length;
}

// ---- [start] on NEEDS YOU items ----

/** The pending/outcome key of a title row's [start] (the same key as its startItem effect). */
export function startTarget(row: Extract<Row, {kind: 'title'}>): string {
  const d = row.dismiss;
  if (d.kind === 'orch') return `start:session-need:${d.session}:${d.id}`;
  const r = row.ref;
  if (r?.kind === 'live') return `start:live-ask:${d.key}:${r.node}:${r.agent}:${r.gen}`;
  if (d.kind === 'question') return `start:lane-question:${d.key}:${d.id}`;
  return `start:lane-needs:${d.key}`;
}

/** The key of a lane head's [start] (a lane in NEEDS YOU with no recorded question). */
export function laneStartTarget(lane: Lane): string {
  return `start:lane-needs:${lane.root}#${lane.lane}`;
}

/** The key of the [start] of a NEEDS YOU lane with no open request. */
export const needsTarget = (key: string): string => `start:lane-needs:${key}`;

/** The key of a lane card's hand-over ([fix], [approve merge], [mark ready]; the same key as its startItem effect): the same problem, the same key. */
export function handTarget(lane: Lane): string {
  return `start:lane-next:${lane.root}#${lane.lane}:${cardId(lane) ?? ''}`;
}

/** The pending/outcome key of a title row's [send] (the same key as its typePrompt effect), or null when it has none. */
export function sendTarget(row: Extract<Row, {kind: 'title'}>): string | null {
  return row.prompt !== undefined && row.dismiss.kind === 'orch' ? `prompt:${row.dismiss.session}:${row.dismiss.id}:0` : null;
}

/** A [send] outcome that queued its prompt for the busy orchestrator (notify.sh prompt: "waiting: ..."). */
export const waits = (o: {readonly ok: boolean; readonly message?: string} | undefined): boolean => o?.ok === false && (o.message ?? '').startsWith('waiting:');

/** The outcomes without the queued [send] of this session (its waiting prompt was typed, dropped or is gone). */
export function endWaiting<O extends {readonly ok: boolean; readonly message?: string}>(outcomes: ReadonlyMap<string, O>, session: string): ReadonlyMap<string, O> {
  const gone = [...outcomes].filter(([k, o]) => k.startsWith(`prompt:${session}:`) && waits(o)).map(([k]) => k);
  if (!gone.length) return outcomes;
  const next = new Map(outcomes);
  for (const k of gone) next.delete(k);
  return next;
}

/** The buttons at the right end of a NEEDS YOU title: [start] ([send] for a prompt the user sends), then [x] only where a command removes the item. */
export function itemButtons(row: Extract<Row, {kind: 'title'}>, pending: Marks, outcomes: ReadonlyMap<string, {readonly ok: boolean; readonly message?: string}>): Button[] {
  // a panel alert is information: nothing to start
  if (row.dismiss.kind === 'orch' && row.dismiss.alert) return [{text: DISMISS_MARK, intent: {type: 'close'}}];
  // a prepared terminal, and an agent that waits in its own pane: only its [focus] (ui/RowView.tsx)
  if (row.kind === 'title' && row.terminal !== undefined) return [];
  if (row.ref?.kind === 'block') return [];
  const send = sendTarget(row);
  // a queued prompt shows [waiting] in place of [send]: a press now cancels it
  const start: Button = row.open !== undefined
    ? {text: OPEN_MARK, intent: {type: 'start'}}
    : send && !pending.has(send) && waits(outcomes.get(send))
    ? {text: WAITING_MARK, intent: {type: 'start'}}
    : send
    ? {text: markedLabel(SEND_MARK.slice(1, -1), [send], pending, outcomes), intent: {type: 'start'}}
    : {text: markedLabel(START_MARK.slice(1, -1), [startTarget(row)], pending, outcomes), intent: {type: 'start'}};
  return row.dismiss.kind === 'none' ? [start] : [start, {text: DISMISS_MARK, intent: {type: 'close'}}];
}

/** Whether a lane head gets [start]: a lane in NEEDS YOU with no open request (its requests carry their own [start]). */
export function laneNeedsStart(lane: Lane): boolean {
  return lane.section === 'needs' && openRequests(lane).length === 0;
}

/** The badges at the right end of a lane head: "asks · ‼ manual · queue 2/3". */
export function laneBadges(lane: Lane): string {
  const badges: string[] = [];
  if (hasLiveRequest(lane)) badges.push('asks');
  if (lane.manual) badges.push('‼ manual');
  if (lane.queue) badges.push(`queue ${lane.queue.place}/${lane.queue.of}`);
  return badges.join(' · ');
}
