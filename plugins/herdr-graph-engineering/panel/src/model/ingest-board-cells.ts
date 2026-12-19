// An ingest lane's board as terminal lines, in the graph tab of its detail (the design the user
// picked: docs/ui-options/ingest-board-detail-r2.html, option A "Editor in place"): one header line
// with the owner filter at the right, the statuses line (opened: its editor), the workflow line, the
// column titles, then each section as a separator and one line per task; a section of a done or
// closed group folds to one line. Each piece a click acts on carries its target: a task id opens the
// task (open), a lane selects that lane (lane), an epic shows the epics screen (epic), a fold, a title
// or an owner choice acts on the board (board). model/targets-cells.ts tests a click against them.
// Cell module (panel/module-kinds.txt); the data is model/ingest-board.ts.

import {buttonTone, type ButtonTone} from './button-state.js';
import {fit} from './derive.js';
import {boardSections, editorRows, flipped, initials, ownerChoices, ownerLabel, ownerOf, sectionFolded, shortTaskId, statusesText, taskEpic, taskSelected, type BoardAct, type BoardSection, type BoardUi} from './ingest-board.js';
import {seg, type ColorName, type Line, type Seg} from './lines.js';
import type {BoardTask, EpicsShow, IngestBoard, Lane} from './types.js';

const NONE = '—';
/** [save] of the statuses editor: off until ingest.sh set is wired to the panel. */
export const SAVE = '[save]';
export const SAVE_OFF = 'saving the statuses is not wired yet: ingest.sh set --lane L --key statuses --value "A, B"';
const TONE_COLOR: Readonly<Record<ButtonTone, ColorName>> = {start: 'blue', confirm: 'red', on: 'blue', off: 'grey', ok: 'green', bad: 'red'};

const widthOf = (l: readonly Seg[]): number => l.reduce((n, s) => n + s.text.length, 0);
const act = (s: Seg, board: BoardAct): Seg => ({...s, board});
/** `left`, then `right` at the right edge (at least one space between). */
const ends = (left: readonly Seg[], right: readonly Seg[], width: number): Seg[] => [...left, seg(' '.repeat(Math.max(1, width - widthOf(left) - widthOf(right)))), ...right];

interface Cols {
  readonly id: number;
  readonly title: number;
  readonly status: number;
  readonly own: number;
  readonly lanes: number;
}

/** The column widths: the id and the status as long as their longest (capped), OWN 4, the lanes a share; the title what is left. */
function colsOf(items: readonly BoardTask[], width: number): Cols {
  const id = Math.min(14, Math.max(4, ...items.map((t) => shortTaskId(t.id).length))) + 2;
  const status = Math.min(14, Math.max(6, ...items.map((t) => (t.status ?? '').length))) + 2;
  const lanes = Math.max(14, Math.min(22, Math.floor(width * 0.24)));
  return {id, status, own: 5, lanes, title: Math.max(6, width - id - status - 5 - lanes)};
}

/** `segs` filled with spaces to `w` columns. */
function cell(segs: readonly Seg[], w: number): Seg[] {
  const used = widthOf(segs);
  return used >= w ? segs.slice() : [...segs, seg(' '.repeat(w - used))];
}

/** The lanes cell: the first lane (a link that selects it), then +N; — when none. */
function lanesCell(t: BoardTask, w: number): Seg[] {
  const [first] = t.lanes;
  if (!first) return [seg(NONE, 'grey')];
  const more = t.lanes.length > 1 ? ` +${t.lanes.length - 1}` : '';
  return [{...seg(fit(first, Math.max(1, w - more.length)), 'blue'), lane: first}, ...(more ? [seg(more, 'grey')] : [])];
}

/** One task: its short id (opens the task), its title (shows its epic, initiative and lanes), its status, its owner's initials, its lanes. */
function taskLine(t: BoardTask, c: Cols): Line {
  const short = fit(shortTaskId(t.id), c.id - 2);
  const own = initials(t.assignees[0] ?? '');
  return [
    ...cell([t.url ? {...seg(short, 'blue'), open: t.url} : seg(short)], c.id),
    ...cell([act(seg(fit(t.title, c.title - 2), t.state === 'closed' ? 'grey' : 'fg'), {kind: 'task', id: t.id})], c.title),
    ...cell([seg(fit(t.status ?? NONE, c.status - 2), 'grey')], c.status),
    ...cell([seg(own || NONE, own ? 'fg' : 'grey')], c.own),
    ...lanesCell(t, c.lanes),
  ];
}

/** The line under the selected task: every lane (each selects it), its epic (shows the epics screen) and its initiative. */
function taskDetail(t: BoardTask, lane: Lane, lanes: readonly Lane[], epics: EpicsShow | null | undefined, width: number): Line {
  // the lanes first: a click on one is found where it is drawn also without the epics as read
  const e = taskEpic(t, lanes, epics, lane);
  const out: Seg[] = [seg('  lanes ', 'grey')];
  if (!t.lanes.length) out.push(seg(NONE, 'grey'));
  t.lanes.forEach((n, i) => out.push(...(i ? [seg(', ', 'grey')] : []), {...seg(n, 'blue'), lane: n}));
  out.push(seg(' · epic ', 'grey'), e.id ? {...seg(e.name, 'blue'), epic: e.id} : seg(NONE, 'grey'));
  if (e.initiative) out.push(seg(' · initiative ', 'grey'), seg(e.initiative));
  // one line: what does not fit is cut, so the lines above the map keep their count
  const kept: Seg[] = [];
  let room = width;
  for (const s of out) {
    if (room <= 0) break;
    kept.push(s.text.length <= room ? s : {...s, text: fit(s.text, room)});
    room -= s.text.length;
  }
  return kept;
}

/** A section: a separator with its count, then its tasks; folded, one line ("▸ @done · 4 finished in the last 14 days"). */
function sectionLines(s: BoardSection, key: string, ui: BoardUi, board: IngestBoard, c: Cols, width: number, lane: Lane, lanes: readonly Lane[], epics: EpicsShow | null | undefined): Line[] {
  const flip: BoardAct = {kind: 'flip', what: `s:${s.label}`};
  const finished = s.group === 'done' || s.group === 'closed';
  if (sectionFolded(ui, key, s)) {
    const n = s.items.length;
    const what = finished ? `${n} finished${board.done_days ? ` in the last ${board.done_days} days` : ''}` : `${n} task${n === 1 ? '' : 's'}`;
    return [[act(seg('▸ ', 'blue'), flip), act(seg(fit(s.label, width - 4), 'fg', true), flip), seg(fit(` · ${what}`, Math.max(0, width - 2 - s.label.length)), 'grey')]];
  }
  const mark = finished || flipped(ui, key, flip.what) ? '▾ ' : '';
  const head = fit(`${mark}${s.label}`, Math.max(1, width - 6));
  const tail = ` ${s.items.length}`;
  const sep: Line = [act(seg(`${head} `, 'fg', true), flip), seg('─'.repeat(Math.max(1, width - head.length - 1 - tail.length)), 'dim'), seg(tail, 'fg', true)];
  return [sep, ...s.items.flatMap((t) => [taskLine(t, c), ...(taskSelected(ui, key, t.id) ? [taskDetail(t, lane, lanes, epics, width)] : [])])];
}

/** The header: the lane, its source, buffer and last fetch; the owner filter at the right; opened, its choices under it. */
function headLines(lane: Lane, board: IngestBoard, key: string, ui: BoardUi, width: number): Line[] {
  const g = lane.ingest;
  const owner = ownerOf(ui, key, board);
  const open = flipped(ui, key, 'owners');
  const button = `[${ownerLabel(board, owner)} ${open ? '▴' : '▾'}]`;
  // [stop] here, in the detail view, not on the list row next to the fetch time (a stopped lane has none)
  const stop = g && !g.stopped && lane.section === 'ingestion' ? [act(seg('[stop]', 'red'), {kind: 'stop'}), seg('  ')] : [];
  const right = [...stop, seg('owner ', 'grey'), act(seg(button, TONE_COLOR[buttonTone(button)]), {kind: 'flip', what: 'owners'})];
  const facts = g ? ` · ${g.source} · ${g.buffer.count}/${g.buffer.size} · fetched ${board.at ? board.at.slice(11, 16) : '-'}` : '';
  const room = Math.max(1, width - widthOf(right) - 1);
  const name = fit(lane.lane, room);
  const out: Line[] = [ends([seg(name, 'fg', true), seg(fit(facts, room - name.length), 'grey')], right, width)];
  if (!open) return out;
  for (const o of ownerChoices(board)) {
    const choice: BoardAct = {kind: 'owner', owner: o.owner};
    const label = fit(o.label, Math.max(1, width - 12));
    out.push([seg(' '), act(seg(o.owner === owner ? '●' : '○', 'blue'), choice), act(seg(` ${label.padEnd(12)}`), choice), seg(` ${o.count}`, 'grey')]);
  }
  return out;
}

/** The statuses line, opened its editor (read-only until saving is wired); the workflow line when the board names one. */
function settingLines(board: IngestBoard, key: string, ui: BoardUi, width: number): Line[] {
  const line = (what: string, text: string): Line => {
    const open = flipped(ui, key, what);
    return [act(seg(open ? '▾ ' : '▸ ', 'blue'), {kind: 'flip', what}), act(seg(fit(text, width - 2), 'grey'), {kind: 'flip', what})];
  };
  const out: Line[] = [line('statuses', `statuses: ${statusesText(board)}`)];
  if (flipped(ui, key, 'statuses')) {
    const boxes = editorRows(board).flatMap((r, i): Seg[] => [seg(i ? '  ' : ' '), seg(r.shown ? '[x]' : '[ ]', 'grey'), seg(` ${r.label}`, r.shown ? 'fg' : 'grey')]);
    out.push(boxes.length ? fitLine(boxes, width) : [seg(' no status yet', 'grey')]);
    out.push(ends([seg(fit(' space shows/hides · shift+←→ moves · enter opens a group', width - SAVE.length - 1), 'dim')], [seg(SAVE, TONE_COLOR[buttonTone(SAVE, true)])], width));
  }
  if (board.workflow) {
    out.push(line('workflow', `workflow: ${board.workflow}`));
    if (flipped(ui, key, 'workflow')) out.push([seg('  '), {...seg(fit(board.workflow, width - 2), 'blue'), ...(board.workflow.startsWith('/') ? {open: board.workflow} : {})}]);
  }
  return out;
}

/** Segments cut to one line of `width` columns. */
function fitLine(segs: readonly Seg[], width: number): Line {
  const out: Seg[] = [];
  let room = width;
  for (const s of segs) {
    if (room <= 0) break;
    out.push(s.text.length <= room ? s : {...s, text: fit(s.text, room)});
    room -= s.text.length;
  }
  return out;
}

/**
 * The board of an ingest lane at `width`, or no line when it has none (an older engine). ui: what the
 * user opened or chose; lanes: every lane (the epic of a task); epics: the epics as read (names, initiatives).
 * Each line is one terminal line, so the count depends only on the board and ui (the map's station line).
 */
export function boardLines(lane: Lane, width: number, ui: BoardUi, lanes: readonly Lane[], epics?: EpicsShow | null): Line[] {
  const board = lane.ingest?.board;
  if (!board) return [];
  const key = `${lane.root}#${lane.lane}`;
  const head = [...headLines(lane, board, key, ui, width), ...settingLines(board, key, ui, width)];
  if (!board.items.length) return [...head, [seg('no task in the last fetch', 'grey')]];
  const sections = boardSections(board, ownerOf(ui, key, board));
  const c = colsOf(board.items, width);
  const titles: Line = [seg(fit(`${'TASK'.padEnd(c.id)}${'TITLE'.padEnd(c.title)}${'STATUS'.padEnd(c.status)}${'OWN'.padEnd(c.own)}LANES`, width), 'grey')];
  return [...head, titles, ...sections.flatMap((s) => sectionLines(s, key, ui, board, c, width, lane, lanes, epics))];
}
