// The list's rows as data: each row's kind, id and what it shows, which rows a cursor stops on, and
// the CLOSED section's buttons. model/rows.ts builds the rows for a width and draws them.

import type {PrTone} from './derive.js';
import {keepSeen} from './closed-message.js';
import {refKey, type RequestRef} from './requests.js';
import type {ServerState} from './servers.js';
import type {AlertRef, Lane, RepoFacts, Section, Server, Terminal, TerminalState} from './types.js';
import type {Intent} from '../state/intent.js';

/** What the [x] of a NEEDS YOU title row dismisses: an orchestrator entry, or one question of a lane;
 * 'none': no [x]: the row in the list of a live ask or of an agent that waits in its own pane (its card has [dismiss], kind 'live' or 'block'), or an older view's question line. */
export type Dismiss =
  // alert: a panel alert's item; [x] hides this occurrence (panel-ui.json), and it has no [start]
  | {readonly kind: 'orch'; readonly session: string; readonly id: number; readonly alert?: AlertRef}
  | {readonly kind: 'question'; readonly key: string; readonly id: number}
  // a ui-design hub decision: [x] hides it (ui-asks.sh dismiss); the agent still waits and the hub keeps the card
  | {readonly kind: 'ui'; readonly key: string; readonly id: string; readonly created: number}
  // an agent's live ask, from its card: [dismiss] hides this ask only (ui-asks.sh dismiss-live); nothing is sent to the agent
  | {readonly kind: 'live'; readonly key: string; readonly node: string; readonly agent: string; readonly gen: string}
  // an agent that waits in its own pane, from its card: [dismiss] hides this item only (ui-asks.sh dismiss-block); nothing is sent to the agent
  | {readonly kind: 'block'; readonly key: string; readonly node: string; readonly agent: string; readonly gen: string}
  // a lane's own card (no request): [dismiss] hides it while it is about the same thing (model/lane-next.ts cardId;
  // ui-asks.sh dismiss-card); nothing changes in the lane
  | {readonly kind: 'card'; readonly key: string; readonly id: string}
  | {readonly kind: 'none'; readonly key: string};

/** The CLOSED section's buttons: [dispose all worktrees] (W), [remove all] (X), [remove some] (K), [configure] (C). */
export type ClosedButton = 'dispose' | 'all' | 'some' | 'configure';
/** Which CLOSED buttons the lanes in view give beside [configure]: the remove pair (a CLOSED lane), [dispose all worktrees] (one with a kept worktree). */
export interface ClosedHave {
  readonly remove: boolean;
  readonly dispose: boolean;
}
/** The marks of the CLOSED buttons: the armed one, and each one's running or last outcome. */
export interface ClosedMarks {
  readonly armed: ClosedButton | null;
  readonly state: (b: ClosedButton) => 'pending' | 'ok' | 'fail' | null;
}

/** The CLOSED lanes with a kept worktree, by the engine's record (view.json kept_worktrees), also those that the filter or the fold hides. */
export const keptLanes = (lanes: readonly Lane[]): readonly Lane[] => lanes.filter((l) => l.section === 'closed' && (l.kept_worktrees ?? 0) > 0);

/** Whether a CLOSED button acts on the lanes in view: remove needs a CLOSED lane, dispose one with a kept worktree, configure a CLOSED header. */
export function closedAvailable(lanes: readonly Lane[], b: ClosedButton, repos?: RepoFacts): boolean {
  if (b === 'dispose') return keptLanes(lanes).length > 0;
  if (lanes.some((l) => l.section === 'closed')) return true;
  return b === 'configure' && keepSeen(lanes, repos).hint !== null;
}

/** A section that folds as a whole to its header line (NEEDS YOU, SERVERS): its rows drawn, or only the header. */
export type SectionFold = 'open' | 'folded';

export type Row =
  /** collapse/expand: the group has an unfolded / a folded lane card, so its [collapse] / [expand] shows. */
  /** closed (CLOSED only): the "keep N" hint (the smallest closed-keep number in view, else null). */
  /** needs (NEEDS YOU only): the section is open (its rows drawn) or folded to this one line under the next move card. */
  | {readonly kind: 'header'; readonly id: string; readonly section: Section; readonly title: string; readonly count: number; readonly collapse: boolean; readonly expand: boolean;
     /** NEEDS YOU: [N address all] has no item to send (model/address-all.ts): it does not show. */ readonly addressOff?: boolean;
     readonly closed?: {readonly keep: string | null}; readonly needs?: SectionFold;
     /** NEEDS YOU folded while no card is drawn (m, a short pane): the current item, shown on the header in place of "on the card above". */ readonly item?: string;
     /** INGESTION: its column titles, at their columns (model/ingest-cells.ts ingestHead), drawn after the title. */ readonly cols?: string}
  /** ref: the lane request this title shows (model/requests.ts); absent for an orchestrator need. */
  /** prompt: an orchestrator need's first prompt, which the user sends: the title shows [send], not [start]. */
  /** fold: a grouped orchestrator need (OrchestratorNeed.group): its flip key and whether it is folded; Enter folds or unfolds it. */
  /** open: a ui-design hub decision's page (a ui request, model/requests.ts): the title shows [open], not [start], and [open] or Enter opens it. */
  | {readonly kind: 'title'; readonly id: string; readonly title: string; readonly text: string; readonly dismiss: Dismiss; readonly key?: string; readonly ref?: RequestRef; readonly prompt?: string; readonly fold?: {readonly key: string; readonly folded: boolean}; readonly open?: string; /** The pane of its [focus]: the need's --pane, or the lane agent blocked on a prompt. */ readonly pane?: string; /** The prepared terminal of its [focus]: terminal.sh show opens or finds its pane. */ readonly terminal?: number}
  /** The answer options of a plan approval question (model/approval.ts), under its NEEDS YOU title: buttons
   * only, line `line` of as many as the options need at the list's width (model/approval-cells.ts needsChoiceLines: [open plan], then the options). */
  | {readonly kind: 'choices'; readonly id: string; readonly key: string; readonly qid: number; readonly line: number}
  /** The open buttons of the item's files (model/file-cells.ts fileLines), under its title: an answer option's text (lead), then buttons with their columns. */
  | {readonly kind: 'files'; readonly id: string; readonly key?: string; readonly lead?: string;
     readonly buttons: readonly {readonly text: string; readonly from: number; readonly to: number; readonly intent: Intent}[]}
  | {readonly kind: 'orch'; readonly id: string; readonly session: string; readonly text: string}
  /** send: a line of a grouped need, with its own [send] (SEND_COLS); a click there types it. */
  | {readonly kind: 'prompt'; readonly id: string; readonly session: string; readonly entry: number; readonly index: number; readonly text: string; readonly send?: boolean}
  | {readonly kind: 'lane'; readonly id: string; readonly key: string; readonly lane: Lane; readonly folded: boolean}
  | {readonly kind: 'goal'; readonly id: string; readonly key: string; readonly text: string; readonly first: boolean}
  | {readonly kind: 'chain'; readonly id: string; readonly key: string; readonly text: string; readonly first: boolean}
  /** ref: the open request this row shows (model/requests.ts). */
  | {readonly kind: 'question'; readonly id: string; readonly key: string; readonly text: string; readonly first: boolean; readonly ref?: RequestRef}
  | {readonly kind: 'attention'; readonly id: string; readonly key: string; readonly text: string; readonly first: boolean}
  | {readonly kind: 'pr'; readonly id: string; readonly key: string; readonly label: string; readonly tone: PrTone; readonly url: string; readonly conflict?: true}
  | {readonly kind: 'last'; readonly id: string; readonly key: string; readonly text: string; readonly first: boolean; readonly open?: string}
  /** buttons (CLOSED): the CLOSED buttons sit right-aligned on this line (closedButtonParts). */
  | {readonly kind: 'more'; readonly id: string; readonly hidden: number; readonly buttons?: ClosedHave}
  /** The CLOSED buttons on a line of their own, right-aligned, at the bottom of the section: all lanes
   * show (no "more" line), or the "more" line has no room for them. */
  | ({readonly kind: 'closedbar'; readonly id: string} & ClosedHave)
  /** The column titles under the MONITORING or INGESTION header (model/monitor-cells.ts monitorHead,
   * model/ingest-cells.ts ingestHead), and a source group's label in INGESTION ("  github (2)"). */
  | {readonly kind: 'cols'; readonly id: string; readonly text: string}
  /** The TERMINALS header, before SERVERS: how many prepared terminals have each state. */
  | {readonly kind: 'terminalshead'; readonly id: string; readonly count: number; readonly states: Readonly<Record<TerminalState, number>>}
  /** One prepared terminal with its state, [close] and [restage]. */
  | {readonly kind: 'terminal'; readonly id: string; readonly terminal: Terminal}
  /** The SERVERS header, before NOTES: how many servers have each state; fold: its rows drawn, or only this line. */
  | {readonly kind: 'servershead'; readonly id: string; readonly count: number; readonly states: Readonly<Record<ServerState['state'], number>>; readonly fold: SectionFold}
  /** SERVERS with no server: how to add one. */
  | {readonly kind: 'serversnone'; readonly id: string}
  /** One server with its state and its count of the test list; its detail is beside the list, or on the whole narrow pane. */
  | {readonly kind: 'server'; readonly id: string; readonly server: Server; readonly state: ServerState; readonly done: number; readonly total: number}
  /** The NOTES header: the last group, after CLOSED (the user's notes, session.sh idea). */
  | {readonly kind: 'noteshead'; readonly id: string; readonly count: number}
  /** One note of the user's, folded by default (flipped: unfolded); the selected one shows [delete]. */
  | {readonly kind: 'note'; readonly id: string; readonly session: string; readonly name: string; readonly folded: boolean; readonly count: number}
  /** A line of an unfolded note's entry ("  10:00 text", wrapped). */
  | {readonly kind: 'notetext'; readonly id: string; readonly text: string}
  | {readonly kind: 'gap'; readonly id: string};

/** Joins a lane row id and a child part. A lane key holds a path, so never '/'. */
export const ID_SEP = '\u001f';

/** The id of the NEEDS YOU header row. */
export const NEEDS_HEADER_ID = 'Hneeds';

/** The id of the SERVERS header row. */
export const SERVERS_HEADER_ID = 'Hservers';

/** The sections that fold as a whole. */
export type FoldSection = 'needs' | 'servers';

/** The section a header row folds, or null: another row, or a header whose section does not fold as a whole. */
export function foldSectionOf(r: Row | undefined): FoldSection | null {
  return r?.kind === 'servershead' ? 'servers' : r?.kind === 'header' && r.section === 'needs' ? 'needs' : null;
}

/** The mark of a header that folds its section, after its count: ▸ folded, ▾ open. */
export const foldSign = (fold: SectionFold): string => (fold === 'folded' ? ' ▸' : ' ▾');

/** The NEEDS YOU header folded to one line (the next move card holds its items). */
export function isFoldedNeeds(r: Row | undefined): boolean {
  return r?.kind === 'header' && r.needs === 'folded';
}

/** Whether a row is a place the cursor can stop on (the folded NEEDS YOU and SERVERS headers too: Space unfolds them). */
export function isSelectable(r: Row): boolean {
  return isFoldedNeeds(r) || (r.kind === 'servershead' && r.fold === 'folded') || r.kind === 'title' || r.kind === 'note' || r.kind === 'server' || r.kind === 'terminal' || r.kind === 'lane' || r.kind === 'pr' || r.kind === 'prompt' || r.kind === 'more' || (r.kind === 'question' && r.first);
}

/** The lane key a row belongs to, or null for headers and gaps. */
export function rowLaneKey(r: Row): string | null {
  return ('key' in r && r.key) || null;
}

/** The columns the [x] takes at the right end of a title row. */
export const DISMISS_MARK = '[x]';

/** "[start]" and its space, left of the [x] of every NEEDS YOU title. */
export const START_MARK = '[start]';

/** "[send]" in place of [start] on a NEEDS YOU title whose action is a prompt the user sends. */
export const SEND_MARK = '[send]';
/** "[open]" in place of [start] on a ui-design hub decision: it opens the lane's hub page. */
export const OPEN_MARK = '[open]';
/** A NEEDS YOU item's [focus] (key f): switch Herdr to the pane the user must act in; it types nothing. */
export const FOCUS_MARK = '[focus]';
/** "[waiting]" in place of [send] while its prompt waits for the busy orchestrator; a press cancels it. */
export const WAITING_MARK = '[waiting]';

/** The id of the NEEDS YOU title row of one open request of a lane (model/rows.ts draws it). */
export function titleRowId(key: string, ref: RequestRef): string {
  return `L${key}${ID_SEP}t${ref.kind === 'question' ? String(ref.id) : refKey(ref)}`;
}

/** Every lane starts folded: it shows its details only after the user unfolds it (or its section's [expand]). NEEDS YOU is the one exception: it folds as a whole section, and opening it shows its questions. */
export function defaultFolded(section: Section): boolean {
  return section !== 'needs';
}

/** Whether a lane matches the list's filter: a case-insensitive part of its name, repository, branch or pattern; empty matches all. */
export function laneMatches(l: Lane, filter: string): boolean {
  if (!filter) return true;
  const f = filter.toLowerCase();
  return [l.lane, l.repo, l.branch, l.pattern_name].some((s) => s.toLowerCase().includes(f));
}
