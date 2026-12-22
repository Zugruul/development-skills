// What the user asked for, independent of the key or click that asked.
// Keys (input/keys.ts) and the mouse (input/mouse.ts) both produce intents;
// state/update.ts turns an intent into the next state.

import type {EditOp} from '../model/editor.js';
import type {Lane, Screen, Section} from '../model/types.js';
import type {AuditFilter, ObsTab} from '../model/observe.js';
import type {ClosedButton} from '../model/row-model.js';
import type {LookKind} from '../model/look.js';
import type {CardAct, MoveRef, NextKind} from '../model/next-move.js';
import type {BoardAct} from '../model/ingest-board.js';

export type DetailTab = 'graph' | 'report' | 'activity' | 'info' | 'observe' | 'standup' | 'data';
/** The tabs of every lane. */
export const DETAIL_TABS: readonly DetailTab[] = ['graph', 'report', 'activity', 'info', 'observe', 'standup'];
const MONITOR_TABS: readonly DetailTab[] = [...DETAIL_TABS, 'data'];
/** The tabs of a lane: a monitor has one more, its graphs. */
export const tabsOf = (lane: Pick<Lane, 'monitor'> | null): readonly DetailTab[] => (lane?.monitor ? MONITOR_TABS : DETAIL_TABS);
/** The tab as it shows for a lane: the graph tab in place of one that the lane does not have. */
export const shownTab = (tab: DetailTab, lane: Pick<Lane, 'monitor'> | null): DetailTab => (lane && !tabsOf(lane).includes(tab) ? 'graph' : tab);

export type Intent =
  | {readonly type: 'move'; readonly delta: number}
  | {readonly type: 'page'; readonly direction: 1 | -1}
  | {readonly type: 'edge'; readonly to: 'first' | 'last'}
  /** n b e d: the cursor to the next (delta 1) or previous lane head of that kind, wrapping (model/next-move.ts). */
  | {readonly type: 'nextKind'; readonly kind: NextKind; readonly delta: 1 | -1}
  /** A button of the next move card: it acts on the card's move (by its data, never the cursor row); label: the option of
   * a plan approval (act choose); delta: [‹] -1, [›] 1 (act step); url: the PR of a PR button (act openPr). */
  | {readonly type: 'card'; readonly move: MoveRef; readonly act: CardAct; readonly label?: string; readonly delta?: 1 | -1; readonly url?: string}
  /** Shift+← →: step the next move card to the previous (-1) or next (1) move, as its [‹][›], from the card's own move. */
  | {readonly type: 'cardStep'; readonly delta: 1 | -1}
  /** u or [turn off] of the AFK card: ask the orchestrator to turn AFK off (model/afk.ts). */
  | {readonly type: 'afkOff'}
  | {readonly type: 'activate'}
  | {readonly type: 'back'}
  | {readonly type: 'fold'; readonly open: boolean | null}
  /** Fold (open false) or unfold every lane card of a section; null: the section of the selected row. */
  | {readonly type: 'foldGroup'; readonly section: Section | null; readonly open: boolean}
  | {readonly type: 'tab'; readonly delta: number}
  /** Show this tab (keys 1-7, a click on its name); from the list it opens the selected lane's detail. */
  | {readonly type: 'tabTo'; readonly tab: DetailTab}
  | {readonly type: 'answer'}
  | {readonly type: 'goTo'}
  | {readonly type: 'openPr'}
  | {readonly type: 'refresh'}
  | {readonly type: 'close'}
  /** S: stop the selected MONITORING lane (monitor.sh stop): its final report, then DONE. */
  | {readonly type: 'stopMonitor'}
  /** D: open or close the data pane of the selected monitor (panel-action.sh data-toggle). */
  | {readonly type: 'dataPane'}
  | {readonly type: 'help'}
  | {readonly type: 'alerts'}
  | {readonly type: 'filterStart'}
  /** Typed or pasted text of a text box, at its cursor; a paste has its line ends. */
  | {readonly type: 'text'; readonly text: string}
  /** An edit of a text box (model/editor.ts), `count` times. */
  | {readonly type: 'edit'; readonly op: EditOp; readonly count: number}
  /** A click in the text of the answer box: the cursor there (an offset in the text). */
  | {readonly type: 'caret'; readonly at: number}
  | {readonly type: 'submit'}
  | {readonly type: 'wheel'; readonly lines: number}
  | {readonly type: 'click'; readonly line: number; readonly col: number}
  /** Open a URL or a file with the system opener (a click on a link or a report file). */
  | {readonly type: 'open'; readonly url: string}
  /** Open these files or folders, each in the right program (open-files.sh): an open button of a question's files. */
  | {readonly type: 'openFiles'; readonly paths: readonly string[]}
  /** Alt+1 to Alt+9 in the answer box: open that file of the question (0 is the first); the box and its text stay. */
  | {readonly type: 'answerFile'; readonly index: number}
  /** O: the files of the selected NEEDS YOU item: its one button at once, several in a list. */
  | {readonly type: 'itemFiles'}
  /** A narrow pane: the detail takes the whole list area, or gives it back. */
  | {readonly type: 'zoom'}
  /** [start] on the selected NEEDS YOU item: hand it to its orchestrator. */
  | {readonly type: 'start'}
  /** [N address all] on the NEEDS YOU header (key N): every open NEEDS YOU item to its orchestrator, one message each. */
  | {readonly type: 'addressAll'}
  | {readonly type: 'hover'; readonly line: number; readonly col: number}
  /** The report tab: the previous or next report file (keys , and ., its ‹ › arrows). */
  | {readonly type: 'reportFile'; readonly delta: -1 | 1}
  /** The report tab: the previous or next heading of the file (keys { and }). */
  | {readonly type: 'heading'; readonly delta: -1 | 1}
  /** The report tab: the outline popup of the file's headings (key t). */
  | {readonly type: 'outline'}
  /** An answer option of plan approval question `id` of lane `key` (model/approval.ts); file: the banner's
   * plan file, which must still be that question's ref. */
  | {readonly type: 'choose'; readonly key: string; readonly id: number; readonly label: string; readonly file?: string}
  /** Open a plan's HTML or Markdown view (the banner's [open HTML] and [open MD]): never an answer. */
  | {readonly type: 'openPlan'; readonly path: string; readonly view: 'html' | 'md'}
  /** t: the graph tab shows its map or its time view (from another tab it shows the graph tab's time view). */
  | {readonly type: 'timeView'}
  /** A click on the graph tab's map │ time switch. */
  | {readonly type: 'graphView'; readonly view: 'map' | 'time'}
  /** A click on a lane of an ingest board: the cursor on that lane (by name, in the repository of the selected lane first). */
  | {readonly type: 'laneTo'; readonly lane: string}
  /** A click on an ingest board of the details: a fold, a task (its epic, initiative and lanes), an owner choice. */
  | {readonly type: 'board'; readonly act: BoardAct}
  | {readonly type: 'lifecycleMark'; readonly event: string}
  /** A click on the map layout control at the bottom of the graph tab's map (no key). */
  | {readonly type: 'mapLayout'; readonly layout: 'auto' | 'tall' | 'wide'}
  /** v: the report tab shows mermaid drawings or their source (elsewhere it does nothing). */
  | {readonly type: 'boxes'}
  /** < >: the graph tab selects the previous or next node of the lane graph's boxes. */
  | {readonly type: 'nodeStep'; readonly delta: -1 | 1}
  /** A click on a box of the graph tab: that node is selected. */
  | {readonly type: 'nodeSelect'; readonly node: string}
  /** P H R J U F T L: open one file of the graph tab's selected node (plan md, plan html, report, result, summary, findings, posting, gate log). */
  | {readonly type: 'nodeFile'; readonly key: string}
  /** w: the why popup of the graph tab (the engine's why line, what the merge waits for); in the data tab: the next time window. */
  | {readonly type: 'why'}
  /** l: the kept rounds of the station under the map's cursor, with [open lane history]. */
  | {readonly type: 'rounds'}
  /** m: the overview strip above the list on or off. */
  | {readonly type: 'strip'}
  /** i: the [dismiss] of the next move card (the first press arms it, the second dismisses). */
  | {readonly type: 'cardDismiss'}
  /** M: the stats popup (today's numbers, each with its source and coverage). */
  | {readonly type: 'stats'}
  /** The observability tab: show this sub-tab (a click on its name in the row under the tab bar). */
  | {readonly type: 'obsTab'; readonly tab: ObsTab}
  /** The audit sub-tab: show only these entries (a click on a filter chip; < > step the filter). */
  | {readonly type: 'auditFilter'; readonly filter: AuditFilter}
  /** X, K, C or a click on a CLOSED header button: the first press arms it ([confirm?]), the second sends. */
  | {readonly type: 'closedButton'; readonly button: ClosedButton}
  /** A click on the box of standup entry `id` of lane `key` (the standup tab): share up to it, or move the marker back. */
  | {readonly type: 'standupMark'; readonly key: string; readonly id: number}
  /** A click on the [-] or [+] toggle of standup entry `id` of lane `key`: leave it out of the standup, or put it back. */
  | {readonly type: 'standupExclude'; readonly key: string; readonly id: number}
  /** [share all] of the standup tab (keys: its lane): every entry of each lane shared (lane.sh standup share --all). */
  | {readonly type: 'standupShare'; readonly keys: readonly string[]}
  /** [share] of the standup screen at stop `index`: every update of that change, or of every change under that heading, shared. */
  | {readonly type: 'standupShareItem'; readonly index: number}
  /** ` or a click on a top tab: that screen; toggle: the next one (control, epics, standup). */
  | {readonly type: 'screen'; readonly screen: Screen | 'toggle'}
  /** A click on row `index` of the epics screen: it selects it; a click on the selected one acts as Enter. */
  | {readonly type: 'epicsItem'; readonly index: number}
  /** A click on the marker ▾ ▸ of group `index` of the epics screen: it selects it and folds or opens it. */
  | {readonly type: 'epicsFold'; readonly index: number}
  /** A click on the number of a pull request line of the epics screen, on a number of its PRs column (url), or on the board task id of a task (⇠ 86c5): it opens in the browser. */
  | {readonly type: 'epicsPr'; readonly index: number; readonly url?: string}
  /** C or a click on [configure] on the epics screen: its settings popup opens; in the popup, C closes it. */
  | {readonly type: 'epicsConfig'}
  /** In the epics settings popup: toggle the row (Space, Enter, a click; row: a clicked row, else the cursor's), only its state shows (o), every state shows (a). */
  | {readonly type: 'epicsConfigSet'; readonly op: 'toggle' | 'only' | 'all'; readonly row?: number}
  /** c or [c copy for Slack] on the standup screen: the note of what the screen shows (lane.sh standup summary --note). */
  | {readonly type: 'standupNote'; readonly all?: true}
  /** A, or a click on the archive line of the standup screen: the standup archive (lane.sh standup archive) in a popup. */
  | {readonly type: 'standupArchive'}
  /** A click on item `index` of the standup screen: it selects it; a click on the selected one opens its lane. */
  | {readonly type: 'standupItem'; readonly index: number}
  /** A click on a standup heading or its marker (stop `index`): it selects it and folds or unfolds it. */
  | {readonly type: 'standupFold'; readonly index: number}
  /** [copy] of a standup day heading: that day only (lane.sh standup copy --day). */
  | {readonly type: 'standupCopyDay'; readonly day: string}
  /** [- collapse all] or [+ expand all] of the standup screen footer (- and + are foldGroup). */
  | {readonly type: 'standupFoldAll'; readonly open: boolean}
  /** V: the Look popup (a drawing style per chart kind) opens, or closes. */
  | {readonly type: 'look'}
  /** ←→ h l Enter Space in the Look popup, or a click on a row's ‹ ›: that kind's style (kind: the cursor's when absent) steps by delta. */
  | {readonly type: 'lookStep'; readonly delta: -1 | 1; readonly kind?: LookKind}
  /** 0 in the Look popup: every kind today. */
  | {readonly type: 'lookReset'}
  /** A click in the detail of a server: on a link or an item (at: its place in model/servers.ts serverStops), or on [delete]. */
  | {readonly type: 'server'; readonly act: 'select' | 'open' | 'copy' | 'tick' | 'delete'; readonly at: number}
  /** The arm's timer (5 s, the store): clears the arm `seq` if it still holds. */
  | {readonly type: 'disarm'; readonly seq: number};
