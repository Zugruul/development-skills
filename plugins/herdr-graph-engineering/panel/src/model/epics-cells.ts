// The epics screen as terminal lines (the layout the user picked: "Epics screen"). At 90 columns and
// more an epic is one line: its name with !n (tasks that need the user) and ↔n (repositories), its
// state, the bar with closed/total, its pull requests (PRs). In a narrower pane it takes two lines. A name is
// cut before its marks. Every piece of a row carries the index of its item (a click selects it), and
// the marker ▾ ▸ of a group or a task the id of its fold (a click folds it). The lines of a task's pull
// requests have the pieces of ui/PrLink.tsx (Seg pr). The first line of the table holds the state filter
// and [configure]; the settings popup's lines are here too. Cell module (panel/module-kinds.txt).

import {buttonTone, type ButtonTone} from './button-state.js';
import {duration, fit, prParts, wrap, type PrTone} from './derive.js';
import {EPIC_COLUMN_TEXT, EPIC_SORT_TEXT, EPIC_STATE_TEXT, EPICS_CONFIG, EPICS_CONFIG_ROWS, filterText, type EpicColumn, type EpicsConfig, type EpicsConfigRow} from './epics-config.js';
import {DONE_DAYS, type EpicEntry, type EpicPull, type EpicTableItem, type EpicsView} from './epics.js';
import {MARK_SEG, seg, type ColorName, type Line, type Seg} from './lines.js';
import {withMarks} from './pr-mark.js';
import {windowFor} from './scroll.js';
import {SECTION_COLOR} from './tones.js';
import type {Epic, EpicWork, Section} from './types.js';

/** From this width (the pane without its padding) an epic is one line, under column heads. */
export const WIDE_EPICS = 88;
/** The first column of STATE; the widths of STATE and DONE. A column that is off takes no room. */
const STATE_AT = 36;
const COLUMN_WIDTH: Readonly<Record<Exclude<EpicColumn, 'prs'>, number>> = {state: 16, done: 18};
/** The first column of each column that shows, in order: STATE, DONE, PRs. */
type Columns = Readonly<Partial<Record<EpicColumn, number>>>;
function columnsOf(c: EpicsConfig): Columns {
  let at = STATE_AT;
  const out: Partial<Record<EpicColumn, number>> = {};
  for (const col of ['state', 'done', 'prs'] as const) {
    if (c.off.includes(col)) continue;
    out[col] = at;
    if (col !== 'prs') at += COLUMN_WIDTH[col];
  }
  return out;
}

const WORK_COLOR: Readonly<Record<EpicWork, ColorName>> = {needs: 'red', working: 'amber', landable: 'green', queued: 'cyan', quiet: 'grey', close: 'green'};

export interface EpicsLines {
  readonly lines: readonly Line[];
  /** The first and the last line of each item, in the order of EpicsView.items. */
  readonly itemLines: readonly number[];
  readonly itemLast: readonly number[];
}

const widthOf = (l: readonly Seg[]): number => l.reduce((n, s) => n + s.text.length, 0);
/** The line filled with spaces up to column `at`; at least one space. */
const padTo = (l: readonly Seg[], at: number): Seg[] => [...l, seg(' '.repeat(Math.max(1, at - widthOf(l))))];
/** `left`, and `right` at the right edge. */
const ends = (left: readonly Seg[], right: readonly Seg[], width: number): Seg[] => [...padTo(left, width - widthOf(right)), ...right];

/** The bar of closed tasks: full only when every task is closed, with one cell from the first closed task. */
function bar(closed: number, total: number, cells: number): Seg[] {
  const full = total > 0 && closed >= total ? cells : closed > 0 ? Math.max(1, Math.min(cells - 1, Math.round((cells * closed) / total))) : 0;
  return [seg('█'.repeat(full), 'green'), seg('░'.repeat(cells - full), 'dim'), seg(` ${closed}/${total}`, 'grey')].filter((s) => s.text);
}

/** The word for an epic's state: what the user decided, else the state of its work. */
const stateOf = (e: Epic): Seg => (e.state === 'open' ? seg(e.work_text, WORK_COLOR[e.work]) : seg(e.state, 'grey'));

/** The name cut to leave room for its marks, then the marks. */
function nameAndMarks(e: Epic, room: number): Seg[] {
  const marks = [...(e.open.needs ? [seg(`!${e.open.needs}`, 'red', true)] : []), ...(e.repos.length > 1 ? [seg(`↔${e.repos.length}`, 'cyan')] : []), ...(e.known ? [] : [seg(' unknown epic', 'grey')])]
    .flatMap((s) => [seg(' '), s]);
  return [seg(fit(e.name, Math.max(1, room - widthOf(marks))), 'fg', true), ...marks];
}

const sectionColor = (s: string): ColorName => SECTION_COLOR[s as Section] ?? 'grey';

/** A task's mark, state and age: from its lane, else from the section that epic.sh names. */
function taskCells(i: Extract<EpicTableItem, {kind: 'task'}>, now: string): {mark: string; state: string; color: ColorName; age: string} {
  const section = i.lane?.section ?? i.ref.section;
  const mark = section === 'needs' ? '!' : ['landable', 'merged', 'done', 'closed'].includes(section) ? '✓' : section === 'queued' || section === 'paused' ? '○' : '●';
  return {mark, state: section === 'needs' ? 'needs you' : section, color: sectionColor(section), age: duration(i.lane?.state_since, now)};
}

/** The colour of a pull request number in the PRs column, as GitHub colours its state: merged purple, closed red, draft grey, open green. */
export const PULL_COLOR: Readonly<Record<PrTone, ColorName>> = {merged: 'purple', closed: 'red', draft: 'grey', open: 'green', approved: 'green', changes: 'green', unknown: 'dim'};

/**
 * The PRs cell in `room` columns: the numbers in their order (model/epics.ts lanePulls: open first), one space
 * apart, each a link (Seg open) in the colour of its state. When they do not fit, the first ones that fit, then
 * "+N" for the rest that is cut from the end. None: a dim "-" when `dash`, else nothing.
 */
export function pullCells(pulls: readonly EpicPull[], room: number, dash = true): Seg[] {
  if (room <= 0) return [];
  if (!pulls.length) return dash ? [seg('-', 'dim')] : [];
  const cell = (p: EpicPull): Seg => ({text: p.text, color: PULL_COLOR[p.tone], ...(p.url ? {open: p.url} : {}), ...(p.conflict ? {conflict: true} : {})});
  const spaced = (ps: readonly EpicPull[]): Seg[] => ps.flatMap((p, i) => (i ? [seg(' '), cell(p)] : [cell(p)]));
  const len = (ps: readonly EpicPull[]): number => ps.reduce((n, p) => n + p.text.length, 0) + Math.max(0, ps.length - 1);
  if (len(pulls) <= room) return spaced(pulls);
  for (let k = pulls.length - 1; k > 0; k -= 1) {
    const more = `+${pulls.length - k}`;
    const first = pulls.slice(0, k);
    if (len(first) + 1 + more.length <= room) return [...spaced(first), seg(' '), seg(more, 'grey')];
  }
  return [seg(fit(`+${pulls.length}`, room), 'grey')];
}

/** The PRs cell of an epic: only how many pull requests its tasks have ("5 PRs"); each one is in the row of its task. */
export function pullCount(pulls: readonly EpicPull[], room: number, dash = true): Seg[] {
  if (room <= 0) return [];
  if (!pulls.length) return dash ? [seg('-', 'dim')] : [];
  return [seg(fit(`${pulls.length} PR${pulls.length === 1 ? '' : 's'}`, room), 'grey')];
}

/** A row in the columns that show: the name, then each cell at its column; the PRs cell takes the room that is left. */
function inColumns(name: readonly Seg[], cells: {readonly state?: readonly Seg[]; readonly done?: readonly Seg[]; readonly pulls?: readonly EpicPull[]; readonly count?: boolean}, cols: Columns, width: number): Seg[] {
  let row: Seg[] = [...name];
  for (const col of ['state', 'done'] as const) {
    const at = cols[col];
    if (at !== undefined) row = [...padTo(row, at), ...(cells[col] ?? [])];
  }
  if (cols.prs === undefined || !cells.pulls) return row;
  row = padTo(row, cols.prs);
  return [...row, ...(cells.count ? pullCount : pullCells)(cells.pulls, width - widthOf(row))];
}

/** A pull request on one line after `indent` spaces, as ui/PrLink.tsx draws it: the sign, the number (the link), the state words, cut to the width. */
export function prLine(p: {readonly label: string; readonly tone: PrTone; readonly url: string; readonly conflict?: true}, indent: number, width: number): readonly Seg[] {
  const {num, rest} = prParts(p.label);
  const used = indent + 2;
  const number = fit(num, Math.max(1, width - used));
  return withMarks<Seg>([seg(' '.repeat(indent)), {text: '● ', pr: p.tone}, {text: number, pr: p.tone, ...(p.url ? {open: p.url} : {}), ...(p.conflict && number === num ? {conflict: true} : {})}, {text: fit(rest, width - used - number.length), pr: p.tone}], width, MARK_SEG);
}

/** [set up epics] as drawn now: off when a press does nothing, and the note under it that says why. */
export interface SetupButton {
  readonly text: string;
  readonly off: boolean;
  readonly note: string;
}
const SETUP: SetupButton = {text: '[set up epics]', off: false, note: ''};
const WHAT_THEY_ARE = ['An initiative is the reason for several epics.', 'An epic is one result that two or more lanes make.'];
const TONE_COLOR: Readonly<Record<ButtonTone, ColorName>> = {start: 'blue', confirm: 'red', on: 'blue', off: 'grey', ok: 'green', bad: 'red'};

/** The lines of one item, without its cursor column. */
function itemLines(i: EpicTableItem, width: number, now: string, config: EpicsConfig): (readonly Seg[])[] {
  return itemRows(i, width, now, config).map((l) => (i.kind === 'pr' ? l : withMarks(l, width, MARK_SEG)));
}
function itemRows(i: EpicTableItem, width: number, now: string, config: EpicsConfig): (readonly Seg[])[] {
  const wide = width >= WIDE_EPICS;
  const cols = columnsOf(config);
  const on = (c: EpicColumn): boolean => !config.off.includes(c);
  const caret = (folded: boolean, id: string, color: ColorName): Seg[] => [{text: folded ? '▸' : '▾', color, fold: id}, seg(' ')];
  switch (i.kind) {
    case 'epic': {
      const e = i.epic;
      const state = stateOf(e);
      const head = caret(i.folded, i.id, state.color ?? 'grey');
      if (wide) return [inColumns([seg(' '), ...head, ...nameAndMarks(e, STATE_AT - 4)], {state: [state], done: bar(e.closed, e.total, 10), pulls: i.pulls, count: true}, cols, width)];
      const right = on('state') ? [state] : [];
      const first = ends([seg(' '), ...head, ...nameAndMarks(e, width - 4 - widthOf(right))], right, width);
      // the second line: the bar, then the pull requests in the room that it leaves
      const second = [seg('   '), ...(on('done') ? bar(e.closed, e.total, Math.max(2, Math.min(8, width - 18))) : [])];
      const pulls = on('prs') ? pullCount(i.pulls, width - widthOf(second) - 2, false) : [];
      const line = pulls.length ? [...second, seg(widthOf(second) > 3 ? '  ' : ''), ...pulls] : second;
      return widthOf(line) > 3 ? [first, line] : [first];
    }
    case 'task': {
      const t = taskCells(i, now);
      // the marker stands in the indent: the name has the same column with and without it
      const mark = [...(i.prs ? [seg('  '), ...caret(i.folded, i.fold, 'grey')] : [seg('    ')]), seg(t.mark, t.color), seg(' ')];
      if (wide) return [inColumns([...mark, seg(fit(i.name, STATE_AT - 7))], {state: [seg(t.state, t.color)], done: t.age ? [seg(t.age, 'grey')] : [], pulls: i.pulls}, cols, width)];
      // the state and the age at the right; the pull requests only in the room that the name leaves
      const full = on('state') ? [seg(t.state, t.color), ...(t.age && on('done') ? [seg(` ${t.age}`, 'grey')] : [])] : [];
      const right = width - 7 - widthOf(full) >= 8 ? full : full.slice(0, 1);
      const left = [...mark, seg(fit(i.name, Math.max(1, width - 7 - widthOf(right))))];
      const room = width - widthOf(left) - widthOf(right) - 3;
      const pulls = on('prs') && room >= 2 ? pullCells(i.pulls, room, false) : [];
      return [ends(pulls.length ? [...left, seg('  '), ...pulls] : left, right, width)];
    }
    case 'pr': return [prLine(i, 6, width)];
    case 'none': return [[seg(' '), ...caret(i.folded, i.id, 'grey'), seg('No epic', 'fg', true), seg(`  ${i.open} open`, 'grey')]];
    case 'done': return [ends([seg(' '), ...caret(i.folded, i.id, 'grey'), seg('Done', 'grey', true)], [seg(fit(`${i.count} epic${i.count === 1 ? '' : 's'} · ${DONE_DAYS} days`, Math.max(0, width - 9)), 'grey')], width)];
    case 'closed': {
      const e = i.epic;
      const count = `${e.closed}/${e.total}`;
      const day = e.closed_at.slice(0, 10);
      const mark = [seg('    '), seg('✓', 'green'), seg(' ')];
      if (wide) return [inColumns([...mark, seg(fit(e.name, STATE_AT - 7))], {state: [seg(day, 'grey')], done: [seg(count, 'grey')], pulls: i.pulls, count: true}, cols, width)];
      return [ends([...mark, seg(fit(e.name, Math.max(1, width - 8 - count.length - day.length)))], [seg(`${count} ${day}`, 'grey')], width)];
    }
  }
}

/** Every line of the item at `cursor` (its first to its last line) filled to `width` on the selected row's background, as the lane list draws its selected row. */
function selectItem(out: EpicsLines, width: number, cursor: number): EpicsLines {
  const from = out.itemLines[cursor];
  const to = out.itemLast[cursor];
  if (from === undefined || to === undefined) return out;
  const lines = out.lines.map((l, n): Line => {
    if (n < from || n > to) return l;
    const filled = widthOf(l) < width ? [...l, seg(' '.repeat(width - widthOf(l)))] : l;
    return filled.map((s) => ({...s, bg: 'select'}));
  });
  return {...out, lines};
}

/** The screen at `width`, with › and the selected row's background on the item at `cursor`. */
export function epicsLines(view: EpicsView, width: number, cursor: number, now: string, setup: SetupButton = SETUP, config: EpicsConfig = EPICS_CONFIG): EpicsLines {
  return selectItem(epicsRows(view, width, cursor, now, setup, config), width, cursor);
}

/** The button of the epics settings, at the right end of the table's first line. */
export const CONFIGURE_MARK = '[configure]';

/** The table's first line: the state filter and how many epics it hides at the left, [configure] at the right. */
export function epicsBar(view: EpicsView, config: EpicsConfig, width: number): Line {
  const text = filterText(config);
  const left = [...(text ? [seg(`filter: ${text}`, 'amber')] : []), ...(view.hidden ? [seg(`${text ? ' · ' : ''}${view.hidden} hidden`, 'grey')] : [])];
  const button: Seg = {text: CONFIGURE_MARK, color: 'blue', configure: true};
  if (width < CONFIGURE_MARK.length) return [];
  const room = width - CONFIGURE_MARK.length - 1;
  const shown = widthOf(left) <= room ? left : room > 1 ? [seg(fit(left.map((s) => s.text).join(''), room), 'amber')] : [];
  return ends(shown, [button], width);
}

function epicsRows(view: EpicsView, width: number, cursor: number, now: string, setup: SetupButton, config: EpicsConfig): EpicsLines {
  const lines: Line[] = view.notes.flatMap((n) => wrap(n, width).map((l): Line => [seg(l, 'amber')]));
  const first: number[] = [];
  const last: number[] = [];
  if (view.setup) {
    lines.push(...WHAT_THEY_ARE.flatMap((t) => wrap(t, width).map((l): Line => [seg(l, 'grey')])), []);
    first.push(lines.length);
    last.push(lines.length);
    lines.push([cursor === 0 ? seg('›', 'cyan', true) : seg(' '), {...seg(setup.text, TONE_COLOR[buttonTone(setup.text, setup.off)]), item: 0}]);
    if (setup.note) lines.push(...wrap(setup.note, Math.max(8, width - 1)).map((l): Line => [seg(` ${l}`, 'grey')]));
    if (view.groups.length || view.empty.length) lines.push([]);
  }
  // the state filter and [configure], above the table; not while no epic exists yet ([set up epics] shows)
  if (!view.setup && (view.groups.length || view.hidden)) lines.push(epicsBar(view, config, width));
  if (!view.groups.length) return {lines: [...lines, ...view.empty.flatMap((t) => wrap(t, width).map((l): Line => [seg(l, 'grey')]))], itemLines: first, itemLast: last};
  if (width >= WIDE_EPICS) {
    const cols = columnsOf(config);
    const heads = inColumns([seg('EPIC')], {state: [seg(EPIC_COLUMN_TEXT.state)], done: [seg(EPIC_COLUMN_TEXT.done)]}, cols, width);
    const all = cols.prs === undefined ? heads : [...padTo(heads, cols.prs), seg(EPIC_COLUMN_TEXT.prs)];
    lines.push([seg(all.map((x) => x.text).join(''), 'grey')]);
  }
  const add = (e: EpicEntry): void => {
    if (e.kind === 'head') { lines.push([seg(fit(e.text.toUpperCase(), width), e.initiative ? 'cyan' : 'grey', true)]); return; }
    if (e.kind === 'note') {
      // the sentence belongs to the epic above it: a click there selects that epic
      for (const l of wrap(e.text, Math.max(8, width - 4))) lines.push([{...seg(`    ${l}`, 'grey'), item: first.length - 1}]);
      last[last.length - 1] = lines.length - 1;
      return;
    }
    const at = first.length;
    first.push(lines.length);
    for (const [n, row] of itemLines(e, width, now, config).entries()) {
      // › takes the place of the first space
      const marked = n === 0 && at === cursor ? [seg('›', 'cyan', true), ...row.map((s, j) => (j ? s : {...s, text: s.text.slice(1)}))] : row;
      const filled = widthOf(marked) < width ? [...marked, seg(' '.repeat(width - widthOf(marked)))] : marked;
      lines.push(filled.filter((s) => s.text).map((s) => ({...s, item: at})));
    }
    last.push(lines.length - 1);
  };
  view.groups.forEach((g, i) => {
    if (i) lines.push([]);
    g.forEach((e, n) => {
      // an empty line between two epics; it has no item, so the cursor and a click pass it
      if (e.kind === 'epic' && n && g[n - 1]?.kind !== 'head') lines.push([]);
      add(e);
    });
  });
  return {lines, itemLines: first, itemLast: last};
}

// ---- the settings popup ([configure], C) ----

/** The first hint line of the settings popup. */
export const EPICS_CONFIG_HINT = '↑↓ row · Space toggles · o only this · a all · Esc';

/** The words of a row: a box for a toggle, a button for an act. */
function rowText(row: EpicsConfigRow, c: EpicsConfig): string {
  switch (row.kind) {
    case 'state': return `[${c.hidden.includes(row.state) ? ' ' : 'x'}] ${EPIC_STATE_TEXT[row.state]}`;
    case 'column': return `[${c.off.includes(row.column) ? ' ' : 'x'}] ${EPIC_COLUMN_TEXT[row.column]}`;
    case 'sort': return `order ‹ ${EPIC_SORT_TEXT[c.sort]} ›`;
    case 'all': return '[show all states]';
    case 'fold': return row.open ? '[expand all epics]' : '[collapse all epics]';
  }
}

const HEADS: Readonly<Partial<Record<number, string>>> = {0: 'States that show', [EPICS_CONFIG_ROWS.findIndex((r) => r.kind === 'column')]: 'Columns', [EPICS_CONFIG_ROWS.findIndex((r) => r.kind === 'sort')]: 'More'};

/** The settings popup's lines and the line of each row: the hint, a heading over each part, a row per setting (its click carries its index), the footer. */
export function epicsConfigLines(c: EpicsConfig, cursor: number, width: number): {readonly lines: readonly Line[]; readonly rowLines: readonly number[]} {
  const lines: Line[] = wrap(EPICS_CONFIG_HINT, Math.max(8, width)).map((l): Line => [seg(l, 'grey')]);
  const rowLines: number[] = [];
  EPICS_CONFIG_ROWS.forEach((row, i) => {
    const head = HEADS[i];
    if (head) lines.push([], [seg(head, 'grey', true)]);
    rowLines.push(lines.length);
    const at = i === cursor;
    const text = fit(rowText(row, c), Math.max(1, width - 2));
    const button = row.kind === 'all' || row.kind === 'fold';
    lines.push([{text: at ? '› ' : '  ', ...(at ? {bold: true} : {}), epicsConfig: i}, {text, epicsConfig: i, ...(at ? {inverse: true} : button ? {color: 'blue'} : {})}]);
  });
  const text = filterText(c);
  lines.push([], [seg(fit(text ? `filter: ${text}` : 'every state shows', width), text ? 'amber' : 'grey')], [seg(fit('saved in panel-ui.json · C or [configure] opens', width), 'dim')]);
  return {lines, rowLines};
}

/** The popup's first shown line in a window of `rows`: the cursor's row is always shown. ui/Popup.tsx draws with it, model/targets-cells.ts popupClick tests with it. */
export function epicsConfigScroll(rowLines: readonly number[], total: number, rows: number, cursor: number): number {
  const win = windowFor(total, rows);
  return Math.max(0, Math.min((rowLines[cursor] ?? 0) - win.rows + 1, win.max));
}
