// The MONITORING group as a one-line table (the user's pick: option B, pinned under NEEDS YOU):
// column titles under the header, one line per monitor (name, last check, open findings, until),
// and the [stop] and x (close) marks at the right end. Pure: the rows, the row view and the
// click test read the same columns, so a click on a mark always hits what is drawn.

import {fit} from './derive.js';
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

/** A time left as "23h left", "1h 55m", "40m left". */
export function leftText(s: number): string {
  if (s >= 86400) return `${Math.floor(s / 86400)}d ${Math.floor((s % 86400) / 3600)}h`;
  if (s >= 36000) return `${Math.floor(s / 3600)}h left`;
  if (s >= 3600) return `${Math.floor(s / 3600)}h ${String(Math.floor((s % 3600) / 60)).padStart(2, '0')}m`;
  return `${Math.floor(s / 60)}m left`;
}

/** The hh:mm of an ISO time, as the engine writes it (UTC), or "-". */
export function checkText(iso: string | null): string {
  return iso && /^\d{4}-\d\d-\d\dT\d\d:\d\d/.test(iso) ? iso.slice(11, 16) : '-';
}

/** The until cell: the time left when a time ends the watch, else the condition's words. */
export function untilText(l: Lane): string {
  const u = l.monitor?.until;
  if (!u) return '';
  return u.left_s !== null ? leftText(u.left_s) : u.text.replace(/^time /, 'at ');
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

/** The row facts of a monitor in one line, for a monitor shown outside its group (NEEDS YOU, DONE). */
export function monitorSummary(l: Lane): string {
  const m = l.monitor;
  if (!m) return '';
  const n = m.findings_open;
  return `◉ watching: ${m.targets} · check ${checkText(m.last_check)} · ${n} finding${n === 1 ? '' : 's'} · until ${m.until.text}`
    + (m.until.left_s !== null ? ` (${leftText(m.until.left_s)})` : '') + (m.stopped ? ' · stopped by the user' : '');
}

/** A lane the panel can close as a monitor (monitor.sh close): a monitor lane watching or done, also under NEEDS YOU. */
export function closableMonitor(l: Lane): boolean {
  if (!l.monitor || l.pattern_name !== 'monitor') return false;
  const where = l.section === 'needs' ? (l.base_section ?? l.state ?? '') : l.section;
  return where === 'monitoring' || where === 'done';
}

/** The file URL of a Windows path (wslpath -w): F:\a\b as file:///F:/a/b, \\host\share\a as file://host/share/a. */
export function winFileUrl(p: string): string {
  const s = p.replace(/\\/g, '/');
  if (/^[A-Za-z]:\//.test(s)) return `file:///${s.split('/').map((x, i) => (i ? encodeURIComponent(x) : x)).join('/')}`;
  if (s.startsWith('//')) return `file://${s.slice(2).split('/').map((x, i) => (i ? encodeURIComponent(x) : x)).join('/')}`;
  return '';
}

/**
 * The "from:" lines of an unfolded monitor: the file it is based on (src/view.sh monitor_source),
 * then on WSL its Windows form, each with its link target (an OSC 8 file link). None known: none.
 */
export function sourceLines(m: NonNullable<Lane['monitor']>): readonly {readonly label: string; readonly path: string; readonly open: string}[] {
  if (!m.source) return [];
  return [{label: 'from', path: m.source, open: m.source}, ...(m.source_win ? [{label: 'win', path: m.source_win, open: winFileUrl(m.source_win)}] : [])];
}
