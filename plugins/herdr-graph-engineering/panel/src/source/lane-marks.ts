// The data marks of a repository's lanes (references/data-rules.md, "Monitor marks"), for the data pane:
// a stream of a marked lane that has no class of its own shows locked. They come from the panel's view,
// view-panel.json, else view.json (each entry's data.tags; references/view-contract.md), read when it
// changed. A lane that the view does not name keeps its last known mark, and so does every lane while
// the view cannot be read.

import {statSync, type Stats} from 'node:fs';
import {join} from 'node:path';
import {readBounded, readBoundedSync, stampOf, statOf, type Bounded} from './bounded-read.js';
import {SLIM_FILE, SLIM_LAG_MS, VIEW_MAX} from './file-source.js';
import {tagsOf} from '../model/stream-history.js';

const FULL_FILE = 'view.json';

export class LaneMarks {
  private readonly marks = new Map<string, readonly string[]>();
  private stamp = '';
  private running: Promise<boolean> | null = null;

  /** dir: the repository's lane folder, <git common dir>/herdr-graph. */
  constructor(private readonly dir: string) {}

  /** The tags of a marked lane; null: the lane has no mark, or none is known. */
  readonly of = (lane: string): readonly string[] | null => this.marks.get(lane) ?? null;

  /** The first read, before any stream is drawn: it blocks. */
  readNow(): void {
    const stat = (f: string): Stats | null => { try { return statSync(join(this.dir, f)); } catch { return null; } };
    const {files, stamp} = this.pick(stat(SLIM_FILE), stat(FULL_FILE));
    if (stamp === this.stamp) return;
    for (const f of files) if (this.take(readBoundedSync(join(this.dir, f), VIEW_MAX))) { this.stamp = stamp; return; }
  }

  /** Reads the view again when it changed; true when a mark changed. A second call waits for the first. */
  refresh(): Promise<boolean> {
    this.running ??= this.update().finally(() => { this.running = null; });
    return this.running;
  }

  private async update(): Promise<boolean> {
    const {files, stamp} = this.pick(await statOf(join(this.dir, SLIM_FILE)), await statOf(join(this.dir, FULL_FILE)));
    if (stamp === this.stamp) return false;
    const before = this.text();
    for (const f of files) if (this.take(await readBounded(join(this.dir, f), VIEW_MAX))) { this.stamp = stamp; break; }
    return this.text() !== before;
  }

  private text(): string { return JSON.stringify([...this.marks].sort(([a], [b]) => a.localeCompare(b))); }

  /** The files to try, in order: the small one first, but not when it stays behind view.json (file-source.ts). */
  private pick(slim: Stats | null, full: Stats | null): {files: string[]; stamp: string} {
    const late = slim && full && full.mtimeMs - slim.mtimeMs > SLIM_LAG_MS;
    const files = [...(slim ? [SLIM_FILE] : []), ...(full ? [FULL_FILE] : [])];
    return {files: late ? files.reverse() : files, stamp: `${slim ? stampOf(slim) : '-'}|${full ? stampOf(full) : '-'}`};
  }

  private take(r: Bounded): boolean {
    if (!r.ok || r.cut) return false;
    let v: unknown;
    try { v = JSON.parse(r.text); } catch { return false; }
    if (!Array.isArray(v)) return false;
    for (const e of v as unknown[]) {
      if (typeof e !== 'object' || e === null) continue;
      const {lane, data} = e as {lane?: unknown; data?: {tags?: unknown} | null};
      if (typeof lane !== 'string') continue;
      const tags = tagsOf(data?.tags);
      if (tags.length) this.marks.set(lane, tags);
      else if (data === null) this.marks.delete(lane); // a summary leaves the field out: it says nothing
    }
    return true;
  }
}
