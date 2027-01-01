// The panel's state and its one transition function. Pure: no I/O, no clock.
// Side effects (focus an agent, open a URL, send an answer) come back as an
// Effect value; the app runs it and reports the outcome with a message.
// This is the data part (panel/module-kinds.txt): a click or a hover at a terminal line and column is
// the Ink panel's (state/hit.ts maps it to the same transitions); where a transition needs the drawing
// of the graph tab's map, it asks ctx.map.

import {markText} from '../model/lifecycle.js';
import {laneKey, shortTitle} from '../model/derive.js';
import {closableMonitor} from '../model/monitor.js';
import {closableIngest} from '../model/ingest.js';
import {boardAct, laneNamed, NO_BOARD_UI, type BoardAct, type BoardUi} from '../model/ingest-board.js';
import {answerable, findRequest, openRequests, PANE_ONLY, refKey, type AnswerRef, type RequestRef} from '../model/requests.js';
import {closedAvailable, foldSectionOf, ID_SEP, isFoldedNeeds, isSelectable, NEEDS_HEADER_ID, rowLaneKey, SERVERS_HEADER_ID, type ClosedButton, type ClosedMarks, type Dismiss, type FoldSection, type Row} from '../model/row-model.js';
import {closedMessage, closedWhat, MESSAGE_MAX, missingCloseId, type ClosedRequest} from '../model/closed-message.js';
import {closedTargets} from '../model/closed-target.js';
import {alertFixKey, alertFixMessage, alertWhyText} from '../model/alert-why.js';
import {checkFailed, checkFailedWhy, checkFixKey, checkFixMessage} from '../model/monitor-check.js';
import type {PanelLayout} from '../model/geometry.js';
import type {MapLayout} from '../source/ui-state.js';
import {flowFor, selectedNode, stationAt, type GraphView} from '../model/flow.js';
import {laneNext} from '../model/lane-next.js';
import {handTarget, laneNeedsStart, needsTarget, reportFiles, type Button} from '../model/targets.js';
import {PANE_LINK, type Heading} from '../model/markdown.js';
import type {ReportDoc} from '../model/report-doc.js';
import {approvalBanners, approvalOf, isRequestChanges, planHtml} from '../model/approval.js';
import {addressAllMessage, itemKey, startMessage, type StartItem} from '../model/start-message.js';
import {addressedHow, addressedKey, type Addressed} from '../model/addressed.js';
import {fileButtonList, fileTarget} from '../model/file-refs.js';
import {buttonOff, NO_ORCHESTRATOR} from '../model/button-state.js';
import {cardDismiss, cardOff, currentMove, filesTarget, handOver, keyActsOnMove, KIND_NONE, KIND_WORD, kindLine, handKey, moveFiles, moveKey, moveLaneKey, movePrUrl, moveRowId, moveTitleRow, nextOfKind, unfolded, type CardAct, type Move} from '../model/next-move.js';
import {clampScroll as clampWindow, keepStop, windowFor} from '../model/scroll.js';
import type {Lane, OrchestratorNeed, RepoFacts, Screen, Section, Server, StandupSummary} from '../model/types.js';
import {serverRowId} from '../model/servers.js';
import {terminalRowId} from '../model/terminals.js';
import {serverUpdate} from './servers.js';
import {terminalUpdate} from './terminals.js';
import {nextScreen, type EpicCursor, type EpicFolds} from '../model/epics.js';
import {EPICS_CONFIG, type EpicsConfig} from '../model/epics-config.js';
import {epicsSetupMessage} from '../model/epics-message.js';
import {afkOffMessage, afkTargets} from '../model/afk.js';
import {epicsConfigUpdate, epicsHandOver, epicsMove, epicsUpdate, focusEpic, leaveEpicsDetail, type EpicsContext} from './epics.js';
import {asDetail, closeInPlace, detailTakes, followInPlace, inPlaceLane, openInPlace, type InPlace} from './in-place.js';
import {applyEdit} from '../model/editor.js';
import {shownTab, tabsOf, type DetailTab, type Intent} from './intent.js';
import {WINDOWS} from '../model/stream-history.js';
import {AUDIT_FILTERS, OBS_TABS, type AuditFilter, type ObsTab} from '../model/observe.js';
import type {NodeFile} from '../model/node-file.js';
import {LOOK_KINDS, stepLook, TODAY, type Look} from '../model/look.js';
import {platform} from '../platform/index.js';
import {canShareAll, isExcluded, markWrite, newestEntry, sharedAfter, standupOf, standupTargetPrefix, withExcludeWrite, withMarkerWrite, withoutWrite, type MarkWrite, type StandupShared} from '../model/standup.js';
import {dayItemCount, foldIdOf, itemLaneKey, LANE_CLEARED, NEEDS_NEWER_ENGINE, standupFailedText, standupItems, stopShareLanes, weekdayText, type StandupItem} from '../model/standup-summary.js';

/** A mouse pointer shape (CSS cursor names, as OSC 22 takes them). */
export type PointerShape = 'pointer' | 'default';

export type Popup =
  /** sending: its send runs (keys locked but Esc); error: the last send failed, the draft is kept. */
  /** ref: the open request answered (model/requests.ts); cursor: the place in the draft (model/editor.ts), absent: its end. */
  | {readonly kind: 'answer'; readonly key: string; readonly ref: AnswerRef; readonly draft: string; readonly cursor?: number; readonly scroll: number; readonly sending?: boolean; readonly error?: string}
  /** The request of [set up epics] on the epics screen: its text box, as the answer's; an empty text is sent too. */
  | {readonly kind: 'setup'; readonly draft: string; readonly cursor?: number; readonly scroll: number; readonly sending?: boolean; readonly error?: string}
  /** Which open request a answers, when a lane has more than one. */
  | {readonly kind: 'pick'; readonly key: string; readonly refs: readonly AnswerRef[]; readonly cursor: number}
  /** questions: the open questions a monitor close withdraws (close-monitor), for its text. */
  | {readonly kind: 'confirm'; readonly key: string; readonly verb: 'close' | 'clear' | 'close-monitor' | 'close-ingest' | 'stop-ingest' | 'lifecycle'; readonly questions?: number; readonly event?: string; readonly text?: string}
  | {readonly kind: 'help'; readonly scroll: number}
  | {readonly kind: 'alerts'; readonly scroll: number}
  /** The report tab's outline: the file's headings; Enter jumps to the one at the cursor. */
  | {readonly kind: 'outline'; readonly cursor: number; readonly scroll: number}
  /** M: the numbers of today, each with its source and coverage (model/stats.ts). */
  | {readonly kind: 'stats'; readonly scroll: number}
  /** w: why the lane is where it is (model/flow-cells.ts whyLines). */
  | {readonly kind: 'why'; readonly key: string; readonly scroll: number}
  /** l: the kept rounds of one station (model/flow-cells.ts roundsLines); Enter opens the lane file. */
  | {readonly kind: 'rounds'; readonly key: string; readonly station: number; readonly scroll: number}
  /** c on the standup screen: the note to paste into Slack, as lane.sh standup summary --note printed it;
   * title archive: A, the standup archive as lane.sh standup archive printed it. */
  | {readonly kind: 'note'; readonly text: string; readonly scroll: number; readonly title?: 'archive' | 'alert' | 'monitor'}
  /** V: the Look, a drawing style per chart kind (model/look.ts); cursor: the selected kind's row. */
  | {readonly kind: 'look'; readonly cursor: number}
  /** C or [configure] on the epics screen: its settings (model/epics-config.ts); cursor: the selected row. */
  | {readonly kind: 'epicsConfig'; readonly cursor: number}
  /** O: the open buttons of one item's files (model/file-refs.ts), a line each; Enter opens the one at the cursor. */
  | {readonly kind: 'files'; readonly buttons: readonly Button[]; readonly cursor: number};

/** A popup with a text box: the same keys, rows and clicks (model/editor.ts). */
export type TextPopup = Extract<Popup, {kind: 'answer' | 'setup'}>;
export const isTextPopup = (p: Popup | null | undefined): p is TextPopup => p?.kind === 'answer' || p?.kind === 'setup';

export interface PanelState {
  readonly flipped: ReadonlySet<string>;
  readonly allClosed: boolean;
  readonly filter: string;
  readonly filterEditing: boolean;
  /** The cursor in the filter while it is typed; null: its end. */
  readonly filterCursor: number | null;
  /** The text of each text box that Esc closed, by its question (draftKey) or SETUP_TARGET: the box opens with it again. In memory only. */
  readonly drafts: ReadonlyMap<string, string>;
  readonly cursorId: string | null;
  readonly scroll: number;
  readonly mode: 'list' | 'detail';
  readonly tab: DetailTab;
  /** First line of the detail tab's body on screen. */
  readonly detailScroll: number;
  readonly popup: Popup | null;
  readonly message: string;
  /** Effects whose command still runs, by effectTarget: the target shows "…" (the outcome rule). */
  readonly pending: ReadonlyMap<string, Effect['type']>;
  /** The last outcome per target: a ✓ for 2 s, a ✗ with its error until the next action on it. */
  readonly outcomes: ReadonlyMap<string, {readonly ok: boolean; readonly message: string}>;
  /** A narrow pane's detail takes the whole list area (z). */
  readonly zoom: boolean;
  /** Each lane's signature at the last key press (laneSignature): a lane that differs shows •. In memory only. */
  readonly seen: ReadonlyMap<string, string> | null;
  /** NEEDS YOU items whose command exited 0, hidden until the engine agrees (model/addressed.ts). In memory only. */
  readonly addressed: Addressed;
  /** The id of the PR row under the mouse pointer, or null. */
  readonly hoverId: string | null;
  /** The target (URL or file path) of the detail link under the mouse pointer, or null: every piece of that link shows the hover style. */
  readonly hoverLink: string | null;
  /** The mouse pointer shape (OSC 22): 'pointer' over a cell a click acts on (interactiveAt), else 'default'. */
  readonly pointer: PointerShape;
  /** The report tab's selected file (#730's file cursor: , and . move it, Enter opens it). */
  readonly fileCursor: number;
  /** The graph tab's view: its map (the default) or the time view (t); the boxes and the selected node follow either. */
  readonly graphView: GraphView;
  /** The last of map and time chosen with t (D7: kept across restarts in panel-ui.json). */
  readonly savedView: 'map' | 'time';
  /** The graph map's layout: auto (by the detail's width, the default), tall or wide; set by a click, kept in panel-ui.json. */
  readonly mapLayout: MapLayout;
  /** The ingest boards of the details: their folds and the selected task in memory; the owner choice per lane kept in panel-ui.json. */
  readonly board: BoardUi;
  /** The map's station cursor: an index into flowOf(lane).stations. */
  readonly station: number;
  /** The report tab shows a mermaid fence's source instead of its drawing (v). In memory only. */
  readonly mermaidSource: boolean;
  /** The node selected in the graph tab's boxes (click, < >), with its lane; null: the current or last-run node. */
  readonly graphNode: {readonly lane: string; readonly node: string} | null;
  /** The overview strip above the list (m hides it). In memory only. */
  readonly strip: boolean;
  /** The observability tab's sub-tab (← → , . or a click), and the audit sub-tab's filter (< > or a click). In memory only. */
  readonly obsTab: ObsTab;
  readonly auditFilter: AuditFilter;
  /** The time window of the data tab's graphs (w), as in the data pane. In memory only. */
  readonly dataWindowMs: number;
  /** The armed CLOSED header button ([confirm?]) and its arm number (the store's 5 s timer names it), or null. In memory only. */
  readonly armed: {readonly button: ClosedButton; readonly seq: number} | null;
  /** The last arm number given. */
  readonly armSeq: number;
  /** The id of the note or server row whose [delete] was clicked: it shows [confirm deletion?] until any other action. In memory only. */
  readonly noteArmed: string | null;
  /** The cursor in the detail of a server: a place in model/servers.ts serverStops. In memory only. */
  readonly serverAt: number;
  /** The panel's own standup marker writes, shown until view.json agrees (model/standup.ts StandupShared). In memory only. */
  readonly standupShared: StandupShared;
  /** The top tab: the control screen (the list and the detail), the epics screen or the standup screen; kept in panel-ui.json. */
  readonly screen: Screen;
  /** The epics screen's selected row (null: the first one), its first line on screen, and its folds (model/epics.ts EpicFolds; kept in panel-ui.json). */
  readonly epicsCursor: EpicCursor | null;
  readonly epicsScroll: number;
  readonly epicsFolds: EpicFolds;
  /** The settings of the epics screen ([configure], C): the states that hide, the columns that are off, the order; kept in panel-ui.json. */
  readonly epicsConfig: EpicsConfig;
  /** The row of the epics screen whose marker or number had the last click: the next click on it only selects it. In memory only. */
  readonly epicsHeld: string | null;
  /** The details open on the epics or the standup screen (state/in-place.ts); null: none. In memory only. */
  readonly inPlace: InPlace | null;
  /** The standup screen's selected item (model/standup-summary.ts standupItems) and its first line on screen. */
  readonly standupCursor: number;
  readonly standupScroll: number;
  /** The fold ids of the collapsed standup blocks (Still going, a day) and repositories under a day (model/standup-summary.ts standupItems); kept in panel-ui.json. */
  readonly standupCollapsed: ReadonlySet<string>;
  /** The Look: a drawing style per chart kind (the Look popup, V); kept in panel-ui.json. */
  readonly look: Look;
  /** The next move card's armed button ([confirm?]): the move's key (model/next-move.ts moveKey), which button ([x],
   * [move to DONE], [move to CLOSED]) and its arm number. In memory only. */
  readonly cardArmed: {readonly move: string; readonly act: CardAct; readonly seq: number} | null;
  /** The NEEDS YOU section drawn open; false: folded to its header under the next move card. Kept in panel-ui.json. */
  readonly needsOpen: boolean;
  /** The SERVERS section drawn open; false: folded to its header with the counts. Kept in panel-ui.json. */
  readonly serversOpen: boolean;
  /** The next move card's own move (model/next-move.ts moveKey), set by [‹][›], Shift+← →, n and [show]: the card
   * keeps it while the cursor is on no row of a move (model/next-move.ts currentMove). In memory only. */
  readonly cardMove: string | null;
  /** The hand-overs of lane cards that reached their orchestrator (their effect's key, model/targets.ts handTarget), and the
   * request of [set up epics] (SETUP_TARGET), with the time: the button shows [waiting] and sends nothing again, until the problem changes or HANDED_MS pass. In memory only. */
  readonly handed: ReadonlyMap<string, number>;
}

export type Effect =
  | {readonly type: 'focusAgent'; readonly lane: Lane}
  /** web: a server's link: http and https only, in the web browser (browser-cmd.sh). missing: the line when the file `url` does not exist (a plan view): no opener runs then. */
  | {readonly type: 'openUrl'; readonly url: string; readonly missing?: string; readonly web?: true}
  /** Space or a box in the detail of a server: servers.sh item tick or untick, with the version on the screen (server.version). */
  | {readonly type: 'serverTick'; readonly server: Server; readonly item: number; readonly text: string; readonly on: boolean}
  /** [confirm deletion?] of a server: servers.sh del. */
  | {readonly type: 'serverDelete'; readonly server: Server}
  /** [focus] of a prepared terminal: terminal.sh show opens its pane below the chat, or names the open one. */
  | {readonly type: 'terminalShow'; readonly id: number; readonly title: string}
  /** x or [close] of a prepared terminal: terminal.sh close; running: the user confirmed that its command stops (--yes). */
  | {readonly type: 'terminalClose'; readonly id: number; readonly title: string; readonly running: boolean}
  /** s or [restage] of a failed or lost one: terminal.sh restage; the command waits for Enter again. */
  | {readonly type: 'terminalRestage'; readonly id: number; readonly title: string}
  /** y or [copy] of a server's link: to the clipboard; what: its label. */
  | {readonly type: 'copyText'; readonly text: string; readonly what: string}
  /** The files or folders of a question, each in the right program (open-files.sh open); one argument a path, no shell. */
  | {readonly type: 'openFiles'; readonly paths: readonly string[]}
  /** The answer to one open request of the lane (Fix D: the orchestrator learns which request it answers). */
  | {readonly type: 'sendAnswer'; readonly lane: Lane; readonly ref: AnswerRef; readonly title: string; readonly text: string; readonly option?: string}
  /** Type prompt `index` of the orchestrator's needs entry `entry`, then submit it with one Enter (notify.sh prompt). */
  | {readonly type: 'typePrompt'; readonly session: string; readonly entry: number; readonly index: number; readonly text: string}
  | {readonly type: 'closeLane'; readonly lane: Lane}
  /** [move to DONE] of a merged lane, confirmed in the panel: its owner runs dispose.sh --yes. */
  | {readonly type: 'doneLane'; readonly lane: Lane}
  /** [start] of a queued lane: its start condition becomes now (lane.sh set --key after), and the engine starts it. */
  | {readonly type: 'startLane'; readonly lane: Lane}
  /** [dispose of worktree] of a CLOSED lane, confirmed in the panel: engine.sh dispose-worktree --yes, which keeps a checkout with work in it. */
  | {readonly type: 'disposeWorktree'; readonly lane: Lane}
  /** S on a MONITORING lane: monitor.sh stop (the user's STOP); on an INGESTION lane: ingest.sh stop. */
  | {readonly type: 'stopMonitor'; readonly lane: Lane}
  /** s on an INGESTION row: ingest.sh start, the open proposal or the next buffered item, now. */
  | {readonly type: 'startIngest'; readonly lane: Lane}
  /** [validated], [deployed], [problem] of a lane's lifecycle, after its confirm: lifecycle.sh mark. */
  | {readonly type: 'lifecycleMark'; readonly lane: Lane; readonly event: string}
  /** D on a monitor row: panel-action.sh data-toggle (the data pane beside this panel). */
  | {readonly type: 'dataToggle'; readonly lane: Lane}
  /** The [x] of a NEEDS YOU title: remove the orchestrator entry, or withdraw the lane question (never a yes). */
  | {readonly type: 'dismiss'; readonly target: Dismiss; readonly lane?: Lane; readonly title: string}
  | {readonly type: 'refresh'}
  /** [start]: send the item to its orchestrator (owner), which checks it and asks the user one question. */
  | {readonly type: 'startItem'; readonly item: StartItem; readonly owner: string; readonly message: string}
  /** The request of [set up epics] (model/epics-message.ts), to the first live orchestrator of targets as closedRequest; text: the user's words. */
  | {readonly type: 'epicsSetup'; readonly targets: readonly string[]; readonly message: string; readonly text: string}
  /** [turn off] of the AFK card (model/afk.ts): to the first live orchestrator of targets (AFK on); it runs afk off. */
  | {readonly type: 'afkOff'; readonly targets: readonly string[]; readonly message: string}
  /** [N address all] on the NEEDS YOU header: one message per orchestrator, every open item it owns (addressAllMessage). */
  | {readonly type: 'addressAll'; readonly sends: readonly {readonly owner: string; readonly count: number; readonly message: string}[]}
  /** t: keep the graph tab's view across restarts (source/ui-state.ts, an atomic write). */
  | {readonly type: 'saveView'; readonly view: 'map' | 'time'}
  /** A click on the map layout control: keep the layout across restarts (source/ui-state.ts). */
  | {readonly type: 'saveLayout'; readonly layout: MapLayout}
  /** A change in the Look popup: keep the Look across restarts (source/ui-state.ts, atomically); the data pane reads it. */
  | {readonly type: 'saveLook'; readonly look: Look}
  /** ` or a top tab: keep the screen across restarts (source/ui-state.ts). */
  | {readonly type: 'saveScreen'; readonly screen: Screen}
  /** An owner choice of an ingest board: keep it for that lane across restarts (source/ui-state.ts). */
  | {readonly type: 'saveBoardOwner'; readonly key: string; readonly owner: string}
  /** c on the standup screen: lane.sh standup summary --note of each repository; the popup shows it.
   * day: [copy] of a day heading (or c on it): lane.sh standup copy --day of each repository, that day only; items: its change count, for the footer. */
  | {readonly type: 'standupNote'; readonly roots: readonly string[]; readonly day?: string; readonly items?: number}
  /** A fold on the standup screen: keep the collapsed blocks and repositories across restarts (source/ui-state.ts). */
  | {readonly type: 'saveStandupFold'; readonly collapsed: readonly string[]}
  /** A fold on the epics screen: keep the folds across restarts (source/ui-state.ts). */
  | {readonly type: 'saveEpicsFold'; readonly folds: readonly string[]}
  | {readonly type: 'saveEpicsConfig'; readonly config: EpicsConfig}
  /** Space, Enter, ← →, - + or a click on the NEEDS YOU or the SERVERS header: keep the section's fold across restarts (source/ui-state.ts). */
  | {readonly type: 'saveSectionFold'; readonly section: FoldSection; readonly open: boolean}
  /** A on the standup screen: lane.sh standup archive of each repository; the popup shows it. */
  | {readonly type: 'standupArchive'; readonly roots: readonly string[]}
  /** The CLOSED header's request: one message to the first live orchestrator of targets (model/closed-target.ts);
   * the next only when Herdr says the one before does not exist. what: the status line's words. */
  /** [confirm deletion?] of a note: session.sh idea del (the user's own note, the note skill). */
  | {readonly type: 'deleteNote'; readonly session: string; readonly name: string}
  /** A click on a standup entry's box: lane.sh standup mark --id E, or unmark (the only writers of the shared marker). entry: the box clicked. */
  | {readonly type: 'standupMark'; readonly lane: Lane; readonly write: MarkWrite; readonly entry: number}
  /** A click on a standup entry's [-] or [+]: lane.sh standup exclude or include --id (the user's only). */
  | {readonly type: 'standupExclude'; readonly lane: Lane; readonly id: number; readonly exclude: boolean}
  /** [share all] or [share]: lane.sh standup share --all of each lane (the marker at its newest entry). what: the change, for the footer. */
  | {readonly type: 'standupShare'; readonly lanes: readonly Lane[]; readonly what: string}
  /** [fix] of a panel alert: one prompt to the first live orchestrator of targets (model/alert-why.ts); key: alertFixKey. The panel runs no fix. */
  | {readonly type: 'alertFix'; readonly key: string; readonly title: string; readonly targets: readonly string[]; readonly message: string}
  | {readonly type: 'closedRequest'; readonly button: ClosedButton; readonly request: ClosedRequest; readonly targets: readonly string[]; readonly message: string; readonly what: string};

/**
 * What a transition asks of the drawing of the graph tab's map: whether the map is drawn wide (its
 * stations left to right) at a detail width, and the detail line of a station. The Ink panel gives
 * its own (state/hit.ts INK_MAP).
 */
export interface MapDrawing {
  readonly wide: (lane: Lane, width: number, layout: MapLayout) => boolean;
  /** The detail line of station `station` in the graph tab (the lines above the map included), at the detail's width and body rows. */
  readonly stationLine: (lane: Lane, now: string, width: number, rows: number, station: number, layout: MapLayout, board?: BoardUi) => number;
}

/** What update needs besides the state: the rows on screen and the list's height. */
export interface Context {
  readonly rows: readonly Row[];
  readonly lanes: ReadonlyMap<string, Lane>;
  readonly listHeight: number;
  /** Lines and rows of the scrollable views, from model/layout.ts and the line models. */
  readonly detail: Extent;
  readonly popup: Extent;
  /** Where the list and the detail are drawn (model/layout.ts): clicks and the list window follow it. */
  readonly layout: PanelLayout;
  /** The orchestrator needs, for [start] on a session need; and the snapshot's now. */
  readonly needs?: readonly OrchestratorNeed[];
  readonly now?: string;
  /** The report tab's shown file as read (source/report-reader.ts), and its headings at their scroll lines. */
  readonly report?: ReportDoc | null;
  readonly headings?: readonly HeadingAt[];
  /** The notification log as read (the observability tab's events sub-tab). */
  readonly events?: ReportDoc | null;
  /** Real paths of the plan files and report files of lanes with an approval question (source/real-paths.ts). */
  readonly real?: ReadonlyMap<string, string>;
  /** The lanes shown (the graph tab's slow-node median): a click on the graph tab draws the same lines. */
  readonly peers?: readonly Lane[];
  /** The panel pane's own Herdr tab (HERDR_TAB_ID): its orchestrator gets a CLOSED request first. */
  readonly panelTab?: string;
  /** The repository facts (view-repos.json): closed-keep and orchestrators, also with no lane. */
  readonly repos?: RepoFacts;
  /** The graph tab: the files of the node the detail shows (source/node-files.ts), for P H R J U F T L. */
  readonly nodeFiles?: readonly NodeFile[];
  /** The standup screen: its summary's items in order, the first line of each, the lines and the rows it shows. */
  readonly standup?: StandupContext;
  /** The detail of the selected server: the first and the last line of each stop of its cursor (model/servers.ts serverStops). */
  readonly serverLines?: {readonly first: readonly number[]; readonly last: readonly number[]};
  /** The epics screen while it is open: its rows and the lines they take. */
  readonly epics?: EpicsContext;
  /** The drawing of the graph tab's map; absent: a front end that draws no terminal map (the station
   * cursor moves with ↑ ↓, and the detail does not scroll to it). */
  readonly map?: MapDrawing;
  /** The next move card's moves (model/next-move.ts moves of the shown snapshot and the filter). */
  readonly moves?: readonly Move[];
  /** The rows for another fold set (the same snapshot, filter and width): [›] unfolds a lane and lands on its title row. */
  readonly rowsWith?: (flipped: ReadonlySet<string>) => readonly Row[];
  /** The rows of the next move card as drawn (state/context.ts), 0 when it is hidden. */
  readonly cardHeight?: number;
}

/** A heading of the shown report file and where the front end shows it: a scroll line of the detail (Context.detail). */
export interface HeadingAt extends Heading {
  readonly line: number;
}

export interface Extent {
  readonly total: number;
  readonly rows: number;
}

export const NO_EXTENT: Extent = {total: 0, rows: 1};

export const INITIAL: PanelState = {
  flipped: new Set(),
  allClosed: false,
  filter: '',
  filterEditing: false,
  filterCursor: null,
  drafts: new Map(),
  cursorId: null,
  scroll: 0,
  mode: 'list',
  tab: 'graph',
  detailScroll: 0,
  popup: null,
  message: '',
  pending: new Map(),
  outcomes: new Map(),
  zoom: false,
  seen: null,
  addressed: new Map(),
  hoverId: null,
  hoverLink: null,
  pointer: 'default',
  fileCursor: 0,
  graphView: 'map',
  savedView: 'map',
  mapLayout: 'auto',
  board: NO_BOARD_UI,
  station: 0,
  mermaidSource: false,
  graphNode: null,
  strip: true,
  obsTab: 'metrics',
  auditFilter: 'all',
  dataWindowMs: Number.POSITIVE_INFINITY,
  armed: null,
  armSeq: 0,
  noteArmed: null,
  serverAt: 0,
  standupShared: new Map(),
  screen: 'control',
  epicsCursor: null,
  epicsScroll: 0,
  epicsFolds: new Set(),
  epicsConfig: EPICS_CONFIG,
  epicsHeld: null,
  inPlace: null,
  standupCursor: 0,
  standupScroll: 0,
  standupCollapsed: new Set(),
  look: TODAY,
  cardArmed: null,
  needsOpen: false,
  serversOpen: true,
  cardMove: null,
  handed: new Map(),
};

/** After this time a hand-over that changed nothing can be sent again: a lost message never leaves a card with no action. */
export const HANDED_MS = 30 * 60_000;

/** The key of [set up epics]: its effect, its draft and its sent mark. */
export const SETUP_TARGET = 'epics-setup';
/** The target of the AFK card's [turn off] (effectTarget): one request at a time. */
export const AFK_OFF_TARGET = 'afk-off';

/**
 * The hand-overs still open: their lane's card is about the same problem (the request of [set up epics]: there is still no epic), and HANDED_MS did not pass.
 * alerts: the [fix] keys of the panel alerts shown now (alertFixKey): one stays as long as its alert, however long.
 * afkOn: AFK is on in the view, so a sent [turn off] stays (AFK_OFF_TARGET) until the view says AFK is off.
 */
export function openHanded(handed: PanelState['handed'], lanes: readonly Lane[], now: number, empty = false, alerts: readonly string[] = [], afkOn = false): PanelState['handed'] {
  if (!handed.size) return handed;
  const live = new Set(alerts);
  const open = new Set(lanes.flatMap((l) => [handTarget(l), ...(laneNeedsStart(l) ? [needsTarget(laneKey(l))] : [])]));
  if (empty) open.add(SETUP_TARGET);
  if (afkOn) open.add(AFK_OFF_TARGET);
  const kept = new Map([...handed].filter(([k, at]) => live.has(k) || (open.has(k) && now - at < HANDED_MS)));
  return kept.size === handed.size ? handed : kept;
}

/** How long a CLOSED button stays armed with no second press (the store's timer). */
export const ARM_MS = 5000;
/** The status line of a CLOSED request that is not sent. */
export const NO_CLOSE_ID = 'some CLOSED lanes have no close id; the engine adds them each tick; if this stays, see the engine log (WARN close_id)';
const REQUEST_OF: Readonly<Record<ClosedButton, ClosedRequest>> = {all: 'remove-all', some: 'remove-some', configure: 'configure'};

/** The CLOSED buttons' marks of a state: the armed one, and each one's running or last outcome. */
export function closedMarksOf(state: PanelState): ClosedMarks {
  return {
    armed: state.armed?.button ?? null,
    state: (b) => (state.pending.has(`closed:${b}`) ? 'pending' : ((o) => (o ? (o.ok ? 'ok' : 'fail') : null))(state.outcomes.get(`closed:${b}`))),
  };
}

/**
 * A CLOSED button: the first press arms it; the second press sends one request (remove-all and
 * remove-some only while every CLOSED lane in view has a close id), to the live orchestrators in order.
 */
export function closedButton(state: PanelState, button: ClosedButton, ctx: Context): [PanelState, Effect | null] {
  const lanes = [...ctx.lanes.values()];
  const facts = ctx.repos;
  if (!closedAvailable(lanes, button, facts)) return [{...state, armed: null, message: button === 'configure' ? 'no CLOSED group' : 'no CLOSED lane to remove'}, null];
  if (state.armed?.button !== button) {
    const seq = state.armSeq + 1;
    return [{...state, armed: {button, seq}, armSeq: seq, message: `${button === 'configure' ? 'C' : button === 'all' ? 'X' : 'K'} again or a click on [confirm?] sends it; Esc cancels`}, null];
  }
  const done = {...state, armed: null};
  const request = REQUEST_OF[button];
  if (request !== 'configure' && missingCloseId(lanes) > 0) return [{...done, message: NO_CLOSE_ID}, null];
  const targets = closedTargets(lanes, ctx.panelTab ?? '', facts);
  if (!targets.length) return [{...done, message: NO_ORCHESTRATOR}, null];
  const message = closedMessage(request, ctx.now ?? new Date().toISOString(), lanes, facts);
  if (platform().utf8Bytes(message) > MESSAGE_MAX) return [{...done, message: 'request too large; not sent'}, null];
  return [{...done, message: ''}, {type: 'closedRequest', button, request, targets, message, what: closedWhat(request, lanes, facts)}];
}

/** The live orchestrators that can take the request of [set up epics], in order. */
const setupTargets = (ctx: Pick<Context, 'lanes' | 'panelTab' | 'repos'>): readonly string[] => closedTargets([...ctx.lanes.values()], ctx.panelTab ?? '', ctx.repos);

/** Why [set up epics] does nothing now; '' when it works. */
export function setupOff(state: PanelState, ctx: Pick<Context, 'lanes' | 'panelTab' | 'repos'>): string {
  return buttonOff({act: 'setup', running: state.pending.has(SETUP_TARGET), sent: state.handed.has(SETUP_TARGET), targets: setupTargets(ctx).length});
}

/** [set up epics]: its text box, or the reason why not. */
export function openSetup(state: PanelState, ctx: Context): [PanelState, Effect | null] {
  const off = setupOff(state, ctx);
  return [off ? {...state, message: off} : {...state, message: '', popup: {kind: 'setup', draft: state.drafts.get(SETUP_TARGET) ?? '', scroll: 0}}, null];
}

/** The one thing an effect acts on: two effects with the same target never run at once. */
export function effectTarget(e: Effect): string {
  switch (e.type) {
    case 'dismiss': return dismissTarget(e.target);
    case 'sendAnswer': return `answer:${laneKey(e.lane)}:${refKey(e.ref)}`;
    case 'focusAgent': return `focus:${laneKey(e.lane)}`;
    case 'openUrl': return `open:${e.url}`;
    case 'openFiles': return filesTarget(e.paths);
    case 'typePrompt': return `prompt:${e.session}:${e.entry}:${e.index}`;
    case 'closeLane': return `close:${laneKey(e.lane)}`;
    case 'doneLane': return `done:${laneKey(e.lane)}`;
    case 'startLane': return `start:lane:${laneKey(e.lane)}`;
    case 'disposeWorktree': return `dispose:${laneKey(e.lane)}`;
    case 'stopMonitor': return `stop:${laneKey(e.lane)}`;
    case 'startIngest': return `start:ingest:${laneKey(e.lane)}`;
    case 'lifecycleMark': return `lifecycle:${e.event}:${laneKey(e.lane)}`;
    case 'dataToggle': return 'data-toggle';
    case 'refresh': return 'refresh';
    case 'startItem': return e.item.kind === 'lane-needs' ? needsTarget(laneKey(e.item.lane)) : `start:${itemKey(e.item)}`;
    case 'addressAll': return 'address-all';
    case 'epicsSetup': return SETUP_TARGET;
    case 'afkOff': return AFK_OFF_TARGET;
    case 'saveView': return 'save-view';
    case 'saveLayout': return 'save-layout';
    case 'saveScreen': return 'save-screen';
    case 'saveBoardOwner': return 'save-board-owner';
    case 'saveLook': return 'save-look';
    case 'standupNote': return 'standup-note';
    case 'saveStandupFold': return 'save-standup-fold';
    case 'saveEpicsFold': return 'save-epics-fold';
    case 'saveEpicsConfig': return 'save-epics-config';
    case 'saveSectionFold': return `save-${e.section}-fold`;
    case 'standupArchive': return 'standup-archive';
    case 'closedRequest': return `closed:${e.button}`;
    case 'alertFix': return e.key;
    case 'serverTick': return `${serverRowId(e.server)}${ID_SEP}tick${e.item}`;
    case 'serverDelete': return `${serverRowId(e.server)}${ID_SEP}del`;
    case 'terminalShow': return `${terminalRowId(e)}${ID_SEP}show`;
    case 'terminalClose': return `${terminalRowId(e)}${ID_SEP}close`;
    case 'terminalRestage': return `${terminalRowId(e)}${ID_SEP}restage`;
    case 'copyText': return 'copy';
    case 'deleteNote': return `note:${e.session}:${e.name}`;
    case 'standupMark': return `${standupTargetPrefix(e.lane)}${e.entry}`;
    case 'standupExclude': return `${standupTargetPrefix(e.lane)}x${e.id}`;
    case 'standupShare': return `${e.lanes[0] ? standupTargetPrefix(e.lanes[0]) : 'standup::'}all`;
  }
}

/** The target of a NEEDS YOU title row's [x] (the same key as its dismiss effect). */
export function dismissTarget(d: Dismiss): string {
  return d.kind === 'orch' ? `need:${d.session}:${d.id}` : d.kind === 'question' ? `question:${d.key}:${d.id}` : d.kind === 'ui' ? `ui:${d.key}:${d.id}:${d.created}` : d.kind === 'live' || d.kind === 'block' ? `${d.kind}:${d.key}:${d.node}:${d.agent}:${d.gen}` : d.kind === 'card' ? `card:${d.key}:${d.id}` : `none:${d.key}`;
}

/** The state once an effect has exited: only now may a popup close or an item change (the outcome rule). */
export function settle(state: PanelState, effect: Effect, outcome: {readonly ok: boolean; readonly message: string; readonly text?: string}, now = Date.now()): PanelState {
  const key = effectTarget(effect);
  const pending = new Map(state.pending);
  pending.delete(key);
  const outcomes = new Map(state.outcomes).set(key, {ok: outcome.ok, message: outcome.message});
  let popup = state.popup;
  if (effect.type === 'sendAnswer') {
    const lk = laneKey(effect.lane);
    const mine = popup?.kind === 'answer' && popup.key === lk && refKey(popup.ref) === refKey(effect.ref);
    if (outcome.ok) popup = mine ? null : popup;
    else if (mine && popup?.kind === 'answer') popup = {...popup, sending: false, error: outcome.message};
    else if (!popup) popup = {kind: 'answer', key: lk, ref: effect.ref, draft: effect.text, scroll: 0, error: outcome.message};
  }
  if (effect.type === 'epicsSetup') {
    const mine = popup?.kind === 'setup' ? popup : null;
    if (outcome.ok) popup = mine ? null : popup;
    else if (mine) popup = {...mine, sending: false, error: outcome.message};
    else if (!popup) popup = {kind: 'setup', draft: effect.text, scroll: 0, error: outcome.message};
  }
  // only exit 0 addresses an item: it leaves NEEDS YOU at once (a failure keeps it, with its error)
  const item = outcome.ok ? addressedKey(effect) : null;
  const addressed = item ? new Map(state.addressed).set(item, {at: now, how: addressedHow(effect)}) : state.addressed;
  // a failed standup write: the view's marker shows again
  let standupShared = state.standupShared;
  if (effect.type === 'standupMark' && !outcome.ok) standupShared = withoutWrite(standupShared, laneKey(effect.lane));
  if (effect.type === 'standupExclude' && !outcome.ok) standupShared = withoutWrite(standupShared, laneKey(effect.lane), effect.id);
  if (effect.type === 'standupShare' && !outcome.ok) for (const l of effect.lanes) standupShared = withoutWrite(standupShared, laneKey(l));
  // the standup note: shown in its popup once lane.sh printed it
  if (effect.type === 'standupNote' && outcome.ok && outcome.text) popup = {kind: 'note', text: outcome.text, scroll: 0};
  if (effect.type === 'standupArchive' && outcome.ok && outcome.text) popup = {kind: 'note', text: outcome.text, scroll: 0, title: 'archive'};
  // a kept fold says nothing: the footer keeps what the fold said
  const message = (effect.type === 'saveStandupFold' || effect.type === 'saveEpicsFold' || effect.type === 'saveEpicsConfig' || effect.type === 'saveSectionFold') && outcome.ok && !outcome.message ? state.message : outcome.message;
  const hands = effect.type === 'epicsSetup' || effect.type === 'afkOff' || effect.type === 'alertFix' || (effect.type === 'startItem' && (effect.item.kind === 'lane-next' || effect.item.kind === 'lane-needs'));
  const handed = hands && outcome.ok ? new Map(state.handed).set(key, now) : state.handed;
  const sent = !outcome.ok ? null : effect.type === 'sendAnswer' ? draftKey(laneKey(effect.lane), effect.ref) : effect.type === 'epicsSetup' ? SETUP_TARGET : null;
  const drafts = sent === null ? state.drafts : keepDraft(state.drafts, sent, '');
  return {...state, pending, outcomes, popup, drafts, addressed, standupShared, handed, message};
}

const WHEEL_STEP = 3;

/** Where the cursor is in `rows`, following its lane when its row is gone. */
export function cursorIndex(state: PanelState, rows: readonly Row[]): number {
  if (state.cursorId === null) return -1;
  const exact = rows.findIndex((r) => r.id === state.cursorId);
  if (exact >= 0) return exact;
  const laneId = state.cursorId.split(ID_SEP)[0];
  return rows.findIndex((r) => r.id === laneId);
}

/** The lane the cursor is on, if any. */
export function selectedLane(state: PanelState, ctx: Context): Lane | null {
  const row = ctx.rows[cursorIndex(state, ctx.rows)];
  const key = row ? rowLaneKey(row) : null;
  return key ? ctx.lanes.get(key) ?? null : null;
}

// No blank rows under the last row while rows are hidden above it.
function clampScroll(scroll: number, rows: number, height: number): number {
  return Math.max(0, Math.min(scroll, rows - height));
}

function keepVisible(scroll: number, index: number, height: number): number {
  if (index < 0) return scroll;
  if (index < scroll) return index;
  if (index >= scroll + height) return index - height + 1;
  return scroll;
}

/**
 * The list's first row on screen. In the list it is state.scroll (the wheel may
 * leave the cursor off screen). Above an open detail the list is shorter, so
 * it follows the cursor, which stays where it was on screen when it can.
 * Clamped to the rows of now: rows that shrank (a lane left, a group folded)
 * never leave the list drawing from past its end.
 */
export function listScroll(state: PanelState, ctx: Context): number {
  if (state.mode !== 'detail' || ctx.layout.listRows >= ctx.listHeight) return clampScroll(state.scroll, ctx.rows.length, Math.max(1, ctx.layout.listRows));
  const rows = Math.max(1, ctx.layout.listRows);
  const cursor = cursorIndex(state, ctx.rows);
  // the cursor a third down the short list: its lane, the rows under it and one or two above
  const inView = cursor >= state.scroll && cursor < state.scroll + rows;
  const top = cursor < 0 || inView ? state.scroll : cursor - Math.floor(rows / 3);
  return Math.max(0, Math.min(top, ctx.rows.length - rows));
}

export function moveTo(state: PanelState, ctx: Context, index: number): PanelState {
  const row = ctx.rows[index];
  if (!row) return state;
  const rows = Math.max(1, ctx.layout.listRows);
  const scroll = clampScroll(keepVisible(listScroll(state, ctx), index, rows), ctx.rows.length, rows);
  // A new lane in the detail starts at the top of its tab.
  const detailScroll = row.id === state.cursorId ? state.detailScroll : 0;
  // a new lane's map starts with its station cursor on the first station
  const station = row.id === state.cursorId ? state.station : 0;
  const fileCursor = row.id === state.cursorId ? state.fileCursor : 0;
  const serverAt = row.id === state.cursorId ? state.serverAt : 0;
  return {...state, cursorId: row.id, scroll, detailScroll, fileCursor, message: '', station, serverAt};
}

function step(state: PanelState, ctx: Context, delta: number): PanelState {
  const from = cursorIndex(state, ctx.rows);
  let i = from < 0 ? (delta > 0 ? -1 : ctx.rows.length) : from;
  for (let left = Math.abs(delta); left > 0; ) {
    i += Math.sign(delta);
    const row = ctx.rows[i];
    if (!row) break;
    if (isSelectable(row)) {
      left -= 1;
      if (left === 0) return moveTo(state, ctx, i);
    }
  }
  return state;
}

function withFlip(flipped: ReadonlySet<string>, key: string): ReadonlySet<string> {
  const next = new Set(flipped);
  if (next.has(key)) next.delete(key); else next.add(key);
  return next;
}

/** Folds (open false) or unfolds every lane card of a section; a null section is the selected row's. */
export function foldGroup(state: PanelState, section: Section | null, open: boolean, ctx: Context): [PanelState, Effect | null] {
  let target = section;
  if (target === null) {
    for (let i = cursorIndex(state, ctx.rows); i >= 0 && target === null; i--) {
      const r = ctx.rows[i];
      if (r?.kind === 'servershead') return sectionFold(state, 'servers', open, ctx);
      // a note and a terminal are in no group that folds: never the one above them
      if (r?.kind === 'noteshead' || r?.kind === 'terminalshead') break;
      if (r?.kind === 'header') target = r.section;
    }
  }
  if (target === null) return [state, null];
  // NEEDS YOU: - folds the section to its header; + opens it, then unfolds its lane cards as any group
  if (target === 'needs' && state.needsOpen !== open && ctx.rows.some((r) => r.kind === 'header' && r.section === 'needs')) return sectionFold(state, 'needs', open, ctx);
  let flipped = state.flipped;
  for (const r of ctx.rows) {
    if (r.kind === 'lane' && r.lane.section === target && r.folded === open) flipped = withFlip(flipped, r.key);
  }
  return flipped === state.flipped ? [state, null] : [{...state, flipped}, null];
}

const FOLDS = {needs: {key: 'needsOpen', header: NEEDS_HEADER_ID}, servers: {key: 'serversOpen', header: SERVERS_HEADER_ID}} as const;

/**
 * The NEEDS YOU or the SERVERS section open or folded, the cursor on its header, and the fold saved. The next move card
 * never folds. The detail beside the list follows the cursor, so the list gets the keys; an open detail of a server stays.
 */
export function sectionFold(state: PanelState, section: FoldSection, open: boolean, ctx: Context): [PanelState, Effect | null] {
  const {key, header} = FOLDS[section];
  if (state[key] === open) return [state, null];
  if (section === 'servers' && state.mode === 'detail' && ctx.rows[cursorIndex(state, ctx.rows)]?.kind === 'server') return [{...state, message: 'a server is open: Esc closes the detail, then the section folds'}, null];
  // the rows above the header stay, so its place is the same after the fold: keep it on the screen
  const scroll = keepVisible(state.scroll, ctx.rows.findIndex((r) => r.id === header), Math.max(1, ctx.listHeight));
  return [{...state, [key]: open, cursorId: header, scroll, mode: 'list', zoom: false, message: ''}, {type: 'saveSectionFold', section, open}];
}

/** The card's move (ctx.moves) as the card shows it: by the cursor row, else the card's own move. */
function cardMoveOf(state: PanelState, ctx: Context, row: Row | undefined): Move | undefined {
  return ctx.moves?.[cardIndex(state, ctx, row)];
}

/** The index of the card's move: by the row of control, or by the cursor of the epics screen. */
function cardIndex(state: PanelState, ctx: Context, row: Row | undefined): number {
  return state.screen === 'epics' ? epicsMove(state, ctx) : currentMove(ctx.moves ?? [], row, state.cardMove);
}

/** The dismiss effect of a title row, or a message when its lane is gone. */
export function dismissOf(state: PanelState, row: Extract<Row, {kind: 'title'}>, ctx: Context): [PanelState, Effect | null] {
  if (row.dismiss.kind === 'orch') return [state, {type: 'dismiss', target: row.dismiss, title: row.title}];
  if (row.dismiss.kind === 'none' && row.ref?.kind === 'block') return [{...state, message: 'no [x] here: [dismiss] on its card hides it, f goes to its pane'}, null];
  if (row.dismiss.kind === 'none') return [{...state, message: 'a live ask has no [x] here: [dismiss] on its card hides it, a answers it, s starts it'}, null];
  const lane = ctx.lanes.get(row.dismiss.key);
  return lane ? [state, {type: 'dismiss', target: row.dismiss, lane, title: row.title}] : [{...state, message: 'that lane is gone'}, null];
}

/** [turn off] of the AFK card: one request to an orchestrator with AFK on; the panel never writes the session file. */
export function afkOffOf(state: PanelState, ctx: Pick<Context, 'lanes' | 'panelTab' | 'repos' | 'now'>): [PanelState, Effect | null] {
  if (state.pending.has(AFK_OFF_TARGET)) return [{...state, message: 'the AFK off request still runs'}, null];
  if (state.handed.has(AFK_OFF_TARGET)) return [{...state, message: 'turning AFK off is asked already: nothing sent again'}, null];
  const targets = afkTargets([...ctx.lanes.values()], ctx.panelTab ?? '', ctx.repos);
  if (!targets.length) return [{...state, message: 'AFK is off: nothing to turn off'}, null];
  return [{...state, message: ''}, {type: 'afkOff', targets, message: afkOffMessage(ctx.now ?? new Date().toISOString())}];
}

/** [fix] of a panel alert: its facts to the first live orchestrator, once per occurrence; the panel runs no fix itself. */
function alertFix(state: PanelState, n: OrchestratorNeed, ctx: Context): [PanelState, Effect | null] {
  const key = alertFixKey(n);
  if (state.handed.has(key)) return [{...state, message: 'the fix is asked already: nothing sent again'}, null];
  const targets = closedTargets([...ctx.lanes.values()], ctx.panelTab ?? '', ctx.repos);
  if (!targets.length) return [{...state, message: NO_ORCHESTRATOR}, null];
  return [{...state, message: ''}, {type: 'alertFix', key, title: n.title ?? shortTitle('', n.text), targets, message: alertFixMessage(n, [...ctx.lanes.values()])}];
}

/** [fix] of a failed monitor check: its one safe recovery to the first live orchestrator, once per failed check; the panel runs no fix itself. */
function checkFix(state: PanelState, lane: Lane | null, ctx: Context): [PanelState, Effect | null] {
  const f = lane ? checkFailed(lane) : null;
  if (!lane || !f) return [{...state, message: 'that item is gone'}, null];
  const key = checkFixKey(lane, f);
  if (state.handed.has(key)) return [{...state, message: 'the fix is asked already: nothing sent again'}, null];
  const targets = closedTargets([...ctx.lanes.values()], ctx.panelTab ?? '', ctx.repos);
  if (!targets.length) return [{...state, message: NO_ORCHESTRATOR}, null];
  return [{...state, message: ''}, {type: 'alertFix', key, title: `${lane.lane} ${f.check}`, targets, message: checkFixMessage(lane, f)}];
}

/** [start] on a row: the title's item, or a NEEDS YOU lane with no recorded question; else a hint. */
/** The effect of a [focus]: switch Herdr to that pane (effects.ts, the pane [go to]: herdr agent focus, else the pane's tab); it never types into it. */
export const focusPaneOf = (pane: string): Effect => ({type: 'openUrl', url: PANE_LINK + pane});
/** The [focus] of a NEEDS YOU title: the pane of its prepared terminal, which terminal.sh opens or finds, or the pane that it names; null: none. */
export function focusOf(row: Extract<Row, {kind: 'title'}>): Effect | null {
  return row.terminal !== undefined ? {type: 'terminalShow', id: row.terminal, title: row.title.replace(/^Your turn: /, '')} : row.pane ? focusPaneOf(row.pane) : null;
}

export function startOf(state: PanelState, row: Row | undefined, lane: Lane | null, ctx: Context): [PanelState, Effect | null] {
  const now = ctx.now ?? new Date().toISOString();
  const go = (item: StartItem, owner: string): [PanelState, Effect] => [state, {type: 'startItem', item, owner, message: startMessage(item, now)}];
  // [open]: a ui-design hub decision (a ui request) opens its lane's hub page
  if (row?.kind === 'title' && row.open !== undefined) return [state, {type: 'openUrl', url: row.open}];
  if (row?.kind === 'title' && row.ref?.kind === 'block') return [{...state, message: PANE_ONLY}, null];
  if (row?.kind === 'title' && row.dismiss.kind !== 'orch' && row.ref) {
    const l = ctx.lanes.get(row.dismiss.key);
    const r = l ? findRequest(l, row.ref) : undefined;
    if (!l || !r) return [{...state, message: 'that request is gone'}, null];
    if (r.ref.kind === 'question') return go({kind: 'lane-question', id: r.ref.id, lane: l, title: r.title, text: r.text, since: r.since, files: r.files}, l.owner);
    if (r.ref.kind === 'live') return go({kind: 'live-ask', id: null, node: r.node, agent: r.agent, gen: r.ref.gen, lane: l, title: r.title, text: r.text, since: r.since, files: r.files}, l.owner);
    return go({kind: 'lane-needs', id: null, lane: l, title: l.lane, text: r.text, since: l.state_since}, l.owner);
  }
  if (row?.kind === 'title' && row.dismiss.kind === 'orch') {
    if (row.dismiss.alert) {
      const {session: as, id: aid} = row.dismiss;
      const n = ctx.needs?.find((x) => x.session === as && x.id === aid);
      return n ? alertFix(state, n, ctx) : [{...state, message: 'that item is gone'}, null];
    }
    const {session, id} = row.dismiss;
    // [send]: a prompt only the user can send is typed into the orchestrator's pane and submitted, as its prompt line's Enter
    if (row.prompt !== undefined) return [state, {type: 'typePrompt', session, entry: id, index: 0, text: row.prompt}];
    const n = ctx.needs?.find((x) => x.session === session && x.id === id);
    if (!n) return [{...state, message: 'that item is gone'}, null];
    // a prepared terminal: the user acts in its pane, no orchestrator can
    if (n.terminal !== undefined) return [state, focusOf(row)];
    const l = n.lane ? [...ctx.lanes.values()].find((x) => x.lane === n.lane && (!n.repo || x.root === n.repo || x.repo === n.repo)) ?? null : null;
    return go({kind: 'session-need', id, session, lane: l, ...(n.lane ? {laneName: n.lane} : {}), ...(n.repo ? {repo: n.repo} : {}),
      title: row.title, text: n.text, since: n.at ?? null, files: n.files}, n.orchestrator ?? session);
  }
  if (lane && laneNeedsStart(lane)) {
    if (state.handed.has(needsTarget(laneKey(lane)))) return [{...state, message: `${lane.owner} has it already: nothing sent again`}, null];
    // no open request: the lane's own reasons (a blocked node, manual, a note)
    const text = [lane.question, ...lane.attention].filter(Boolean).join('\n');
    return go({kind: 'lane-needs', id: null, lane, title: lane.lane, text, since: lane.state_since}, lane.owner);
  }
  return [{...state, message: 's starts a NEEDS YOU item'}, null];
}

/**
 * [address all]: every open NEEDS YOU item, the same items [start] sends one by one, grouped by the
 * orchestrator that owns it, one message per orchestrator. An orchestrator entry with a prompt (a
 * slash command only the user can type, or a grouped need's [send] lines) is left for the user.
 */
export function addressAllOf(state: PanelState, ctx: Context): [PanelState, Effect | null] {
  const now = ctx.now ?? new Date().toISOString();
  const byOwner = new Map<string, StartItem[]>();
  let ownerless = 0;
  const add = (item: StartItem, owner: string | undefined): void => {
    if (!owner) { ownerless++; return; }
    byOwner.set(owner, [...(byOwner.get(owner) ?? []), item]);
  };
  for (const n of ctx.needs ?? []) {
    // a panel alert is information for the user, and a prepared terminal waits for the user's own Enter: no orchestrator addresses them
    if (n.prompts.length || n.group || n.alert || n.terminal !== undefined) continue;
    const l = n.lane ? [...ctx.lanes.values()].find((x) => x.lane === n.lane && (!n.repo || x.root === n.repo || x.repo === n.repo)) ?? null : null;
    add({kind: 'session-need', id: n.id, session: n.session, lane: l, ...(n.lane ? {laneName: n.lane} : {}), ...(n.repo ? {repo: n.repo} : {}),
      title: shortTitle(n.title, n.text), text: n.text, since: n.at ?? null, files: n.files}, n.orchestrator ?? n.session);
  }
  for (const l of ctx.lanes.values()) {
    if (l.section !== 'needs') continue;
    const reqs = openRequests(l);
    for (const r of reqs) {
      // a ui-design hub decision is the user's own pick on the hub: no orchestrator addresses it
      // and an agent that waits in its own pane (a refused action, a permission prompt) waits for the user alone
      if (r.ref.kind === 'ui' || r.ref.kind === 'block') continue;
      if (r.ref.kind === 'question') add({kind: 'lane-question', id: r.ref.id, lane: l, title: r.title, text: r.text, since: r.since, files: r.files}, l.owner);
      else if (r.ref.kind === 'live') add({kind: 'live-ask', id: null, node: r.node, agent: r.agent, gen: r.ref.gen, lane: l, title: r.title, text: r.text, since: r.since, files: r.files}, l.owner);
      else add({kind: 'lane-needs', id: null, lane: l, title: l.lane, text: r.text, since: l.state_since}, l.owner);
    }
    if (!reqs.length) add({kind: 'lane-needs', id: null, lane: l, title: l.lane, text: [l.question, ...l.attention].filter(Boolean).join('\n'), since: l.state_since}, l.owner);
  }
  if (!byOwner.size) return [{...state, message: ownerless ? 'no orchestrator owns the NEEDS YOU items; address them in its chat' : buttonOff({act: 'address', count: 0})}, null];
  const sends = [...byOwner].map(([owner, items]) => ({owner, count: items.length, message: addressAllMessage(items, now)}));
  return [state, {type: 'addressAll', sends}];
}

/** The question an answer box is about. */
const draftKey = (key: string, ref: RequestRef): string => `${key}:${refKey(ref)}`;

/** The drafts with the text of this box kept, or forgotten when it is empty or sent. */
function keepDraft(drafts: PanelState['drafts'], k: string, text: string): PanelState['drafts'] {
  if (text.trim() ? drafts.get(k) === text : !drafts.has(k)) return drafts;
  const next = new Map(drafts);
  if (text.trim()) next.set(k, text); else next.delete(k);
  return next;
}

/** The text of "Request changes" before what the user typed already. */
const changesText = (label: string, typed: string): string => (typed.startsWith(`${label}: `) ? typed : `${label}: ${typed}`);

/** A key or a click in the text of a text box: only its text changes. Null: not such an intent, or the box takes none. */
export function editDraft(state: PanelState, intent: Intent): PanelState | null {
  const p = state.popup;
  if (!isTextPopup(p) || p.sending) return null;
  const was = {text: p.draft, cursor: p.cursor ?? p.draft.length};
  const now = applyEdit(was, intent);
  if (!now) return null;
  return now.text === was.text && now.cursor === was.cursor ? state : {...state, popup: {...p, draft: now.text, cursor: now.cursor}};
}

/** The answer popup for one open request of a lane. */
function answerPopup(state: PanelState, lane: Lane, ref: RequestRef): [PanelState, Effect | null] {
  // a ui-design hub decision is answered on its hub page, never in the panel: Enter and a open it
  if (ref.kind === 'ui') return [state, {type: 'openUrl', url: ref.url}];
  // an agent that waits in its own pane: Enter goes there; the panel has no answer box for it
  if (ref.kind === 'block') return [state, focusPaneOf(ref.agent)];
  return [{...state, popup: {kind: 'answer', key: laneKey(lane), ref, draft: state.drafts.get(draftKey(laneKey(lane), ref)) ?? '', scroll: 0}}, null];
}

/**
 * An answer option of a plan approval question (a NEEDS YOU, banner or popup button): only while the
 * question is still the lane's open approval question, the label one of its own options, and (from the
 * banner) its plan file still the banner's file. "Request changes" opens the answer popup of the same
 * question, filled, so the user says why; any other option is sent as it is, with the question's id.
 */
function choose(state: PanelState, intent: Extract<Intent, {type: 'choose'}>, ctx: Context): [PanelState, Effect | null] {
  const lane = ctx.lanes.get(intent.key);
  const a = lane ? approvalOf(lane, intent.id) : null;
  const fileOk = intent.file === undefined
    || (lane !== undefined && approvalBanners(lane, ctx.real ?? new Map<string, string>()).some((b) => b.id === intent.id && b.ref === intent.file));
  if (!lane || !a || !a.options.includes(intent.label) || !fileOk) return [{...state, message: 'that approval question is gone or changed; nothing sent'}, null];
  const ref: RequestRef = {kind: 'question', id: intent.id};
  if (isRequestChanges(intent.label)) return [{...state, popup: {kind: 'answer', key: intent.key, ref, draft: changesText(intent.label, state.drafts.get(draftKey(intent.key, ref)) ?? ''), scroll: 0}}, null];
  return [state, {type: 'sendAnswer', lane, ref, title: questionTitle(lane, ref), text: intent.label, option: intent.label}];
}

/** The title of an open request of a lane, for the picker and the answer prompt ('' when it is gone). */
export function questionTitle(lane: Lane, ref: RequestRef): string {
  return findRequest(lane, ref)?.title ?? '';
}

/** The report tab's own keys: , . step the file (wrapping), { } jump between headings, t opens the outline. */
function reportKey(state: PanelState, intent: Extract<Intent, {type: 'reportFile' | 'heading' | 'outline'}>, lane: Lane, ctx: Context): PanelState {
  const heads = ctx.headings ?? [];
  switch (intent.type) {
    case 'reportFile': {
      const n = reportFiles(lane).length;
      if (n < 2) return {...state, message: n ? 'this lane has one report file' : 'no report file recorded yet'};
      const at = Math.max(0, Math.min(state.fileCursor, n - 1));
      return {...state, fileCursor: (at + intent.delta + n) % n, detailScroll: 0, message: ''};
    }
    case 'heading': {
      const h = intent.delta > 0 ? heads.find((x) => x.line > state.detailScroll) : heads.findLast((x) => x.line < state.detailScroll);
      if (!h) return {...state, message: intent.delta > 0 ? 'no heading below' : 'no heading above'};
      return {...state, detailScroll: clampWindow(h.line, ctx.detail.total, ctx.detail.rows), message: ''};
    }
    case 'outline': {
      if (!heads.length) return {...state, message: 'no heading in this file'};
      const cursor = Math.max(0, heads.findLastIndex((x) => x.line <= state.detailScroll));
      return {...state, popup: {kind: 'outline', cursor, scroll: Math.max(0, cursor - 2)}, message: ''};
    }
  }
}

/**
 * t: the graph tab shows its node list or its time view. From another tab of
 * the detail it shows the graph tab's time view. In the list it switches the
 * view the detail (or the wide preview) shows, and says so when no preview shows it.
 */
function timeView(state: PanelState, ctx: Context): [PanelState, Effect | null] {
  if (state.mode === 'detail' && state.tab !== 'graph') return showView({...state, tab: 'graph', fileCursor: 0}, ctx, 'time');
  return showView(state, ctx, state.graphView === 'time' ? 'map' : 'time');
}

/** The graph tab shows the map or the time view, the same for every lane; the choice is saved (D7). */
function showView(state: PanelState, ctx: Context, view: 'map' | 'time'): [PanelState, Effect | null] {
  const said = state.mode === 'list' && !ctx.layout.detail ? `graph tab: ${view === 'time' ? 'time view' : 'map'}` : '';
  return [{...state, graphView: view, savedView: view, detailScroll: 0, message: said}, {type: 'saveView', view}];
}

/** The map is in view: the graph tab of the open detail shows it. */
function onMap(state: PanelState): boolean {
  return state.mode === 'detail' && state.tab === 'graph' && state.graphView === 'map';
}

/** The station cursor moved by delta: clamped, and in a tall map the detail scrolls to keep its row in view. */
function moveStation(state: PanelState, lane: Lane, delta: number, ctx: Context): PanelState {
  const now = ctx.now ?? new Date().toISOString();
  const count = flowFor(lane, now).stations.length;
  // past the first or the last station the keys scroll as before (the question above, the CI line and legend under)
  const to = state.station + delta;
  if (to < 0 || to >= count) {
    const next = scrolled(state.detailScroll, {type: 'move', delta}, ctx.detail);
    return {...state, station: Math.max(0, Math.min(count - 1, to)), detailScroll: next ?? state.detailScroll};
  }
  const station = to;
  if (!ctx.map) return {...state, station, message: ''};
  const d = ctx.layout.detail;
  const width = d?.width ?? 80;
  const rows = ctx.detail.rows;
  const line = ctx.map.stationLine(lane, now, width, rows, station, state.mapLayout, state.board);
  const scroll = line < state.detailScroll ? line : line >= state.detailScroll + rows ? line - rows + 1 : state.detailScroll;
  return {...state, station, detailScroll: clampWindow(scroll, ctx.detail.total, rows), message: ''};
}

/** A click on the board of the lane in the details: the fold or the task changes; an owner choice is kept across restarts. */
function boardClick(state: PanelState, act: BoardAct, lane: Lane | null): [PanelState, Effect | null] {
  if (!lane) return [state, null];
  const key = laneKey(lane);
  // [stop] of the board's header: the same confirm as S
  if (act.kind === 'stop') return [{...state, popup: {kind: 'confirm', key, verb: 'stop-ingest'}}, null];
  const next = {...state, board: boardAct(state.board, key, act), message: ''};
  return [next, act.kind === 'owner' ? {type: 'saveBoardOwner', key, owner: act.owner} : null];
}

/**
 * A lane of an ingest board clicked: the cursor on that lane on the control screen (from the epics or
 * the standup screen too), the details following it as they follow the cursor. By name, the lane in the
 * repository of the board's lane first.
 */
function laneTo(state: PanelState, name: string, near: Lane | null, ctx: Context): [PanelState, Effect | null] {
  const target = laneNamed(name, [...ctx.lanes.values()], near);
  if (!target) return [{...state, message: `no lane ${name} in the view`}, null];
  const [control, effect] = switchScreen(state, 'control');
  const at = ctx.rows.findIndex((r) => r.kind === 'lane' && r.key === laneKey(target));
  if (at < 0) return [{...control, message: `${name} is not in the list: the filter or a fold hides it`}, effect];
  return [moveTo(control, ctx, at), effect];
}

/** v: the report tab shows its mermaid diagrams drawn or as source. The graph tab draws its boxes inline: there v does nothing. */
function boxesView(state: PanelState): PanelState {
  if (state.mode === 'detail' && state.tab === 'report') {
    return {...state, mermaidSource: !state.mermaidSource, message: state.mermaidSource ? 'mermaid: drawn' : 'mermaid: source'};
  }
  return state;
}

/** The node of the graph tab's boxes the user selected, for this lane only; null: the default (model/detail-lines.ts selectedNode). */
export function chosenNode(state: PanelState, lane: Lane | null): string | null {
  return lane && state.graphNode?.lane === laneKey(lane) ? state.graphNode.node : null;
}

/** < > and a click on a box: select a node of the graph tab's boxes. */
function nodePick(state: PanelState, intent: Extract<Intent, {type: 'nodeStep' | 'nodeSelect'}>, lane: Lane | null): PanelState {
  if (!lane || !lane.nodes.length || state.tab !== 'graph' || !['map', 'time'].includes(state.graphView)) return {...state, message: '< > select a node in the graph tab (1)'};
  // a pick in the wide preview opens the detail: the preview never scrolls, the detail does (to the Node box's last line)
  const open = state.mode === 'detail' ? {} : {mode: 'detail' as const, detailScroll: 0};
  if (intent.type === 'nodeSelect') return {...state, ...open, graphNode: {lane: laneKey(lane), node: intent.node}, message: ''};
  const at = lane.nodes.findIndex((n) => n.node === selectedNode(lane, chosenNode(state, lane))?.node);
  const n = lane.nodes.length;
  const next = lane.nodes[((at < 0 ? 0 : at + intent.delta) % n + n) % n] as Lane['nodes'][number];
  return {...state, ...open, graphNode: {lane: laneKey(lane), node: next.node}, message: ''};
}

/** P H R J U F T L: the selected node's file with that key opens with the system opener, as a click on it does. */
function nodeFile(state: PanelState, key: string, lane: Lane | null, ctx: Context): [PanelState, Effect | null] {
  if (!lane || state.tab !== 'graph') return [{...state, message: 'P H R J U F T L open a node\'s files in the graph tab (1)'}, null];
  const file = (ctx.nodeFiles ?? []).find((f) => f.key === key);
  const node = selectedNode(lane, chosenNode(state, lane))?.node ?? '';
  if (!file) return [{...state, message: `${key}: ${node} has no such file`}, null];
  return [state, {type: 'openUrl', url: file.path, missing: `${file.label}: ${file.path} is gone`}];
}

/** The observability tab's own keys: ← → , . step the sub-tab (wrapping), t shows the timeline, < > step the audit filter. */
function observeKey(state: PanelState, intent: Intent): PanelState | null {
  const stepObs = (delta: number): PanelState => {
    const i = OBS_TABS.indexOf(state.obsTab);
    return {...state, obsTab: OBS_TABS[(i + delta + OBS_TABS.length) % OBS_TABS.length] ?? 'metrics', detailScroll: 0, message: ''};
  };
  if (intent.type === 'fold' && intent.open !== null) return stepObs(intent.open ? 1 : -1);
  if (intent.type === 'reportFile') return stepObs(intent.delta);
  if (intent.type === 'timeView') return {...state, obsTab: 'timeline', detailScroll: 0, message: ''};
  if (intent.type === 'nodeStep') {
    if (state.obsTab !== 'audit') return {...state, message: '< > step the filter in the audit sub-tab'};
    const i = AUDIT_FILTERS.indexOf(state.auditFilter);
    return {...state, auditFilter: AUDIT_FILTERS[(i + intent.delta + AUDIT_FILTERS.length) % AUDIT_FILTERS.length] ?? 'all', detailScroll: 0, message: ''};
  }
  return null;
}

/** An intent on the details open on the epics or the standup screen: the control screen runs it on that one lane; the screen, its list and the cursor of control stay. */
function inDetail(state: PanelState, intent: Intent, ctx: Context, lane: Lane): [PanelState, Effect | null] {
  const as = asDetail(state, lane);
  const [next, effect] = update(as.state, intent, {...ctx, rows: [as.row]});
  const kept = {...next, screen: state.screen, mode: state.mode, cursorId: state.cursorId, scroll: state.scroll, inPlace: state.inPlace};
  if (next.mode === 'detail') return [kept, effect];
  return [state.screen === 'epics' ? leaveEpicsDetail(kept, ctx) : leaveStandupDetail(kept, ctx), effect];
}

/** One intent → the next state and, at most, one effect to run. */
export function update(state: PanelState, intent: Intent, ctx: Context): [PanelState, Effect | null] {
  // a click or a hover at a terminal line and column: state/hit.ts maps it (the Ink panel); here it does nothing
  if (intent.type === 'click' || intent.type === 'hover') return [state, null];
  // the details open on the epics or the standup screen take their keys and clicks, as on the control screen
  if (state.inPlace) {
    const open = inPlaceLane(state, ctx.lanes);
    if (!open) return update(closeInPlace(state), intent, ctx);
    const wide = ctx.map?.wide(open, ctx.layout.detail?.width ?? 80, state.mapLayout) ?? false;
    if (!state.popup && !state.filterEditing && detailTakes(state, intent, wide)) return inDetail(state, intent, ctx, open);
  }
  // no row of the epics screen shows: when rows come back, the cursor starts at the first one
  if (state.screen === 'epics' && state.epicsCursor && ctx.epics && !ctx.epics.items.length) return update({...state, epicsCursor: null, epicsScroll: 0}, intent, ctx);
  // i: the card's [dismiss]; s on a row of a lane whose card hands it over: that button. The same as a click on it
  if ((intent.type === 'cardDismiss' || (intent.type === 'start' && state.screen === 'control')) && !state.popup && !state.filterEditing && state.screen !== 'standup') {
    const at = ctx.rows[cursorIndex(state, ctx.rows)];
    const m = cardMoveOf(state, ctx, at);
    const over = m && intent.type === 'start' && keyActsOnMove('s', at, m) ? handOver(m) : null;
    if (m && over) return update(state, {type: 'card', move: m.ref, act: over.act}, ctx);
    if (intent.type === 'cardDismiss') {
      return m && ctx.cardHeight !== 0 ? update(state, {type: 'card', move: m.ref, act: 'dismiss'}, ctx) : [{...state, message: m ? 'i: the next move card is hidden (m shows it)' : 'nothing to dismiss'}, null];
    }
  }
  // the same on the epics screen, by its own cursor (state/epics.ts)
  if (intent.type === 'start' && state.screen === 'epics' && !state.popup && !state.filterEditing) {
    const button = epicsHandOver(state, ctx);
    if (button) return update(state, button, ctx);
  }
  // an armed CLOSED button: its timer, its own second press or click and the mouse moving keep it;
  // Esc only disarms; any other key or click disarms it and then acts (a click: state/hit.ts)
  if (intent.type === 'disarm') {
    if (state.cardArmed?.seq === intent.seq) return [{...state, cardArmed: null, message: ''}, null];
    return [state.armed?.seq === intent.seq ? {...state, armed: null, message: ''} : state, null];
  }
  // the card's armed [x]: its own second press and the mouse moving keep it; Esc only disarms; any other key or click disarms it and then acts
  if (state.cardArmed) {
    const onHeader = state.screen === 'control' && isFoldedNeeds(ctx.rows[cursorIndex(state, ctx.rows)]);
    const keeps = intent.type === 'wheel'
      || (intent.type === 'card' && intent.act === state.cardArmed.act && moveKey(intent.move) === state.cardArmed.move)
      || (intent.type === 'close' && onHeader && state.cardArmed.act === 'dismiss');
    if (!keeps) {
      const off = {...state, cardArmed: null, message: ''};
      return intent.type === 'back' ? [off, null] : update(off, intent, ctx);
    }
  }
  if (state.armed) {
    const keeps = intent.type === 'wheel'
      || (intent.type === 'closedButton' && intent.button === state.armed.button);
    if (!keeps) {
      const off = {...state, armed: null, message: ''};
      return intent.type === 'back' ? [off, null] : update(off, intent, ctx);
    }
  }
  // a note asking [confirm deletion?]: a click on that button or x on that note deletes it; the mouse
  // moving keeps it; any other key or click cancels it, and then acts (Esc only cancels; a click: state/hit.ts)
  if (state.noteArmed) {
    const on = ctx.rows[cursorIndex(state, ctx.rows)];
    const keeps = intent.type === 'wheel'
      || ((intent.type === 'close' || (intent.type === 'server' && intent.act === 'delete')) && on?.id === state.noteArmed);
    if (!keeps) {
      const off = {...state, noteArmed: null, message: ''};
      return intent.type === 'back' ? [off, null] : update(off, intent, ctx);
    }
  }
  if (intent.type === 'closedButton' && state.screen !== 'epics') return closedButton(state, intent.button, ctx);
  const lane = selectedLane(state, ctx);
  const row = ctx.rows[cursorIndex(state, ctx.rows)];
  // the cursor went from a monitor to a lane with no data tab: its graph tab, as drawn
  if (shownTab(state.tab, lane) !== state.tab) return update({...state, tab: shownTab(state.tab, lane), detailScroll: 0}, intent, ctx);

  // A popup takes every intent first (a click on its buttons: state/hit.ts).
  if (state.popup) return updatePopup(state, state.popup, intent, ctx);
  if (state.filterEditing) return [updateFilter(state, intent), null];
  // the top tabs: the standup screen takes its own keys; the control screen is the panel as before
  if (intent.type === 'screen') return switchScreen(state, intent.screen === 'toggle' ? nextScreen(state.screen) : intent.screen);
  // an ingest lane's board, in the details on any screen: [+done], and a lane of a task
  if (intent.type === 'board') return boardClick(state, intent.act, state.inPlace ? ctx.lanes.get(state.inPlace.key) ?? lane : lane);
  if (intent.type === 'laneTo') return laneTo(state, intent.lane, state.inPlace ? ctx.lanes.get(state.inPlace.key) ?? lane : lane, ctx);
  // a lifecycle button of the lane in the details: a confirm first (a mark writes the tracker's status)
  if (intent.type === 'lifecycleMark') {
    const at = state.inPlace ? ctx.lanes.get(state.inPlace.key) ?? lane : lane;
    if (!at?.lifecycle) return [state, null];
    return [{...state, popup: {kind: 'confirm', key: laneKey(at), verb: 'lifecycle', event: intent.event, text: markText(at, intent.event)}}, null];
  }
  if (state.screen === 'standup') {
    const st = standupUpdate(state, intent, ctx);
    if (st) return st;
  }
  if (state.screen === 'epics') {
    const ep = epicsUpdate(state, intent, ctx);
    if (ep) return ep;
    if (intent.type === 'nextKind') return [nextNeeds(state, ctx, undefined, intent.delta), null];
  }
  // a server under the cursor: its own keys (state/servers.ts); every other key goes on
  if (row?.kind === 'server') {
    const sv = serverUpdate(state, intent, row, ctx);
    if (sv) return sv;
  }
  if (row?.kind === 'terminal') {
    const tm = terminalUpdate(state, intent, row);
    if (tm) return tm;
  }
  if (intent.type === 'server') return [state, null];
  if (intent.type === 'card') return cardAct(state, intent, ctx);
  // w on a panel alert's title, or on the folded NEEDS YOU header that holds it: its [why]
  if (intent.type === 'why' && state.mode === 'list' && (isFoldedNeeds(row) || row?.kind === 'title')) {
    const m = isFoldedNeeds(row) ? cardMoveOf(state, ctx, row) : ctx.moves?.find((x) => x.kind === 'alert' && moveTitleRow(x)?.id === row?.id);
    if (m?.kind === 'alert') return cardAct(state, {type: 'card', move: m.ref, act: 'why'}, ctx);
  }
  if (intent.type === 'cardStep') return cardStep(state, intent.delta, ctx);
  // the folded NEEDS YOU header holds the card's item: a, s and x act on it, as its buttons do
  if (isFoldedNeeds(row) && state.mode === 'list' && (intent.type === 'answer' || intent.type === 'start' || intent.type === 'close' || intent.type === 'itemFiles')) {
    const m = cardMoveOf(state, ctx, row);
    if (m && m.tier === 1) {
      const act = intent.type === 'close' ? 'dismiss' : intent.type === 'itemFiles' ? 'files' : intent.type;
      return cardAct(state, {type: 'card', move: m.ref, act}, ctx);
    }
  }
  if (intent.type === 'epicsItem' || intent.type === 'epicsFold' || intent.type === 'epicsPr' || intent.type === 'epicsConfigSet') return [state, null];
  if (intent.type === 'epicsConfig') return [{...state, message: 'C opens the settings of the epics screen (` shows it)'}, null];
  if (intent.type === 'standupNote' || intent.type === 'standupItem' || intent.type === 'standupFold' || intent.type === 'standupCopyDay' || intent.type === 'standupFoldAll' || intent.type === 'standupShareItem') return [{...state, message: `c copies the standup note on the standup screen (\` shows it)`}, null];
  if (intent.type === 'standupArchive') return [{...state, message: `A opens the standup archive on the standup screen (\` shows it)`}, null];

  if (intent.type === 'alerts') return [{...state, popup: {kind: 'alerts', scroll: 0}}, null];
  if (intent.type === 'stats') return [{...state, popup: {kind: 'stats', scroll: 0}}, null];
  if (intent.type === 'look') return [{...state, popup: {kind: 'look', cursor: 0}, message: ''}, null];
  if (intent.type === 'lookStep' || intent.type === 'lookReset') return [state, null];
  // the observability tab: its sub-tabs (← → , . t, a click on a name) and the audit filter (< >, a click on a chip)
  if (intent.type === 'obsTab') return [{...state, mode: lane ? 'detail' : state.mode, tab: 'observe', obsTab: intent.tab, detailScroll: 0, message: ''}, null];
  if (intent.type === 'auditFilter') return [{...state, auditFilter: intent.filter, detailScroll: 0, message: ''}, null];
  if (state.mode === 'detail' && state.tab === 'observe' && lane) {
    const obs = observeKey(state, intent);
    if (obs) return [obs, null];
  }
  if (intent.type === 'strip') return [{...state, strip: !state.strip, message: state.strip ? 'overview strip and next move card hidden (m shows them)' : ''}, null];
  // t is per tab: the outline in the report tab, else the graph tab's node list or time view
  if (intent.type === 'timeView' && state.mode === 'detail' && state.tab === 'report' && lane) return [reportKey(state, {type: 'outline'}, lane, ctx), null];
  if (intent.type === 'timeView') return timeView(state, ctx);
  if (intent.type === 'graphView') return state.graphView === intent.view ? [state, null] : showView(state, ctx, intent.view);
  if (intent.type === 'mapLayout') return state.mapLayout === intent.layout ? [state, null] : [{...state, mapLayout: intent.layout, detailScroll: 0, message: ''}, {type: 'saveLayout', layout: intent.layout}];
  if (intent.type === 'boxes') return [boxesView(state), null];
  if (intent.type === 'nodeStep' || intent.type === 'nodeSelect') return [nodePick(state, intent, lane), null];
  if (intent.type === 'nodeFile') return nodeFile(state, intent.key, lane, ctx);
  // w in the data tab: the next time window of its graphs, as in the data pane
  if (intent.type === 'why' && state.mode === 'detail' && state.tab === 'data') {
    const i = WINDOWS.findIndex((w) => w.ms === state.dataWindowMs);
    return [{...state, dataWindowMs: WINDOWS[(i + 1) % WINDOWS.length]?.ms ?? Number.POSITIVE_INFINITY, message: ''}, null];
  }
  // w and l act in the graph tab only (keys are per tab)
  if (intent.type === 'why' || intent.type === 'rounds') {
    if (!lane) return [{...state, message: 'select a lane first'}, null];
    if (state.mode === 'detail' && state.tab !== 'graph') return [{...state, message: 'w and l act in the graph tab (1)'}, null];
    if (intent.type === 'why') return [{...state, popup: {kind: 'why', key: laneKey(lane), scroll: 0}}, null];
    const st = stationAt(lane, ctx.now ?? new Date().toISOString(), state.station);
    if (!st) return [{...state, message: 'no station'}, null];
    return [{...state, popup: {kind: 'rounds', key: laneKey(lane), station: Math.max(0, state.station), scroll: 0}}, null];
  }
  // the map's station cursor: ↑↓ in a tall map, ←→ in a wide one; Enter opens the station
  if (onMap(state) && lane) {
    const width = ctx.layout.detail?.width ?? 80;
    const wide = ctx.map?.wide(lane, width, state.mapLayout) ?? false;
    if (intent.type === 'move' && !wide) return [moveStation(state, lane, intent.delta, ctx), null];
    if (intent.type === 'fold' && wide && intent.open !== null) return [moveStation(state, lane, intent.open ? 1 : -1, ctx), null];
    if (intent.type === 'activate') {
      const st = stationAt(lane, ctx.now ?? new Date().toISOString(), state.station);
      if (!st) return [state, null];
      return st.target ? [state, {type: 'openUrl', url: st.target}] : [{...state, message: `${st.name}: nothing to open`}, null];
    }
  }
  if (intent.type === 'reportFile' || intent.type === 'heading' || intent.type === 'outline') {
    if (state.mode !== 'detail' || state.tab !== 'report' || !lane) return [{...state, message: ', . { } and t act in the report tab (2)'}, null];
    return [reportKey(state, intent, lane, ctx), null];
  }
  if (state.mode === 'detail' && state.tab === 'report' && lane && intent.type === 'activate') {
    // Enter opens the selected file with the system opener (the keyboard path of a click on its path)
    const files = reportFiles(lane);
    const file = files[Math.max(0, Math.min(state.fileCursor, files.length - 1))];
    if (file) return [state, {type: 'openUrl', url: file.path}];
  }
  if (state.mode === 'detail') {
    const next = scrolled(state.detailScroll, intent, ctx.detail);
    if (next !== null) return [{...state, detailScroll: next}, null];
  }

  switch (intent.type) {
    case 'move': return [step(state, ctx, intent.delta), null];
    case 'page': return [step(state, ctx, intent.direction * Math.max(1, ctx.listHeight - 2)), null];
    case 'edge': {
      const idx = intent.to === 'first' ? ctx.rows.findIndex(isSelectable) : ctx.rows.findLastIndex(isSelectable);
      return [moveTo(state, ctx, idx), null];
    }
    case 'nextKind': {
      // NEEDS YOU folded: n puts the next waiting item on the card, the cursor on the header
      if (intent.kind === 'needs' && ctx.moves && ctx.rows.some(isFoldedNeeds)) return [nextNeeds(state, ctx, row, intent.delta), null];
      // lane head rows: drawn for a folded lane too, so the cursor always lands on a row that exists
      const heads = ctx.rows.flatMap((r, index) => (r.kind === 'lane' ? [{index, lane: r.lane}] : []));
      const hit = nextOfKind(heads, cursorIndex(state, ctx.rows), intent.kind, intent.delta);
      if (!hit) return [{...state, message: KIND_NONE[intent.kind]}, null];
      return [{...moveTo(state, ctx, hit.index), message: kindLine(intent.kind, hit)}, null];
    }
    case 'activate': {
      if (!row) return [state, null];
      if (state.mode === 'detail') return [state, null];
      switch (row.kind) {
        // a monitor row in its group unfolds (what it watches, its last line) and folds again; an ingest row too
        case 'lane': return (row.lane.section === 'monitoring' && row.lane.monitor) || (row.lane.section === 'ingestion' && row.lane.ingest)
          ? [{...state, flipped: withFlip(state.flipped, row.key), cursorId: row.id}, null]
          : [{...state, mode: 'detail', tab: 'graph', detailScroll: 0}, null];
        case 'pr': return [state, {type: 'openUrl', url: row.url}];
        case 'prompt': return [state, {type: 'typePrompt', session: row.session, entry: row.entry, index: row.index, text: row.text}];
        case 'more': return [{...state, allClosed: true}, null];
        // the NEEDS YOU or the SERVERS header: Enter opens the section
        case 'header': case 'servershead': {
          const section = foldSectionOf(row);
          return section ? sectionFold(state, section, true, ctx) : [state, null];
        }
        // a note folds or unfolds: its entries show under it
        case 'note': return [{...state, flipped: withFlip(state.flipped, row.id), cursorId: row.id}, null];
        case 'question': return lane && row.ref ? answerPopup(state, lane, row.ref) : [state, null];
        case 'title': {
          // a lane request opens the answer popup; an orchestrator entry types its first prompt
          if (row.dismiss.kind !== 'orch') return lane && row.ref ? answerPopup(state, lane, row.ref) : [state, null];
          // a grouped need folds or unfolds; its lines carry their own [send]
          if (row.fold) return [{...state, flipped: withFlip(state.flipped, row.fold.key), cursorId: row.id}, null];
          const {session, id} = row.dismiss;
          if (ctx.needs?.some((n) => n.session === session && n.id === id && n.terminal !== undefined)) return startOf(state, row, lane, ctx);
          const first = ctx.rows.find((r) => r.kind === 'prompt' && r.id === `O${session}:${id}:0`);
          return first?.kind === 'prompt' ? [state, {type: 'typePrompt', session, entry: id, index: 0, text: first.text}] : [{...state, message: 'nothing to type here; x dismisses it'}, null];
        }
        default: return [state, null];
      }
    }
    case 'back':
      if (state.zoom) return [{...state, zoom: false}, null];
      if (state.mode === 'detail') return [{...state, mode: 'list'}, null];
      if (state.filter) return [{...state, filter: '', scroll: 0, message: 'filter cleared'}, null];
      return [{...state, message: ''}, null];
    case 'fold': {
      // the NEEDS YOU or the SERVERS header: ← folds the section, → unfolds it, Space toggles
      const section = foldSectionOf(row);
      if (section) return sectionFold(state, section, intent.open ?? !state[FOLDS[section].key], ctx);
      // a note: ← folds, → unfolds, Space toggles
      if (row?.kind === 'note') {
        if (intent.open === (!row.folded)) return [state, null];
        return [{...state, flipped: withFlip(state.flipped, row.id), cursorId: row.id}, null];
      }
      if (!lane || row?.kind === 'more') return [row?.kind === 'more' ? {...state, allClosed: intent.open !== false} : state, null];
      const key = laneKey(lane);
      const head = ctx.rows.find((r) => r.kind === 'lane' && r.key === key);
      const folded = head?.kind === 'lane' && head.folded;
      if (intent.open === true && !folded) return [state, null];
      if (intent.open === false && folded) return [state, null];
      return [{...state, flipped: withFlip(state.flipped, key), cursorId: `L${key}`}, null];
    }
    case 'foldGroup': return foldGroup(state, intent.section, intent.open, ctx);
    case 'tabTo':
      if (lane && !tabsOf(lane).includes(intent.tab)) return [{...state, message: '7: only a monitor has a data tab'}, null];
      if (state.mode === 'detail') return [intent.tab === state.tab ? state : {...state, tab: intent.tab, detailScroll: 0, fileCursor: 0}, null];
      return lane ? [{...state, mode: 'detail', tab: intent.tab, detailScroll: 0}, null] : [{...state, message: 'select a lane first'}, null];
    case 'open': return [state, {type: 'openUrl', url: intent.url}];
    case 'openPlan': return [state, {type: 'openUrl', url: intent.path, missing: intent.view === 'html' ? 'no HTML yet: plan-view.sh render' : 'no plan file'}];
    case 'openFiles': return [state, {type: 'openFiles', paths: intent.paths}];
    // Alt+<n> outside the answer popup: no file to open
    case 'answerFile': return [state, null];
    case 'itemFiles': {
      // no row selected yet: the item of the next move card
      const m = row ? undefined : cardMoveOf(state, ctx, row);
      return openItemFiles(state, m ? moveFiles(m) : itemFileButtons(row, lane, ctx));
    }
    case 'choose': return choose(state, intent, ctx);
    case 'standupMark': {
      const target = ctx.lanes.get(intent.key);
      if (!target) return [{...state, message: 'that lane is gone'}, null];
      const prefix = standupTargetPrefix(target);
      if ([...state.pending.keys()].some((k) => k.startsWith(prefix))) return [{...state, message: 'the last standup write still runs'}, null];
      const write = markWrite(target, intent.id);
      if (!write) return [{...state, message: `no standup entry ${intent.id}`}, null];
      // the marker it writes shows at once (and a second click reads it), until the view agrees or the write fails
      const standupShared = withMarkerWrite(state.standupShared, intent.key, sharedAfter(write), Date.now());
      return [{...state, message: '', standupShared}, {type: 'standupMark', lane: target, write, entry: intent.id}];
    }
    case 'standupExclude': {
      const target = ctx.lanes.get(intent.key);
      if (!target) return [{...state, message: 'that lane is gone'}, null];
      const prefix = standupTargetPrefix(target);
      if ([...state.pending.keys()].some((k) => k.startsWith(prefix))) return [{...state, message: 'the last standup write still runs'}, null];
      const entry = standupOf(target).entries.find((e) => e.id === intent.id);
      if (!entry) return [{...state, message: `no standup entry ${intent.id}`}, null];
      const exclude = !isExcluded(entry);
      const standupShared = withExcludeWrite(state.standupShared, intent.key, intent.id, exclude, Date.now());
      return [{...state, message: '', standupShared}, {type: 'standupExclude', lane: target, id: intent.id, exclude}];
    }
    case 'standupShare': return shareLanes(state, intent.keys.flatMap((k) => { const l = ctx.lanes.get(k); return l ? [l] : []; }), '');
    case 'addressAll': return addressAllOf(state, ctx);
    case 'afkOff': return afkOffOf(state, ctx);
    case 'start':
      // s on an ingest lane's own row in INGESTION: start its open proposal or next buffered item
      if (row?.kind === 'lane' && lane && lane.section === 'ingestion' && lane.ingest) return [state, {type: 'startIngest', lane}];
      return startOf(state, row, lane, ctx);
    case 'zoom':
      if (state.zoom) return [{...state, zoom: false}, null];
      if (state.mode !== 'detail' || !ctx.layout.detail || ctx.layout.detail.left > 0) return [{...state, message: 'z zooms the detail in a narrow pane'}, null];
      return [{...state, zoom: true}, null];
    case 'tab': {
      if (state.mode !== 'detail') return [state, null];
      const tabs = tabsOf(lane);
      const next = tabs[(tabs.indexOf(state.tab) + intent.delta + tabs.length) % tabs.length] ?? 'graph';
      return [{...state, tab: next, detailScroll: 0, fileCursor: 0}, null];
    }
    case 'answer': {
      if (!lane) return [{...state, message: 'select a lane first'}, null];
      const own = (row?.kind === 'title' || row?.kind === 'question') && row.ref?.kind === 'block' ? row.ref : undefined;
      const off = buttonOff({act: 'answer', lane, ...(own ? {ref: own} : {})});
      if (off) return [{...state, message: off}, null];
      // a title or question row answers its own request; else the only one, or a picker of all of them
      if ((row?.kind === 'title' || row?.kind === 'question') && row.ref && rowLaneKey(row) === laneKey(lane)) return answerPopup(state, lane, row.ref);
      const refs = answerable(lane).map((r) => r.ref);
      if (refs.length > 1) return [{...state, popup: {kind: 'pick', key: laneKey(lane), refs, cursor: 0}}, null];
      return refs[0] ? answerPopup(state, lane, refs[0]) : [state, null];
    }
    case 'goTo': {
      // a NEEDS YOU item that points at a pane: switch to that pane (the pane [go to] effect); it types nothing
      const focus = row?.kind === 'title' ? focusOf(row) : null;
      if (focus) return [state, focus];
      if (row?.kind === 'question' && row.ref?.kind === 'block') return [state, focusPaneOf(row.ref.agent)];
      if (row?.kind === 'title' && row.dismiss.kind === 'orch') return [{...state, message: 'no pane for this item'}, null];
      if (!lane) return [{...state, message: 'select a lane first'}, null];
      const off = buttonOff({act: 'focus', lane});
      return off ? [{...state, message: off}, null] : [state, {type: 'focusAgent', lane}];
    }
    case 'openPr': {
      const url = row?.kind === 'pr' ? row.url : lane?.prs[0]?.url;
      return url ? [state, {type: 'openUrl', url}] : [{...state, message: 'no pull request here'}, null];
    }
    case 'refresh': return [state, {type: 'refresh'}];
    case 'stopMonitor':
      if (!lane || !(lane.monitor || closableIngest(lane)) || lane.state !== 'monitoring') return [{...state, message: 'S stops a MONITORING lane or an INGESTION lane'}, null];
      // an ingest lane stops after a yes: its [stop] sits next to its fetch time, a stray click must not stop it
      if (lane.ingest && !lane.monitor) return [{...state, popup: {kind: 'confirm', key: laneKey(lane), verb: 'stop-ingest'}}, null];
      return [state, {type: 'stopMonitor', lane}];
    case 'dataPane':
      if (!lane || !lane.monitor) return [{...state, message: 'D: select a monitor lane'}, null];
      return [state, {type: 'dataToggle', lane}];
    case 'close':
      if (row?.kind === 'title' && state.mode === 'list') return dismissOf(state, row, ctx);
      if (row?.kind === 'note' && state.mode === 'list') return noteDelete(state, row);
      // a monitor closes from MONITORING or DONE (also under NEEDS YOU), after a yes: monitor.sh close
      if (lane && closableMonitor(lane)) {
        return [{...state, popup: {kind: 'confirm', key: laneKey(lane), verb: 'close-monitor', questions: openRequests(lane).length}}, null];
      }
      // an ingest lane closes from INGESTION or DONE (also under NEEDS YOU), after a yes: ingest.sh close
      if (lane && closableIngest(lane)) {
        return [{...state, popup: {kind: 'confirm', key: laneKey(lane), verb: 'close-ingest', questions: openRequests(lane).length}}, null];
      }
      if (!lane || !(lane.section === 'done' || lane.section === 'closed')) {
        return [{...state, message: 'x moves a DONE lane to CLOSED'}, null];
      }
      return [{...state, popup: {kind: 'confirm', key: laneKey(lane), verb: lane.section === 'closed' ? 'clear' : 'close'}}, null];
    case 'help': return [{...state, popup: {kind: 'help', scroll: 0}}, null];
    case 'filterStart': return [{...state, filterEditing: true, message: ''}, null];
    case 'wheel': {
      // from the offset on screen, so a stale offset past the end never comes back; no change, no redraw
      const scroll = clampScroll(listScroll(state, ctx) + intent.lines * WHEEL_STEP, ctx.rows.length, ctx.listHeight);
      return [scroll === state.scroll ? state : {...state, scroll}, null];
    }
    case 'text': case 'edit': case 'caret': case 'submit': case 'cardDismiss': case 'closedButton':
      return [state, null];
  }
}

/**
 * The card on a move, and the cursor on its row: a folded NEEDS YOU lane unfolds first (by the fold rule), in
 * the same state, so its title row is drawn. While the NEEDS YOU section is folded, a tier 1 move's row is
 * not drawn: the cursor goes to the section's header, which holds the card's item. Never an id not in the rows.
 */
export function focusMove(state: PanelState, ctx: Context, m: Move): PanelState {
  if (state.screen === 'epics') return focusEpic(state, ctx, m);
  const card = {...state, cardMove: moveKey(m.ref)};
  if (m.tier === 1 && ctx.rows.some(isFoldedNeeds)) {
    const at = ctx.rows.findIndex((r) => r.id === NEEDS_HEADER_ID);
    return at >= 0 ? moveTo(card, ctx, at) : {...card, message: ''};
  }
  const flipped = m.ref.kind === 'request' && m.lane ? unfolded(state.flipped, m.lane) : state.flipped;
  const rows = flipped === state.flipped ? ctx.rows : ctx.rowsWith?.(flipped) ?? ctx.rows;
  const id = moveRowId(m);
  let idx = rows.findIndex((r) => r.id === id);
  if (idx < 0) idx = rows.findIndex((r) => r.id === `L${moveLaneKey(m) ?? ''}`);
  if (idx < 0) return {...card, flipped, message: ''};
  return moveTo({...card, flipped}, {...ctx, rows}, idx);
}

/** Shift+← →: the card's [‹][›] from the keys, while the card is drawn. */
function cardStep(state: PanelState, delta: 1 | -1, ctx: Context): [PanelState, Effect | null] {
  const ms = ctx.moves ?? [];
  const drawn = ctx.cardHeight !== undefined ? ctx.cardHeight > 0 : state.strip && state.screen !== 'standup';
  if (!drawn) return [{...state, message: 'Shift+← →: the next move card is hidden (m shows it)'}, null];
  if (!ms.length) return [{...state, message: 'nothing to step: nothing needs you'}, null];
  const at = Math.max(0, cardIndex(state, ctx, ctx.rows[cursorIndex(state, ctx.rows)]));
  return [focusMove(state, ctx, ms[(at + delta + ms.length) % ms.length] as Move), null];
}

/** n while NEEDS YOU is folded: the next (delta 1) or previous tier 1 move on the card, wrapping; the footer says which of how many. */
function nextNeeds(state: PanelState, ctx: Context, row: Row | undefined, delta: 1 | -1): PanelState {
  const ms = ctx.moves ?? [];
  const t1 = ms.filter((m) => m.tier === 1);
  if (!t1.length) return {...state, message: KIND_NONE.needs};
  const at = t1.indexOf(cardMoveOf(state, ctx, row) as Move);
  const i = at < 0 ? (delta > 0 ? 0 : t1.length - 1) : (at + delta + t1.length) % t1.length;
  const m = t1[i] as Move;
  return {...focusMove(state, ctx, m), message: `${KIND_WORD.needs} ${i + 1} of ${t1.length} · ${m.name}`};
}

/** Whether the card's button `act` of the move with key `k` is armed. */
function armedOn(state: PanelState, k: string, act: CardAct): boolean {
  return state.cardArmed?.move === k && state.cardArmed.act === act;
}

/** The card's button `act` of the move with key `k` armed (a new arm number for its 5 s timer), with its footer line. */
function arm(state: PanelState, k: string, act: CardAct, message: string): PanelState {
  const seq = state.armSeq + 1;
  return {...state, cardArmed: {move: k, act, seq}, armSeq: seq, message};
}

/** The open buttons of the row's item: its request, its orchestrator entry, else the lane's first request with files. */
function itemFileButtons(row: Row | undefined, lane: Lane | null, ctx: Context): Button[] {
  if (row?.kind === 'title' && row.dismiss.kind === 'orch') {
    const {session, id} = row.dismiss;
    return fileButtonList(ctx.needs?.find((n) => n.session === session && n.id === id)?.files, undefined);
  }
  if (!lane) return [];
  const r = (row?.kind === 'title' || row?.kind === 'question') && row.ref ? findRequest(lane, row.ref) : openRequests(lane).find((x) => x.files?.length);
  return fileButtonList(r?.files, r?.options);
}

/** One button opens at once; several open the list of them. */
function openItemFiles(state: PanelState, buttons: readonly Button[]): [PanelState, Effect | null] {
  const [first] = buttons;
  if (!first) return [{...state, message: 'no files with this item'}, null];
  if (buttons.length === 1 && first.intent.type === 'openFiles') return [state, {type: 'openFiles', paths: first.intent.paths}];
  return [{...state, popup: {kind: 'files', buttons, cursor: 0}}, null];
}

/** A button of the next move card: resolved against the card's move (ctx.moves), never against the cursor row. */
function cardAct(state: PanelState, intent: Extract<Intent, {type: 'card'}>, ctx: Context): [PanelState, Effect | null] {
  const ms = ctx.moves ?? [];
  const k = moveKey(intent.move);
  const at = ms.findIndex((x) => moveKey(x.ref) === k);
  const m = ms[at];
  if (!m) return [{...state, message: 'that item is gone'}, null];
  const lane = m.lane;
  const qid = m.ref.kind === 'request' && m.ref.ref.kind === 'question' ? m.ref.ref.id : null;
  // a grey button: the same rule that made it grey says why, and nothing is sent
  const hk = handKey(m);
  const off = intent.act === 'step' ? buttonOff({act: 'step', count: ms.length}) : cardOff(m, intent.act, hk !== null && state.handed.has(hk));
  if (off) return [{...state, cardArmed: null, message: off}, null];
  switch (intent.act) {
    case 'choose':
      if (m.ref.kind !== 'request' || qid === null || !intent.label) return [{...state, message: 'that approval question is gone or changed; nothing sent'}, null];
      return choose(state, {type: 'choose', key: m.ref.key, id: qid, label: intent.label}, ctx);
    case 'openHtml': {
      const b = lane && qid !== null ? approvalBanners(lane, ctx.real ?? new Map<string, string>()).find((x) => x.id === qid) : undefined;
      return b ? [state, {type: 'openUrl', url: planHtml(b.ref), missing: 'no HTML yet: plan-view.sh render'}] : [{...state, message: 'no plan file for this question'}, null];
    }
    case 'answer':
      return lane && m.ref.kind === 'request' ? answerPopup(state, lane, m.ref.ref) : [{...state, message: 'nothing to answer here'}, null];
    case 'start':
      return startOf(state, moveTitleRow(m) ?? undefined, lane, ctx);
    case 'why': {
      const cf = m.kind === 'monitor-check' && lane ? checkFailed(lane) : null;
      if (cf && lane) return [{...state, cardArmed: null, message: '', popup: {kind: 'note', title: 'monitor', text: checkFailedWhy(lane, cf), scroll: 0}}, null];
      return m.kind === 'alert' && m.need ? [{...state, cardArmed: null, message: '', popup: {kind: 'note', title: 'alert', text: alertWhyText(m.need, [...ctx.lanes.values()]), scroll: 0}}, null]
        : [{...state, message: 'nothing to explain here'}, null];
    }
    case 'fix': case 'approve': {
      if (m.kind === 'alert' && m.need) return alertFix({...state, cardArmed: null}, m.need, ctx);
      if (m.kind === 'monitor-check') return checkFix({...state, cardArmed: null}, lane, ctx);
      const next = lane ? laneNext(lane) : null;
      const over = handOver(m);
      if (!lane || !next?.wanted || over?.act !== intent.act) return [{...state, cardArmed: null, message: 'that item is gone'}, null];
      if (intent.act === 'approve' && !armedOn(state, k, 'approve')) return [arm(state, k, 'approve', `a second press on [confirm?] asks the orchestrator to ${next.wanted === 'merge' ? `merge ${lane.lane}` : `mark the pull request of ${lane.lane} ready`}; Esc cancels`), null];
      const item: StartItem = {kind: 'lane-next', id: null, about: next.about, wanted: next.wanted, lane, title: lane.lane, text: next.text, since: lane.state_since};
      return [{...state, cardArmed: null, message: ''}, {type: 'startItem', item, owner: lane.owner, message: startMessage(item, ctx.now ?? new Date().toISOString())}];
    }
    case 'focus':
      if (m.request?.ref.kind === 'block') return [state, focusPaneOf(m.request.ref.agent)];
      if (m.need?.terminal !== undefined) { const title = moveTitleRow(m); return [state, title?.kind === 'title' ? focusOf(title) : null]; }
      return lane ? [state, {type: 'focusAgent', lane}] : [{...state, message: 'no lane agent for this one'}, null];
    case 'dismiss': {
      const title = moveTitleRow(m);
      const card = cardDismiss(m);
      if (card && lane) {
        if (armedOn(state, k, 'dismiss')) return [{...state, cardArmed: null, message: ''}, {type: 'dismiss', target: card, lane, title: lane.lane}];
        return [arm(state, k, 'dismiss', 'a second press on [confirm?] hides this card until its problem changes; the lane goes on as before; Esc cancels'), null];
      }
      if (!title) return [{...state, message: 'nothing to dismiss here'}, null];
      if (armedOn(state, k, 'dismiss')) return dismissOf({...state, cardArmed: null, message: ''}, title, ctx);
      if (title.dismiss.kind === 'none') return dismissOf(state, title, ctx);
      return [arm(state, k, 'dismiss', 'a second click on [confirm?] dismisses it; Esc cancels'), null];
    }
    case 'toDone':
      if (m.kind !== 'merged' || !lane) return [{...state, cardArmed: null, message: 'that item is gone'}, null];
      if (armedOn(state, k, 'toDone')) return [{...state, cardArmed: null, message: ''}, {type: 'doneLane', lane}];
      return [arm(state, k, 'toDone', `a second click on [confirm?] moves ${lane.lane} to DONE; Esc cancels`), null];
    case 'toClosed':
      if (m.kind !== 'done' || !lane) return [{...state, cardArmed: null, message: 'that item is gone'}, null];
      if (armedOn(state, k, 'toClosed')) return [{...state, cardArmed: null, message: ''}, {type: 'closeLane', lane}];
      return [arm(state, k, 'toClosed', `a second click on [confirm?] moves ${lane.lane} to CLOSED; Esc cancels`), null];
    case 'openPr': {
      const url = intent.url !== undefined ? lane?.prs.find((p) => p.url === intent.url)?.url : movePrUrl(lane);
      return url ? [state, {type: 'openUrl', url}] : [{...state, message: 'no pull request here'}, null];
    }
    case 'files': return m.request?.hub ? [state, {type: 'openUrl', url: m.request.hub.url}] : openItemFiles(state, moveFiles(m));
    case 'show':
      if (state.screen === 'epics' && lane) return [openInPlace(focusMove(state, ctx, m), lane, 'graph'), null];
      return [{...focusMove(state, ctx, m), mode: 'detail', tab: 'graph', detailScroll: 0}, null];
    case 'step': {
      const n = ms.length;
      const to = ms[(at + (intent.delta ?? 1) + n) % n] as Move;
      return [focusMove(state, ctx, to), null];
    }
  }
}

/** [delete] (or x) on a note: the first asks [confirm deletion?]; the second, on the same note, deletes it. */
export function noteDelete(state: PanelState, row: Extract<Row, {kind: 'note'}>): [PanelState, Effect | null] {
  if (state.noteArmed !== row.id) return [{...state, noteArmed: row.id, cursorId: row.id, message: `delete note "${row.name}"? a click on [confirm deletion?] or x deletes it; anything else cancels`}, null];
  return [{...state, noteArmed: null, message: ''}, {type: 'deleteNote', session: row.session, name: row.name}];
}

/**
 * The new first line of a scrollable view for a scroll intent, or null when the
 * intent does not scroll. Up/Down: 1 line; PgUp/PgDn: a window less one line;
 * the wheel: 3 lines a notch; g/G: top/bottom.
 */
export function scrolled(scroll: number, intent: Intent, ext: Extent): number | null {
  const page = Math.max(1, ext.rows - 2);
  let next: number;
  switch (intent.type) {
    case 'move': next = scroll + intent.delta; break;
    case 'page': next = scroll + intent.direction * page; break;
    case 'wheel': next = scroll + intent.lines * WHEEL_STEP; break;
    case 'edge': next = intent.to === 'first' ? 0 : Number.MAX_SAFE_INTEGER; break;
    default: return null;
  }
  return clampWindow(next, ext.total, ext.rows);
}

function updateFilter(state: PanelState, intent: Intent): PanelState {
  switch (intent.type) {
    case 'submit': return {...state, filterEditing: false, filterCursor: null};
    case 'back': return {...state, filterEditing: false, filterCursor: null, filter: '', scroll: 0, epicsScroll: 0};
    default: {
      // one line: the line ends of a paste are spaces
      const now = applyEdit({text: state.filter, cursor: state.filterCursor ?? state.filter.length}, intent.type === 'text' ? {...intent, text: intent.text.replace(/[\r\n]+/g, ' ')} : intent);
      if (!now) return state;
      return now.text === state.filter ? {...state, filterCursor: now.cursor} : {...state, filter: now.text, filterCursor: now.cursor, scroll: 0, epicsScroll: 0};
    }
  }
}

export function updatePopup(state: PanelState, popup: Popup, intent: Intent, ctx: Context): [PanelState, Effect | null] {
  const closed = {...state, popup: null};
  if (intent.type === 'back') return [isTextPopup(popup) ? {...closed, drafts: keepDraft(state.drafts, popup.kind === 'answer' ? draftKey(popup.key, popup.ref) : SETUP_TARGET, popup.draft)} : closed, null];
  // while its send runs, a text box takes no key but Esc
  if (isTextPopup(popup) && popup.sending) return [state, null];
  if (popup.kind === 'outline') {
    const heads = ctx.headings ?? [];
    const move = (to: number): [PanelState, Effect | null] => {
      const cursor = Math.max(0, Math.min(heads.length - 1, to));
      const win = windowFor(heads.length, ctx.popup.rows);
      return [{...state, popup: {...popup, cursor, scroll: Math.min(win.max, keepVisible(popup.scroll, cursor, win.rows))}}, null];
    };
    switch (intent.type) {
      case 'move': return move(popup.cursor + intent.delta);
      case 'page': return move(popup.cursor + intent.direction * Math.max(1, ctx.popup.rows - 1));
      case 'edge': return move(intent.to === 'first' ? 0 : heads.length - 1);
      case 'outline': return [closed, null];
      case 'submit': case 'activate': {
        const h = heads[popup.cursor];
        return [h ? {...closed, detailScroll: clampWindow(h.line, ctx.detail.total, ctx.detail.rows)} : closed, null];
      }
      default: return [state, null];
    }
  }
  if (popup.kind === 'epicsConfig') return epicsConfigUpdate(state, popup, intent, ctx);
  if (popup.kind === 'look') {
    // each change is drawn at once and saved at once: there is no apply step
    const save = (look: Look): [PanelState, Effect | null] => [{...state, look}, {type: 'saveLook', look}];
    switch (intent.type) {
      case 'move': return [{...state, popup: {...popup, cursor: Math.max(0, Math.min(LOOK_KINDS.length - 1, popup.cursor + intent.delta))}}, null];
      case 'lookStep': {
        const kind = intent.kind ?? LOOK_KINDS[popup.cursor] ?? 'line';
        const cursor = intent.kind ? Math.max(0, LOOK_KINDS.indexOf(intent.kind)) : popup.cursor;
        const [next, effect] = save(stepLook(state.look, kind, intent.delta));
        return [{...next, popup: {...popup, cursor}}, effect];
      }
      case 'lookReset': return save(TODAY);
      case 'look': return [closed, null];
      default: return [state, null];
    }
  }
  if (popup.kind === 'files') {
    const to = (cursor: number): [PanelState, Effect | null] => [{...state, popup: {...popup, cursor: Math.max(0, Math.min(popup.buttons.length - 1, cursor))}}, null];
    const chosen = intent.type === 'submit' || intent.type === 'activate' ? popup.buttons[popup.cursor]?.intent : intent;
    switch (chosen?.type) {
      case 'openFiles': return [closed, {type: 'openFiles', paths: chosen.paths}];
      case 'move': return to(popup.cursor + chosen.delta);
      case 'edge': return to(chosen.to === 'first' ? 0 : popup.buttons.length - 1);
      case 'itemFiles': return [closed, null];
      default: return [state, null];
    }
  }
  if (popup.kind === 'pick') {
    const lane = ctx.lanes.get(popup.key);
    if (intent.type === 'move') return [{...state, popup: {...popup, cursor: Math.max(0, Math.min(popup.refs.length - 1, popup.cursor + intent.delta))}}, null];
    if (intent.type !== 'submit') return [state, null];
    const ref = popup.refs[popup.cursor];
    return lane && ref ? answerPopup(closed, lane, ref) : [closed, null];
  }
  if (popup.kind !== 'confirm') {
    const next = scrolled(popup.scroll, intent, ctx.popup);
    if (next !== null) return [{...state, popup: {...popup, scroll: next}}, null];
  }
  switch (popup.kind) {
    case 'help':
      return [intent.type === 'help' || intent.type === 'submit' ? closed : state, null];
    case 'alerts':
      return [intent.type === 'alerts' || intent.type === 'submit' ? closed : state, null];
    case 'stats':
      return [intent.type === 'stats' || intent.type === 'submit' ? closed : state, null];
    case 'why':
      return [intent.type === 'why' || intent.type === 'submit' ? closed : state, null];
    case 'note':
      return [intent.type === (popup.title === 'archive' ? 'standupArchive' : popup.title === 'alert' || popup.title === 'monitor' ? 'why' : 'standupNote') || intent.type === 'submit' ? closed : state, null];
    case 'rounds': {
      if (intent.type === 'rounds') return [closed, null];
      if (intent.type !== 'submit' && intent.type !== 'activate') return [state, null];
      // [open lane history]: the lane file in the user's opener; the panel itself never reads it
      const file = ctx.lanes.get(popup.key)?.lane_file;
      return file ? [closed, {type: 'openUrl', url: file}] : [{...state, message: 'n/a: engine too old (no lane_file)'}, null];
    }
    case 'confirm': {
      if (intent.type !== 'submit' && intent.type !== 'close') return [state, null];
      const lane = ctx.lanes.get(popup.key);
      // the lane closed since the question, or a closed and an open lane have this name: never act on the other kind
      if (lane && (lane.section === 'closed') !== (popup.verb === 'clear')) return [{...closed, message: `${lane.lane}: ${lane.section === 'closed' ? 'a closed' : 'an open'} lane has the same name; nothing changed, ask for it in the chat`}, null];
      if (lane && popup.verb === 'stop-ingest') return [closed, {type: 'stopMonitor', lane}];
      if (popup.verb === 'lifecycle') return lane && popup.event ? [closed, {type: 'lifecycleMark', lane, event: popup.event}] : [closed, null];
      return lane ? [closed, {type: 'closeLane', lane}] : [closed, null];
    }
    case 'setup': {
      const edited = editDraft(state, intent);
      if (edited) return [edited, null];
      if (intent.type !== 'submit') return [state, null];
      const off = setupOff(state, ctx);
      if (off) return [{...state, message: off}, null];
      const text = popup.draft.trim();
      const open = [...ctx.lanes.values()].filter((l) => l.section !== 'closed').length;
      return [{...state, popup: {...popup, sending: true, error: ''}}, {type: 'epicsSetup', targets: setupTargets(ctx), message: epicsSetupMessage(text, ctx.now ?? new Date().toISOString(), open), text}];
    }
    case 'answer': {
      if (intent.type === 'choose') {
        // an option button of the popup: only for the popup's own question
        if (popup.ref.kind !== 'question' || popup.ref.id !== intent.id || popup.key !== intent.key) return [state, null];
        if (isRequestChanges(intent.label)) return [{...state, popup: {...popup, draft: changesText(intent.label, popup.draft), cursor: undefined}}, null];
        const [next, effect] = choose(state, intent, ctx);
        return effect ? [{...next, popup: {...popup, draft: intent.label, cursor: undefined, sending: true, error: ''}}, effect] : [next, null];
      }
      // a file of the question (a click on its line, Alt+<n>): it opens as the card's buttons open it; the popup and its text stay
      if (intent.type === 'openFiles') return [state, {type: 'openFiles', paths: intent.paths}];
      if (intent.type === 'answerFile') {
        const lane = ctx.lanes.get(popup.key);
        const f = lane ? findRequest(lane, popup.ref)?.files?.[intent.index] : undefined;
        return f ? [state, {type: 'openFiles', paths: [fileTarget(f)]}] : [{...state, message: `no file ${intent.index + 1} with this question`}, null];
      }
      const edited = editDraft(state, intent);
      if (edited) return [edited, null];
      if (intent.type !== 'submit') return [state, null];
      const lane = ctx.lanes.get(popup.key);
      if (!lane || !popup.draft.trim()) return [{...state, message: buttonOff({act: 'send', draft: ''})}, null];
      // the popup stays open, locked, until the send exits: closed on exit 0, kept with its draft on a failure
      return [{...state, popup: {...popup, sending: true, error: ''}}, {type: 'sendAnswer', lane, ref: popup.ref, title: questionTitle(lane, popup.ref), text: popup.draft.trim()}];
    }
  }
}

/** What a transition needs of the standup screen (state/context.ts gives it). */
export interface StandupContext {
  readonly items: readonly StandupItem[];
  /** The first line of each item, in items order. */
  readonly itemLines: readonly number[];
  /** The last line of each item (a long item wraps); absent: a Still going item has two lines, a done item one. */
  readonly itemLast?: readonly number[];
  /** The screen's lines and the rows that show them. */
  readonly total: number;
  readonly rows: number;
  /** The first line on screen: state.standupScroll, but the short list beside open details keeps the selected item in view. */
  readonly top?: number;
  /** The rows of the whole screen, with no details open. */
  readonly fullRows?: number;
  /** The repositories of the summary: the note is asked of each. */
  readonly roots: readonly string[];
  /** False while no lane folder has view-standup.json (an older engine). */
  readonly ready: boolean;
  /** Why the engine could not build the summary (view-standup.error), when it says so. */
  readonly error?: string;
  /** The fold ids of every block (Still going, each day): what collapse all folds. */
  readonly blockIds?: readonly string[];
  /** The first and last line of each stop and the line count with other folds (state/context.ts lays them out). */
  /** The summary the screen shows: the day copy counts its changes. */
  readonly summary?: StandupSummary;
  readonly relayout?: (collapsed: ReadonlySet<string>) => {readonly itemLines: readonly number[]; readonly itemLast: readonly number[]; readonly total: number};
}

/** The top tab: another screen, kept across restarts. */
export function switchScreen(state: PanelState, screen: Screen): [PanelState, Effect | null] {
  if (state.screen === screen) return [state, null];
  return [{...closeInPlace(state), screen, message: ''}, {type: 'saveScreen', screen}];
}

/** The standup screen's scroll that shows item `cursor` (both its lines for a Still going item). */
function standupKeep(state: PanelState, s: StandupContext, cursor: number): number {
  // with details open the list keeps the scroll of the whole screen for when they close
  if (state.inPlace) return state.standupScroll;
  // a context with no last lines: a Still going item has two lines, the others one
  const last = s.itemLast ?? s.itemLines.map((l, i) => l + (s.items[i]?.kind === 'going' ? 1 : 0));
  return keepStop(state.standupScroll, cursor, s.itemLines, last, s.total, s.rows);
}

/** The details closed: the whole list again, where it was, with the selected item in view. */
function leaveStandupDetail(state: PanelState, ctx: Context): PanelState {
  const s = ctx.standup;
  const next = closeInPlace(state);
  const lay = s?.relayout?.(state.standupCollapsed);
  return s && lay ? {...next, standupScroll: standupKeep(next, {...s, ...lay, rows: s.fullRows ?? s.rows}, next.standupCursor)} : next;
}

/** The collapsed set after a change, and its save: the set kept in panel-ui.json, the cursor on the stop with `id` (or the first one). */
function withFolds(state: PanelState, ctx: Context, collapsed: ReadonlySet<string>, focus: string | null, message = ''): [PanelState, Effect | null] {
  const s = ctx.standup;
  const items = standupItems(s?.summary, collapsed);
  const at = focus === null ? -1 : items.findIndex((x) => (x.kind === 'block' || x.kind === 'group') && x.id === focus);
  const cursor = Math.max(0, Math.min(Math.max(0, items.length - 1), at >= 0 ? at : state.standupCursor));
  const next = {...state, standupCollapsed: collapsed, standupCursor: cursor, message};
  // the scroll of the new screen keeps the cursor in view (its lines from the context: a cell module lays them out)
  const lay = s?.relayout?.(collapsed);
  const scroll = s ? standupKeep(next, lay ? {...s, items, ...lay} : s, cursor) : 0;
  return [{...next, standupScroll: scroll}, {type: 'saveStandupFold', collapsed: [...collapsed]}];
}

/** Folds (open false), unfolds (true) or toggles (null) the heading with fold id `id`. */
function foldStandup(state: PanelState, ctx: Context, id: string, open: boolean | null): [PanelState, Effect | null] {
  const shut = state.standupCollapsed.has(id);
  const close = open === null ? !shut : !open;
  if (close === shut) return [state, null];
  const next = new Set(state.standupCollapsed);
  if (close) next.add(id); else next.delete(id);
  return withFolds(state, ctx, next, id);
}

/**
 * [share all] (the standup tab) and [share] or s (the standup screen): every entry of each lane with
 * something not shared yet gets shared, the marker at its newest entry (as the [ ] click on it). The
 * marker shows at once, until the view agrees or the write fails. One write per lane at a time.
 */
function shareLanes(state: PanelState, lanes: readonly Lane[], what: string): [PanelState, Effect | null] {
  const todo = lanes.filter(canShareAll);
  if (!todo.length) return [{...state, message: `standup: nothing new to share${what ? ` for ${what}` : ''}`}, null];
  const pending = [...state.pending.keys()];
  if (todo.some((l) => pending.some((k) => k.startsWith(standupTargetPrefix(l))))) return [{...state, message: 'the last standup write still runs'}, null];
  let standupShared = state.standupShared;
  const now = Date.now();
  for (const l of todo) standupShared = withMarkerWrite(standupShared, laneKey(l), newestEntry(l), now);
  return [{...state, message: '', standupShared}, {type: 'standupShare', lanes: todo, what: what || todo.map((l) => l.lane).join(', ')}];
}

/** The day copy: lane.sh standup copy --day of each repository; the footer says the day and how many changes. */
function copyDay(state: PanelState, ctx: Context, day: string): [PanelState, Effect | null] {
  const s = ctx.standup;
  if (!s?.ready || !s.roots.length) return [{...state, message: s?.error ? standupFailedText(s.error) : NEEDS_NEWER_ENGINE}, null];
  const items = dayItemCount(s?.summary, day);
  return [{...state, message: `copying the standup of ${weekdayText(day)} …`}, {type: 'standupNote', roots: s.roots, day, items}];
}

/**
 * The standup screen's keys: ↑ ↓ j k PgUp PgDn g G and the wheel move and scroll; Enter (or a second
 * click) on a change opens the details of its lane on this screen at its standup tab, on a heading folds or
 * unfolds it; Space toggles the selected heading, ← folds (on a change: its repository), → unfolds; - and
 * + collapse and expand every block; o opens the PR; c shows the note (on a day heading: that day
 * only); Esc goes back to control. null: the intent is not the screen's (help, alerts, stats,
 * refresh, a link) and runs as on the control screen. Any other key says what the screen takes.
 */
export function standupUpdate(state: PanelState, intent: Intent, ctx: Context): [PanelState, Effect | null] | null {
  const s = ctx.standup;
  const n = s?.items.length ?? 0;
  const move = (to: number): [PanelState, Effect | null] => {
    if (!s || !n) return [state, null];
    const cursor = Math.max(0, Math.min(n - 1, to));
    const next = {...state, standupCursor: cursor, standupScroll: standupKeep(state, s, cursor), message: ''};
    // open details follow to the change's lane
    const on = state.inPlace ? s.items[cursor] : undefined;
    const key = on?.kind === 'going' || on?.kind === 'done' ? itemLaneKey(on.item, ctx.lanes) : null;
    return [key ? followInPlace(next, key) : next, null];
  };
  const item = s?.items[Math.max(0, Math.min(n - 1, state.standupCursor))];
  const change = item && (item.kind === 'going' || item.kind === 'done') ? item : undefined;
  switch (intent.type) {
    case 'move': return move(state.standupCursor + intent.delta);
    case 'page': return move(state.standupCursor + intent.direction * Math.max(1, Math.floor((s?.rows ?? 4) / 3)));
    case 'edge': return move(intent.to === 'first' ? 0 : n - 1);
    case 'wheel': {
      if (!s) return [state, null];
      const win = windowFor(s.total, s.rows);
      return [{...state, standupScroll: Math.max(0, Math.min(win.max, state.standupScroll + intent.lines * 3))}, null];
    }
    case 'back': return switchScreen(state, 'control');
    case 'standupItem': {
      if (!s || intent.index < 0 || intent.index >= n) return [state, null];
      if (intent.index !== state.standupCursor) return move(intent.index);
      return standupUpdate(state, {type: 'activate'}, ctx);
    }
    case 'standupFold': {
      const at = s?.items[intent.index];
      if (!at || (at.kind !== 'block' && at.kind !== 'group')) return [state, null];
      return foldStandup({...state, standupCursor: intent.index}, ctx, at.id, null);
    }
    case 'fold': {
      if (!item) return [state, null];
      // on a change: ← folds its repository and selects the repository heading; → and Space say what they take
      if (item.kind === 'block' || item.kind === 'group') return foldStandup(state, ctx, item.id, intent.open);
      if (intent.open === false && change) return foldStandup(state, ctx, foldIdOf(change), false);
      return [{...state, message: 'standup: Space, ← or → fold a heading (a day or a repository); ← on a change folds its repository'}, null];
    }
    case 'foldGroup': case 'standupFoldAll': {
      const open = intent.open ?? false;
      if (open) return withFolds(state, ctx, new Set(), null, 'standup: every day and repository expanded');
      // collapse all: every block (Still going and each day); the cursor on the block of the selected stop
      const ids = s?.blockIds ?? [];
      const focus = !item ? null : item.kind === 'block' ? item.id : item.kind === 'group' ? item.block.id
        : (s?.items.find((x) => x.kind === 'group' && x.id === item.group) as {block?: {id: string}} | undefined)?.block?.id ?? null;
      return withFolds(state, ctx, new Set([...state.standupCollapsed, ...ids]), focus, 'standup: every day collapsed');
    }
    case 'activate': case 'submit': {
      if (!item) return [state, null];
      if (item.kind === 'block' || item.kind === 'group') return foldStandup(state, ctx, item.id, null);
      if (!change) return [state, null];
      const key = itemLaneKey(change.item, ctx.lanes);
      const lane = key ? ctx.lanes.get(key) : undefined;
      if (!lane) return [{...state, message: LANE_CLEARED}, null];
      return [state.inPlace?.key === key ? state : openInPlace(state, lane, 'standup'), null];
    }
    case 'openPr': {
      const pr = change?.item.pr;
      return pr ? [state, {type: 'openUrl', url: pr.url}] : [{...state, message: 'no PR for this one'}, null];
    }
    case 'standupCopyDay': return copyDay(state, ctx, intent.day);
    case 'standupShareItem': case 'start': {
      // [share] of a change or a heading, or s on the selected stop: every update under it shared
      const at = intent.type === 'standupShareItem' ? s?.items[intent.index] : item;
      if (!at) return [state, null];
      const what = at.kind === 'going' || at.kind === 'done' ? at.item.name : at.kind === 'block' ? (at.block.kind === 'day' ? weekdayText(at.block.day) : 'Still going') : at.label;
      return shareLanes(state, stopShareLanes(at, ctx.lanes), what);
    }
    case 'standupNote':
      if (!intent.all && item?.kind === 'block' && item.block.kind === 'day') return copyDay(state, ctx, item.block.day);
      if (!s?.ready || !s.roots.length) return [{...state, message: s?.error ? standupFailedText(s.error) : NEEDS_NEWER_ENGINE}, null];
      return [{...state, message: 'making the standup note …'}, {type: 'standupNote', roots: s.roots}];
    case 'standupArchive':
      if (!s?.ready || !s.roots.length) return [{...state, message: s?.error ? standupFailedText(s.error) : NEEDS_NEWER_ENGINE}, null];
      return [{...state, message: 'reading the standup archive …'}, {type: 'standupArchive', roots: s.roots}];
    case 'help': case 'alerts': case 'stats': case 'refresh': case 'open': case 'disarm': case 'strip': case 'addressAll': return null;
    default: return [{...state, message: `standup: ↑↓ select, Enter opens the lane or folds a heading, Space ← → fold, - + all, o the PR, c the Slack note (a day heading: that day), A the archive, \` or Esc back`}, null];
  }
}
