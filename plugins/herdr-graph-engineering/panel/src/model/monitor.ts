// The MONITORING group as data (the user's pick: option B, pinned under NEEDS YOU): the cells of a
// monitor's line (last check, time left, until), its summary outside the group, whether it can be
// closed, and the file URL of a Windows path. model/monitor-cells.ts lays the line out in columns.

import type {Lane} from './types.js';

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
