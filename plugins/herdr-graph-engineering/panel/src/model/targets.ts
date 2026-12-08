// The buttons and links of the panel as data: what each button does (its Intent), its label with the
// mark of its effect (… while it runs, then ✓ or ✗), which buttons apply to a lane, the report files a
// lane links to, and the keys of the [start] and [send] effects. model/targets-cells.ts places them in
// terminal cells and maps a click to them.

import {platform} from '../platform/index.js';
import {closableMonitor} from './monitor.js';
import {closableIngest} from './ingest.js';
import {hasLiveRequest, openRequests} from './requests.js';
import type {Lane, ViewSnapshot} from './types.js';
import type {Intent} from '../state/intent.js';
import type {Popup} from '../state/update.js';
import {DISMISS_MARK, SEND_MARK, START_MARK, type Row} from './row-model.js';
import {approvalBanners, optionButtons} from './approval.js';

/** Whether the lane holds an open request (model/requests.ts): the graph tab's dot, the a button. */
export function asksUser(lane: Lane | null): boolean {
  if (!lane) return false;
  return openRequests(lane).length > 0;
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
}

type Marks = ReadonlyMap<string, unknown>;
type Outcomes = ReadonlyMap<string, {readonly ok: boolean}>;

/** "[f focus]" with the state of its effect: "[f focus …]" while it runs, then ✓ (2 s) or ✗; short: "[f …]". */
export function markedLabel(label: string, keys: readonly string[], pending: Marks, outcomes: Outcomes): string {
  if (keys.some((k) => pending.has(k))) return `[${label} …]`;
  const o = keys.map((k) => outcomes.get(k)).find(Boolean);
  return o ? `[${label} ${o.ok ? '✓' : '✗'}]` : `[${label}]`;
}

type ActionForm = 'long' | 'short' | 'tight';

const barCells = (buttons: readonly Button[]): number => buttons.reduce((n, b) => n + b.text.length, 0) + Math.max(0, buttons.length - 1);

/**
 * The action bar as drawn on the detail's last row, from the real detail width: the buttons that
 * apply to the lane, and only those, in the widest form that fits with every mark: "[f focus …]",
 * then "[f …]", then the bare key and mark "f…". When even that does not fit, the bar scrolls: a
 * window of buttons from `offset` with a "‹" (offset - 1) and "›" (offset + 1) step at its ends, so
 * every action is reachable by click at any width.
 */
export function actionButtons(lane: Lane, narrow: boolean, pending: Marks, outcomes: Outcomes, width = Number.MAX_SAFE_INTEGER, offset = 0): Button[] {
  const forms = (['long', 'short', 'tight'] as const).map((f) => actionList(lane, narrow, pending, outcomes, f));
  const fit = forms.find((b) => barCells(b) <= width);
  if (fit) return fit;
  const all = forms[2] as Button[];
  const start = Math.max(0, Math.min(offset, all.length - 1));
  const out: Button[] = [];
  if (start > 0) out.push({text: '‹', intent: {type: 'actionStep', delta: -1}});
  const room = (n: number): number => width - barCells([...out, ...all.slice(start, start + n)]);
  let n = 0;
  // as many buttons as fit, keeping a column and its space for "›" while more follow
  while (start + n < all.length && room(n + 1) >= (start + n + 1 < all.length ? 2 : 0)) n += 1;
  if (n === 0) n = 1;
  out.push(...all.slice(start, start + n));
  if (start + n < all.length) out.push({text: '›', intent: {type: 'actionStep', delta: 1}});
  return out;
}

function actionList(lane: Lane, narrow: boolean, pending: Marks, outcomes: Outcomes, form: ActionForm): Button[] {
  const marked = (label: string, keys: readonly string[], p: Marks, o: Outcomes): string => {
    if (form === 'long') return markedLabel(label, keys, p, o);
    const k = label.split(' ')[0] ?? label;
    if (form === 'short') return markedLabel(k, keys, p, o);
    const o1 = keys.map((x) => o.get(x)).find(Boolean);
    return `${k}${keys.some((x) => p.has(x)) ? '…' : o1 ? (o1.ok ? '✓' : '✗') : ''}`;
  };
  const key = `${lane.root}#${lane.lane}`;
  const out: Button[] = [];
  if (asksUser(lane)) {
    const answering = [...pending.keys(), ...outcomes.keys()].filter((k) => k.startsWith(`answer:${key}:`));
    out.push({text: marked('a answer', answering, pending, outcomes), intent: {type: 'answer'}});
  }
  if (focusTarget(lane)) out.push({text: marked('f focus', [`focus:${key}`], pending, outcomes), intent: {type: 'goTo'}});
  const pr = lane.prs[0];
  if (pr) out.push({text: marked('o PR', [`open:${pr.url}`], pending, outcomes), intent: {type: 'openPr'}});
  // a monitor moves between MONITORING, DONE and CLOSED: S names its move; x moves it (from MONITORING,
  // DONE or NEEDS YOU) or a DONE or CLOSED lane to closed. No button reads like closing the view
  const monitor = closableMonitor(lane);
  if (monitor && lane.state === 'monitoring') out.push({text: marked('S stop → done', [`stop:${key}`], pending, outcomes), intent: {type: 'stopMonitor'}});
  const ingest = closableIngest(lane);
  if (ingest && lane.state === 'monitoring') {
    out.push({text: marked('s start next', [`start:ingest:${key}`], pending, outcomes), intent: {type: 'start'}});
    out.push({text: marked('S stop → done', [`stop:${key}`], pending, outcomes), intent: {type: 'stopMonitor'}});
  }
  if (monitor || ingest || lane.section === 'done' || lane.section === 'closed') out.push({text: marked('x move to closed', [`close:${key}`], pending, outcomes), intent: {type: 'close'}});
  if (narrow) out.push({text: form === 'long' ? '[z zoom]' : form === 'short' ? '[z]' : 'z', intent: {type: 'zoom'}});
  return out;
}

/** The agent f focuses, as the bash panel picks it: the blocked one, else a running one, else any live one. */
export function focusTarget(lane: Lane): string | undefined {
  const live = lane.nodes.filter((n) => n.agent && n.live);
  return (live.find((n) => n.live === 'blocked') ?? live.find((n) => n.status === 'running') ?? live[0])?.agent;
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
    case 'answer': return popup.sending ? [{text: '[Esc hide]', intent: {type: 'back'}}] : [{text: '[Enter send]', intent: {type: 'submit'}}, {text: '[Esc cancel]', intent: {type: 'back'}}];
    case 'pick': return [{text: '[Enter answer]', intent: {type: 'submit'}}, {text: '[Esc cancel]', intent: {type: 'back'}}];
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

/** The pending/outcome key of a title row's [send] (the same key as its typePrompt effect), or null when it has none. */
export function sendTarget(row: Extract<Row, {kind: 'title'}>): string | null {
  return row.prompt !== undefined && row.dismiss.kind === 'orch' ? `prompt:${row.dismiss.session}:${row.dismiss.id}:0` : null;
}

/** The buttons at the right end of a NEEDS YOU title: [start] ([send] for a prompt the user sends), then [x] only where a command removes the item. */
export function itemButtons(row: Extract<Row, {kind: 'title'}>, pending: Marks, outcomes: Outcomes): Button[] {
  const send = sendTarget(row);
  const start: Button = send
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
