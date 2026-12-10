// The top tabs and the standup screen as terminal lines (the layout the user picked: "Day by day").
// Line 1 of the panel: control │ standup, the active one bold with ▌. The standup screen: one bold
// heading per repository and project (standupGroups: "repo (project)", or the repository alone), and
// indented under it that group's Still going (two lines an item: its mark, name and age; then what
// happens now, with its PR; left out when the group has none), then one block per day, newest first
// (✓, the name, the PR at the right); a blank line between groups only; then the legend and the
// buttons. A long name or text is never cut: it wraps onto the next lines, indented under the text, and
// the PR or age stays at the right of its first line; under 40 columns the age and the PR go first. Ink-only
// (module-kinds.txt: cell).

import {fitSegs, seg, type Line, type Seg} from './lines.js';
import {ageText, dayLabel, NEEDS_NEWER_ENGINE, standupGroups, statusMark, weekdayText} from './standup-summary.js';
import type {StandupSummary} from './types.js';

/** The switch key of the top tabs. */
export const SCREEN_KEY = '`';

/** The panel's first line: the two top tabs, the active one bold with ▌; then, faint, since when and the key. */
export function topTabLine(screen: 'control' | 'standup', summary: StandupSummary | undefined, width: number): Line {
  const tab = (name: 'control' | 'standup'): Seg => (screen === name ? {text: `▌${name}`, bold: true, screen: name} : {text: name, color: 'grey', screen: name});
  const out: Seg[] = [tab('control'), seg('│', 'dim'), tab('standup')];
  const used = out.reduce((n, s) => n + s.text.length, 0);
  const since = screen === 'standup' && summary ? `  since ${weekdayText(summary.since)} · ` : '  ';
  const rest = `${since}${SCREEN_KEY} switches`;
  if (used + rest.length <= width) out.push(seg(rest, 'dim'));
  return out;
}

/** The text of a line, its columns. */
const lineWidth = (l: readonly Seg[]): number => l.reduce((n, s) => n + s.text.length, 0);

/** The left part wrapped (never cut, the next lines indented by `hang`), with `right` at the right edge of its first line. */
function spread(left: readonly Seg[], right: readonly Seg[], width: number, hang: number): Line[] {
  const rw = lineWidth(right);
  const room = Math.max(0, width - rw - (rw ? 1 : 0));
  const [first = [], ...rest] = fitSegs(left, room, hang);
  if (!rw) return [first, ...rest];
  return [[...first, {text: ' '.repeat(Math.max(1, width - lineWidth(first) - rw))}, ...right], ...rest];
}

export interface StandupScreen {
  readonly lines: readonly Line[];
  /** The first line of each item (standupItems order): the cursor keeps it in view. */
  readonly itemLines: readonly number[];
  /** The last line of each item (a long item wraps over more lines). */
  readonly itemLast: readonly number[];
}

/** The standup screen's body at `width`, the item at `cursor` shown selected. */
export function standupScreen(summary: StandupSummary | undefined, width: number, cursor: number): StandupScreen {
  if (!summary) return {lines: [[seg(NEEDS_NEWER_ENGINE, 'grey')], [seg('The control tab works as before.', 'dim')]], itemLines: [], itemLast: []};
  const wide = width >= 40;
  const lines: Line[] = [];
  const itemLines: number[] = [];
  const itemLast: number[] = [];
  const prSeg = (pr: {n: number; url: string} | null): Seg[] => (pr && wide ? [{text: `#${pr.n}`, color: 'blue', open: pr.url}] : []);
  let i = 0;
  const goingHead = (indent: string): Line => [seg(`${indent}Still going`, 'fg', true), ...(width >= 44 + indent.length ? [seg('  (started earlier, not finished)', 'dim')] : [])];
  // the plain summary on top (1 to 3 sentences, su_brief), word-wrapped, then a blank line
  if (summary.summary) {
    for (const l of wrapWords(summary.summary, Math.max(10, width))) lines.push([seg(l, 'fg')]);
    lines.push([]);
  }
  const groups = standupGroups(summary);
  if (!groups.length) {
    lines.push(goingHead(''));
    lines.push([seg('  nothing', 'dim')]);
  }
  for (const [n, grp] of groups.entries()) {
    if (n > 0) lines.push([]);
    lines.push(...fitSegs([{text: grp.label, color: 'cyan', bold: true}], width, 2));
    if (grp.still_going.length) lines.push(goingHead('  '));
    for (const g of grp.still_going) {
      itemLines.push(lines.length);
      const sel = i === cursor;
      const mark = statusMark(g.status);
      const blocked = g.status === 'blocked' || g.status === 'needs_you';
      lines.push(...spread([seg('   '), {text: mark, color: blocked ? 'red' : 'amber', bold: blocked}, seg(' '), {text: g.name, bold: true, inverse: sel, item: i}],
        wide ? [seg(ageText(g.age_days), 'grey')] : [], width, 5));
      const now: Seg[] = [seg('     '), ...(blocked ? [{text: 'blocked: ', color: 'red', bold: true} as Seg] : []), {text: g.now, color: 'grey', item: i}];
      lines.push(...spread(now, prSeg(g.pr), width, 5));
      itemLast.push(lines.length - 1);
      i += 1;
    }
    for (const d of grp.days) {
      lines.push([seg(`  ${dayLabel(d.day, summary.today)}`, 'fg', true)]);
      for (const x of d.done) {
        itemLines.push(lines.length);
        lines.push(...spread([seg('   '), seg('✓', 'green', true), seg(' '), {text: x.name, inverse: i === cursor, item: i}], prSeg(x.pr), width, 5));
        itemLast.push(lines.length - 1);
        i += 1;
      }
    }
  }
  if (!summary.days.length) {
    lines.push([]);
    lines.push([seg(`Nothing finished since ${weekdayText(summary.since)}`, 'dim')]);
  }
  const line = archiveText(summary);
  if (line) {
    lines.push([]);
    lines.push(...fitSegs([{text: line, color: 'dim', archive: true}], width));
  }
  return {lines, itemLines, itemLast};
}

/** Text cut into lines of at most `width` characters at spaces; a longer word is cut. */
export function wrapWords(text: string, width: number): string[] {
  const out: string[] = [];
  let cur = '';
  for (const w of text.split(/\s+/).filter(Boolean)) {
    const word = w.length > width ? w.slice(0, width) : w;
    if (cur && cur.length + 1 + word.length > width) { out.push(cur); cur = word; } else cur = cur ? `${cur} ${word}` : word;
  }
  if (cur) out.push(cur);
  return out;
}

/** The archive line at the end of the standup screen (A or a click opens it); null while the archive is empty or missing. */
export function archiveText(summary: StandupSummary): string | null {
  const a = summary.archive;
  if (!a || a.entries + a.days === 0) return null;
  const plural = (n: number, w: string): string => `${n} ${w}${n === 1 ? '' : 's'}`;
  return `Archive: ${plural(a.entries, 'update')}, ${plural(a.days, 'day')}${a.through ? ` before ${weekdayText(a.through)}` : ''} · A opens`;
}

/** The standup screen's last line: the legend, then [? keys] and [c copy for Slack]. */
export function standupFooterLine(width: number): Line {
  const legend: Seg[] = [seg('✓', 'green', true), seg(' done  '), seg('◐', 'amber'), seg(' ongoing  '), seg('■', 'red', true), seg(' blocked')];
  const buttons: Seg[] = [{text: '[? keys]', color: 'blue', keys: true}, seg(' '), {text: '[c copy for Slack]', color: 'blue', slack: true}];
  const lw = legend.reduce((n, s) => n + s.text.length, 0);
  const bw = buttons.reduce((n, s) => n + s.text.length, 0);
  if (lw + 3 + bw <= width) return [...legend, seg('   '), ...buttons];
  return bw <= width ? buttons : [buttons[2] as Seg];
}

/** The segment at a column of a line, or null. */
export function segAt(line: Line | undefined, col: number): Seg | null {
  let x = 0;
  for (const s of line ?? []) {
    if (col >= x && col < x + s.text.length) return s;
    x += s.text.length;
  }
  return null;
}
