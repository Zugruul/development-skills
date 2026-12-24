// The data marks of a repository's lanes (references/data-rules.md, "The data pane"): a stream of a
// marked lane that has no class of its own shows locked. A streams folder goes by the lane's name, and a
// closed, a cleared and an open lane can have the same name. So each mark is kept with the lane it
// belongs to:
//   - an open or closed lane: its entry (data.tags, created) in view-panel.json, else view.json
//     (references/view-contract.md), read when it changed;
//   - a cleared lane, which no view has: the data mark in its file closed/cleared/<lane>[.N].yaml.
// The open lane decides for the streams made since it was created. An older stream came from another lane
// of that name: the marks of those lanes count too. With no open lane, every mark of the name counts.
// A mark once read stays while the pane runs: a view that does not name the lane, or that cannot be
// read, says nothing.

import {readdirSync, statSync, type Stats} from 'node:fs';
import {readdir} from 'node:fs/promises';
import {join} from 'node:path';
import {NO_FILE, readBounded, readBoundedSync, stampOf, statOf, type Bounded} from './bounded-read.js';
import {SLIM_FILE, SLIM_LAG_MS, VIEW_MAX} from './file-source.js';
import {tagsOf, timeOf, type LaneMark} from '../model/stream-history.js';

const FULL_FILE = 'view.json';

/** The data mark in a cleared lane's file: its tags, [] for a mark or a file that cannot be read, null for no mark. */
export function clearedTags(r: Bounded): readonly string[] | null {
  if (!r.ok) return r.reason === NO_FILE ? null : [];
  if (r.cut) return [];
  // the writer's own block style (src/common.sh write_yaml): a top-level key starts its line, and the
  // lines of its value are indented
  const block = /^"?data"?:(.*(?:\n[ \t-].*)*)/m.exec(r.text)?.[1]?.trim() ?? '';
  if (!block || block === 'null' || block === '{}') return null;
  const tags = /(?:^|\n|\{)\s*"?tags"?:\s*(\[[^\]]*\]|(?:\n?\s*- .*)+|.*)/.exec(block)?.[1] ?? '';
  return [...new Set(tags.match(/\b(?:phi|pii|baa)\b/g) ?? [])];
}

const union = (lists: readonly (readonly string[])[]): readonly string[] | null => (lists.length ? [...new Set(lists.flat())] : null);

export class LaneMarks {
  /** By lane name, then by the creation time of the lane: the tags of its mark. */
  private readonly marks = new Map<string, Map<string, readonly string[]>>();
  /** The creation time of the open lane of a name, from the last view that was read. */
  private open = new Map<string, string>();
  /** The mark of each cleared file read so far (a cleared file does not change). */
  private readonly cleared = new Map<string, readonly string[] | null>();
  private clearedNames: readonly string[] = [];
  private clearedStamp = '';
  /** The lanes asked for: only their cleared files are read. */
  private readonly asked = new Set<string>();
  private stamp = '';
  private running: Promise<boolean> | null = null;
  private readonly clearedDir: string;

  /** dir: the repository's lane folder, <git common dir>/herdr-graph. */
  constructor(private readonly dir: string) { this.clearedDir = join(dir, 'closed', 'cleared'); }

  /** The mark for the streams of a lane name; null: none is known. The first call for a name reads its cleared files. */
  readonly of = (lane: string): LaneMark | null => {
    if (!this.asked.has(lane)) {
      this.asked.add(lane);
      for (const f of this.unread()) this.cleared.set(f, clearedTags(readBoundedSync(join(this.clearedDir, f), VIEW_MAX)));
    }
    const all = this.marks.get(lane);
    const gone = this.filesOf(lane).map((f) => this.cleared.get(f) ?? null).filter((t) => t !== null);
    const created = this.open.get(lane);
    if (created === undefined) {
      const tags = union([...(all?.values() ?? []), ...gone]);
      return tags && {tags};
    }
    const tags = all?.get(created) ?? null;
    const older = union([...[...(all ?? [])].filter(([c]) => c !== created).map(([, t]) => t), ...gone]);
    return tags || older ? {tags, ...(older ? {older: {before: timeOf(created), tags: older}} : {})} : null;
  };

  /** The first read, before any stream is drawn: it blocks. */
  readNow(): void {
    const stat = (f: string): Stats | null => { try { return statSync(f); } catch { return null; } };
    const {files, stamp} = this.pick(stat(join(this.dir, SLIM_FILE)), stat(join(this.dir, FULL_FILE)));
    if (stamp !== this.stamp) {
      for (const f of files) if (this.take(readBoundedSync(join(this.dir, f), VIEW_MAX))) { this.stamp = stamp; break; }
    }
    const s = stat(this.clearedDir);
    if (s) { try { this.clearedNames = readdirSync(this.clearedDir); this.clearedStamp = stampOf(s); } catch { /* the next refresh tries again */ } }
  }

  /** Reads what changed; true when the mark of a lane asked for changed. A second call waits for the first. */
  refresh(): Promise<boolean> {
    this.running ??= this.update().finally(() => { this.running = null; });
    return this.running;
  }

  private async update(): Promise<boolean> {
    const before = this.text();
    const {files, stamp} = this.pick(await statOf(join(this.dir, SLIM_FILE)), await statOf(join(this.dir, FULL_FILE)));
    if (stamp !== this.stamp) {
      for (const f of files) if (this.take(await readBounded(join(this.dir, f), VIEW_MAX))) { this.stamp = stamp; break; }
    }
    const s = await statOf(this.clearedDir);
    if (s && stampOf(s) !== this.clearedStamp) {
      try {
        this.clearedNames = await readdir(this.clearedDir);
        this.clearedStamp = stampOf(s);
        for (const f of this.unread()) this.cleared.set(f, clearedTags(await readBounded(join(this.clearedDir, f), VIEW_MAX)));
      } catch { /* the next refresh tries again */ }
    }
    return this.text() !== before;
  }

  private text(): string { return JSON.stringify([...this.asked].sort().map((l) => [l, this.of(l)])); }

  /** The cleared files of a lane name: <lane>.yaml, <lane>.2.yaml, ... (lane.sh clear_move). */
  private filesOf(lane: string): string[] {
    return this.clearedNames.filter((n) => n.startsWith(`${lane}.`) && /^(?:\.\d+)?\.yaml$/.test(n.slice(lane.length)));
  }

  private unread(): string[] { return [...this.asked].flatMap((l) => this.filesOf(l)).filter((f) => !this.cleared.has(f)); }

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
    const open = new Map<string, string>();
    for (const e of v as unknown[]) {
      if (typeof e !== 'object' || e === null) continue;
      const {lane, data, section, created} = e as {lane?: unknown; data?: {tags?: unknown} | null; section?: unknown; created?: unknown};
      if (typeof lane !== 'string') continue;
      const id = typeof created === 'string' ? created : '';
      // an entry with no data field is a summary or a file that could not be read: it says nothing
      if (section !== 'closed' && data !== undefined) open.set(lane, id);
      const tags = tagsOf(data?.tags);
      if (tags.length) {
        const of = this.marks.get(lane) ?? new Map<string, readonly string[]>();
        this.marks.set(lane, of.set(id, tags));
      }
    }
    this.open = open;
    return true;
  }
}
