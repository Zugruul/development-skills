// Everything update() needs besides the state, from the state and the inputs
// that do not live in it (snapshot, pane size). One function, used by the
// store on each intent and by the render, so both see the same rows, alerts,
// list height and scroll extents.

import {alertLines, alertsFor} from '../model/alerts.js';
import {laneKey, messageLines} from '../model/derive.js';
import {detailLines, reportView} from '../model/detail-lines.js';
import {selectedNode} from '../model/flow.js';
import type {RenderedHeading} from '../model/markdown-cells.js';
import type {ReportDoc} from '../model/report-doc.js';
import {detailBodyRows, panelLayout, POPUP_FIXED_ROWS, popupInnerRows, popupTextWidth, splitWidth} from '../model/layout.js';
import {alertsPopupLines, answerLines, helpLines, setupLines} from '../model/popup-lines.js';
import {monitorRows, type Row} from '../model/rows.js';
import {ID_SEP, isFoldedNeeds, isSelectable, laneMatches, rowLaneKey} from '../model/row-model.js';
import {statsLines} from '../model/stats-cells.js';
import {answerRows, footerChips, popupChoiceRows, type LinesExtent} from '../model/targets-cells.js';
import {roundsPopup, whyLines} from '../model/flow-cells.js';
import type {Lane, ViewSnapshot} from '../model/types.js';
import {NO_FILES, type NodeFile} from '../model/node-file.js';
import {platform} from '../platform/index.js';
import {standupBlockIds, standupItems, standupShareable} from '../model/standup-summary.js';
import {keepStop} from '../model/scroll.js';
import {standupScreen} from '../model/standup-summary-cells.js';
import {notePopupLines} from '../model/popup-lines.js';
import {colorLevel, lookKey, lookLines, setDrawLook} from '../model/look-cells.js';
import {keepLast} from '../model/keep.js';
import {asDetail, inPlaceLane} from './in-place.js';
import {epicsFocus} from './epics.js';
import {chosenNode, cursorIndex, isTextPopup, NO_EXTENT, selectedLane, SETUP_TARGET, AFK_OFF_TARGET, setupOff, type Extent, type PanelState} from './update.js';
import {currentMove, currentMoveAt, handKey, keyActsOnEpics, KIND_TEST, moveButtons, moveId, moveKey, moves as movesOf, workingLanes, type Move, type NextKind} from '../model/next-move.js';
import {ADDRESS_ALL_TARGET, alsoOf, CARD_FULL_ROWS, cardLines, cardRows, reasonRows, sideExtraRows, type CardLine} from '../model/next-move-cells.js';
import {addressCount} from '../model/address-all.js';
import {afkInColumn, afkLayout, afkSide, afkSideRows, withAfkCard} from '../model/afk-card-cells.js';
import {afkDigest, afkTargets} from '../model/afk.js';
import type {ReasonLink} from '../model/reason.js';
import {epicCursorIndex, epicsScreen, monitorItemId, openFirst, type EpicFolds, type EpicMonitorItem, type EpicTask} from '../model/epics.js';
import {markedLabel} from '../model/targets.js';
import {buttonOff} from '../model/button-state.js';
import {epicsConfigLines, epicsLines, type SetupButton} from '../model/epics-cells.js';
import type {Line} from '../model/lines.js';
import type {TabData} from '../model/data-tab.js';
import {shownTab} from './intent.js';
import {INK_MAP, type Context, type ServerPart} from './hit.js';
import {serverCursor} from './servers.js';
import {serverDetail} from '../model/servers-cells.js';
import type {DetailBox} from '../model/geometry.js';

export interface Inputs {
  readonly snap: ViewSnapshot;
  readonly lanes: ReadonlyMap<string, Lane>;
  readonly columns: number;
  readonly paneRows: number;
  readonly listWidth: number;
  /** The report tab's shown file as read (source/report-reader.ts). */
  readonly report?: ReportDoc | null;
  readonly rowsFor: (key: {snap: ViewSnapshot; flipped: ReadonlySet<string>; allClosed: boolean; filter: string; width: number; needsOpen?: boolean; serversOpen?: boolean}) => readonly Row[];
  /** Real paths for the approval banner (source/real-paths.ts), resolved once per snapshot. */
  readonly real?: ReadonlyMap<string, string>;
  /** The references of the moves' reasons that exist, with their links (source/reason-links.ts). */
  readonly links?: ReadonlyMap<string, ReasonLink>;
  /** The notification log as read (the observability tab's events sub-tab; source/report-reader.ts readTail). */
  readonly events?: ReportDoc | null;
  /** The data tab: the streams of the monitor as read (source/lane-streams.ts). */
  readonly streams?: TabData | null | undefined;
  /** The files of a graph node (source/node-files.ts); none without it. */
  readonly filesOf?: (lane: Lane, node: string) => readonly NodeFile[];
}

/** The next move card as drawn: its first pane line, its rows and its lines. */
export interface CardDrawn {
  readonly top: number;
  readonly rows: number;
  readonly lines: readonly CardLine[];
}

export interface FullContext extends Context {
  readonly card: CardDrawn;
  readonly statusLine: number;
  /** The status line's chips that do nothing now (chipsOff). */
  readonly chipsOff: string;
  /** [f focus] of the status line with the mark of its last press, on the epics screen; else ''. */
  readonly focusChip: string;
  /** Every alert (the footer folds them; the "!" popup shows all). */
  readonly alertsAll: readonly string[];
  /** The footer's alert lines. */
  readonly alerts: readonly string[];
  /** The state and the lane that the detail view draws: the lane whose details are open on the epics or the standup screen, else control's. */
  readonly detailState: PanelState;
  readonly detailLane: Lane | null;
  /** The selected monitor row of the epics screen, by its row id. */
  readonly epicsMonitor: string | null;
  /** The lane under the cursor: detailLane, but on the epics screen with no details open its selected monitor. The data pane follows it. */
  readonly cursorLane: Lane | null;
  /** The monitor whose data tab is on screen (the details, or the wide preview): only then are its streams read. */
  readonly dataLane: Lane | null;
}

/** The panel pane's own Herdr tab (Herdr sets it in a pane): its orchestrator gets a CLOSED request first. */
const panelTab = (): string => platform().env('HERDR_TAB_ID') ?? '';

/** Footer rows: divider, alert lines, message (every line it wraps to), status. */
export function footerRows(alerts: readonly string[], messageRows = 1): number {
  return 2 + alerts.length + messageRows;
}

/** Rows of the footer message: the filter editor takes 1; a long message wraps (model/derive.ts messageLines). */
export function messageRowsOf(state: {readonly message: string; readonly filterEditing: boolean}, width: number): number {
  return state.filterEditing ? 1 : messageLines(state.message, width).length;
}

/** A pane this tall or taller shows the overview strip (m); a shorter one keeps every row for the list. */
export const STRIP_MIN_ROWS = 10;

/** Rows of the overview strip above the list: 1 while it is on, the control or the epics screen shows and the pane is tall enough, else 0. */
export function stripRows(state: PanelState, paneRows: number): number {
  return state.strip && state.screen !== 'standup' && paneRows >= STRIP_MIN_ROWS ? 1 : 0;
}

/** Rows of the top tabs (control │ epics │ standup): the panel's first line, on every screen. */
export const TOP_TAB_ROWS = 1;

/** The open lanes and the rows of the epics screen, kept: a move of its cursor changes neither. */
const openLanes = keepLast(2, openFirst);
const epicsView = keepLast(2, epicsScreen);

/** The count of the card's [N address all], once per snapshot: a key press does not read every lane again. */
const addressable = keepLast(2, (snap: ViewSnapshot, lanes: ReadonlyMap<string, Lane>) => addressCount(snap.needs, lanes.values()));

/** The rows of the monitors above the table, and what the cursor stops at there; kept too. */
const epicsMonitors = keepLast(2, (snap: ViewSnapshot, lanes: ReadonlyMap<string, Lane>, flipped: ReadonlySet<string>, filter: string, width: number) => {
  const rows = monitorRows(snap, {flipped, allClosed: false, filter, width});
  const above = rows.flatMap((row, line): {line: number; item: EpicMonitorItem}[] => {
    const lane = isSelectable(row) ? lanes.get(rowLaneKey(row) ?? '') : undefined;
    return lane ? [{line, item: {kind: 'monitor', id: monitorItemId(row.id), row, lane}}] : [];
  });
  return {rows, above};
});

/** The epics screen of a state: its rows, and the lines they take at `width` (the monitors, whose lines ui/EpicsView.tsx draws from their rows, an empty line, the table); for other folds, the whole screen. */
function epicsLayout(state: PanelState, inp: Inputs, width: number) {
  const lanes = openLanes(inp.snap.lanes);
  const read = inp.snap.epics;
  const off = setupOff(state, {lanes: inp.lanes, panelTab: panelTab(), ...(inp.snap.repos ? {repos: inp.snap.repos} : {})});
  const setup: SetupButton = {text: markedLabel('set up epics', [SETUP_TARGET], state.pending, state.outcomes), off: off !== '', note: off};
  const lay = (folds: EpicFolds, cursor: PanelState['epicsCursor'] | 'none', cols: number) => {
    const view = epicsView(read, lanes, folds, state.filter, inp.snap.now, state.epicsConfig);
    const {rows: monitors, above} = epicsMonitors(inp.snap, lanes, state.flipped, state.filter, cols);
    const items = [...above.map((a) => a.item), ...view.items];
    const table = epicsLines(view, cols, cursor === 'none' ? -1 : epicCursorIndex(items, cursor) - above.length, inp.snap.now, setup, state.epicsConfig);
    const top = monitors.length ? monitors.length + 1 : 0;
    const lines = [...Array.from({length: top}, (): Line => []), ...table.lines.map((l): Line => l.map((s) => (s.item === undefined ? s : {...s, item: s.item + above.length})))];
    const own = above.map((a) => a.line);
    return {items, tasks: view.tasks, monitors, lines, itemLines: [...own, ...table.itemLines.map((l) => l + top)], itemLast: [...own, ...table.itemLast.map((l) => l + top)], total: lines.length};
  };
  return {...lay(state.epicsFolds, state.epicsCursor, width), relayout: (folds: EpicFolds) => lay(folds, 'none', inp.columns - 2)};
}

/** The filter of the epics screen for its card and its alerts: the tasks that the screen shows (also by the name of their epic or initiative), and the lanes that control finds. */
function epicsFilter(tasks: readonly EpicTask[], filter: string): (l: Lane) => boolean {
  const keys = new Set(tasks.map((t) => t.key));
  return (l) => (l.section !== 'closed' && keys.has(laneKey(l))) || laneMatches(l, filter);
}

let built = 0;
/** How many contexts were built since the start (tests: a burst of input builds few). */
export const contextBuilds = (): number => built;

/** The status line's chips that do nothing now, as words: on the standup screen the filter and every kind; else each kind that no item or lane is of (state/update.ts nextKind, state/epics.ts). */
function chipsOff(state: PanelState, rows: readonly Row[], moves: readonly Move[], epics: {readonly tasks: readonly EpicTask[]; readonly monitors: readonly Row[]} | null): string {
  const kinds: readonly NextKind[] = ['needs', 'blocked', 'failed', 'done'];
  if (state.screen === 'standup') return ['filter', ...kinds].join(' ');
  const lanes = [...(epics?.tasks ?? []).flatMap((t) => t.lane ?? []), ...(epics?.monitors ?? rows).flatMap((r) => (r.kind === 'lane' ? [r.lane] : []))];
  // on the epics screen, and while NEEDS YOU is folded, n steps the card
  const onCard = epics !== null || rows.some(isFoldedNeeds);
  return kinds.filter((k) => !(k === 'needs' && onCard ? moves.some((m) => m.tier === 1) : lanes.some(KIND_TEST[k]))).join(' ');
}

export function contextFor(state: PanelState, inp: Inputs): FullContext {
  built += 1;
  // the details open on the epics or the standup screen: the list of that screen gets the place of control's list
  const placed = inPlaceLane(state, inp.lanes);
  const screenWidth = placed ? splitWidth(inp.columns).list : inp.columns - 2;
  // the Look this state draws with: a hit test measures the lines the screen shows (model/look-cells.ts)
  setDrawLook(state.look, colorLevel());
  const rows = inp.rowsFor({snap: inp.snap, flipped: state.flipped, allClosed: state.allClosed, filter: state.filter, width: inp.listWidth, needsOpen: state.needsOpen, serversOpen: state.serversOpen});
  // the epics screen: its rows and lines; the card follows its cursor, never the hidden one of control
  const epics = state.screen === 'epics' ? epicsLayout(state, inp, screenWidth) : null;
  const shows = epics && state.filter ? epicsFilter(epics.tasks, state.filter) : undefined;
  const alertsAll = alertsFor(inp.snap, rows, state.filter, shows);
  const alerts = alertLines(alertsAll);
  const strip = stripRows(state, inp.paneRows);
  // the next move card under the strip (model/next-move.ts): its moves from the snapshot, never from the rows
  const moves = shows ? movesOf(inp.snap, '').filter((m) => m.lane !== null && shows(m.lane)) : movesOf(inp.snap, state.filter);
  const cursorRow = rows[cursorIndex(state, rows)];
  const item = epics?.items[epicCursorIndex(epics.items, state.epicsCursor)];
  const focus = epicsFocus(placed, item);
  const taskRow: Row | undefined = focus?.lane ? {kind: 'lane', id: `L${focus.key}`, key: focus.key, lane: focus.lane, folded: true} : undefined;
  // a task with no lane data yet: every key stops there (state/epics.ts actOn), so no button shows one
  const noData = focus !== undefined && !focus.lane;
  const index = epics ? currentMoveAt(moves, focus?.key ?? null, state.cardMove) : currentMove(moves, cursorRow, state.cardMove);
  const current = moves[index];
  const key = current ? handKey(current) : null;
  const shownMove: Move | undefined = current && key && state.handed.has(key) ? {...current, handed: true} : current;
  const buttonsOf = (move: Move): ReturnType<typeof moveButtons> => moveButtons(move, {row: cursorRow, pending: state.pending, outcomes: state.outcomes, real: inp.real ?? new Map<string, string>(), handed: state.handed,
    ...(epics ? {keyActs: (key, m, prUrl) => !noData && keyActsOnEpics(key, taskRow, m, prUrl)} : {}),
    armed: state.cardArmed?.move === moveKey(move.ref) ? state.cardArmed.act : undefined});
  const buttons = shownMove ? buttonsOf(shownMove) : [];
  // the AFK card (model/afk-card-cells.ts): in the right column of the next move card while AFK is on
  const repos = inp.snap.repos;
  const afkNames = afkTargets([...inp.lanes.values()], panelTab(), repos);
  const afkOn = afkNames.length > 0;
  const digest = afkDigest([...inp.lanes.values()], afkNames, repos);
  const cardW = inp.columns - 2;
  const baseH = cardRows(state, inp.paneRows, moves.length > 0, moves.filter((m) => m.tier === 1).length >= 2, shownMove ? reasonRows(shownMove, inp.links, buttons, cardW, inp.paneRows, moves.length) : 1);
  const inColumn = baseH > 0 && inp.paneRows >= CARD_FULL_ROWS && afkInColumn(afkOn, cardW);
  const extra = inColumn ? Math.max(0, ...moves.map((m, i) => (i === index && shownMove ? sideExtraRows(shownMove, inp.links, buttons, cardW, inp.paneRows, moves.length) : sideExtraRows(m, inp.links, buttonsOf(m), cardW, inp.paneRows, moves.length)))) : 0;
  const afk = afkLayout(afkOn, cardW, baseH, inColumn ? afkSideRows(baseH, moves.length, moves.some((m) => moveId(m) !== null), extra) : 0, digest);
  const afkOffGrey = state.pending.has(AFK_OFF_TARGET) || state.handed.has(AFK_OFF_TARGET);
  const cardH = afk.rows;
  const listHeight = Math.max(3, inp.paneRows - footerRows(alerts, messageRowsOf(state, inp.columns - 2)) - strip - cardH - TOP_TAB_ROWS);
  // the list (and the detail beside or under it) starts below the top tabs, the strip and the card: clicks follow listTop
  // a server under the cursor: its detail beside the list, else on the whole pane (never under a cut list)
  const serverRow = state.screen === 'control' && cursorRow?.kind === 'server' ? cursorRow : null;
  const layout = panelLayout(inp.columns, listHeight, placed ? 'detail' : state.mode, TOP_TAB_ROWS + strip + cardH, state.zoom || serverRow !== null);
  const server = serverRow && layout.detail ? serverPart(state, serverRow, layout.detail) : null;
  const rowsWith = (flipped: ReadonlySet<string>): readonly Row[] => inp.rowsFor({snap: inp.snap, flipped, allClosed: state.allClosed, filter: state.filter, width: inp.listWidth, needsOpen: state.needsOpen, serversOpen: state.serversOpen});
  let card: CardDrawn = {top: TOP_TAB_ROWS + strip, rows: cardH, lines: cardH ? cardLines({moves: shownMove ? moves.map((x, i) => (i === index ? shownMove : x)) : moves, index, now: inp.snap.now, filter: state.filter, working: workingLanes(inp.snap), also: alsoOf(moves, index), addressCount: addressable(inp.snap, inp.lanes), addressAll: (label: string) => markedLabel(label, [ADDRESS_ALL_TARGET], state.pending, state.outcomes), ...(inp.links ? {links: inp.links} : {}),
    buttons, ...(afk.place === 'side' ? {side: afkSide(afkOffGrey, digest)} : {})}, afk.mainWidth, afk.place === 'side' ? afk.rows : baseH) : []};
  if (afk.place !== 'none') card = {...card, lines: withAfkCard(card.lines, afk, cardW, afkOffGrey, digest)};
  const su = inp.snap.standup;
  const screenHeight = placed ? Math.max(1, layout.listRows) : listHeight;
  const suRows = Math.max(1, screenHeight - 1);
  const top = (scroll: number, at: number, l: {readonly itemLines: readonly number[]; readonly itemLast: readonly number[]}, total: number, rows: number): number =>
    (placed && at >= 0 ? keepStop(scroll, at, l.itemLines, l.itemLast, total, rows) : scroll);
  // the standup screen: its lines above its own last line (the legend and buttons). Laid out only when
  // something reads it: on another screen no key, click or draw pays for it
  const standupPart = (): NonNullable<Context['standup']> => {
    const shareable = standupShareable(su, inp.lanes);
    const screen = standupScreen(su, screenWidth, state.standupCursor, state.standupCollapsed, inp.snap.standupError ?? '', shareable);
    return {items: standupItems(su, state.standupCollapsed), blockIds: standupBlockIds(su), ...(su ? {summary: su} : {}),
    relayout: (collapsed: ReadonlySet<string>) => {
      const other = standupScreen(su, inp.columns - 2, -1, collapsed, '', shareable);
      return {itemLines: other.itemLines, itemLast: other.itemLast, total: other.lines.length};
    },
    itemLines: screen.itemLines, itemLast: screen.itemLast, total: screen.lines.length, rows: suRows, fullRows: Math.max(1, listHeight - 1), top: top(state.standupScroll, state.standupCursor, screen, screen.lines.length, suRows), roots: su?.roots ?? [], ready: su !== undefined,
    ...(inp.snap.standupError ? {error: inp.snap.standupError} : {})};
  };
  // no card drawn (m hides it, a short pane): the folded NEEDS YOU header names the current item, never "on the card above"
  const needsItem = cardH === 0 && state.screen === 'control' ? (current?.tier === 1 ? current : moves.find((m) => m.tier === 1))?.name : undefined;
  const shownRows = needsItem === undefined ? rows : rows.map((r): Row => (r.kind === 'header' && r.needs === 'folded' ? {...r, item: needsItem} : r));
  const base: Context = {rows: shownRows, lanes: inp.lanes, listHeight, moves, rowsWith, card, cardHeight: cardH, detail: NO_EXTENT, popup: NO_EXTENT, layout, map: INK_MAP, panelTab: panelTab(), ...(inp.snap.repos ? {repos: inp.snap.repos} : {})};
  const own = placed ? asDetail(state, placed) : null;
  const lane = placed ?? selectedLane(state, base);
  const tab = shownTab(state.tab, lane);
  const seen = {...(own?.state ?? state), tab};
  // the graph tab (detail or wide preview): the selected node's files, for its Node box and P H R J U F T L
  const shownNode = lane && tab === 'graph' && layout.detail ? selectedNode(lane, chosenNode(state, lane))?.node : undefined;
  const nodeFiles = lane && shownNode && inp.filesOf ? inp.filesOf(lane, shownNode) : NO_FILES;
  let detail: Extent = server ? {total: server.lines.length, rows: server.rows} : NO_EXTENT;
  let headings: readonly RenderedHeading[] = [];
  const report = inp.report ?? null;
  if (seen.mode === 'detail' && lane && layout.detail) {
    const d = layout.detail;
    const real = inp.real ?? new Map<string, string>();
    if (tab === 'report') {
      const view = reportView(lane, d.width, state.fileCursor, report, {real, pending: state.pending, outcomes: state.outcomes, mermaidSource: state.mermaidSource, now: inp.snap.now});
      headings = view.headings;
      detail = {total: view.lines.length, rows: detailBodyRows(d.height)};
    } else {
      // counted when something reads it: a click on the list never pays for the details it leaves
      detail = lazyTotal(() => detailLines(lane, tab, inp.snap.now, d.width, 0, {graphView: state.graphView, mapLayout: state.mapLayout, peers: inp.snap.lanes,
        real, pending: state.pending, outcomes: state.outcomes, height: detailBodyRows(d.height), station: state.station, graphNode: chosenNode(state, lane), board: state.board,
        obsTab: state.obsTab, auditFilter: state.auditFilter, events: inp.events ?? null, files: nodeFiles, streams: inp.streams, dataWindowMs: state.dataWindowMs}).length, detailBodyRows(d.height));
    }
  }
  let popup: LinesExtent = NO_EXTENT;
  const p = state.popup;
  const tw = popupTextWidth(inp.columns);
  const inner = popupInnerRows(listHeight);
  if (isTextPopup(p)) {
    const pl = p.kind === 'answer' ? inp.lanes.get(p.key) : undefined;
    const lines = p.kind === 'setup' ? setupLines(tw) : pl ? answerLines(pl, p.ref, tw) : [];
    const space = answerRows(p, inner, popupChoiceRows(p, inp.lanes, inp.real, inp.columns).length, tw);
    popup = {total: lines.length, lines, rows: space.question, draftMax: space.draftMax};
  } else if (p?.kind === 'help') {
    const lines = helpLines(tw);
    popup = {total: lines.length, lines, rows: inner - POPUP_FIXED_ROWS.help};
  } else if (p?.kind === 'outline') {
    popup = {total: headings.length, rows: inner - POPUP_FIXED_ROWS.outline};
  } else if (p?.kind === 'alerts') {
    const lines = alertsPopupLines(alertsAll, state.message, tw);
    popup = {total: lines.length, lines, rows: inner - POPUP_FIXED_ROWS.alerts};
  } else if (p?.kind === 'stats') {
    const lines = statsLines(inp.snap, tw);
    popup = {total: lines.length, lines, rows: inner - POPUP_FIXED_ROWS.stats};
  } else if (p?.kind === 'why') {
    const pl = inp.lanes.get(p.key);
    const lines = pl ? whyLines(pl, tw) : [];
    popup = {total: lines.length, lines, rows: inner - POPUP_FIXED_ROWS.why};
  } else if (p?.kind === 'note') {
    const lines = notePopupLines(p.text, tw);
    popup = {total: lines.length, lines, rows: inner - POPUP_FIXED_ROWS.note};
  } else if (p?.kind === 'rounds') {
    const pl = inp.lanes.get(p.key);
    const lines = pl ? roundsPopup(pl, inp.snap.now, p.station, tw).lines : [];
    popup = {total: lines.length, lines, rows: inner - POPUP_FIXED_ROWS.rounds};
  } else if (p?.kind === 'files') {
    popup = {total: p.buttons.length, rows: inner - POPUP_FIXED_ROWS.files};
  } else if (p?.kind === 'look') {
    const lines = lookLines(state.look, p.cursor, tw);
    popup = {total: lines.length, lines, rows: inner - POPUP_FIXED_ROWS.look};
  } else if (p?.kind === 'epicsConfig') {
    const {lines} = epicsConfigLines(state.epicsConfig, p.cursor, tw);
    popup = {total: lines.length, lines, rows: inner - POPUP_FIXED_ROWS.epicsConfig};
  }
  const statusLine = inp.paneRows - 1;
  const focusOff = epics !== null && buttonOff({act: 'focus', lane: focus?.lane ?? null}) !== '';
  const off = `${chipsOff(state, rows, moves, epics)}${focusOff ? ' focus' : ''}`;
  const focusChip = epics ? markedLabel('f focus', focus ? [`focus:${focus.key}`] : [], state.pending, state.outcomes) : '';
  const chips = footerChips(state, {alerts, alertsAll, statusLine}, inp.snap, inp.columns - 2, focusChip);
  return withStandup({...base, ...(epics ? {epics: {...epics, rows: screenHeight, fullRows: listHeight, top: top(state.epicsScroll, epicCursorIndex(epics.items, state.epicsCursor), epics, epics.total, screenHeight)}, epicsDrawn: epics.lines} : {}), card, detail, popup, alertsAll, alerts, detailState: seen, detailLane: lane, epicsMonitor: item?.kind === 'monitor' ? item.row.id : null, cursorLane: !placed && item?.kind === 'monitor' ? item.lane : lane,
    dataLane: tab === 'data' && layout.detail && (placed || state.screen === 'control') ? lane : null, streams: inp.streams, ...(placed ? {placed} : {}), ...(server ? {server, serverLines: server} : {}), columns: inp.columns, statusLine, chips, chipsOff: off, focusChip, topTabs: true, ...(su ? {standupSummary: su} : {}), needs: inp.snap.needs, now: inp.snap.now, nodeFiles, peers: inp.snap.lanes, report, headings, ...(inp.real ? {real: inp.real} : {}), ...(inp.events !== undefined ? {events: inp.events} : {})}, standupPart);
}

/** The detail of the selected server as drawn: its lines, the rows they have, and where its cursor stops. */
function serverPart(state: PanelState, row: Extract<Row, {kind: 'server'}>, d: DetailBox): ServerPart {
  const open = state.mode === 'detail';
  const lead = `${row.id}${ID_SEP}tick`;
  const busy = new Set([...state.pending.keys()].filter((k) => k.startsWith(lead)).map((k) => Number(k.slice(lead.length))));
  return {...serverDetail({server: row.server, state: row.state, done: row.done, total: row.total, width: d.width, cursor: open ? serverCursor(state, row) : -1,
    place: !open ? 'preview' : d.left > 0 ? 'beside' : 'whole', armed: state.noteArmed === row.id, busy}), rows: Math.max(1, d.height - 1)};
}

/** An extent whose total is counted on the first read, and kept. */
function lazyTotal(count: () => number, rows: number): Extent {
  let total: number | null = null;
  return {get total() { return (total ??= count()); }, rows};
}

/** The context with its standup part made on the first read, and kept. */
function withStandup(ctx: FullContext, make: () => NonNullable<Context['standup']>): FullContext {
  let part: NonNullable<Context['standup']> | null = null;
  return Object.defineProperty(ctx, 'standup', {enumerable: true, configurable: true, get: () => (part ??= make())});
}

/** How many contexts a cache keeps: the shown state, the one drawn before its details, and the one before. */
const CONTEXTS_KEPT = 3;

/**
 * contextFor for one panel, with its last results kept: the store asks for the context of the state that
 * the render has just drawn, so an input builds one context, not two. Inputs are compared field by field
 * (the App makes a new object on each render), with the Look the lines are drawn with.
 */
export function createContextCache(): (state: PanelState, inp: Inputs) => FullContext {
  let kept: {readonly state: PanelState; readonly inp: Inputs; readonly look: unknown; readonly out: FullContext}[] = [];
  return (state, inp) => {
    setDrawLook(state.look, colorLevel());
    const look = lookKey();
    const hit = kept.find((k) => k.state === state && k.look === look && sameInputs(k.inp, inp));
    if (hit) return hit.out;
    const out = contextFor(state, inp);
    kept = [{state, inp, look, out}, ...kept].slice(0, CONTEXTS_KEPT);
    return out;
  };
}

function sameInputs(a: Inputs, b: Inputs): boolean {
  const keys = Object.keys(a) as (keyof Inputs)[];
  return keys.length === Object.keys(b).length && keys.every((k) => k in b && Object.is(a[k], b[k]));
}

