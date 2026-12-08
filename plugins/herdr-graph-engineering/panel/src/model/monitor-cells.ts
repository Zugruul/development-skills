// The MONITORING group as a one-line table in terminal cells: column titles under the header, one
// line per monitor (name, last check, open findings, until), and the [stop] and x (close) marks at
// the right end. Pure: the rows, the row view and the click test read the same columns, so a click
// on a mark always hits what is drawn. The cells' text is data: model/monitor.ts.

import {fit} from './derive.js';
import {checkText, untilText} from './monitor.js';
import type {Lane} from './types.js';

/** The lead of a monitor line: its caret, a space, the monitor mark and a space. */
const LEAD = 4;
const CHECK_W = 7;
const FIND_W = 5;
const UNTIL_W = 11;
/** The marks at the right end: " [stop] x". */
const MARKS = ' [stop] x';

/** The column widths at a list width; the name takes what is left (at least 4). */
export function monitorCols(width: number): {readonly name: number; readonly check: number; readonly find: number; readonly until: number} {
  return {name: Math.max(4, width - LEAD - CHECK_W - FIND_W - UNTIL_W - MARKS.length), check: CHECK_W, find: FIND_W, until: UNTIL_W};
}

const cell = (text: string, w: number): string => fit(text, w - 1).padEnd(w);

/** The column titles under the MONITORING header. */
export function monitorHead(width: number): string {
  const c = monitorCols(width);
  return ' '.repeat(LEAD) + cell('name', c.name) + cell('check', c.check) + cell('find', c.find) + cell('until', c.until);
}

/** One monitor line at a list width, with the columns of its [stop] and x marks: [stop] from stop up to stopTo (not included), x at close. */
export function monitorLine(l: Lane, folded: boolean, width: number, _now: string): {readonly text: string; readonly stop: number; readonly stopTo: number; readonly close: number} {
  const c = monitorCols(width);
  const m = l.monitor;
  // its data streams after the name (D opens the data pane): "watch-staging ▤ 3 streams"
  const streams = m?.streams ? ` ▤ ${m.streams} stream${m.streams === 1 ? '' : 's'}` : '';
  const body = `${folded ? '▸' : '▾'} ◉ ` + cell(l.lane + streams, c.name) + cell(checkText(m?.last_check ?? null), c.check)
    + cell(String(m?.findings_open ?? 0), c.find) + cell(untilText(l), c.until);
  const room = Math.max(0, width - MARKS.length);
  const text = fit(body.trimEnd(), room).padEnd(room) + MARKS;
  return {text, stop: width - 8, stopTo: width - 2, close: width - 1};
}
