// The Ink panel's clicks and hovers: a terminal line and column mapped to a target, and from it to the
// same transition a key gives (state/update.ts, the data part). The one hit test (clickHit) also gives
// the pointer shape (interactiveAt), so the two never disagree. The list rows, the detail's targets
// (model/targets-cells.ts targetAt), the popups (popupClick) and the status line's chips are tested
// where they are drawn. Ink-only (panel/module-kinds.txt: cell): a front end that draws no terminal
// cells sends the Intent of an element and runs state/update.ts update itself.

import {FOCUS_MARK} from '../model/row-model.js';
import {DISMISS_MARK, CARET_COLS, SEND_COLS, addressAllButton, closedButtonParts, groupButtons, moreText, noteButton, prLinkCols, laneHeadLine, isSelectable, type ClosedButton, type Row} from '../model/rows.js';
import {laneSignature} from '../model/derive.js';
import {monitorLine} from '../model/monitor-cells.js';
import {segAt, standupFooterLine, standupScreen, topTabLine} from '../model/standup-summary-cells.js';
import {standupShareable} from '../model/standup-summary.js';
import {windowFor} from '../model/scroll.js';
import {ingestLine} from '../model/ingest-cells.js';
import {graphHead, mapHeight} from '../model/detail-lines.js';
import {NO_BOARD_UI} from '../model/ingest-board.js';
import {stationLine, wideFits} from '../model/flow-cells.js';
import {itemButtons} from '../model/targets.js';
import {choiceRowButtons, laneHeadButton, popupClick, popupLinkAt, targetAt, type HeadButton, type LinesExtent, type Target} from '../model/targets-cells.js';
import type {Line, Seg} from '../model/lines.js';
import {serverConfirmCols, serverRowLine, type ServerDrawn} from '../model/servers-cells.js';
import {serverDelete} from './servers.js';
import {terminalClose, terminalRestage} from './terminals.js';
import {laneActionPress, laneArmKey, type LaneRow} from './lane-action.js';
import {terminalLine} from '../model/terminals-cells.js';
import {asDetail} from './in-place.js';
import {onMonitors} from './epics.js';
import type {TabData} from '../model/data-tab.js';
import {shownTab, type Intent} from './intent.js';
import {cardTargetAt, type CardLine} from '../model/next-move-cells.js';
import {moveKey} from '../model/next-move.js';
import type {Lane, StandupSummary} from '../model/types.js';
import {
  chosenNode, closedButton, closedMarksOf, cursorIndex, dismissOf, focusOf, foldGroup, listScroll, moveTo, noteDelete, selectedLane, sectionFold, startOf, update as transition, updatePopup,
  type Context as DataContext, type Effect, type MapDrawing, type PanelState, type PointerShape} from './update.js';

export {chosenNode, cursorIndex, effectTarget, INITIAL, listScroll, NO_EXTENT, scrolled, selectedLane, settle} from './update.js';
export type {Effect, PanelState} from './update.js';

/** What the Ink panel's update needs: the data context, the popup's lines (its links), the pane's width (the popup box) and the status line's chips. */
export interface Context extends DataContext {
  readonly popup: LinesExtent;
  /** The pane's width, for the popup box (model/targets-cells.ts popupBox). */
  readonly columns?: number;
  /** The status line's chips with their columns (the pane's last line). */
  readonly chips?: readonly Target[];
  /** The panel draws the top tabs on line 0 (state/context.ts): a click there is theirs. */
  readonly topTabs?: boolean;
  /** The standup summary the standup screen draws (view-standup.json), for its click targets. */
  readonly standupSummary?: StandupSummary;
  /** The lines of the epics screen as drawn, while it is open. */
  readonly epicsDrawn?: readonly Line[];
  /** The detail of the selected server as drawn, beside the list or on the whole pane (state/context.ts). */
  readonly server?: ServerPart;
  /** The lane whose details are open on the epics or the standup screen (state/in-place.ts). */
  readonly placed?: Lane;
  /** The data tab: the streams of the monitor as read (source/lane-streams.ts). */
  readonly streams?: TabData | null | undefined;
  /** The next move card as drawn (state/context.ts): a click on its buttons acts on its move. */
  readonly card?: {readonly top: number; readonly rows: number; readonly lines: readonly CardLine[]};
}

/** The detail of a server as drawn, and the rows of its lines (its last row is its bar). */
export interface ServerPart extends ServerDrawn {
  readonly rows: number;
}

/** The graph tab's map as the Ink panel draws it (model/flow-cells.ts): the lines above it, then its rows. */
export const INK_MAP: MapDrawing = {
  wide: wideFits,
  // the board's lines above the map depend on its folds and choices only, never on the other lanes or the epics
  stationLine: (lane, now, width, rows, station, layout, board = NO_BOARD_UI) => {
    const head = graphHead(lane, width, now, {ui: board, lanes: []}).length;
    return head + stationLine(lane, now, width, mapHeight(head, rows), station, layout);
  },
};

/**
 * One intent → the next state and, at most, one effect: the Ink panel's update. A click and a hover
 * are tested here, at the line and column where the views draw; every other intent, and what a
 * click finds, runs the data transition (state/update.ts) with the Ink map.
 */
export function update(state: PanelState, intent: Intent, ctx: Context): [PanelState, Effect | null] {
  const c: Context = ctx.map ? ctx : {...ctx, map: INK_MAP};
  if (intent.type !== 'click' && intent.type !== 'hover') return transition(state, intent, c);
  // an armed CLOSED button: its own click (on [confirm?]) and the mouse moving keep it; a click on
  // another CLOSED button, found where it is drawn now (beside [confirm?]), arms that one; any other
  // click disarms it and then acts
  if (state.armed) {
    const keeps = intent.type === 'hover' || closedButtonAt(state, intent.line, intent.col, c) === state.armed.button;
    if (!keeps) {
      const off = {...state, armed: null, message: ''};
      const other = closedButtonAt(state, intent.line, intent.col, c);
      if (other) return closedButton(off, other, c);
      return update(off, intent, c);
    }
  }
  // a note or a server asking [confirm deletion?]: a click on that button deletes it; the mouse moving keeps it;
  // any other click cancels it, and then acts
  if (state.noteArmed) {
    const keeps = intent.type === 'hover' || noteButtonAt(state, intent.line, intent.col, c) === state.noteArmed;
    if (!keeps) {
      const off = {...state, noteArmed: null, message: ''};
      // the button can hide a port of its row: a click where that port shows again only cancels
      if (portAt(off, intent.line, intent.col, c) && !portAt(state, intent.line, intent.col, c)) return [off, null];
      return update(off, intent, c);
    }
  }
  // the card's armed [x]: a click on its [confirm?] (the same move) dismisses; the mouse moving keeps it;
  // any other click disarms it and then acts, as a key does (state/update.ts)
  if (state.cardArmed) {
    const card = ctx.card;
    const hit = intent.type === 'click' && !state.popup && card && intent.line >= card.top && intent.line < card.top + card.rows
      ? cardTargetAt(card.lines, intent.line - card.top, intent.col) : null;
    const keeps = intent.type === 'hover'
      || (hit?.type === 'card' && hit.act === state.cardArmed.act && moveKey(hit.move) === state.cardArmed.move);
    if (!keeps) return update({...state, cardArmed: null, message: ''}, intent, c);
  }
  // A popup takes every intent first; a click acts on its buttons, and outside it closes help and alerts.
  if (state.popup && intent.type === 'click') {
    const hit = popupClick(state, c, c.columns ?? 80, intent.line, intent.col);
    if (hit === 'close') return [{...state, popup: null}, null];
    // a link in the popup's lines opens at once, as a link of the detail does
    if (hit?.type === 'open') return [state, {type: 'openUrl', url: hit.url}];
    return hit ? updatePopup(state, state.popup, hit, c) : [state, null];
  }
  if (intent.type === 'hover') return [hovered(state, intent.line, intent.col, c), null];
  // while the filter is typed, a click does nothing
  if (state.filterEditing) return [state, null];
  return click(state, intent.line, intent.col, c);
}

/** The CLOSED button at a list click (on the "more" line or the button line at the bottom of the section), or null. */
function closedButtonAt(state: PanelState, line: number, col: number, ctx: Context): ClosedButton | null {
  if (state.popup) return null;
  const {listTop, listRows, listWidth, detail: d} = ctx.layout;
  if (d && line >= d.top && col >= d.left) return null;
  const r = line - listTop;
  if (r < 0 || r >= listRows || col >= listWidth) return null;
  const target = ctx.rows[listScroll(state, ctx) + r];
  const parts = target?.kind === 'more' && target.buttons ? closedButtonParts(target.buttons, listWidth, 1 + moreText(target.hidden).length, closedMarksOf(state))
    : target?.kind === 'closedbar' ? closedButtonParts(target, listWidth, 0, closedMarksOf(state)) : [];
  return parts.find((p) => col >= p.from && col < p.to)?.id ?? null;
}

/** Whether a screen column falls on the [x] at the right end of a list row. */
function onDismiss(col: number, ctx: Context): boolean {
  const w = ctx.layout.listWidth;
  return col >= w - DISMISS_MARK.length && col < w;
}

/**
 * A click: on a tab name it shows that tab (and opens the detail from the wide
 * preview); on a list row it selects the row, and a second click acts on it,
 * as Enter does; elsewhere in the detail it does nothing.
 */
function click(state: PanelState, line: number, col: number, ctx: Context): [PanelState, Effect | null] {
  return clickHit(state, line, col, ctx)?.() ?? [state, null];
}

/** What a click at a pane line and column does, or null when it does nothing. */
type Hit = () => [PanelState, Effect | null];

/**
 * The one hit test: the action of a click at a pane line and column, or null
 * when a click there does nothing. The click runs it; the hover shape asks
 * only whether there is one (interactiveAt), so the two never disagree.
 */
function clickHit(state: PanelState, line: number, col: number, ctx: Context): Hit | null {
  if (state.popup) {
    // a popup's buttons act; a click outside that closes help or alerts is a dismiss, not a target
    const hit = popupClick(state, ctx, ctx.columns ?? 80, line, col);
    const popup = state.popup;
    return hit && hit !== 'close' ? () => update(state, {type: 'click', line, col}, ctx) : null;
  }
  const {listTop, listRows, listWidth, detail: d} = ctx.layout;
  const chip = ctx.chips?.find((c) => c.line === line && col >= c.from && col < c.to);
  if (chip) return () => update(state, chip.intent, ctx);
  // the top tabs, the panel's first line
  if (ctx.topTabs && line === 0) {
    const tab = segAt(topTabLine(state.screen, ctx.standupSummary, (ctx.columns ?? 80) - 2), col)?.screen;
    return tab && tab !== state.screen ? () => update(state, {type: 'screen', screen: tab}, ctx) : null;
  }
  const onDetail = d !== null && line >= d.top && col >= d.left;
  if (ctx.placed && onDetail) return detailHit(state, line, col, ctx);
  if (state.screen === 'standup') return standupHit(state, line, col, ctx);
  // the next move card, under the strip: its buttons act on its move
  const card = ctx.card;
  if (card && card.rows > 0 && line >= card.top && line < card.top + card.rows) {
    const intent = cardTargetAt(card.lines, line - card.top, col);
    return intent ? () => update(state, intent, ctx) : null;
  }
  if (state.screen === 'epics') return epicsHit(state, line, col, ctx);
  if (onDetail) return detailHit(state, line, col, ctx);
  const row = line - listTop;
  if (row < 0 || row >= listRows || col >= listWidth) return null;
  const idx = listScroll(state, ctx) + row;
  const target = ctx.rows[idx];
  // a plan approval question's option buttons, under its NEEDS YOU title
  if (target?.kind === 'choices') {
    const b = choiceRowButtons(ctx.lanes.get(target.key), target, listWidth, state.pending, state.outcomes).find((x) => col >= x.from && col < x.to);
    return b ? () => update(state, b.intent, ctx) : null;
  }
  // the open buttons of an item's files, under its title
  if (target?.kind === 'files') {
    const b = target.buttons.find((x) => col >= x.from && col < x.to);
    return b ? () => update(state, b.intent, ctx) : null;
  }
  // CLOSED's [dispose all worktrees] [remove some] [remove all] [configure], at the bottom right of the section: arm, then send
  const cb = closedButtonAt(state, line, col, ctx);
  if (cb) return () => closedButton(state, cb, ctx);
  // SERVERS: a click on its header folds or unfolds the section, as on NEEDS YOU's
  if (target?.kind === 'servershead') return () => sectionFold(state, 'servers', !state.serversOpen, ctx);
  // a section header's [collapse] [expand] fold or unfold every lane card of that section; NEEDS YOU's [address all] sends every item
  if (target?.kind === 'header') {
    const all = addressAllButton(target, listWidth);
    if (all && col >= all.from && col < all.to) return () => update(state, {type: 'addressAll'}, ctx);
    const b = groupButtons(target, listWidth).find((g) => col >= g.from && col < g.to);
    if (b) return () => foldGroup(state, target.section, b.open, ctx);
    // NEEDS YOU: a click on the header (▸ or ▾, its words) folds or unfolds the section
    return target.section === 'needs' ? () => sectionFold(state, 'needs', !state.needsOpen, ctx) : null;
  }
  if (!target || !isSelectable(target)) return null;
  return () => rowClick(state, target, idx, line, col, ctx);
}

/** The target of the detail at a pane line and column: control's, or the one open on the epics or the standup screen. */
function detailTarget(given: PanelState, line: number, col: number, ctx: Context): Target | null {
  const state = ctx.placed ? asDetail(given, ctx.placed).state : given;
  const lane = ctx.placed ?? selectedLane(state, ctx);
  if (!lane) return null;
  return targetAt({...state, tab: shownTab(state.tab, lane), boxNode: chosenNode(state, lane)}, {layout: ctx.layout, lane, report: ctx.report ?? null, ...(ctx.events !== undefined ? {events: ctx.events} : {}), ...(ctx.real ? {real: ctx.real} : {}), ...(ctx.now ? {now: ctx.now} : {}), ...(ctx.peers ? {peers: ctx.peers} : {}), ...(ctx.nodeFiles ? {nodeFiles: ctx.nodeFiles} : {}), ...(ctx.streams !== undefined ? {streams: ctx.streams} : {})}, line, col);
}

/** The piece of the server's detail at a pane line and column, or null. */
function serverSeg(state: PanelState, line: number, col: number, ctx: Context): Seg | null {
  const d = ctx.layout.detail;
  const s = ctx.server;
  if (!d || !s || line < d.top || line >= d.top + d.height || col < d.left || col >= d.left + d.width) return null;
  if (line === d.top + d.height - 1) return segAt(s.bar, col - d.left);
  const win = windowFor(s.lines.length, s.rows);
  const r = line - d.top;
  const top = state.mode === 'detail' ? Math.max(0, Math.min(state.detailScroll, win.max)) : 0;
  return r < win.rows ? segAt(s.lines[top + r], col - d.left) : null;
}

/** A click in the detail (or the wide preview): only its targets act (model/targets-cells.ts). */
function detailHit(state: PanelState, line: number, col: number, ctx: Context): Hit | null {
  if (ctx.server) {
    const act = serverSeg(state, line, col, ctx)?.server;
    return act ? () => update(state, {type: 'server', ...act}, ctx) : null;
  }
  const target = detailTarget(state, line, col, ctx);
  if (!target) return null;
  if (target.intent.type === 'tabTo' && (ctx.placed || state.mode === 'detail') && target.intent.tab === state.tab) return null;
  return () => update(state, target.intent, ctx);
}

/** The line of the epics screen at a pane line, or -1. */
function epicsLineAt(line: number, ctx: Context): number {
  const e = ctx.epics;
  if (!e) return -1;
  const win = windowFor(e.total, e.rows);
  const r = line - ctx.layout.listTop;
  return r < 0 || r >= win.rows ? -1 : Math.max(0, Math.min(e.top, win.max)) + r;
}

/** The piece of the epics screen at a pane line and column, or null. */
function epicsSeg(line: number, col: number, ctx: Context): Seg | null {
  return segAt(ctx.epicsDrawn?.[epicsLineAt(line, ctx)], col);
}

/** A click on the monitors above the table: what it does on the control screen. */
function monitorHit(state: PanelState, row: Row, idx: number, line: number, col: number, ctx: Context): Hit | null {
  const width = ctx.placed ? ctx.layout.listWidth : (ctx.columns ?? 80) - 2;
  if (col < 0 || col >= width) return null;
  if (row.kind === 'header') {
    const b = groupButtons(row, width).find((g) => col >= g.from && col < g.to);
    return b ? () => onMonitors(state, ctx, (s, c) => foldGroup(s, row.section, b.open, c)) : null;
  }
  return isSelectable(row) ? () => onMonitors(state, ctx, (s, c) => rowClick(s, row, idx, line, col, {...ctx, ...c, popup: ctx.popup, layout: {...ctx.layout, listWidth: width}})) : null;
}

/** A click on the epics screen: a row selects it (a second click acts as Enter), its marker folds or opens it, the number of a pull request (its line or the PRs column) opens it in the browser, [configure] opens the settings. */
function epicsHit(state: PanelState, line: number, col: number, ctx: Context): Hit | null {
  const idx = epicsLineAt(line, ctx);
  const monitor = ctx.epics?.monitors[idx];
  if (monitor) return monitorHit(state, monitor, idx, line, col, ctx);
  const at = epicsSeg(line, col, ctx);
  // [configure] in the table's first line: the settings of this screen
  if (at?.configure) return () => update(state, {type: 'epicsConfig'}, ctx);
  if (at?.item === undefined) return null;
  const index = at.item;
  if (at.fold !== undefined) return () => update(state, {type: 'epicsFold', index}, ctx);
  const url = at.open;
  return () => update(state, url ? {type: 'epicsPr', index, url} : {type: 'epicsItem', index}, ctx);
}

/** A click on the standup screen: a change selects it (a second click opens its lane), a heading or its marker folds or unfolds it, [copy] copies its day, #N opens the PR, the last line's buttons act. */
function standupHit(state: PanelState, line: number, col: number, ctx: Context): Hit | null {
  const s = ctx.standup;
  if (!s) return null;
  const {listTop} = ctx.layout;
  const width = ctx.placed ? ctx.layout.listWidth : (ctx.columns ?? 80) - 2;
  const height = ctx.placed ? ctx.layout.listRows : ctx.listHeight;
  if (height > 1 && line === listTop + height - 1) {
    const b = segAt(standupFooterLine(width), col);
    if (b?.slack) return () => update(state, {type: 'standupNote', all: true}, ctx);
    if (b?.foldAll !== undefined) { const open = b.foldAll; return () => update(state, {type: 'standupFoldAll', open}, ctx); }
    if (b?.keys) return () => update(state, {type: 'help'}, ctx);
    return null;
  }
  const r = line - listTop;
  const win = windowFor(s.total, s.rows);
  if (r < 0 || r >= win.rows) return null;
  const first = Math.max(0, Math.min(s.top ?? state.standupScroll, win.max));
  const at = segAt(standupScreen(ctx.standupSummary, width, state.standupCursor, state.standupCollapsed, s.error ?? '', standupShareable(ctx.standupSummary, ctx.lanes)).lines[first + r], col);
  if (at?.share !== undefined) { const index = at.share; return () => update(state, {type: 'standupShareItem', index}, ctx); }
  if (at?.copyDay) { const day = at.copyDay; return () => update(state, {type: 'standupCopyDay', day}, ctx); }
  if (at?.fold !== undefined && at.item !== undefined) { const index = at.item; return () => update(state, {type: 'standupFold', index}, ctx); }
  if (at?.open) { const url = at.open; return () => update(state, {type: 'open', url}, ctx); }
  if (at?.item !== undefined) { const index = at.item; return () => update(state, {type: 'standupItem', index}, ctx); }
  if (at?.archive) return () => update(state, {type: 'standupArchive'}, ctx);
  return null;
}

/** A click on a selectable list row: it selects the row; its caret, [start] and [x] act; a second click acts as Enter. */
function rowClick(state: PanelState, target: Row, idx: number, line: number, col: number, ctx: Context): [PanelState, Effect | null] {
  const {listWidth} = ctx.layout;
  const next = moveTo(state, ctx, idx);
  // the caret of a lane head folds or unfolds that lane
  if (target.kind === 'lane' && col < CARET_COLS) return update(next, {type: 'fold', open: null}, ctx);
  // the [stop] and x marks of a monitor row in its group: stop it, or ask to close it
  if (target.kind === 'lane' && target.lane.section === 'monitoring' && target.lane.monitor) {
    const marks = monitorLine(target.lane, target.folded, listWidth, '');
    if (col >= marks.stop && col < marks.stopTo) return update(next, {type: 'stopMonitor'}, ctx);
    if (col === marks.close) return update(next, {type: 'close'}, ctx);
  }
  // the x mark of an ingest row in its group ([stop] is in its detail view)
  if (target.kind === 'lane' && target.lane.section === 'ingestion' && target.lane.ingest) {
    const marks = ingestLine(target.lane, target.folded, listWidth);
    if (col === marks.close) return update(next, {type: 'close'}, ctx);
  }
  // the PR number of a PR row is a link: one plain click opens it, also on an unselected row
  if (target.kind === 'pr') {
    const link = prLinkCols(target.label);
    if (col >= link.from && col < link.to) return update(next, {type: 'open', url: target.url}, ctx);
  }
  // the pull request numbers of a lane head are links: one plain click opens one, also on an unselected row
  if (target.kind === 'lane' && !(target.lane.section === 'monitoring' && target.lane.monitor) && !(target.lane.section === 'ingestion' && target.lane.ingest)) {
    const changed = state.seen ? state.seen.get(target.key) !== laneSignature(target.lane) : false;
    const start = headButton(state, target, ctx)?.text;
    const url = segAt(laneHeadLine(target.lane, {folded: target.folded, width: listWidth, changed, start: start || undefined}), col)?.open;
    if (url) return update(next, {type: 'open', url}, ctx);
  }
  // the selected note's [delete] asks [confirm deletion?]; a click on that deletes the note
  if (target.kind === 'note' && state.cursorId === target.id && noteButtonAt(state, line, col, ctx) === target.id) return noteDelete(state, target);
  if (target.kind === 'server' && noteButtonAt(state, line, col, ctx) === target.id) return serverDelete(state, target);
  // the [close] and [restage] of a terminal act at once; [close] of a running one asks [confirm close?]
  if (target.kind === 'terminal') {
    const b = terminalLine(target, true, listWidth, state.noteArmed === target.id).buttons.find((x) => col >= x.from && col < x.to);
    if (b) return b.act === 'close' ? terminalClose({...next, noteArmed: state.noteArmed}, target) : terminalRestage(next, target);
  }
  // a port of a local server is a link: one plain click opens it, also on an unselected row
  const port = target.kind === 'server' ? portAt(state, line, col, ctx) : null;
  if (port) return [next, {type: 'openUrl', url: port, web: true}];
  // the [send] of a grouped need's line types it at once
  if (target.kind === 'prompt' && target.send && col >= SEND_COLS.from && col < SEND_COLS.to) return update(next, {type: 'activate'}, ctx);
  // the [x] of a NEEDS YOU title dismisses that entry at once, in the list and beside or above the detail; [start], left of it, starts it
  if (target.kind === 'title' && onDismiss(col, ctx)) return dismissOf(next, target, ctx);
  if (target.kind === 'title') {
    const len = itemButtons(target, state.pending, state.outcomes).find((b) => b.intent.type === 'start')?.text.length ?? 0;
    const end = listWidth - DISMISS_MARK.length - 1;
    if (col >= end - len && col < end) return startOf(next, target, null, ctx);
    // [focus], left of [start]: switch to the item's pane
    const focus = focusOf(target);
    if (focus && col >= end - len - 1 - FOCUS_MARK.length && col < end - len - 1) return [next, focus];
  }
  if (target.kind === 'lane') {
    const b = headButton(state, target, ctx);
    if (b && col >= b.from && col < b.to) return b.row ? laneActionPress({...next, noteArmed: state.noteArmed}, target) : startOf(next, target, target.lane, ctx);
  }
  // A second click on the selected row acts on it, as Enter does.
  return next.cursorId === state.cursorId ? update(next, {type: 'activate'}, ctx) : [next, null];
}

/** The button of a lane head as drawn: the selected row has the one of its section (model/lane-action.ts). */
function headButton(state: PanelState, row: LaneRow, ctx: Context): HeadButton | null {
  const selected = ctx.rows[cursorIndex(state, ctx.rows)]?.id === row.id;
  return laneHeadButton(row.lane, ctx.layout.listWidth, {selected, armed: state.noteArmed === laneArmKey(row)}, state.pending, state.outcomes);
}

/** The id of the selected note or server whose button ([delete], or armed [confirm deletion?]) is at a list click, or null. */
function noteButtonAt(state: PanelState, line: number, col: number, ctx: Context): string | null {
  if (state.popup) return null;
  const {listTop, listRows, listWidth, detail: d} = ctx.layout;
  if (d && line >= d.top && col >= d.left) return ctx.server && serverSeg(state, line, col, ctx)?.server?.act === 'delete' ? state.cursorId : null;
  const r = line - listTop;
  if (r < 0 || r >= listRows || col >= listWidth) return null;
  const target = ctx.rows[listScroll(state, ctx) + r];
  // a lane row: its [confirm?]
  if (target?.kind === 'lane') {
    const b = state.noteArmed === laneArmKey(target) ? headButton(state, target, ctx) : null;
    return b?.row && col >= b.from && col < b.to ? laneArmKey(target) : null;
  }
  // a terminal: its [confirm close?]
  if (target?.kind === 'terminal') {
    const b = state.noteArmed === target.id ? terminalLine(target, true, listWidth, true).buttons.find((x) => x.act === 'close') : undefined;
    return b && col >= b.from && col < b.to ? target.id : null;
  }
  // a server's row has its button only while it asks
  if (target?.kind === 'server') {
    const cols = serverConfirmCols(listWidth);
    return target.id === state.cursorId && state.noteArmed === target.id && col >= cols.from && col < cols.to ? target.id : null;
  }
  if (target?.kind !== 'note' || target.id !== state.cursorId) return null;
  const b = noteButton(state.noteArmed === target.id, listWidth);
  return col >= b.from && col < b.to ? target.id : null;
}

/** The link of the port of a local server at a line and column of the control screen's list, or null. */
function portAt(state: PanelState, line: number, col: number, ctx: Context): string | null {
  const {listTop, listRows, listWidth, detail: d} = ctx.layout;
  const r = line - listTop;
  if (state.popup || state.screen !== 'control' || r < 0 || r >= listRows || col >= listWidth || (d && line >= d.top && col >= d.left)) return null;
  const row = ctx.rows[listScroll(state, ctx) + r];
  return row?.kind === 'server' ? segAt(serverRowLine(row, false, listWidth, state.noteArmed === row.id).line, col)?.open ?? null : null;
}

/** True when a click at a pane line and column acts on something: the pointer shape there is 'pointer'. */
export function interactiveAt(state: PanelState, line: number, col: number, ctx: Context): boolean {
  return clickHit(state, line, col, ctx) !== null;
}

/** The state after the mouse pointer moved to a pane line and column: the PR hover style and the pointer shape. */
function hovered(state: PanelState, line: number, col: number, ctx: Context): PanelState {
  const hoverId = state.popup ? null : hoverAt(state, line, col, ctx);
  const hoverLink = state.popup ? popupLinkAt(state, ctx, ctx.columns ?? 80, line, col) : linkAt(state, line, col, ctx);
  const pointer: PointerShape = interactiveAt(state, line, col, ctx) ? 'pointer' : 'default';
  return hoverId === state.hoverId && hoverLink === state.hoverLink && pointer === state.pointer ? state : {...state, hoverId, hoverLink, pointer};
}

/** The target of the detail link, or of the pull request of the epics screen (a segment with `open`), at a pane line and column, or null. */
function linkAt(state: PanelState, line: number, col: number, ctx: Context): string | null {
  const d = ctx.layout.detail;
  const onDetail = d !== null && line >= d.top && col >= d.left;
  // the number of a pull request on the epics screen
  if (state.screen === 'epics' && !(ctx.placed && onDetail)) return epicsSeg(line, col, ctx)?.open ?? null;
  // a port of a server in the list
  if (!onDetail) return portAt(state, line, col, ctx);
  if (ctx.server) return serverSeg(state, line, col, ctx)?.open ?? null;
  const target = detailTarget(state, line, col, ctx);
  return target?.intent.type === 'open' ? target.intent.url : null;
}

/** The id of the PR row at a list line and column, or null: the hover style shows on that row only. */
function hoverAt(state: PanelState, line: number, col: number, ctx: Context): string | null {
  const {listTop, listRows, listWidth} = ctx.layout;
  const at = line - listTop;
  if (state.screen === 'epics' || at < 0 || at >= listRows || col < 0 || col >= listWidth) return null;
  const row = ctx.rows[listScroll(state, ctx) + at];
  return row?.kind === 'pr' ? row.id : null;
}
