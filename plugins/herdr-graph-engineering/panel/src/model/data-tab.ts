// The data tab of a monitor's details: its data streams as the data pane draws them on the tab of that
// monitor (model/data-view.ts gridLines: the same cards, charts, units and colours). The detail scrolls
// the lines, so no stream is focused or zoomed here. Cell module (panel/module-kinds.txt).

import {cutLine, gridLines, laneHeader, windowLabel, type DataViewState, type GridView} from './data-view.js';
import {laneKey} from './derive.js';
import {seg, type Line} from './lines.js';
import {lookKey} from './look-cells.js';
import type {Lane} from './types.js';
import type {LaneData} from '../source/stream-source.js';

/** The streams of one monitor (source/lane-streams.ts): its lane key, and when they were read (epoch ms). */
export interface TabData {
  readonly key: string;
  readonly data: LaneData;
  readonly at: number;
}

export const NO_DATA = 'no data yet: this monitor has no data streams';

const viewOf = (tab: string, windowMs: number): DataViewState =>
  ({tab, focus: -1, zoom: false, windowMs, filter: '', minLevel: 'debug', follow: true, rowScroll: 0, embedded: true});

// the context measures the lines, the view draws them and a click finds a link in them: one drawing for all
let last: {readonly of: readonly unknown[]; readonly lines: Line[]} | null = null;

/** The lines of the data tab; streams null: they are not read yet. undefined: this panel reads none (--mock). */
export function dataTabLines(lane: Lane, streams: TabData | null | undefined, windowMs: number, now: string, width: number, height: number): Line[] {
  if (streams === undefined) return [[seg(NO_DATA, 'grey')]];
  if (streams === null || streams.key !== laneKey(lane)) return [[seg('reading its data streams …', 'grey')]];
  const {data, at} = streams;
  if (!data.streams.length) return [[seg(NO_DATA, 'grey')]];
  // the clock of the snapshot goes on while no record comes
  const nowMs = Math.max(at, Date.parse(now) || 0);
  const of = [streams, windowMs, nowMs, width, height, lookKey()];
  if (last && of.every((x, i) => x === last?.of[i])) return last.lines;
  const grid: GridView = gridLines([data], viewOf(data.lane, windowMs), nowMs, width, height);
  const lines: Line[] = [cutLine([seg(laneHeader(data), data.gone ? 'dim' : 'grey')], width), cutLine([seg(`window ${windowLabel(windowMs)} · w changes it`, 'grey')], width), [], ...grid.lines.slice(0, -1)];
  last = {of, lines};
  return lines;
}
