// The top tabs and the standup screen as terminal lines (the layout the user picked: "Day by day").
// Line 1 of the panel: control │ epics │ standup, the active one bold with ▌. The standup screen, day first:
// one bold block heading for Still going, then one per day, newest first (a day heading has [copy] at
// the right: that day only); under each, one cyan heading per repository (standupBlocks; no project
// heading), and indented under it its items, by project: a Still going item in
// two lines (its mark, name and age; then what happens now, with its PR), a done change in one (✓, the
// name, the PR at the right). Each heading has a marker, ▾ open or ▸ folded; a folded one shows its
// count. A blank line between blocks only; then the legend and the buttons. A long name or text is
// never cut: it wraps onto the next lines, indented under the text, and the PR or age stays at the
// right of its first line; under 40 columns the age and the PR go first. Ink-only (module-kinds.txt: cell).

import {keepLast} from './keep.js';
import {fitSegs, MARK_SEG, seg, type Line, type Seg} from './lines.js';
import {withMarks} from './pr-mark.js';
import {ageText, dayLabel, NEEDS_NEWER_ENGINE, NO_FOLDS, NO_SHARE, shareDayId, shareIdOf, standupBlocks, standupFailedText, statusMark, weekdayText} from './standup-summary.js';
import {PR_NUM_COLOR} from './tones.js';
import type {Screen, StandupPr, StandupSummary} from './types.js';

/** The switch key of the top tabs. */
export const SCREEN_KEY = '`';

/** From this width the three names fit, the active one with its ▌. */
const THREE_TABS = 22;

/** The panel's first line: the top tabs, the active one bold with ▌; then, faint, since when and the key. In a line that is too narrow: the name of the active one, the first letter of the others. */
export function topTabLine(screen: Screen, summary: StandupSummary | undefined, width: number): Line {
  const short = width < THREE_TABS;
  const tab = (name: Screen): Seg => (screen === name ? {text: `▌${name}`, bold: true, screen: name} : {text: short ? name.slice(0, 1) : name, color: 'grey', screen: name});
  const out: Seg[] = [tab('control'), seg('│', 'dim'), tab('epics'), seg('│', 'dim'), tab('standup')];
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
  return [withMarks<Seg>([...first, {text: ' '.repeat(Math.max(1, width - lineWidth(first) - rw))}, ...right], width, MARK_SEG), ...rest];
}

export interface StandupScreen {
  readonly lines: readonly Line[];
  /** The first line of each item (standupItems order): the cursor keeps it in view. */
  readonly itemLines: readonly number[];
  /** The last line of each item (a long item wraps over more lines). */
  readonly itemLast: readonly number[];
}

/** The standup screen's body at `width`, the stop at `cursor` shown selected, the fold ids in `collapsed` folded; with no summary, `error` (view-standup.error) when the engine says why.
 * `shareable`: the share ids (standupShareable) of the changes and days with updates not shared yet: each gets [share] at the right (40 columns and wider). */
export const standupScreen = keepLast(3, (summary: StandupSummary | undefined, width: number, cursor: number, collapsed: ReadonlySet<string> = NO_FOLDS, error: string = '', shareable: ReadonlySet<string> = NO_SHARE): StandupScreen => {
  if (!summary) return {lines: [[seg(error ? standupFailedText(error) : NEEDS_NEWER_ENGINE, 'grey')], [seg('The control tab works as before.', 'dim')]], itemLines: [], itemLast: []};
  const wide = width >= 40;
  const lines: Line[] = [];
  const itemLines: number[] = [];
  const itemLast: number[] = [];
  const prSeg = (pr: StandupPr | null): Seg[] => (pr && wide ? [{text: `#${pr.n}`, color: PR_NUM_COLOR[pr.merge_status ?? 'unknown'], open: pr.url, ...(pr.conflict ? {conflict: true} : {})}] : []);
  // [share] at the right of a change or a day with updates not shared yet: one click shares them all
  const shareSeg = (id: string, at: number): Seg[] => (wide && shareable.has(id) ? [{text: SHARE, color: 'blue', share: at}, seg(' ')] : []);
  let i = 0;
  const stop = (add: () => void): void => {
    itemLines.push(lines.length);
    add();
    itemLast.push(lines.length - 1);
    i += 1;
  };
  // the plain summary on top (1 to 3 sentences, su_brief), word-wrapped, then a blank line
  if (summary.summary) {
    for (const l of wrapWords(summary.summary, Math.max(10, width))) lines.push([seg(l, 'fg')]);
    lines.push([]);
  }
  const blocks = standupBlocks(summary);
  if (!blocks.length) {
    lines.push([seg('Still going', 'fg', true), ...(width >= 44 ? [seg('  (started earlier, not finished)', 'dim')] : [])]);
    lines.push([seg('  nothing', 'dim')]);
  }
  for (const [n, b] of blocks.entries()) {
    if (n > 0) lines.push([]);
    const shut = collapsed.has(b.id);
    // the block heading: its marker, its name (Still going or the day), its count when folded, [copy] on a day
    stop(() => {
      const sel = i === cursor;
      const name = b.kind === 'going' ? 'Still going' : dayLabel(b.day, summary.today);
      const left: Seg[] = [{text: shut ? '▸ ' : '▾ ', color: 'grey', fold: b.id, item: i}, {text: name, bold: true, inverse: sel, fold: b.id, item: i},
        ...(shut ? [seg(`  (${b.count})`, 'dim')] : b.kind === 'going' && width >= 46 ? [seg('  (started earlier, not finished)', 'dim')] : [])];
      lines.push(...spread(left, b.kind === 'day' ? [...shareSeg(shareDayId(b.day), i), {text: COPY_DAY, color: 'blue', copyDay: b.day}] : [], width, 2));
    });
    if (shut) continue;
    for (const g of b.groups) {
      const gshut = collapsed.has(g.id);
      stop(() => {
        lines.push(...fitSegs([seg('  '), {text: gshut ? '▸ ' : '▾ ', color: 'grey', fold: g.id, item: i},
          {text: g.label, color: 'cyan', bold: true, inverse: i === cursor, fold: g.id, item: i}, ...(gshut ? [seg(`  (${g.items.length})`, 'dim')] : [])], width, 4));
      });
      if (gshut) continue;
      if (b.kind === 'going') {
        for (const x of b.groups.find((y) => y.id === g.id)?.items ?? []) stop(() => {
          const sel = i === cursor;
          const blocked = x.status === 'blocked' || x.status === 'needs_you';
          lines.push(...spread([seg('    '), {text: statusMark(x.status), color: blocked ? 'red' : 'amber', bold: blocked}, seg(' '), {text: x.name, bold: true, inverse: sel, item: i}],
            wide ? [...shareSeg(shareIdOf(x), i), seg(ageText(x.age_days), 'grey')] : [], width, 6));
          const now: Seg[] = [seg('      '), ...(blocked ? [{text: 'blocked: ', color: 'red', bold: true} as Seg] : []), {text: x.now, color: 'grey', item: i}];
          lines.push(...spread(now, prSeg(x.pr), width, 6));
        });
      } else {
        for (const x of b.groups.find((y) => y.id === g.id)?.items ?? []) stop(() => {
          lines.push(...spread([seg('    '), seg('✓', 'green', true), seg(' '), {text: x.name, inverse: i === cursor, item: i}], [...shareSeg(shareIdOf(x), i), ...prSeg(x.pr)], width, 6));
        });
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
});

/** The button at the right of a day heading: copies that day's standup (lane.sh standup copy --day). */
export const COPY_DAY = '[copy]';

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

/** The standup screen's last line: the legend, then [? keys], [- collapse all], [+ expand all] and [c copy for Slack]; the legend and then the fold buttons go first when it is narrow. */
export function standupFooterLine(width: number): Line {
  const legend: Seg[] = [seg('✓', 'green', true), seg(' done  '), seg('◐', 'amber'), seg(' ongoing  '), seg('■', 'red', true), seg(' blocked')];
  const keys: Seg = {text: '[? keys]', color: 'blue', keys: true};
  const slack: Seg = {text: '[c copy for Slack]', color: 'blue', slack: true};
  const folds: Seg[] = [{text: '[- collapse all]', color: 'blue', foldAll: false}, seg(' '), {text: '[+ expand all]', color: 'blue', foldAll: true}, seg(' ')];
  const w = (l: readonly Seg[]): number => l.reduce((n, s) => n + s.text.length, 0);
  const full = [keys, seg(' '), ...folds, slack];
  if (w(legend) + 3 + w(full) <= width) return [...legend, seg('   '), ...full];
  if (w(full) <= width) return full;
  const short = [keys, seg(' '), slack];
  return w(short) <= width ? short : [slack];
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

/** The button at the right of a change or a day with updates not shared yet: shares them all (lane.sh standup share --all). */
export const SHARE = '[share]';
