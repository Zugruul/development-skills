// The streams of one monitor lane (plan section 3, "Change detection (StreamSource)"): the folder
// streams/lanes/<lane>/ of a repository's lane folder. It needs no index or counter file: it finds the
// streams by listing s/.
//   1. fs.watch on s/: a new or removed stream folder (list s/ again).
//   2. fs.watch on each stream folder (at most 32): its four files.
//   3. a poll every 1 s, always on: readdir of s/ and the four stamps of each stream (at most
//      32 x 4 + 1 stats); the only signal with --poll-only or a failed watch (drvfs).
//   4. no s/ yet: polled until it appears.
//   5. the lane folder goes away while open: the watchers close, the history stays, `gone` is set.
// Only real folders named by the stream id rule count as streams; any other entry is ignored. A
// watcher that fails is closed and the poll goes on. counts.json is read when its stamp changes.

import {existsSync, readdirSync, statSync, watch as fsWatch, type FSWatcher} from 'node:fs';
import {join} from 'node:path';
import {readBoundedSync, stampOf} from './bounded-read.js';
import {StreamReader} from './stream-reader.js';
import type {StreamCounts, StreamHistory} from '../model/stream-history.js';

export const STREAM_ID = /^[a-z0-9][a-z0-9_-]{0,63}$/;
export const STREAMS_MAX = 32;
/**
 * The addendum's limit: a lane whose poll costs more than this (ms) polls every 2 s while the pane does
 * not show it. The S2 bench measured 0.5 ms a lane on ext4 and 237 ms on drvfs (/mnt/f), 8 x 32 streams.
 */
export const SLOW_POLL_MS = 5;

export type WatchFn = (path: string, listener: (event: string, name: string | Buffer | null) => void) => FSWatcher;
export const defaultWatch: WatchFn = (path, listener) => fsWatch(path, {persistent: false}, listener);

export interface StreamSourceOptions {
  readonly watch: boolean;
  readonly pollMs: number;
  /** Replaces fs.watch (a test makes it fail). */
  readonly watchFn?: WatchFn;
  /** The data mark of the lane (lane-marks.ts): its tags, or null. */
  readonly marked?: () => readonly string[] | null;
  /** Replaces SLOW_POLL_MS (a test sets 0). */
  readonly slowPollMs?: number;
}

/** A lane's data as the pane draws it. */
export interface LaneData {
  readonly lane: string;
  /** streams/lanes/<lane>/.closed exists: the lane closed; its data stays until the grace ends. */
  readonly closed: boolean;
  /** The lane folder went away (closed and deleted, or renamed). */
  readonly gone: boolean;
  readonly streams: readonly StreamHistory[];
  /** Records dropped by the writer, over all streams (counts.json, display only). */
  readonly dropped: number;
  readonly updated: number | null;
  readonly counts?: Readonly<Record<string, StreamCounts>>;
  /** The tags of the lane's data mark; null or absent: no mark. Its streams with no class show locked. */
  readonly marked?: readonly string[] | null;
}

/** Real folders of s/ named by the stream id rule, at most 32 (sorted by name). */
export function listStreams(sDir: string, cost?: {stats: number}): string[] | null {
  let entries;
  try { entries = readdirSync(sDir, {withFileTypes: true}); } catch { return null; }
  if (cost) cost.stats++;
  // the entry type comes with the listing (no stat a name); a link is never a folder here
  return entries.filter((e) => e.isDirectory() && STREAM_ID.test(e.name)).map((e) => e.name).sort().slice(0, STREAMS_MAX);
}

export class StreamSource {
  private readers = new Map<string, StreamReader>();
  private gone = new Map<string, StreamHistory>();
  private stamps = new Map<string, string>();
  private watchers = new Map<string, FSWatcher>();
  private timer: NodeJS.Timeout | null = null;
  private counts: Record<string, StreamCounts> = {};
  private countsStamp = '';
  private folderGone = false;
  private closed = false;
  private started = false;
  /** The cost of the last poll: stats made and milliseconds taken. */
  lastPoll = {stats: 0, ms: 0};
  /** Polls made (the bench and the tests count them). */
  polls = 0;
  private shown = true;
  private skipped = false;

  constructor(readonly laneDir: string, readonly lane: string, private readonly opt: StreamSourceOptions, private readonly onChange: () => void) {}

  private get sDir(): string { return join(this.laneDir, 's'); }

  start(): void {
    if (this.started) return;
    this.started = true;
    void this.scan();
    this.timer = setInterval(() => this.tick(), this.opt.pollMs);
    this.timer.unref?.();
  }

  stop(): void {
    this.started = false;
    if (this.timer) clearInterval(this.timer);
    this.timer = null;
    for (const w of this.watchers.values()) w.close();
    this.watchers.clear();
  }

  /** The pane shows this lane (its tab, or its section in view in All); a hidden slow lane polls half as often. */
  setShown(shown: boolean): void { this.shown = shown; }

  private tick(): void {
    const slow = this.lastPoll.ms > (this.opt.slowPollMs ?? SLOW_POLL_MS);
    if (!this.shown && slow && !this.skipped) { this.skipped = true; return; }
    this.skipped = false;
    void this.poll();
  }

  data(): LaneData {
    const streams = [...this.readers.values()].map((r) => r.history).concat([...this.gone.values()]);
    streams.sort((a, b) => (a.created ?? Number.MAX_SAFE_INTEGER) - (b.created ?? Number.MAX_SAFE_INTEGER) || a.id.localeCompare(b.id));
    let updated: number | null = null;
    for (const s of streams) if (s.updated !== null) updated = Math.max(updated ?? 0, s.updated);
    const dropped = Object.values(this.counts).reduce((n, c) => n + (c.dropped ?? 0), 0);
    return {lane: this.lane, closed: this.closed, gone: this.folderGone, streams, dropped, updated, counts: this.counts, marked: this.opt.marked?.() ?? null};
  }

  private watch(key: string, path: string, listener: (name: string | null) => void): void {
    if (!this.opt.watch || this.watchers.has(key)) return;
    try {
      const w = (this.opt.watchFn ?? defaultWatch)(path, (_e, name) => listener(name === null ? null : String(name)));
      w.on('error', () => { w.close(); this.watchers.delete(key); });
      this.watchers.set(key, w);
    } catch {
      // the poll goes on
    }
  }

  private unwatch(key: string): void {
    this.watchers.get(key)?.close();
    this.watchers.delete(key);
  }

  /** Lists s/ again: new folders start an open scan, gone folders end their tracking (history kept). */
  private async scan(cost?: {stats: number}): Promise<void> {
    if (!this.started) return;
    const listed = listStreams(this.sDir, cost);
    const laneThere = listed !== null || existsSync(this.laneDir);
    const wasGone = this.folderGone;
    const wasClosed = this.closed;
    this.folderGone = !laneThere;
    this.closed = laneThere && existsSync(join(this.laneDir, '.closed'));
    if (cost) cost.stats++;
    let changed = wasGone !== this.folderGone || wasClosed !== this.closed;
    if (listed === null) {
      for (const k of [...this.watchers.keys()]) if (k !== 'lane') this.unwatch(k);
      // no s/ yet: the lane folder's watch sees it appear (the poll too)
      if (laneThere) this.watch('lane', this.laneDir, () => void this.scan());
      else this.unwatch('lane');
      if (!laneThere) changed = this.markAllGone() || changed;
      if (changed) this.onChange();
      return;
    }
    // the lane folder (s/ appearing, .closed, counts.json) and s/ (stream folders)
    this.watch('lane', this.laneDir, () => void this.scan());
    this.watch('s', this.sDir, () => void this.scan());
    const names = listed;
    const opened: Promise<void>[] = [];
    for (const id of names) {
      if (this.readers.has(id)) continue;
      const dir = join(this.sDir, id);
      const r = new StreamReader(dir, id);
      this.readers.set(id, r);
      this.gone.delete(id);
      this.stamps.set(id, r.fileStamps());
      opened.push(r.open());
      this.watch(`s/${id}`, dir, () => void this.refresh(id));
      changed = true;
    }
    for (const id of [...this.readers.keys()]) {
      if (names.includes(id)) continue;
      const h = this.readers.get(id)?.history;
      this.readers.delete(id);
      this.stamps.delete(id);
      this.unwatch(`s/${id}`);
      if (h) { h.gone = true; h.version++; this.gone.set(id, h); }
      changed = true;
    }
    changed = this.readCounts(cost) || changed;
    if (opened.length) {
      // the new streams show at once, as "loading <id>…", and again when their open scan is done
      this.onChange();
      await Promise.all(opened);
      this.onChange();
      return;
    }
    if (changed) this.onChange();
  }

  private markAllGone(): boolean {
    let changed = false;
    for (const [id, r] of this.readers) {
      r.history.gone = true;
      r.history.version++;
      this.gone.set(id, r.history);
      changed = true;
    }
    this.readers.clear();
    this.stamps.clear();
    return changed;
  }

  private async refresh(id: string): Promise<void> {
    const r = this.readers.get(id);
    if (!r) return;
    this.stamps.set(id, r.fileStamps());
    if (await r.refresh()) this.onChange();
  }

  private readCounts(cost?: {stats: number}): boolean {
    const path = join(this.laneDir, 'counts.json');
    let stamp = '';
    try { stamp = stampOf(statSync(path)); } catch { stamp = ''; }
    if (cost) cost.stats++;
    if (stamp === this.countsStamp) return false;
    this.countsStamp = stamp;
    const r = readBoundedSync(path, 16 * 1024);
    let next: Record<string, StreamCounts> = {};
    if (r.ok && !r.cut) {
      try {
        const v: unknown = JSON.parse(r.text);
        if (typeof v === 'object' && v !== null && !Array.isArray(v)) next = v as Record<string, StreamCounts>;
      } catch {
        next = {};
      }
    }
    this.counts = next;
    return true;
  }

  /** The always-on poll: readdir of s/, then four stamps of each tracked stream. */
  async poll(): Promise<void> {
    const t0 = performance.now();
    this.polls++;
    const cost = {stats: 0};
    await this.scan(cost);
    for (const [id, r] of this.readers) {
      const now = r.fileStamps();
      cost.stats += 4;
      if (now === this.stamps.get(id)) continue;
      this.stamps.set(id, now);
      if (await r.refresh()) this.onChange();
    }
    this.lastPoll = {stats: cost.stats, ms: performance.now() - t0};
  }
}
