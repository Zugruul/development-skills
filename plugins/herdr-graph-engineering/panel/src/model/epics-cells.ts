// The epics screen as terminal lines (the layout the user picked: "Epics screen"). At 90 columns and
// more an epic is one line: its name with !n (tasks that need the user) and ↔n (repositories), its
// state, the bar with closed/total, the next step. In a narrower pane it takes two lines. A name is
// cut before its marks. Every piece of a row carries the index of its item (a click selects it), and
// the marker ▾ ▸ of a group or a task the id of its fold (a click folds it). The lines of a task's pull
// requests have the pieces of ui/PrLink.tsx (Seg pr). Cell module (panel/module-kinds.txt).

import {buttonTone, type ButtonTone} from './button-state.js';
import {duration, fit, prParts, wrap, type PrTone} from './derive.js';
import {DONE_DAYS, nextStep, type EpicEntry, type EpicTableItem, type EpicsView} from './epics.js';
import {selectedNode} from './flow.js';
import {seg, type ColorName, type Line, type Seg} from './lines.js';
import {pauseLine} from './pause.js';
import {openRequests} from './requests.js';
import {SECTION_COLOR} from './tones.js';
import type {Epic, EpicWork, Section} from './types.js';

/** From this width (the pane without its padding) an epic is one line, under column heads. */
export const WIDE_EPICS = 88;
/** The first column of STATE, DONE and NEXT STEP. */
const STATE_AT = 36;
const DONE_AT = 52;
const NEXT_AT = 70;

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

/** A task's mark, state, age and step: from its lane, else from the section that epic.sh names. */
function taskCells(i: Extract<EpicTableItem, {kind: 'task'}>, now: string): {mark: string; state: string; color: ColorName; age: string; step: string} {
  const section = i.lane?.section ?? i.ref.section;
  const mark = section === 'needs' ? '!' : ['landable', 'merged', 'done', 'closed'].includes(section) ? '✓' : section === 'queued' || section === 'paused' ? '○' : '●';
  const runs = ['needs', 'planning', 'working', 'reviewing', 'monitoring'].includes(section);
  const step = i.lane && section === 'paused' ? pauseLine(i.lane) : i.lane && runs ? (section === 'needs' ? openRequests(i.lane)[0]?.node : '') || selectedNode(i.lane, null)?.node || '' : '';
  return {mark, state: section === 'needs' ? 'needs you' : section, color: sectionColor(section), age: duration(i.lane?.state_since, now), step};
}

/** A pull request on one line after `indent` spaces, as ui/PrLink.tsx draws it: the sign, the number (the link), the state words, cut to the width. */
export function prLine(p: {readonly label: string; readonly tone: PrTone; readonly url: string}, indent: number, width: number): Seg[] {
  const {num, rest} = prParts(p.label);
  const used = indent + 2;
  const number = fit(num, Math.max(1, width - used));
  return [seg(' '.repeat(indent)), {text: '● ', pr: p.tone}, {text: number, pr: p.tone, ...(p.url ? {open: p.url} : {})}, {text: fit(rest, width - used - number.length), pr: p.tone}];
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
function itemLines(i: EpicTableItem, width: number, now: string): Seg[][] {
  const wide = width >= WIDE_EPICS;
  const caret = (folded: boolean, id: string, color: ColorName): Seg[] => [{text: folded ? '▸' : '▾', color, fold: id}, seg(' ')];
  switch (i.kind) {
    case 'epic': {
      const e = i.epic;
      const state = stateOf(e);
      const head = caret(i.folded, i.id, state.color ?? 'grey');
      const next = nextStep(e);
      if (wide) {
        const row = [...padTo([...padTo([...padTo([seg(' '), ...head, ...nameAndMarks(e, STATE_AT - 4)], STATE_AT), state], DONE_AT), ...bar(e.closed, e.total, 10)], NEXT_AT)];
        return [[...row, seg(fit(next, width - widthOf(row)))]];
      }
      const step = `  ${next}`;
      const second = [seg('   '), ...bar(e.closed, e.total, Math.max(2, Math.min(8, width - 18)))];
      return [ends([seg(' '), ...head, ...nameAndMarks(e, width - 4 - state.text.length)], [state], width), next ? [...second, seg(fit(step, width - widthOf(second)))] : second];
    }
    case 'task': {
      const t = taskCells(i, now);
      // the marker stands in the indent: the name has the same column with and without it
      const mark = [...(i.prs ? [seg('  '), ...caret(i.folded, i.fold, 'grey')] : [seg('    ')]), seg(t.mark, t.color), seg(' ')];
      if (wide) {
        const row = padTo([...padTo([...padTo([...mark, seg(fit(i.name, STATE_AT - 7))], STATE_AT), seg(t.state, t.color)], DONE_AT), seg(t.age, 'grey')], NEXT_AT);
        return [[...row, seg(fit(t.step, width - widthOf(row)), 'grey')]];
      }
      // the state and the age at the right; the step only in the room that the name leaves
      const full = [seg(t.state, t.color), ...(t.age ? [seg(` ${t.age}`, 'grey')] : [])];
      const right = width - 7 - widthOf(full) >= 8 ? full : [seg(t.state, t.color)];
      const left = [...mark, seg(fit(i.name, Math.max(1, width - 7 - widthOf(right))))];
      const room = width - widthOf(left) - widthOf(right) - 3;
      return [ends(room >= 4 && t.step ? [...left, seg(`  ${fit(t.step, room)}`, 'grey')] : left, right, width)];
    }
    case 'pr': return [prLine(i, 6, width)];
    case 'none': return [[seg(' '), ...caret(i.folded, i.id, 'grey'), seg('No epic', 'fg', true), seg(`  ${i.open} open`, 'grey')]];
    case 'done': return [ends([seg(' '), ...caret(i.folded, i.id, 'grey'), seg('Done', 'grey', true)], [seg(fit(`${i.count} epic${i.count === 1 ? '' : 's'} · ${DONE_DAYS} days`, Math.max(0, width - 9)), 'grey')], width)];
    case 'closed': {
      const e = i.epic;
      const count = `${e.closed}/${e.total}`;
      const day = e.closed_at.slice(0, 10);
      const mark = [seg('    '), seg('✓', 'green'), seg(' ')];
      if (wide) return [[...padTo([...padTo([...mark, seg(fit(e.name, DONE_AT - 7))], DONE_AT), seg(count, 'grey')], NEXT_AT), seg(`closed ${day}`, 'grey')]];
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
export function epicsLines(view: EpicsView, width: number, cursor: number, now: string, setup: SetupButton = SETUP): EpicsLines {
  return selectItem(epicsRows(view, width, cursor, now, setup), width, cursor);
}

function epicsRows(view: EpicsView, width: number, cursor: number, now: string, setup: SetupButton): EpicsLines {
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
  if (!view.groups.length) return {lines: [...lines, ...view.empty.flatMap((t) => wrap(t, width).map((l): Line => [seg(l, 'grey')]))], itemLines: first, itemLast: last};
  if (width >= WIDE_EPICS) lines.push([seg(`${'EPIC'.padEnd(STATE_AT)}${'STATE'.padEnd(DONE_AT - STATE_AT)}${'DONE'.padEnd(NEXT_AT - DONE_AT)}NEXT STEP`, 'grey')]);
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
    for (const [n, row] of itemLines(e, width, now).entries()) {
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
