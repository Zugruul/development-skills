// The data streams of one monitor, for the data tab of its details: the folder and the reader of the data
// pane (StreamSource), but of that lane alone and only while the tab shows it. Nothing is read, watched
// or polled before want(lane) and after want(null). A cursor that runs over the monitors reads nothing:
// a lane must stay wanted for REST_MS first. Changes redraw as in the data pane (RedrawGate).

import {join} from 'node:path';
import type {TabData} from '../model/data-tab.js';
import {laneKey} from '../model/derive.js';
import type {Lane} from '../model/types.js';
import {LaneMarks} from './lane-marks.js';
import {RedrawGate} from './redraw-gate.js';
import {LANE_NAME} from './repo-streams.js';
import {commonDirOf} from './select-source.js';
import {StreamSource, type WatchFn} from './stream-source.js';

/** How long a monitor stays wanted before its files are read. */
export const REST_MS = 150;

export interface LaneStreamsOptions {
  readonly watch: boolean;
  readonly pollMs: number;
  readonly restMs?: number;
  readonly gapMs?: number;
  readonly watchFn?: WatchFn;
}

export class LaneStreams {
  private key = '';
  private source: StreamSource | null = null;
  private rest: NodeJS.Timeout | null = null;
  private marksTimer: NodeJS.Timeout | null = null;
  private value: TabData | null = null;
  private readonly subs = new Set<() => void>();
  private readonly gate: RedrawGate;

  constructor(private readonly opt: LaneStreamsOptions) {
    this.gate = new RedrawGate(() => this.publish(), opt.gapMs ?? 250);
  }

  /** The streams as last read; null: not read yet. */
  readonly current = (): TabData | null => this.value;

  readonly subscribe = (cb: () => void): (() => void) => {
    this.subs.add(cb);
    return () => this.subs.delete(cb);
  };

  /** The monitor whose graphs are on screen; null: none. */
  want(lane: Lane | null): void {
    const key = lane && LANE_NAME.test(lane.lane) ? laneKey(lane) : '';
    if (key === this.key) return;
    this.key = key;
    if (this.rest) clearTimeout(this.rest);
    this.rest = null;
    if (this.marksTimer) clearInterval(this.marksTimer);
    this.marksTimer = null;
    this.source?.stop();
    this.source = null;
    this.gate.stop();
    this.value = null;
    if (!lane || !key) return;
    this.rest = setTimeout(() => this.open(lane), this.opt.restMs ?? REST_MS);
    this.rest.unref?.();
  }

  private open(lane: Lane): void {
    const graph = join(commonDirOf(lane), 'herdr-graph');
    const dir = join(graph, 'streams', 'lanes', lane.lane);
    const marks = new LaneMarks(graph);
    marks.readNow(); // before the first stream shows
    const source: StreamSource = new StreamSource(dir, lane.lane, {watch: this.opt.watch, pollMs: this.opt.pollMs, marked: () => marks.of(lane.lane), ...(this.opt.watchFn ? {watchFn: this.opt.watchFn} : {})},
      () => { if (this.source === source) this.gate.poke(); });
    this.source = source;
    source.start();
    this.marksTimer = setInterval(() => {
      void marks.refresh().then((changed) => { if (changed && this.source === source) this.gate.poke(); });
    }, this.opt.pollMs);
    this.marksTimer.unref?.();
    this.publish();
  }

  private publish(): void {
    if (!this.source) return;
    this.value = {key: this.key, data: this.source.data(), at: Date.now()};
    for (const cb of this.subs) cb();
  }
}
