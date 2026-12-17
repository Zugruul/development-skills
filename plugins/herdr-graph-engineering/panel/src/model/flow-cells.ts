// The lane flow drawn in terminal cells: the map's lines (model/flow-tall.ts, model/flow-wide.ts), the
// colour and mark of each station status and round, the map │ time switch, and the why and rounds
// popups. The flow itself (stations, loops, forks, the next step) is data: model/flow.ts.

import {fitSegs, seg, type ColorName, type Line, type Seg} from './lines.js';
import {clockText, spansDay} from './stats.js';
import {shownLane} from './pause.js';
import type {Lane, Run} from './types.js';
import {tallLines} from './flow-tall.js';
import {wideLines, wideFitsFlow, wideMinWidth} from './flow-wide.js';
import type {MapLayout} from '../source/ui-state.js';
import {flowFor, flowOf, nextText, OLD_ENGINE, roundsTitle, stationAt, type FlowModel, type Station, type StationStatus} from './flow.js';

/** The colour and mark of a station status, one table for both maps. */
export const STATUS_MARK: Readonly<Record<StationStatus, {readonly mark: string; readonly color: ColorName}>> = {
  done: {mark: '●', color: 'green'},
  now: {mark: '●', color: 'amber'},
  paused: {mark: '‖', color: 'amber'},
  next: {mark: '○', color: 'blue'},
  ahead: {mark: '○', color: 'dim'},
  failed: {mark: '●', color: 'red'},
  changes: {mark: '●', color: 'amber'},
  skipped: {mark: '–', color: 'dim'},
  closed: {mark: '✗', color: 'red'},
  unknown: {mark: '?', color: 'dim'},
  slot: {mark: '○', color: 'dim'},
};

/** A round's mark: ✓ green pass, ✗ amber changes, ✗ red fail. */
export function roundMark(r: Run): {readonly mark: string; readonly color: ColorName} {
  switch (r.result) {
    case 'pass': case 'done': return {mark: '✓', color: 'green'};
    case 'changes': return {mark: '✗', color: 'amber'};
    case 'fail': case 'failed': return {mark: '✗', color: 'red'};
    case 'running': return {mark: '⟳', color: 'blue'};
    case 'paused': return {mark: '‖', color: 'amber'};
    case 'skipped': return {mark: '–', color: 'dim'};
    default: return {mark: '?', color: 'grey'};
  }
}

/** Whether the map is drawn wide: auto when the wide map fits (a detail at least 100 columns wide and every station at a spacing of at least 8 columns); tall and wide force one. */
export function wideFits(lane: Lane, width: number, layout: MapLayout = 'auto'): boolean {
  return useWide(flowOf(lane, new Date(0).toISOString()), width, layout);
}

function useWide(f: FlowModel, width: number, layout: MapLayout): boolean {
  return layout === 'auto' ? wideFitsFlow(f, width) : layout === 'wide';
}

/** The map of the graph tab: by the layout (auto: the wide track map when it fits, else the tall map, V1b-xn). A forced wide map in a narrow detail cuts its lines at the width. */
export function mapLines(lane: Lane, now: string, width: number, height: number, cursor = -1, layout: MapLayout = 'auto'): Line[] {
  const f = flowFor(lane, now);
  if (!useWide(f, width, layout)) return tallLines(lane, f, now, width, height, cursor).lines;
  const drawn = Math.max(width, wideMinWidth(f));
  const lines = wideLines(lane, f, now, drawn, cursor);
  if (drawn === width) return lines;
  // a detail too narrow for the wide map (layout wide): every line cut at the width, the map │ time switch kept at its right edge
  const out = lines.map((l) => clipLine(l, width));
  const first = clipLine(lines[0] ?? [], Math.max(0, width - 11));
  const used = first.reduce((k, s) => k + s.text.length, 0);
  out[0] = [...first, seg(' '.repeat(Math.max(0, width - used - 10))), ...viewSwitch('map')];
  return out;
}

/** A line cut at `width` columns: the wide map in a detail too narrow for it is cut, never wrapped. */
function clipLine(line: Line, width: number): Line {
  const out: Seg[] = [];
  let used = 0;
  for (const s of line) {
    if (used >= width) break;
    const text = s.text.slice(0, width - used);
    out.push(text.length === s.text.length ? s : {...s, text});
    used += text.length;
  }
  return out;
}

/** The line of each station in the map as drawn (the station cursor keeps its row in view). */
export function stationLine(lane: Lane, now: string, width: number, height: number, cursor: number, layout: MapLayout = 'auto'): number {
  const f = flowFor(lane, now);
  if (useWide(f, width, layout)) return 0;
  return tallLines(lane, f, now, width, height, cursor).rowOf.get(cursor) ?? 0;
}

/** The l popup's lines: each kept round with its time, result and cause, the loops of the node, and [open lane history]. */
export function roundsLines(lane: Lane, st: Station, width: number): Line[] {
  const out: Line[] = [];
  const total = Math.max(st.roundsTotal, st.rounds.length);
  // the shown times carry their date when they cover more than 24 h
  const long = spansDay([...st.rounds.map((r) => r.s), ...(st.node?.loops ?? []).flatMap((l) => [l.last_at, l.stopped?.at])]);
  const stamp = (t: string): string => clockText(t, long);
  st.rounds.forEach((r, i) => {
    const n = r.n ?? total - st.rounds.length + i + 1;
    const m = roundMark(r);
    out.push(...fitSegs([seg(`${m.mark} `, m.color), seg(`round ${n}, ${r.s ? stamp(r.s) : '?'}: ${r.result}${r.cause ? ` ${r.cause}` : ''}`)], width, 2));
  });
  if (!st.rounds.length) out.push([seg('no rounds recorded for this station', 'grey')]);
  const loops = st.node?.loops;
  if (loops) {
    for (const l of loops) {
      const words = `↺ ${st.name} → ${l.to}${l.on ? ` on ${l.on}` : ''}: ${l.taken} retr${l.taken === 1 ? 'y' : 'ies'} recorded${l.last_at ? `, the last ${stamp(l.last_at)}` : ''}`
        + (l.pending ? ' · retry pending' : '') + (l.stopped ? ` · limit ${l.stopped.max} reached ${stamp(l.stopped.at)} · waits for you` : '');
      out.push(...fitSegs([seg(words, l.stopped ? 'red' : 'grey')], width, 2));
    }
  } else if (st.node?.retry) {
    out.push(...fitSegs([seg(`↺ ${st.name} → ${st.node.retry.to}: ${OLD_ENGINE}`, 'amber')], width, 2));
  }
  out.push([], lane.lane_file ? [{text: '[open lane history]', color: 'blue', open: lane.lane_file}] : [seg(`[open lane history]: ${OLD_ENGINE}`, 'dim')]);
  return out;
}

/** The w popup's lines: the engine's why line in full, what the merge waits for, and the next step. */
export function whyLines(given: Lane, width: number): Line[] {
  const lane = shownLane(given);
  const out: Line[] = [];
  out.push(...fitSegs([seg(lane.why ?? OLD_ENGINE, lane.why ? undefined : 'amber')], width));
  const waits = lane.flow?.post.merge?.waits || lane.waiting_merge || '';
  if (waits) out.push([], ...fitSegs([seg('merge waits: ', 'grey'), seg(waits)], width, 2));
  if (lane.next_step) out.push([], ...fitSegs([seg('next: ', 'grey'), seg(nextText(lane, lane.next_step), 'blue')], width, 2));
  return out;
}

/** The l popup of the station at `cursor`: its title and lines. */
export function roundsPopup(lane: Lane, now: string, cursor: number, width: number): {readonly title: string; readonly lines: Line[]} {
  const st = stationAt(lane, now, cursor);
  if (!st) return {title: 'no station', lines: []};
  return {title: `${st.name}: ${roundsTitle(st)}`, lines: roundsLines(lane, st, width)};
}

/** The map │ time switch, the last 10 columns of a line: a click on a name shows that view. */
export function viewSwitch(active: 'map' | 'time'): Seg[] {
  return [{text: 'map', color: 'blue', bold: active === 'map', inverse: active === 'map', view: 'map'}, seg(' │ ', 'dim'), {text: 'time', color: 'blue', bold: active === 'time', inverse: active === 'time', view: 'time'}];
}

/** The view the switch at the right edge of a line of `width` columns names at column `col` (0-based in the line). */
export function switchAt(col: number, width: number): 'map' | 'time' | null {
  if (col >= width - 10 && col < width - 7) return 'map';
  if (col >= width - 4 && col < width) return 'time';
  return null;
}
