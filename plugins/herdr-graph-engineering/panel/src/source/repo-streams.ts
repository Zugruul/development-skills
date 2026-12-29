// Every monitor lane with data in one repository (plan addendum for S2: an All tab and one tab per
// monitor): <git common dir>/herdr-graph/streams/lanes/. One StreamSource per lane folder; an fs.watch
// and a poll (1 s) on lanes/ find new and removed monitor folders. Only real folders named like a lane
// count; a control file, a link or a stray name never does. Changes reach the pane through the redraw
// gate: a 250 ms debounce, at most 4 redraws a second, none when nothing changed.

import {existsSync, readdirSync, type FSWatcher} from 'node:fs';
import {join} from 'node:path';
import {LaneMarks} from './lane-marks.js';
import {RedrawGate} from './redraw-gate.js';
import {defaultWatch, StreamSource, type LaneData, type WatchFn} from './stream-source.js';

export type {LaneData} from './stream-source.js';

/** The lane-name rule of lane.sh (slug): lowercase letters, digits and inner dashes, at most 24 characters. */
export const LANE_NAME = /^[a-z0-9](?:[a-z0-9-]{0,22}[a-z0-9])?$/;

export interface DataSnapshot {
  readonly lanes: readonly LaneData[];
}

/** What the data pane reads: a snapshot now, and a call when it changed. */
export interface DataFeed {
  current(): DataSnapshot;
  subscribe(cb: () => void): () => void;
  start(): void;
  stop(): void;
  /** The graph panel's lane order (the selection file's lanes); lanes it does not name follow by name. */
  setOrder(lanes: readonly string[]): void;
  /** The lanes the pane shows (null: all); a lane not shown whose poll is slow polls every 2 s. */
  setShown?(lanes: readonly string[] | null): void;
}

export interface RepoStreamsOptions {
  readonly watch: boolean;
  readonly pollMs: number;
  readonly watchFn?: WatchFn;
  /** The redraw gate's gap (250 ms). */
  readonly gapMs?: number;
}

/** The lane folders of lanes/: real folders named like a lane, by name. */
export function listLanes(dir: string): string[] | null {
  try {
    return readdirSync(dir, {withFileTypes: true}).filter((e) => e.isDirectory() && LANE_NAME.test(e.name)).map((e) => e.name).sort();
  } catch {
    return null;
  }
}

export class RepoStreams implements DataFeed {
  readonly lanesDir: string;
  private sources = new Map<string, StreamSource>();
  private subs = new Set<() => void>();
  private order: string[] = [];
  private timer: NodeJS.Timeout | null = null;
  private watcher: FSWatcher | null = null;
  private watched = '';
  private gate: RedrawGate;
  private readonly marks: LaneMarks;
  private snap: DataSnapshot = {lanes: []};
  private started = false;
  private shown: ReadonlySet<string> | null = null;

  constructor(readonly repo: string, private readonly opt: RepoStreamsOptions) {
    this.lanesDir = join(repo, 'herdr-graph', 'streams', 'lanes');
    this.marks = new LaneMarks(join(repo, 'herdr-graph'));
    this.gate = new RedrawGate(() => this.publish(), opt.gapMs ?? 250);
  }

  current(): DataSnapshot {
    if (!this.started) this.snap = this.build();
    return this.snap;
  }

  subscribe(cb: () => void): () => void {
    this.subs.add(cb);
    return () => this.subs.delete(cb);
  }

  setOrder(lanes: readonly string[]): void {
    this.order = [...lanes];
    this.snap = this.build();
  }

  start(): void {
    if (this.started) return;
    this.started = true;
    this.marks.readNow(); // before the first stream shows
    this.scan();
    this.timer = setInterval(() => {
      this.scan();
      void this.marks.refresh().then((changed) => { if (changed && this.started) this.changed(); });
    }, this.opt.pollMs);
    this.timer.unref?.();
  }

  stop(): void {
    this.started = false;
    if (this.timer) clearInterval(this.timer);
    this.timer = null;
    this.watcher?.close();
    this.watcher = null;
    this.watched = '';
    for (const s of this.sources.values()) s.stop();
    this.sources.clear();
    this.gate.stop();
  }

  /** The cost of the last polls: the readdir of lanes/ and each lane's poll. */
  pollCost(): {stats: number; ms: number} {
    let stats = 1;
    let ms = 0;
    for (const s of this.sources.values()) { stats += s.lastPoll.stats; ms += s.lastPoll.ms; }
    return {stats, ms};
  }

  private changed = (): void => {
    this.snap = this.build();
    this.gate.poke();
  };

  private publish(): void {
    this.snap = this.build();
    for (const cb of this.subs) cb();
  }

  private build(): DataSnapshot {
    const rank = (l: string): number => { const i = this.order.indexOf(l); return i < 0 ? Number.MAX_SAFE_INTEGER : i; };
    const lanes = [...this.sources.values()].map((s) => s.data());
    lanes.sort((a, b) => rank(a.lane) - rank(b.lane) || a.lane.localeCompare(b.lane));
    return {lanes};
  }

  /** Watches lanes/, or while it does not exist yet the nearest folder above it that does. */
  private watchLanes(): void {
    if (!this.opt.watch) return;
    const up = [this.lanesDir, join(this.lanesDir, '..'), join(this.lanesDir, '..', '..'), this.repo];
    const target = up.find((p) => existsSync(p));
    if (!target || target === this.watched) return;
    this.watcher?.close();
    this.watcher = null;
    this.watched = '';
    try {
      const w = (this.opt.watchFn ?? defaultWatch)(target, () => this.scan());
      w.on('error', () => { w.close(); this.watcher = null; this.watched = ''; });
      this.watcher = w;
      this.watched = target;
    } catch {
      // the poll goes on
    }
  }

  setShown(lanes: readonly string[] | null): void {
    this.shown = lanes ? new Set(lanes) : null;
    for (const [lane, s] of this.sources) s.setShown(!this.shown || this.shown.has(lane));
  }

  /** Each lane source and whether it counts as shown (the tests read it). */
  shownLanes(): Record<string, boolean> {
    return Object.fromEntries([...this.sources.keys()].map((l) => [l, !this.shown || this.shown.has(l)]));
  }

  private scan(): void {
    if (!this.started) return;
    const names = listLanes(this.lanesDir);
    this.watchLanes();
    const want = names ?? [];
    let changed = false;
    for (const lane of want) {
      if (this.sources.has(lane)) continue;
      const s = new StreamSource(join(this.lanesDir, lane), lane, {watch: this.opt.watch, pollMs: this.opt.pollMs, marked: () => this.marks.of(lane), ...(this.opt.watchFn ? {watchFn: this.opt.watchFn} : {})}, this.changed);
      this.sources.set(lane, s);
      s.setShown(!this.shown || this.shown.has(lane));
      s.start();
      changed = true;
    }
    for (const [lane, s] of this.sources) {
      if (want.includes(lane)) continue;
      s.stop();
      this.sources.delete(lane);
      changed = true;
    }
    if (changed) this.changed();
  }
}
