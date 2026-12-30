// The list as flat rows, one terminal line each. Pure: the same snapshot,
// folds, filter and width give the same rows. The list view draws a window of
// them, and a mouse click maps to a row by its screen line with no layout pass.

import {serverCount, serverMatches, serverRowId, serverState} from './servers.js';
import {listedTerminals, terminalMatches, terminalRowId} from './terminals.js';
import {lifecycleRowText} from './lifecycle.js';
import {chainText, currentStep, failingTag, fit, focusNode, laneKey, nowText, prLabel, prTone, SECTION_ORDER, SECTION_TITLE, shortTitle, splitRecent, wrap, type PrTone} from './derive.js';
import {MARK_SEG, seg, type Line, type Seg} from './lines.js';
import {withMarks} from './pr-mark.js';
import {SECTION_COLOR} from './tones.js';
import {CHOICES_LEFT, needsChoiceLines} from './approval-cells.js';
import {fileLines} from './file-cells.js';
import type {FileRef} from './file-refs.js';
import {laneReason, openRequests, refKey, requestLine, saidByBlock} from './requests.js';
import {monitorSummary, sourceLines} from './monitor.js';
import {checkFailed, checkFailedLine} from './monitor-check.js';
import {monitorHead} from './monitor-cells.js';
import {errorText, ingestOrder, ingestSummary, scopeText} from './ingest.js';
import {ingestHead} from './ingest-cells.js';
import {keepSeen} from './closed-message.js';
import {clockText, laneOverDay} from './stats.js';
import {waitingText} from './flow.js';
import {laneBadges} from './targets.js';
import {pauseLine, shownLane, worksText} from './pause.js';
import type {Lane, Section, ViewSnapshot} from './types.js';
import {closedAvailable, defaultFolded, DISMISS_MARK, foldSign, ID_SEP, isSelectable, laneMatches, rowLaneKey, SEND_MARK, SERVERS_HEADER_ID, START_MARK, titleRowId, type ClosedButton, type ClosedMarks, type Dismiss, type Row} from './row-model.js';

export {closedAvailable, defaultFolded, DISMISS_MARK, ID_SEP, isSelectable, rowLaneKey, SEND_MARK, START_MARK};
export type {ClosedButton, ClosedMarks, Dismiss, Row};

const NO_MARKS: ReadonlyMap<string, never> = new Map<string, never>();

const START_ROOM = START_MARK.length + 1;
/** The group labels at the right end of a section header. */
export const COLLAPSE_MARK = '[collapse]';
export const EXPAND_MARK = '[expand]';
/** The columns of the [send] of a grouped need's line: after "› │ ▶ ". */
export const SEND_COLS = {from: 6, to: 6 + SEND_MARK.length};
/** Columns a lane head's caret and its space take: a click there folds or unfolds the lane. */
export const CARET_COLS = 2;
/** The columns of a PR row's number ("#696"), after "› │ " and "● " (ui/RowView.tsx, ui/PrLink.tsx): a click there opens the PR. */
export function prLinkCols(label: string): {readonly from: number; readonly to: number} {
  const cut = label.indexOf(' ');
  return {from: 6, to: 6 + (cut < 0 ? label.length : cut)};
}

/** A pull request number on a lane head: "#N", its URL, and its columns on the row. */
export interface HeadPr {
  readonly text: string;
  readonly url: string;
  readonly from: number;
  readonly to: number;
  /** The merge status that colours the number. */
  readonly tone: PrTone;
  readonly conflict?: true;
}

/** The grey metadata segment on a lane head: "<pattern> · <step> · <repo>", omitting empty parts. */
export function laneHeadMeta(lane: Lane): string {
  const repo = lane.repo.split('/').at(-1) ?? '';
  return [lane.pattern_name, currentStep(lane), repo].filter(Boolean).join(' · ');
}

/**
 * The pull request numbers of a lane head (ui/LaneHead.tsx), right after "<pattern> · [<step> · ]<repo>"; state/hit.ts
 * reads the same columns for its clicks. The lane's main pull request first (flow.post.pr, else its own one),
 * then the others in their order: as many whole " #N" as fit before the failing tag's short form, [start] and
 * the badges, and " +N" for the hidden ones when that fits too. None for a lane without a pull request.
 */
export function laneHeadPrs(lane: Lane, width: number, changed: boolean, start: string | undefined): {readonly prs: readonly HeadPr[]; readonly more: string} {
  const right = laneBadges(lane);
  const meta = laneHeadMeta(lane);
  const head = `▸ ${changed ? '• ' : ''}${lane.lane}${meta ? `  ${meta}` : ''}`.length;
  // 2 columns kept for the NO_COLOR ◂ mark, so the numbers do not change when the cursor comes
  const tail = (right ? right.length + 1 : 0) + 2 + (start ? start.length + 1 : 0);
  const short = failingTag(lane, 0);
  const end = width - tail - 1 - (short ? short.length + 3 : 0);
  const main = lane.flow?.post.pr?.url ?? lane.prs.find((p) => p.headRefOid)?.url;
  const ordered = [...lane.prs.filter((p) => p.url === main), ...lane.prs.filter((p) => p.url !== main)];
  const prs: HeadPr[] = [];
  let at = head;
  for (const p of ordered) {
    const text = `#${p.number}`;
    if (at + 1 + text.length > end) break;
    prs.push({text, url: p.url, from: at + 1, to: at + 1 + text.length, tone: prTone(p), ...(p.conflict ? {conflict: true} : {})});
    at += 1 + text.length;
  }
  const hidden = ordered.length - prs.length;
  const more = hidden > 0 && at + ` +${hidden}`.length <= end ? ` +${hidden}` : '';
  return {prs, more};
}

/** How a lane head is drawn, besides its lane. */
export interface HeadLook {
  readonly folded: boolean;
  readonly width: number;
  /** Changed since the last key press: • before the name. */
  readonly changed?: boolean;
  /** The text of [start] at its right end. */
  readonly start?: string | undefined;
  /** The Look part (model/look-cells.ts laneLook). */
  readonly look?: string;
  /** The columns of the NO_COLOR ◂ mark while it shows. */
  readonly cursor?: number;
}

/**
 * The left part of a lane head, up to its [start] and badges: chevron, name, pattern, current step, repository, its pull request
 * numbers (links in the colour of their merge status, a red * after one that conflicts), "<node> failing", the note, the Look, and the spaces to the
 * right part. ui/LaneHead.tsx draws it; state/hit.ts finds the number under a click in it.
 */
export function laneHeadLine(lane: Lane, {folded, width, changed = false, start, look = '', cursor = 0}: HeadLook): Line {
  const right = laneBadges(lane);
  const meta = laneHeadMeta(lane);
  const note = lane.addressedNote ? ` · ${lane.addressedNote}` : '';
  const tail = (right ? right.length + 1 : 0) + cursor + (start ? start.length + 1 : 0);
  const {prs, more} = laneHeadPrs(lane, width, changed, start);
  const base: Seg[] = [seg(`${folded ? '▸' : '▾'} `, SECTION_COLOR[lane.section]), ...(changed ? [seg('• ', 'cyan')] : []), seg(lane.lane, 'fg', true), ...(meta ? [seg(`  ${meta}`, 'grey')] : []),
    ...prs.flatMap((p): Seg[] => [seg(' '), {text: p.text, pr: p.tone, open: p.url, ...(p.conflict ? {conflict: true} : {})}]), seg(more, 'dim')];
  const len = (segs: readonly Seg[]): number => segs.reduce((n, s) => n + s.text.length, 0);
  const tag = failingTag(lane, width - len(base) - note.length - tail - 4);
  const left = [...base, ...(tag ? [seg(' · ', 'grey'), seg(tag, 'red')] : []), seg(note, 'dim')];
  // the Look on the lane row: the spinner while a node runs, the nodes done of all with eighths+pie;
  // dropped whole when the row would not fit, never cutting the name, the badges, the age or the PR
  if (look && len(left) + look.length + tail <= width) left.push(seg(look, 'amber'));
  left.push(seg(' '.repeat(Math.max(1, width - len(left) - tail))));
  return withMarks(left.filter((s) => s.text), width - tail, MARK_SEG);
}

/** The left text of a section header: "WORKING (2)" (CLOSED: closedHeaderParts). */
export function headerLeft(row: Extract<Row, {kind: 'header'}>): string {
  const title = `${row.title} (${row.count})`;
  if (row.cols) return (title + row.cols.slice(title.length)).trimEnd();
  if (!row.needs) return title;
  const head = title + foldSign(row.needs);
  return row.needs === 'folded' ? `${head} ${row.item !== undefined ? `${row.item} · n next` : NEEDS_FOLDED_TEXT}` : head;
}

/** The words after the folded NEEDS YOU header's count while the card is drawn: its items are on the card; n steps it. */
export const NEEDS_FOLDED_TEXT = 'on the card above · n next';

/** The part of a header the [N address all] must leave room for: the folded NEEDS YOU header's words are cut first. */
function headerMin(row: Extract<Row, {kind: 'header'}>): string {
  return row.needs === 'folded' ? `${row.title} (${row.count})${foldSign(row.needs)}` : headerLeft(row);
}

export const CLOSED_BUTTON_TEXT: Readonly<Record<ClosedButton, string>> = {some: '[remove some]', all: '[remove all]', configure: '[configure]'};
/** An armed button: the first click; the second click on it sends (10 columns, shorter than each button). */
export const CONFIRM_MARK = '[confirm?]';
export const NO_CLOSED_MARKS: ClosedMarks = {armed: null, state: () => null};
export interface HeaderPart {
  readonly id: ClosedButton | 'collapse' | 'expand';
  readonly text: string;
  readonly from: number;
  readonly to: number;
}
/** A CLOSED button as drawn, with its columns. */
export interface ClosedPart {
  readonly id: ClosedButton;
  readonly text: string;
  readonly from: number;
  readonly to: number;
}

/**
 * The CLOSED header: its left text and its [collapse]/[expand] with their columns, as drawn. One part
 * drops at a time while the line is too wide, first to go first: " · keep N", "  x clears one", then
 * [collapse]/[expand]; the title never drops. [remove some][remove all][configure] are not on the
 * header: they sit at the bottom right of the section (closedButtonParts).
 */
export function closedHeaderParts(row: Extract<Row, {kind: 'header'}>, width: number): {readonly left: string; readonly right: readonly HeaderPart[]} {
  const c = row.closed;
  type Part = {readonly id: 'keep' | 'hint' | HeaderPart['id']; readonly left: boolean; readonly text: string};
  const parts: Part[] = [
    ...(c?.keep ? [{id: 'keep' as const, left: true, text: ` · keep ${c.keep}`}] : []),
    ...(row.count > 0 ? [{id: 'hint' as const, left: true, text: '  x clears one'}] : []),
    ...(row.collapse ? [{id: 'collapse' as const, left: false, text: COLLAPSE_MARK}] : []),
    ...(row.expand ? [{id: 'expand' as const, left: false, text: EXPAND_MARK}] : []),
  ];
  const title = headerLeft(row);
  const sum = (ps: readonly Part[], left: boolean): number => ps.filter((p) => p.left === left).reduce((n, p) => n + p.text.length, 0);
  let shown = parts;
  // [collapse] and [expand] drop together, as the last part
  const fits = (ps: readonly Part[]): boolean => title.length + sum(ps, true) + (sum(ps, false) ? 1 + sum(ps, false) : 0) <= width;
  while (shown.length && !fits(shown)) {
    const first = shown[0] as Part;
    shown = first.id === 'collapse' ? shown.filter((p) => p.id !== 'collapse' && p.id !== 'expand') : shown.slice(1);
  }
  const left = title + ['hint', 'keep'].map((id) => shown.find((p) => p.id === id)?.text ?? '').join('');
  const order: HeaderPart['id'][] = ['collapse', 'expand'];
  const right = order.flatMap((id) => shown.filter((p) => p.id === id));
  let at = width - sum(right, false);
  return {left, right: right.map((p) => {
    const from = at;
    at += p.text.length;
    return {id: p.id as HeaderPart['id'], text: p.text, from, to: at};
  })};
}

/** The text of the CLOSED "more" line after its cursor column. */
export function moreText(hidden: number): string {
  return ` … ${hidden} more (Enter shows all)`;
}

/** The widest the CLOSED buttons get: a mark (… ✓ ✗) adds one column to a button; [confirm?] is shorter. */
export function closedButtonsWidth(remove: boolean): number {
  const ids: ClosedButton[] = remove ? ['some', 'all', 'configure'] : ['configure'];
  return ids.reduce((n, b) => n + CLOSED_BUTTON_TEXT[b].length + 1, 0);
}

/**
 * The CLOSED buttons with their columns, right-aligned at `width`: on the "… N more" line (`lead`: the
 * columns of its own text), or on a line of their own at the bottom of the section (`lead` 0). Shown left
 * to right [remove some][remove all][configure] (the remove pair only while a CLOSED lane is in view); while
 * too wide, one drops at a time: [configure], [remove some], then [remove all]. A key works when its button does not show.
 */
export function closedButtonParts(remove: boolean, width: number, lead: number, marks: ClosedMarks = NO_CLOSED_MARKS): readonly ClosedPart[] {
  const label = (b: ClosedButton): string => {
    if (marks.armed === b) return CONFIRM_MARK;
    const st = marks.state(b);
    const t = CLOSED_BUTTON_TEXT[b];
    return st === 'pending' ? t.replace(']', '…]') : st === 'ok' ? t.replace(']', '✓]') : st === 'fail' ? t.replace(']', '✗]') : t;
  };
  const drop: ClosedButton[] = remove ? ['configure', 'some', 'all'] : ['configure'];
  let shown = drop;
  const len = (ids: readonly ClosedButton[]): number => ids.reduce((n, b) => n + label(b).length, 0);
  while (shown.length && (lead ? lead + 1 : 0) + len(shown) > width) shown = shown.slice(1);
  const order = (['some', 'all', 'configure'] as const).filter((b) => shown.includes(b));
  let at = width - len(order);
  return order.map((b) => {
    const from = at;
    at += label(b).length;
    return {id: b, text: label(b), from, to: at};
  });
}

/** Whether [N address all] has an item to send (state/update.ts addressAllOf): not a prompt only the user sends, a panel alert, a terminal, a decision of the ui-design hub or an agent that waits in its own pane. */
function addressable(snap: ViewSnapshot): boolean {
  return snap.needs.some((n) => !n.prompts.length && !n.group && !n.alert && n.terminal === undefined)
    || snap.lanes.some((l) => { const reqs = l.section === 'needs' ? openRequests(l) : null; return reqs !== null && l.owner !== '' && (!reqs.length || reqs.some((r) => r.ref.kind !== 'ui' && r.ref.kind !== 'block')); });
}

/** The button of the NEEDS YOU header, left of its [collapse][expand]: every open item to its orchestrator. */
export const ADDRESS_ALL_MARK = '[N address all]';
/** The [collapse] [expand] labels a header has, in order. */
function foldMarks(row: Extract<Row, {kind: 'header'}>): {readonly open: boolean; readonly text: string}[] {
  return [...(row.collapse ? [{open: false, text: COLLAPSE_MARK}] : []), ...(row.expand ? [{open: true, text: EXPAND_MARK}] : [])];
}
/** The columns the fold labels of a non-CLOSED header take at the right end, or 0 when they do not fit (NEEDS YOU: next to [address all]). */
function foldWidth(row: Extract<Row, {kind: 'header'}>, width: number): number {
  const len = foldMarks(row).reduce((n, m) => n + m.text.length, 0);
  const all = row.section === 'needs' && headerMin(row).length + 1 + ADDRESS_ALL_MARK.length <= width ? ADDRESS_ALL_MARK.length + 1 : 0;
  return len && headerLeft(row).length + 1 + all + len <= width ? len : 0;
}
/** The columns of the NEEDS YOU header's [address all] (left of [collapse][expand], else right-aligned at `width`), or null: another header, or too narrow. */
export function addressAllButton(row: Extract<Row, {kind: 'header'}>, width: number): {readonly text: string; readonly from: number; readonly to: number} | null {
  if (row.section !== 'needs' || headerMin(row).length + 1 + ADDRESS_ALL_MARK.length > width) return null;
  const fold = foldWidth(row, width);
  const to = fold ? width - fold - 1 : width;
  return {text: ADDRESS_ALL_MARK, from: to - ADDRESS_ALL_MARK.length, to};
}

/** The [collapse] [expand] labels of a header that show, with their columns, at the right end; none when they do not fit. */
export function groupButtons(row: Extract<Row, {kind: 'header'}>, width: number): {readonly open: boolean; readonly text: string; readonly from: number; readonly to: number}[] {
  if (row.section === 'closed') {
    return closedHeaderParts(row, width).right.filter((p) => p.id === 'collapse' || p.id === 'expand')
      .map((p) => ({open: p.id === 'expand', text: p.text, from: p.from, to: p.to}));
  }
  const len = foldWidth(row, width);
  if (!len) return [];
  let at = width - len;
  return foldMarks(row).map((m) => {
    const from = at;
    at += m.text.length;
    return {...m, from, to: at};
  });
}

/** The selected note's button at the right end of its line, and the same button armed (red: a click deletes). */
export const NOTE_DELETE = '[delete]';
export const NOTE_CONFIRM = '[confirm deletion?]';
/** The columns of a selected note's [delete] (or, armed, [confirm deletion?]): right-aligned at `width`. */
export function noteButton(armed: boolean, width: number): {readonly text: string; readonly from: number; readonly to: number} {
  const text = armed ? NOTE_CONFIRM : NOTE_DELETE;
  return {text, from: Math.max(0, width - text.length), to: width};
}
/** A note's line left of its button: "› ▸ name (2)". */
export function noteText(row: Extract<Row, {kind: 'note'}>, selected: boolean): string {
  return `${selected ? '›' : ' '} ${row.folded ? '▸' : '▾'} ${row.name} (${row.count})`;
}


export interface RowOptions {
  /** Lanes whose fold differs from the default (open unfolded, closed folded), by key. */
  readonly flipped: ReadonlySet<string>;
  readonly allClosed: boolean;
  /** A case-insensitive part of the lane name, repository or branch; empty shows all. */
  readonly filter: string;
  /** Columns for the text, the indent already taken off. */
  readonly width: number;
  /** The NEEDS YOU section open (false: only its header, folded under the next move card); absent: open. */
  readonly needsOpen?: boolean;
  /** The SERVERS section open (false: only its header, with the counts); absent: open. */
  readonly serversOpen?: boolean;
}

const CLOSED_SHOWN = 5;
const INDENT = 4;



/** The open buttons of an item's files as rows, at the choices rows' column. */
function fileRows(id: string, files: readonly FileRef[] | undefined, options: readonly string[] | undefined, width: number, key?: string): Row[] {
  return fileLines(files, options, width, CHOICES_LEFT).map((l, i): Row => ({kind: 'files', id: `${id}${i ? `:${i}` : ''}`, ...(key ? {key} : {}), ...l}));
}

/**
 * The line under a lane that another one replaces: "↳ replaced by <lane> · <state> · NEEDS YOU · #N", as status.sh --text.
 * The new lane keeps its own row in its own section, so each section still counts each of its lanes once.
 */
function replacedLine(l: Lane, name: string, lanes: readonly Lane[]): string {
  const by = lanes.find((x) => x.root === l.root && x.lane === name && x.section !== 'closed');
  const state = !by ? [] : by.section === 'needs' ? [by.base_section ?? 'working', 'NEEDS YOU'] : [by.section];
  return [`↳ replaced by ${name}`, ...state, ...(by?.prs ?? []).map((p) => `#${p.number}`)].join(' · ');
}

function laneRows(l: Lane, folded: boolean, width: number, now: string, lanes: readonly Lane[]): Row[] {
  const key = laneKey(l);
  const rows: Row[] = [{kind: 'lane', id: `L${key}`, key, lane: l, folded}];
  const w = Math.max(10, width - INDENT);
  // the lanes that replace it, folded or not
  for (const name of l.section === 'closed' ? [] : l.replaced_by ?? []) {
    wrap(replacedLine(l, name, lanes), w - 2).forEach((text, i) => rows.push({kind: 'last', id: `L${key}${ID_SEP}by${name}${i ? `:${i}` : ''}`, key, text, first: i === 0}));
  }
  // a queued lane says what it waits for, folded or not (as the bash panel)
  if (l.start) {
    const text = `queued: ${l.start.text}` + (l.start.error ? `; its start failed: ${l.start.error}` : '');
    wrap(text, w - 2).forEach((piece, i) => rows.push({kind: 'last', id: `L${key}${ID_SEP}start${i ? `:${i}` : ''}`, key, text: piece, first: i === 0}));
  }
  // an ingest lane in its group (model/ingest.ts): folded, one row (a failing fetch shows in its red fetch
  // time); unfolded, its source and scope (the row view draws the bar before it), its error in red, then its
  // mode, today, the lanes it fed and the next fetch. Its board is in the detail only
  if (l.section === 'ingestion' && l.ingest) {
    if (folded) return rows;
    rows.push({kind: 'last', id: `L${key}${ID_SEP}scope`, key, text: fit(`${l.ingest.source} · ${scopeText(l)}`, w - 2), first: true});
    const err = errorText(l);
    if (err) wrap(err, w - 2).forEach((p, i) => rows.push({kind: 'attention', id: `L${key}${ID_SEP}err${i ? `:${i}` : ''}`, key, text: p, first: i === 0}));
    const g = l.ingest;
    const leaf = (id: string, text: string): void => {
      wrap(text, w - 2).forEach((p, i) => rows.push({kind: 'last', id: i ? `${id}:${i}` : id, key, text: p, first: i === 0}));
    };
    // the facts the folded row left out (option C of docs/ui-options/ingest-row-compact.html): mode, today, fed, next fetch
    const fed = g.fed.length === 0 ? 'none' : g.fed[0]!.lane + (g.fed.length > 1 ? ` +${g.fed.length - 1}` : '');
    // who writes its tasks back: the repository's lifecycle, or nobody (read only)
    const writes = g.writes ? (g.writes.mode === 'lifecycle' ? ` · writes: lifecycle ${g.writes.lifecycle ?? ''}` : ' · read only') : '';
    leaf(`L${key}${ID_SEP}mode`, `${g.mode} · today ${g.today} · fed ${fed} · next ${g.next_fetch ? g.next_fetch.slice(11, 16) : '-'}${writes}`);
    for (const r of openRequests(l)) {
      const rid = r.ref.kind === 'question' ? String(r.ref.id) : refKey(r.ref);
      wrap(`? ${requestLine(r)}`, w - 2).forEach((p, i) => rows.push({kind: 'question', id: `L${key}${ID_SEP}q${rid}${i ? `:${i}` : ''}`, key, text: p, first: i === 0, ref: r.ref}));
    }
    return rows;
  }
  // a monitor in its group: its attention (an agent that failed or is gone) in red, folded or not, as
  // an ingest lane's error: its one-line row has no room for it, and a folded row would hide it
  if (l.section === 'monitoring' && l.monitor) {
    for (const [i, a] of l.attention.entries()) {
      wrap(a, w - 2).forEach((p, j) => rows.push({kind: 'attention', id: `L${key}${ID_SEP}a${i}${j ? `:${j}` : ''}`, key, text: p, first: j === 0}));
    }
  }
  if (folded) return rows;
  // a monitor in its group (one line, model/monitor.ts): unfolded, what it watches, the file it is based on (a file link) and its last line
  if (l.section === 'monitoring' && l.monitor) {
    rows.push({kind: 'last', id: `L${key}${ID_SEP}watch`, key, text: fit(`└ watching: ${l.monitor.targets}`, w), first: true});
    sourceLines(l.monitor).forEach((s, i) => rows.push({kind: 'last', id: `L${key}${ID_SEP}from${i ? `:${i}` : ''}`, key, text: fit(`${i ? ' ' : '└'} ${s.label}: ${s.path}`, w), first: true, ...(s.open ? {open: s.open} : {})}));
    const recent = l.recent.at(-1);
    if (recent) rows.push({kind: 'last', id: `L${key}${ID_SEP}last`, key, text: fit(`└ last: ${splitRecent(recent).text}`, w), first: true});
    // a failed check (model/monitor-check.ts): part of the row, folded with it; its item is on the card
    const cf = checkFailed(l);
    if (cf) wrap(`└ ${checkFailedLine(cf)}`, w - 2).forEach((p, i) => rows.push({kind: 'attention', id: `L${key}${ID_SEP}check${i ? `:${i}` : ''}`, key, text: p, first: i === 0}));
    for (const r of openRequests(l)) {
      const rid = r.ref.kind === 'question' ? String(r.ref.id) : refKey(r.ref);
      wrap(`? ${requestLine(r)}`, w - 2).forEach((p, i) => rows.push({kind: 'question', id: `L${key}${ID_SEP}q${rid}${i ? `:${i}` : ''}`, key, text: p, first: i === 0, ref: r.ref}));
    }
    return rows;
  }
  // Every text row wraps (continuations indented 2): the list never cuts a
  // goal, chain, question, note or last line. The first piece keeps the id.
  const wrapped = <K extends 'goal' | 'chain' | 'question' | 'attention' | 'last'>(kind: K, id: string, text: string): void => {
    wrap(text, w - 2).forEach((piece, i) => rows.push({kind, id: i ? `${id}:${i}` : id, key, text: piece, first: i === 0} as Row));
  };
  if (l.goal && l.section !== 'closed') wrapped('goal', `L${key}${ID_SEP}goal`, `◎ ${l.goal.node}: ${l.goal.text}`);
  if (l.nodes.length) wrapped('chain', `L${key}${ID_SEP}chain`, chainText(shownLane(l), now));
  // a monitor outside its group (NEEDS YOU, DONE): its row facts on one line
  if (l.monitor) wrapped('last', `L${key}${ID_SEP}monitor`, monitorSummary(l));
  // an ingest lane outside its group (NEEDS YOU, DONE), and a lane an ingest lane fed
  if (l.ingest) wrapped('last', `L${key}${ID_SEP}ingest`, ingestSummary(l));
  if (l.ingest_from) wrapped('last', `L${key}${ID_SEP}from`, `⇠ from ${l.ingest_from.lane} · ${l.ingest_from.id}`);
  // a lane under a lifecycle: its stage, n of N, and how long it has waited for the user (days, often)
  const life = lifecycleRowText(l, now);
  if (life) wrapped('last', `L${key}${ID_SEP}lifecycle`, life);
  // a paused lane: why, one line cut to the width; then an agent that still works
  if (l.section === 'paused') rows.push({kind: 'last', id: `L${key}${ID_SEP}paused`, key, text: fit(pauseLine(l), w), first: true});
  const works = worksText(shownLane(l));
  const worker = works ? `now: ${works}` : nowText(shownLane(l), now);
  if (worker) wrapped('last', `L${key}${ID_SEP}now`, worker);
  // a LANDABLE lane: why it has not merged yet, one line cut to the width (the engine's next step)
  const waiting = waitingText(l);
  if (waiting) rows.push({kind: 'last', id: `L${key}${ID_SEP}waiting`, key, text: fit(waiting, w), first: true});
  // a session need linked to the lane waits while it works (view.json waiting_needs): it is back under NEEDS YOU once the lane settles
  for (const n of l.waiting_needs ?? []) wrapped('last', `L${key}${ID_SEP}held${n.session}:${n.id}`, `waiting for the lane: ${n.title}`);
  // every open request (model/requests.ts) on its own rows, with its identity: under NEEDS YOU a
  // title with [start] (and [x] where a command removes it), then its first line; elsewhere the line
  for (const r of openRequests(l)) {
    const rid = r.ref.kind === 'question' ? String(r.ref.id) : refKey(r.ref);
    const first = requestLine(r);
    const piece = (text: string, i: number): Row => ({kind: 'question', id: `L${key}${ID_SEP}q${rid}${i ? `:${i}` : ''}`, key, text, first: i === 0, ref: r.ref});
    if (l.section !== 'needs') {
      wrap(`? ${first}`, w - 2).forEach((p, i) => rows.push(piece(p, i)));
      continue;
    }
    const dismiss: Dismiss = r.ref.kind === 'question' ? {kind: 'question', key, id: r.ref.id} : r.ref.kind === 'ui' ? {kind: 'ui', key, id: r.ref.id, created: r.ref.created} : {kind: 'none', key};
    // an agent blocked on a prompt: [focus] switches to its pane (the user approves there; the panel types nothing)
    const pane = r.ref.kind === 'live' || r.ref.kind === 'block' ? r.ref.agent : r.ref.kind === 'question' ? l.nodes.find((n) => n.agent && n.live === 'blocked')?.agent : undefined;
    rows.push({kind: 'title', id: titleRowId(key, r.ref), key, title: r.title, text: fit(`? ${r.title}`, w - 4 - START_ROOM), dismiss, ref: r.ref, ...(r.ref.kind === 'ui' ? {open: r.ref.url} : {}), ...(pane ? {pane} : {})});
    // a plan approval question: [open plan] and its own options as buttons, right under its title, on as many rows as they need
    if (r.ref.kind === 'question') {
      const qid = r.ref.id;
      needsChoiceLines(l, qid, width, CHOICES_LEFT, NO_MARKS, NO_MARKS).forEach((_, line) =>
        rows.push({kind: 'choices', id: `L${key}${ID_SEP}c${rid}${line ? `:${line}` : ''}`, key, qid, line}));
    }
    rows.push(...fileRows(`L${key}${ID_SEP}f${rid}`, r.files, r.options, width, key));
    if (r.ref.kind === 'block') {
      // every line of it: the action, what the check said, what to do
      r.text.split('\n').flatMap((t) => wrap(t, w - 2)).forEach((p, i) => rows.push(piece(p, i)));
      continue;
    }
    if (first && first !== r.title) wrap(first, w - 2).forEach((p, i) => rows.push(piece(p, i)));
  }
  const reason = laneReason(l);
  if (reason) wrapped('question', `L${key}${ID_SEP}q`, `? ${reason}`);
  for (const [i, a] of l.attention.entries()) if (!saidByBlock(l, a)) wrapped('attention', `L${key}${ID_SEP}a${i}`, a);
  const fn = focusNode(shownLane(l));
  if (fn?.progress) wrapped('last', `L${key}${ID_SEP}progress`, `${fn.node}: ${fn.progress}`);
  for (const p of l.prs) {
    rows.push({kind: 'pr', id: `L${key}${ID_SEP}pr${p.number}`, key, label: prLabel(p), tone: prTone(p), url: p.url, ...(p.conflict ? {conflict: true} : {})});
  }
  const last = l.recent.at(-1);
  if (last && l.section !== 'closed') {
    const {iso, text} = splitRecent(last);
    wrapped('last', `L${key}${ID_SEP}last`, `last ${iso ? clockText(iso, laneOverDay(l, now)) : ''}: ${text}`);
  }
  return rows;
}

/** Every row of the list, in display order. */
export function buildRows(snap: ViewSnapshot, opt: RowOptions): Row[] {
  const rows: Row[] = [];
  const bySection = new Map<Section, Lane[]>();
  for (const l of snap.lanes) {
    if (!laneMatches(l, opt.filter)) continue;
    const list = bySection.get(l.section) ?? [];
    list.push(l);
    bySection.set(l.section, list);
  }
  const keep = keepSeen(snap.lanes, snap.repos).hint;
  for (const section of SECTION_ORDER) {
    const lanes = bySection.get(section) ?? [];
    const needs = section === 'needs' && !opt.filter ? snap.needs : [];
    // CLOSED with no lane still shows its header (keep N, [configure]) while a repository keeps a number
    const keepOnly = section === 'closed' && !lanes.length && keep !== null && !opt.filter;
    if (!lanes.length && !needs.length && !keepOnly) continue;
    const sorted = section === 'closed' ? [...lanes].sort((a, b) => (b.closed ?? '').localeCompare(a.closed ?? ''))
      : section === 'ingestion' ? ingestOrder(lanes) : lanes;
    const shown = section === 'closed' && !opt.allClosed ? sorted.slice(0, CLOSED_SHOWN) : sorted;
    const folds = shown.map((l) => (opt.flipped.has(laneKey(l)) ? !defaultFolded(section) : defaultFolded(section)));
    if (rows.length) rows.push({kind: 'gap', id: `gap-${section}`});
    // NEEDS YOU folded: its header only (the next move card holds its items; Space unfolds it)
    const foldedNeeds = section === 'needs' && opt.needsOpen === false;
    rows.push({kind: 'header', id: `H${section}`, section, title: SECTION_TITLE[section], count: lanes.length + needs.length,
      collapse: !foldedNeeds && folds.some((f) => !f), expand: !foldedNeeds && folds.some((f) => f),
      ...(section === 'closed' ? {closed: {keep}} : {}), ...(section === 'ingestion' ? {cols: ingestHead(opt.width)} : {}), ...(section === 'needs' ? {needs: foldedNeeds ? 'folded' as const : 'open' as const, ...(addressable(snap) ? {} : {addressOff: true})} : {})});
    if (foldedNeeds) continue;
    if (section === 'monitoring') rows.push({kind: 'cols', id: 'Hmonitoring-cols', text: monitorHead(opt.width)});
    for (const n of needs) {
      // a grouped need (a lane's action items) is one title, folded by default; unfolded, its text
      // (the report, once) and one line per item, each with its own [send]
      if (n.group) {
        const key = `G${n.session}:${n.id}`;
        const folded = !opt.flipped.has(key);
        const title = shortTitle(n.title, n.text);
        rows.push({kind: 'title', id: `O${n.session}:${n.id}`, title, text: fit(`● ${folded ? '▸' : '▾'} ${title}`, opt.width - 4 - START_ROOM),
          dismiss: {kind: 'orch', session: n.session, id: n.id}, fold: {key, folded}, ...(n.pane ? {pane: n.pane} : {})});
        rows.push(...fileRows(`O${n.session}:${n.id}~f`, n.files, undefined, opt.width));
        if (folded) continue;
        const detail = n.session === 'graph' ? n.text : `${n.session}: ${n.text}`;
        wrap(detail, opt.width - 2).forEach((text, i) => rows.push({kind: 'orch', id: `O${n.session}:${n.id}~${i}`, session: n.session, text}));
        n.prompts.forEach((p, i) => rows.push({kind: 'prompt', id: `O${n.session}:${n.id}:${i}`, session: n.session, entry: n.id, index: i, text: p, send: true}));
        continue;
      }
      // the title line with its [x] at the right end, then what the user must do
      const title = shortTitle(n.title, n.text);
      rows.push({kind: 'title', id: `O${n.session}:${n.id}`, title, text: fit(`● ${title}`, opt.width - 4 - START_ROOM), dismiss: {kind: 'orch', session: n.session, id: n.id, ...(n.alert ? {alert: n.alert} : {})},
        ...(n.prompts[0] !== undefined ? {prompt: n.prompts[0]} : {}), ...(n.pane ? {pane: n.pane} : {}), ...(n.terminal !== undefined ? {terminal: n.terminal} : {})});
      rows.push(...fileRows(`O${n.session}:${n.id}~f`, n.files, undefined, opt.width));
      const detail = n.session === 'graph' || n.alert ? n.text : `${n.session}: ${n.text}`;
      if (detail !== title) {
        wrap(detail, opt.width - 2).forEach((text, i) => rows.push({kind: 'orch', id: `O${n.session}:${n.id}~${i}`, session: n.session, text}));
      }
      n.prompts.forEach((p, i) => rows.push({kind: 'prompt', id: `O${n.session}:${n.id}:${i}`, session: n.session, entry: n.id, index: i, text: p}));
    }
    shown.forEach((l, i) => {
      rows.push(...laneRows(l, folds[i] ?? defaultFolded(section), opt.width, snap.now, snap.lanes));
    });
    const hidden = sorted.length - shown.length;
    if (section !== 'closed') {
      if (hidden > 0) rows.push({kind: 'more', id: 'more-closed', hidden});
      continue;
    }
    // the CLOSED buttons: right-aligned on the "more" line, else on their own last line of the section
    const remove = snap.lanes.some((l) => l.section === 'closed');
    const onMore = hidden > 0 && 1 + moreText(hidden).length + 1 + closedButtonsWidth(remove) <= opt.width;
    if (hidden > 0) rows.push({kind: 'more', id: 'more-closed', hidden, ...(onMore ? {buttons: {remove}} : {})});
    if (!onMore) rows.push({kind: 'closedbar', id: 'closed-bar', remove});
  }
  rows.push(...terminalRows(snap, opt, rows.length > 0));
  rows.push(...serverRows(snap, opt, rows.length > 0));
  rows.push(...noteRows(snap, opt, rows.length > 0));
  return rows;
}

/** The MONITORING group alone, as the list draws it (the epics screen shows it above its table); no monitor: no rows. */
export function monitorRows(snap: ViewSnapshot, opt: RowOptions): Row[] {
  const {notes: _notes, servers: _servers, terminals: _terminals, repos: _repos, ...rest} = snap;
  // not the CLOSED header that a monitor's keep limit shows (keep N, [configure]): it is the control screen's,
  // and its buttons do nothing here; the epics screen has its own [configure]
  return buildRows({...rest, needs: [], lanes: snap.lanes.filter((l) => l.section === 'monitoring')}, opt)
    .filter((r) => r.kind !== 'closedbar' && r.id !== 'gap-closed' && !(r.kind === 'header' && r.section === 'closed'));
}

/** The TERMINALS group, before SERVERS: its header, then one line per prepared terminal; none: no group. */
function terminalRows(snap: ViewSnapshot, opt: RowOptions, gap: boolean): Row[] {
  const shown = listedTerminals(snap.terminals ?? [], snap.needs).filter((t) => terminalMatches(t, opt.filter));
  if (!shown.length) return [];
  const states = {waiting: 0, running: 0, done: 0, failed: 0, declined: 0, lost: 0};
  for (const t of shown) states[t.state] += 1;
  return [...(gap ? [{kind: 'gap' as const, id: 'gap-terminals'}] : []), {kind: 'terminalshead', id: 'Hterminals', count: shown.length, states},
    ...shown.map((terminal): Row => ({kind: 'terminal', id: terminalRowId(terminal), terminal}))];
}

/** The SERVERS group, before NOTES: its header, then (when it is open) one line per server; with no server, how to add one. */
function serverRows(snap: ViewSnapshot, opt: RowOptions, gap: boolean): Row[] {
  if (!snap.servers) return [];
  const {servers, results} = snap.servers;
  const now = Date.parse(snap.now);
  const shown = servers.filter((s) => serverMatches(s, opt.filter))
    .map((server): Extract<Row, {kind: 'server'}> => ({kind: 'server', id: serverRowId(server), server, state: serverState(server, results, now), ...serverCount(server)}));
  if (opt.filter && !shown.length) return [];
  const states = {up: 0, down: 0, unknown: 0, ended: 0};
  for (const r of shown) states[r.state.state] += 1;
  const folded = opt.serversOpen === false;
  return [...(gap ? [{kind: 'gap' as const, id: 'gap-servers'}] : []), {kind: 'servershead', id: SERVERS_HEADER_ID, count: shown.length, states, fold: folded ? 'folded' : 'open'},
    ...(folded ? [] : shown.length ? shown : [{kind: 'serversnone' as const, id: 'Hservers-none'}])];
}

/** The NOTES group, last: its header, then one folded line per note; an unfolded note adds its entries. */
function noteRows(snap: ViewSnapshot, opt: RowOptions, gap: boolean): Row[] {
  const f = opt.filter.toLowerCase();
  const notes = (snap.notes ?? []).filter((n) => !f || n.name.toLowerCase().includes(f));
  if (!notes.length) return [];
  const rows: Row[] = [...(gap ? [{kind: 'gap' as const, id: 'gap-notes'}] : []), {kind: 'noteshead', id: 'Hnotes', count: notes.length}];
  for (const n of notes) {
    const id = `N${n.session}${ID_SEP}${n.name}`;
    const folded = !opt.flipped.has(id);
    rows.push({kind: 'note', id, session: n.session, name: n.name, folded, count: n.entries.length});
    if (folded) continue;
    n.entries.forEach((e, i) => {
      const time = e.at.length >= 16 ? `${e.at.slice(0, 10)} ${e.at.slice(11, 16)}` : e.at;
      wrap(`${time ? `${time} ` : ''}${e.text}`, Math.max(10, opt.width - 6))
        .forEach((text, j) => rows.push({kind: 'notetext', id: `${id}${ID_SEP}${i}${j ? `:${j}` : ''}`, text: j ? `  ${text}` : text}));
    });
  }
  return rows;
}
