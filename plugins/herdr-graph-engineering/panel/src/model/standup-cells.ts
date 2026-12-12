// The standup tab's lines (tab 6): the pinned In progress line, the A or B count, then every entry
// oldest first with its [ ] or [x] box, type, time and text (and the human reviewer of a review). A
// click on a box (its Seg.standup) asks state/update.ts for the write (model/standup.ts markWrite); the
// box shows the write's mark as the action bar does: "[x …]" while it runs, then ✓ (2 s) or ✗.

import {laneKey} from './derive.js';
import {fitSegs, seg, type ColorName, type Line, type Seg} from './lines.js';
import {isExcluded, isShared, standupOf, unsharedEntries} from './standup.js';
import {clockText, spansDay} from './stats.js';
import type {Lane, StandupEntry, StandupType} from './types.js';

type Marks = ReadonlyMap<string, unknown>;
type Outcomes = ReadonlyMap<string, {readonly ok: boolean}>;
const NO_MARKS: ReadonlyMap<string, never> = new Map<string, never>();

const TYPE_COLOR: Readonly<Record<StandupType, ColorName>> = {
  started: 'blue', main: 'cyan', scope: 'purple', review: 'amber', blocker: 'red', in_review: 'blue', done: 'green',
};

/** The effect target of a write from entry `id`'s box (state/update.ts effectTarget). */
export function standupTarget(lane: Lane, id: number): string {
  return `standup:${laneKey(lane)}:${id}`;
}

/** "[x]", "[ ]", or with the mark of its write: "[x …]", "[ ✓]", "[x ✗]". */
function box(checked: boolean, key: string, pending: Marks, outcomes: Outcomes): string {
  const c = checked ? 'x ' : ' ';
  if (pending.has(key)) return `[${c}…]`;
  const o = outcomes.get(key);
  return o ? `[${c}${o.ok ? '✓' : '✗'}]` : `[${checked ? 'x' : ' '}]`;
}

/** "[-]" (exclude) or "[+]" (include it again), with the mark of its write: "[- …]", "[+ ✓]", "[- ✗]". */
function toggle(excluded: boolean, key: string, pending: Marks, outcomes: Outcomes): string {
  const t = excluded ? '+' : '-';
  if (pending.has(key)) return `[${t} …]`;
  const o = outcomes.get(key);
  return o ? `[${t} ${o.ok ? '✓' : '✗'}]` : `[${t}]`;
}

/** The effect target of an exclude or include from entry `id`'s toggle (state/update.ts effectTarget). */
export function standupToggleTarget(lane: Lane, id: number): string {
  return `standup:${laneKey(lane)}:x${id}`;
}

function entryLine(lane: Lane, e: StandupEntry, long: boolean, width: number, pending: Marks, outcomes: Outcomes): Line[] {
  const s = standupOf(lane);
  const out = isExcluded(e);
  const checked = isShared(s, e);
  const t: Seg = {text: toggle(out, standupToggleTarget(lane, e.id), pending, outcomes), color: out ? 'grey' : 'dim', exclude: e.id};
  const type = `${e.type}${e.type === 'review' && e.reviewer ? ` (${e.reviewer})` : ''}`;
  const time = seg(` ${e.at ? clockText(e.at, long) : '?'} `, 'grey');
  // an excluded entry: its toggle only, dimmed, so a mistake can be undone with one click
  const segs: Seg[] = out
    ? [t, time, seg(type, 'dim'), seg(` ${e.text}`, 'dim')]
    : [{text: box(checked, standupTarget(lane, e.id), pending, outcomes), color: checked ? 'green' : 'fg', standup: e.id}, seg(' '), t, time,
       seg(type, TYPE_COLOR[e.type], true), seg(` ${e.text}`, checked ? 'dim' : undefined)];
  if (e.ref) segs.push({text: ` ${e.ref}`, color: 'blue', open: e.ref});
  return fitSegs(segs, width, 4);
}

/** The standup tab of a lane, as lines of `width`. */
export function standupLines(lane: Lane, now: string, width: number, marks: {readonly pending?: Marks; readonly outcomes?: Outcomes} = {}): Line[] {
  const s = standupOf(lane);
  const pending = marks.pending ?? NO_MARKS;
  const outcomes = marks.outcomes ?? NO_MARKS;
  const p = s.in_progress && s.in_progress.text.trim() !== '' ? s.in_progress.text : null;
  const out: Line[] = [...fitSegs([seg('In progress: ', 'grey', true), seg(p ?? '-', p ? undefined : 'dim')], width, 13)];
  const {mode, entries} = unsharedEntries(lane);
  out.push([]);
  if (!s.entries.length) {
    out.push([seg('no standup entries yet', 'dim')]);
    return out;
  }
  out.push(...fitSegs([seg(mode === 'A' ? `A · never shared · ${entries.length} not shared` : `B · ${entries.length} not shared since entry ${s.shared}`, 'grey'),
    ...(entries.length ? [seg(' '), {text: SHARE_ALL, color: 'blue', shareAll: true} as Seg] : []),
    seg(' · a click on [ ] shares up to there; on [x] moves it back; [-] leaves an entry out', 'dim')], width));
  const long = spansDay([now, ...s.entries.map((e) => e.at)]);
  for (const e of s.entries.filter((x) => !isExcluded(x))) out.push(...entryLine(lane, e, long, width, pending, outcomes));
  // the excluded entries, dimmed at the bottom: [+] puts one back
  const excluded = s.entries.filter(isExcluded);
  if (excluded.length) {
    out.push([], [seg(`excluded (${excluded.length}) · left out of the standup; [+] puts one back`, 'grey')]);
    for (const e of excluded) out.push(...entryLine(lane, e, long, width, pending, outcomes));
  }
  return out;
}

/** The button in the tab's A or B line while an entry is not shared: shares every entry (lane.sh standup share --all). */
export const SHARE_ALL = '[share all]';
