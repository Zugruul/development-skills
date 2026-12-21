// The keys of the epics screen. Each key that acts on a task takes the task of this screen, never
// the hidden cursor of the control screen; a key on another row acts on the item of the next move
// card. Only the keys of "as on control" (epicsUpdate returns null) go on to state/update.ts.
// Data module (panel/module-kinds.txt): the lines of the rows come from the context.

import {laneKey} from '../model/derive.js';
import {EPICS_CONFIG_ROWS, onlyState, toggleConfig, type EpicsConfig} from '../model/epics-config.js';
import {doneWhen, DONE_ID, epicCursorIndex, groupOf, laneOf, liveFolds, monitorItemId, setFold, taskOf, type EpicCursor, type EpicFolds, type EpicItem, type EpicSetupItem, type EpicTableItem, type EpicTask} from '../model/epics.js';
import {currentMoveAt, handOver, KIND_NONE, kindLine, moveKey, moveLaneKey, nextOfKind, type CardAct, type Move, type NextKind} from '../model/next-move.js';
import type {Row} from '../model/row-model.js';
import {keepStop, windowFor} from '../model/scroll.js';
import type {Lane} from '../model/types.js';
import type {Intent} from './intent.js';
import {closeInPlace, followInPlace, openInPlace, sameInPlace} from './in-place.js';
import {openSetup, switchScreen, update, type Context, type Effect, type PanelState, type Popup} from './update.js';

/** The rows of the screen and where they are drawn, for one fold set. */
export interface EpicsLayout {
  readonly items: readonly EpicItem[];
  /** The first and the last line of each item, in items order, and the number of lines. */
  readonly itemLines: readonly number[];
  readonly itemLast: readonly number[];
  readonly total: number;
}

/** What a transition needs of the epics screen (state/context.ts gives it while the screen is open). */
export interface EpicsContext extends EpicsLayout {
  /** The open tasks, also those in a folded group, in the order of the screen. */
  readonly tasks: readonly EpicTask[];
  /** The rows of the MONITORING group as drawn: the first lines of the screen. */
  readonly monitors: readonly Row[];
  readonly rows: number;
  /** The first line on screen: state.epicsScroll, but the short list beside open details keeps the selected row in view. */
  readonly top: number;
  /** The whole screen (no details open) for another fold set, and its rows. */
  readonly fullRows: number;
  readonly relayout: (folds: EpicFolds) => EpicsLayout;
}

type Result = [PanelState, Effect | null];

const IN_CHAT = 'say it in the chat: "close the epic …", "park the epic …" or "move the task … to the epic …"';
const HIDDEN = 'the next move card is hidden (m shows it)';
const HELD = 'the filter holds it open; Esc clears the filter';

/** The cursor on an item. */
const cursorOn = (i: EpicItem, at: number): EpicCursor => ({id: i.id, group: groupOf(i), at, ...(i.kind === 'pr' ? {task: i.task.id} : {})});

/** The selected item, or undefined on an empty screen. */
export function epicItemAt(state: PanelState, ctx: Context): EpicItem | undefined {
  const items = ctx.epics?.items ?? [];
  return items[epicCursorIndex(items, state.epicsCursor)];
}

/** What the keys act on: the lane whose details are open, else the selected monitor or task (also on one of its pull requests). */
export function epicsFocus(open: Lane | null | undefined, item: EpicItem | undefined): {readonly key: string; readonly name: string; readonly lane: Lane | null} | undefined {
  return open ? {key: laneKey(open), name: open.lane, lane: open} : laneOf(item);
}
const focusOf = (state: PanelState, ctx: Context): ReturnType<typeof epicsFocus> => epicsFocus(state.inPlace ? ctx.lanes.get(state.inPlace.key) : null, epicItemAt(state, ctx));

/** The cursor on row `index` of `lay`, the row in view; open details follow to its task. */
function select(state: PanelState, lay: EpicsLayout, rows: number, index: number): PanelState {
  const item = lay.items[index];
  if (!item) return state;
  // with details open the list keeps the scroll of the whole screen for when they close (leaveEpicsDetail)
  const epicsScroll = state.inPlace ? state.epicsScroll : keepStop(state.epicsScroll, index, lay.itemLines, lay.itemLast, lay.total, rows);
  const next: PanelState = {...state, epicsCursor: cursorOn(item, index), epicsScroll, epicsHeld: null, message: ''};
  const on = laneOf(item);
  return on?.lane ? followInPlace(next, on.key) : next;
}

/** The index of the card's move on this screen: the card's own item, but a selected task with an item shows one of its own. */
export function epicsMove(state: PanelState, ctx: Context): number {
  return currentMoveAt(ctx.moves ?? [], focusOf(state, ctx)?.key ?? null, state.cardMove);
}

/** The card on a move, the cursor on its task, on its folded epic or on its monitor; on the first row of the table for an item with no row here. */
export function focusEpic(state: PanelState, ctx: Context, m: Move): PanelState {
  const card = {...state, cardMove: moveKey(m.ref), message: ''};
  const e = ctx.epics;
  if (!e) return card;
  const key = moveLaneKey(m);
  const own = e.items.findIndex((i) => i.kind === 'task' && i.key === key);
  const group = e.tasks.find((t) => t.key === key)?.group ?? monitorItemId(`L${key ?? ''}`);
  const held = own >= 0 ? own : e.items.findIndex((i) => i.id === group);
  return select(card, e, e.rows, held >= 0 ? held : epicCursorIndex(e.items, null));
}

/** The details closed: the whole list again, where it was, with the selected row in view. */
export function leaveEpicsDetail(state: PanelState, ctx: Context): PanelState {
  const e = ctx.epics;
  const next = closeInPlace(state);
  if (!e) return next;
  const lay = e.relayout(state.epicsFolds);
  const at = epicCursorIndex(lay.items, state.epicsCursor);
  return {...next, epicsScroll: keepStop(next.epicsScroll, at, lay.itemLines, lay.itemLast, lay.total, e.fullRows)};
}

/** The folds changed and saved, the cursor on the group `id`. */
function withFolds(state: PanelState, ctx: Context, set: EpicFolds, id: string): Result {
  const e = ctx.epics;
  if (!e) return [state, null];
  // a filter hides tasks that are still there
  const folds = state.filter ? set : liveFolds(set, e.tasks);
  const lay = e.relayout(folds);
  const at = epicCursorIndex(lay.items, {id, group: id, at: 0});
  return [select({...state, epicsFolds: folds}, lay, e.rows, at), {type: 'saveEpicsFold', folds: [...folds]}];
}

/** Folds (open false), opens (true) or toggles (null) a group, or a task with pull requests. */
function fold(state: PanelState, ctx: Context, item: EpicTableItem | EpicSetupItem, open: boolean | null): Result {
  if (item.kind === 'setup' || item.kind === 'pr' || item.kind === 'closed' || (item.kind === 'task' && !item.prs)) return [state, null];
  const folded = open === null ? !item.folded : !open;
  if (folded === item.folded) return [state, null];
  if (item.forced) return [{...state, message: HELD}, null];
  return withFolds(state, ctx, setFold(state.epicsFolds, item.kind === 'task' ? item.fold : item.id, folded, item.byDefault), item.id);
}

/** A key of control on a task of this screen: control sees one row, that task; its own cursor stays. */
function onTask(state: PanelState, intent: Intent, ctx: Context, lane: Lane): Result {
  const key = laneKey(lane);
  const row: Row = {kind: 'lane', id: `L${key}`, key, lane, folded: true};
  const [next, effect] = update({...state, screen: 'control', mode: 'list', cursorId: row.id}, intent, {...ctx, rows: [row], lanes: new Map(ctx.lanes).set(key, lane)});
  return [{...next, screen: state.screen, mode: state.mode, cursorId: state.cursorId, scroll: state.scroll}, effect];
}

/**
 * The monitors above the table are the rows of the control screen: `run` has the control screen with
 * those rows alone and the cursor on the selected one, so a key and a click act as they do there. What
 * it selects is selected here, and details that it opens open on this screen.
 */
export function onMonitors(state: PanelState, ctx: Context, run: (state: PanelState, ctx: Context) => Result): Result {
  const e = ctx.epics;
  if (!e) return [state, null];
  const item = epicItemAt(state, ctx);
  const cursorId = item?.kind === 'monitor' ? item.row.id : null;
  const [next, effect] = run({...state, screen: 'control', mode: 'list', cursorId, inPlace: null}, {...ctx, rows: e.monitors});
  const back = sameInPlace({...next, screen: state.screen, mode: state.mode, cursorId: state.cursorId, scroll: state.scroll}, state);
  const to = e.items.findIndex((i) => i.kind === 'monitor' && i.row.id === next.cursorId);
  const on = to >= 0 && next.cursorId !== cursorId ? {...select(back, e, e.rows, to), message: next.message} : back;
  const lane = laneOf(e.items[to])?.lane;
  return [next.mode === 'detail' && lane ? openInPlace(on, lane, next.tab) : on, effect];
}

/** The keys that act on a monitor as on the control screen; the others move on this screen. */
const ON_MONITOR: ReadonlySet<Intent['type']> = new Set<Intent['type']>(['activate', 'submit', 'fold', 'foldGroup', 'answer', 'goTo', 'openPr', 'itemFiles', 'start', 'close', 'stopMonitor', 'dataPane', 'tabTo']);

const ACT_OF: Partial<Record<Intent['type'], CardAct>> = {answer: 'answer', openPr: 'openPr', itemFiles: 'files', start: 'start'};

/** s on an item that the card hands to the orchestrator ([fix], [approve merge], [mark ready]): that button, so a second s confirms it as a second click does; null when s does something else. */
export function epicsHandOver(state: PanelState, ctx: Context): Intent | null {
  const m = ctx.cardHeight === 0 ? undefined : ctx.moves?.[epicsMove(state, ctx)];
  const over = m ? handOver(m) : null;
  const task = focusOf(state, ctx);
  const acts = !task || (task.key === (m ? moveLaneKey(m) : null) && task.lane?.section !== 'ingestion');
  return m && over && acts ? {type: 'card', move: m.ref, act: over.act} : null;
}

/** A key on the item of the card, as its button (s on a hand-over: epicsHandOver, before this). */
function onCard(state: PanelState, intent: Intent, ctx: Context, m: Move | undefined): Result {
  if (ctx.cardHeight === 0) return [{...state, message: HIDDEN}, null];
  const act = ACT_OF[intent.type];
  if (!m || !act) return [{...state, message: 'no item on the card: nothing needs you'}, null];
  return update(state, {type: 'card', move: m.ref, act}, ctx);
}

const noData = (name: string): string => `${name}: the panel has no data of this task yet`;

/** A pull request line: its link in the browser. */
function openPr(state: PanelState, item: Extract<EpicItem, {kind: 'pr'}>): Result {
  return item.url ? [state, {type: 'openUrl', url: item.url}] : [{...state, message: 'no link for this pull request'}, null];
}

/** The state after a click on a marker or on a number: that click is never the first click of a second click, and changes no open details. */
const held = (next: PanelState, state: PanelState, id: string): PanelState => ({...sameInPlace(next, state), epicsHeld: id});

/** a f o O s: on a task, that task; on another row, the item of the card, but f acts on the selected row only. */
function actOn(state: PanelState, intent: Intent, ctx: Context, item: EpicItem | undefined): Result {
  const m = ctx.moves?.[epicsMove(state, ctx)];
  const task = taskOf(item);
  if (!task && intent.type === 'goTo') return [{...state, message: 'select a lane first'}, null];
  if (!task) return onCard(state, intent, ctx, m);
  // o on a pull request line opens that one
  if (item?.kind === 'pr' && intent.type === 'openPr') return openPr(state, item);
  const lane = task.lane;
  if (!lane) return [{...state, message: noData(task.name)}, null];
  const own = m && moveLaneKey(m) === task.key ? m : undefined;
  // s and O take the item that the card shows for this task; an ingest task starts its next item, as on control
  if ((intent.type === 'start' && lane.section !== 'ingestion') || intent.type === 'itemFiles') {
    if (own) return onCard(state, intent, ctx, own);
    return [{...state, message: `${lane.lane} has nothing for you to ${intent.type === 'start' ? 'start' : 'open'}`}, null];
  }
  return onTask(state, intent, ctx, lane);
}

/** b e d: the next task of that kind, also in a folded group (then the group is selected). */
function nextTask(state: PanelState, ctx: Context, at: number, kind: NextKind, delta: 1 | -1): Result {
  const e = ctx.epics;
  const tasks = new Set((e?.tasks ?? []).map((t) => t.key));
  // a monitor that is also a task of an epic counts once, as that task
  const monitors = (e?.items ?? []).flatMap((i, index) => (i.kind === 'monitor' && i.row.kind === 'lane' && !tasks.has(i.row.key) ? [{index, lane: i.lane}] : []));
  const heads = [...monitors, ...(e?.tasks ?? []).flatMap((t) => {
    if (!t.lane) return [];
    const own = e?.items.findIndex((i) => i.kind === 'task' && i.key === t.key) ?? -1;
    return [{index: own >= 0 ? own : e?.items.findIndex((i) => i.id === t.group) ?? 0, lane: t.lane}];
  })];
  const hit = nextOfKind(heads, at, kind, delta);
  if (!e || !hit) return [{...state, message: KIND_NONE[kind]}, null];
  return [{...select(state, e, e.rows, hit.index), message: kindLine(kind, hit)}, null];
}

/** The row a page away from row `at`: the last one that starts within it (at least one row). */
function pageTo(e: EpicsContext, at: number, direction: 1 | -1): number {
  const line = (e.itemLines[at] ?? 0) + direction * Math.max(1, e.rows - 2);
  const to = direction > 0 ? e.itemLines.findLastIndex((l) => l <= line) : e.itemLines.findIndex((l) => l >= line);
  return direction > 0 ? Math.max(at + 1, to) : Math.min(at - 1, to);
}

/**
 * One intent on the epics screen. null: it runs as on the control screen (help, alerts, stats, the
 * Look, the strip, refresh, the filter, the card's own buttons and steps, a link).
 */
export function epicsUpdate(state: PanelState, intent: Intent, ctx: Context): Result | null {
  const e = ctx.epics;
  const items = e?.items ?? [];
  const at = epicCursorIndex(items, state.epicsCursor);
  const selected = items[at];
  if (selected?.kind === 'monitor' && ON_MONITOR.has(intent.type)) return onMonitors(state, ctx, (s, c) => update(s, intent, c));
  const item = selected?.kind === 'monitor' ? undefined : selected;
  const go = (to: number): Result => (e && items.length ? [select(state, e, e.rows, Math.max(0, Math.min(items.length - 1, to))), null] : [state, null]);
  switch (intent.type) {
    case 'move': return go(at + intent.delta);
    case 'page': return e ? go(pageTo(e, at, intent.direction)) : [state, null];
    case 'edge': return go(intent.to === 'first' ? 0 : items.length - 1);
    case 'wheel': {
      const epicsScroll = e && items.length ? Math.max(0, Math.min(windowFor(e.total, e.rows).max, state.epicsScroll + intent.lines * 3)) : state.epicsScroll;
      return [epicsScroll === state.epicsScroll ? state : {...state, epicsScroll}, null];
    }
    case 'epicsItem':
      // a button: one click is enough
      if (items[intent.index]?.kind === 'setup') return openSetup(go(intent.index)[0], ctx);
      return intent.index === at && state.epicsHeld !== selected?.id ? epicsUpdate(state, {type: 'activate'}, ctx) : go(intent.index);
    case 'epicsFold': {
      const on = items[intent.index];
      if (!on || on.kind === 'monitor') return [state, null];
      const [next, effect] = fold(go(intent.index)[0], ctx, on, null);
      return [held(next, state, on.id), effect];
    }
    case 'epicsPr': {
      const on = items[intent.index];
      // a number of the PRs column of an epic or a task: that pull request
      if (on && on.kind !== 'pr' && on.kind !== 'monitor' && intent.url) return [held(go(intent.index)[0], state, on.id), {type: 'openUrl', url: intent.url}];
      if (on?.kind !== 'pr') return [state, null];
      const [next, effect] = openPr(go(intent.index)[0], on);
      return [held(next, state, on.id), effect];
    }
    case 'activate': case 'submit':
      if (!item) return [state, null];
      if (item.kind === 'setup') return openSetup(state, ctx);
      if (item.kind === 'pr') return openPr(state, item);
      if (item.kind === 'task') {
        if (!item.lane) return [{...state, message: noData(item.name)}, null];
        return [state.inPlace?.key === item.key ? state : openInPlace(state, item.lane, 'graph'), null];
      }
      if (item.kind === 'closed') return [{...state, message: `${item.epic.name} · ${doneWhen(item.epic)}`}, null];
      return fold(state, ctx, item, null);
    case 'fold': {
      if (item?.kind === 'closed') return intent.open === false ? go(items.findIndex((i) => i.id === DONE_ID)) : [state, null];
      if (item?.kind === 'pr') return intent.open === false ? fold(state, ctx, item.task, false) : [state, null];
      if (item?.kind !== 'task') return item ? fold(state, ctx, item, intent.open) : [state, null];
      // ← folds its pull requests first, then its epic
      if (item.prs && (intent.open !== false || !item.folded)) return fold(state, ctx, item, intent.open);
      if (intent.open !== false) return [state, null];
      const group = items.findIndex((i) => i.id === item.group);
      const on = items[group];
      return on && on.kind !== 'monitor' ? fold(go(group)[0], ctx, on, false) : [state, null];
    }
    case 'foldGroup': {
      if (!item) return [state, null];
      // not the groups that the filter holds open: their fold would show only after Esc
      const groups = items.flatMap((i) => (i.kind === 'task' || i.kind === 'pr' || i.kind === 'closed' || i.kind === 'monitor' || i.kind === 'setup' || i.forced ? [] : [i]));
      if (!groups.length) return [{...state, message: state.filter ? HELD : ''}, null];
      const folds = groups.reduce<EpicFolds>((f, i) => setFold(f, i.id, !intent.open, i.byDefault), state.epicsFolds);
      return withFolds(state, ctx, folds, taskOf(item) && intent.open ? item.id : groupOf(item));
    }
    case 'answer': case 'goTo': case 'openPr': case 'itemFiles': case 'start': return actOn(state, intent, ctx, item);
    case 'close': {
      if (!item) return [state, null];
      const task = taskOf(item);
      if (!task) return [{...state, message: IN_CHAT}, null];
      // a lane that left the open ones since the last read is not cleared from here
      return task.lane && task.lane.section !== 'closed' ? onTask(state, intent, ctx, task.lane) : [{...state, message: 'x moves a DONE lane to CLOSED'}, null];
    }
    // C and [configure]: the settings of this screen (on the control screen C is CLOSED's [configure])
    case 'epicsConfig': return openConfig(state);
    case 'closedButton': return intent.button === 'configure' ? openConfig(state) : [{...state, message: 'that key acts on the control screen (` switches the screen)'}, null];
    // n: the next item of the card (state/update.ts nextNeeds)
    case 'nextKind': return intent.kind === 'needs' ? null : nextTask(state, ctx, at, intent.kind, intent.delta);
    case 'back':
      if (state.filter) return [{...state, filter: '', epicsScroll: 0, message: 'filter cleared'}, null];
      return switchScreen(state, 'control');
    case 'help': case 'alerts': case 'stats': case 'look': case 'lookStep': case 'lookReset': case 'strip': case 'refresh': case 'open': case 'openFiles': case 'openPlan':
    case 'choose': case 'disarm': case 'filterStart': case 'card': case 'cardStep': case 'cardDismiss': case 'afkOff': case 'text': case 'edit': case 'caret': case 'addressAll': return null;
    default: return [{...state, message: 'that key acts on the control screen (` switches the screen)'}, null];
  }
}

// ---- the settings popup ([configure], C) ----

const openConfig = (state: PanelState): Result => [{...state, popup: {kind: 'epicsConfig', cursor: 0}, message: ''}, null];

/** Every epic folded (open false) or open; not those that the filter holds open. */
function foldAll(state: PanelState, ctx: Context, open: boolean): Result {
  const items = ctx.epics?.items ?? [];
  const epics = items.flatMap((i) => (i.kind === 'epic' && !i.forced ? [i] : []));
  const first = epics[0];
  if (!first) return [{...state, message: state.filter ? HELD : 'no epic to fold'}, null];
  const folds = epics.reduce<EpicFolds>((f, i) => setFold(f, i.id, !open, i.byDefault), state.epicsFolds);
  const at = epicItemAt(state, ctx);
  return withFolds(state, ctx, folds, at && at.kind !== 'monitor' ? groupOf(at) : first.id);
}

/** A key or a click in the settings popup: each change is drawn at once and saved at once, as in the Look popup. */
export function epicsConfigUpdate(state: PanelState, popup: Extract<Popup, {kind: 'epicsConfig'}>, intent: Intent, ctx: Context): Result {
  const to = (cursor: number): PanelState => ({...state, popup: {...popup, cursor: Math.max(0, Math.min(EPICS_CONFIG_ROWS.length - 1, cursor))}});
  const save = (s: PanelState, config: EpicsConfig): Result => [{...s, epicsConfig: config}, {type: 'saveEpicsConfig', config}];
  switch (intent.type) {
    case 'move': return [to(popup.cursor + intent.delta), null];
    case 'edge': return [to(intent.to === 'first' ? 0 : EPICS_CONFIG_ROWS.length - 1), null];
    case 'epicsConfig': return [{...state, popup: null}, null];
    case 'closedButton': return intent.button === 'configure' ? [{...state, popup: null}, null] : [state, null];
    case 'submit': case 'activate': return epicsConfigUpdate(state, popup, {type: 'epicsConfigSet', op: 'toggle'}, ctx);
    case 'epicsConfigSet': {
      const at = intent.row ?? popup.cursor;
      const row = EPICS_CONFIG_ROWS[at];
      if (!row) return [state, null];
      const s = to(at);
      if (intent.op === 'all') return save(s, toggleConfig(state.epicsConfig, {kind: 'all'}));
      if (intent.op === 'only') return row.kind === 'state' ? save(s, onlyState(state.epicsConfig, row.state)) : [{...s, message: 'o acts on a state row'}, null];
      if (row.kind === 'fold') {
        const [next, effect] = foldAll(s, ctx, row.open);
        return [{...next, popup: s.popup}, effect];
      }
      return save(s, toggleConfig(state.epicsConfig, row));
    }
    default: return [state, null];
  }
}
