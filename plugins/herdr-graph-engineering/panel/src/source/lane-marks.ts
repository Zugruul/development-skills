// The lanes of a name and their data marks (references/data-rules.md, "The data pane"): whose lock holds
// for a stream. A streams folder goes by the lane's name, and an open, a closed and several cleared lanes
// can have the same name. So each lane is kept by its creation time, with its mark and where its file is:
//   - an open or closed lane: its entry (created, section, data.tags) in view-panel.json, else view.json
//     (references/view-contract.md), read when it changed;
//   - a cleared lane, which no view has: the lines of its file closed/cleared/<lane>[.N].yaml.
// The rule is in model/stream-history.ts (markFor, holderOf). What cannot be read counts as marked: a lane
// file (the view's entry "not migrated"), a cleared file, the folder of the cleared files, and a view that
// was never read. A failed read is tried again at each pass. A lane once read stays while the pane runs: a
// view that does not name it says only that its file left closed/.

import {readdirSync, statSync, type Stats} from 'node:fs';
import {readdir} from 'node:fs/promises';
import {join} from 'node:path';
import {readBounded, readBoundedSync, stampOf, statOf, type Bounded} from './bounded-read.js';
import {SLIM_FILE, SLIM_LAG_MS, VIEW_MAX} from './file-source.js';
import {tagsOf, type LaneMark, type LaneOfName} from '../model/stream-history.js';

const FULL_FILE = 'view.json';

/** Whether a lane file's text looks whole: the writer's own block style (src/common.sh write_yaml), to its last line. */
const whole = (text: string): boolean =>
  /^"?lane"?:/m.test(text) && text.endsWith('\n') && text.split('\n').every((l) =>
    l === '' || /^[\s#]/.test(l) || /^-(?: |$|--)/.test(l) || (/^[^:]+:(?: |$)/.test(l) && !/^[^:]+: (?:\[[^\]]*|\{[^}]*)$/.test(l)));

/** The lane of a cleared file; null: the read failed (a later one can work). A file that is cut or broken counts as marked. */
export function clearedLane(r: Bounded): LaneOfName | null {
  if (!r.ok) return null;
  if (r.cut || !whole(r.text)) return {rank: 0, created: null, tags: []};
  const created = /^"?created"?: *["']?([^"'\s]+)/m.exec(r.text)?.[1] ?? null;
  // a top-level key starts its line, and the lines of its value are indented
  const block = /^"?data"?:(.*(?:\n[ \t-].*)*)/m.exec(r.text)?.[1]?.trim() ?? '';
  if (!block || block === 'null' || block === '{}') return {rank: 0, created, tags: null};
  const tags = /(?:^|\n|\{)\s*"?tags"?:\s*(\[[^\]]*\]|(?:\n?\s*- .*)+|.*)/.exec(block)?.[1] ?? '';
  return {rank: 0, created, tags: [...new Set(tags.match(/\b(?:phi|pii|baa)\b/g) ?? [])]};
}

const unreadable = (rank: LaneOfName['rank']): LaneOfName => ({rank, created: null, tags: []});
const isGone = (err: unknown): boolean => ['ENOENT', 'ENOTDIR'].includes((err as NodeJS.ErrnoException).code ?? '');

export class LaneMarks {
  /** By lane name, then by the lane's creation time: each lane a view named since the start. */
  private readonly known = new Map<string, Map<string, LaneOfName>>();
  /** The lane files the last view could not read, by lane name. */
  private broken = new Map<string, LaneOfName>();
  private viewRead = false;
  /** Each cleared file read so far (a cleared file does not change). A file that is not here could not be read. */
  private readonly cleared = new Map<string, LaneOfName>();
  /** The names in closed/cleared/; null: the folder could not be read. */
  private clearedNames: readonly string[] | null = [];
  private clearedStamp = '';
  /** The lanes asked for: only their cleared files are read. */
  private readonly asked = new Set<string>();
  private stamp = '';
  private running: Promise<boolean> | null = null;
  private readonly clearedDir: string;

  /** dir: the repository's lane folder, <git common dir>/herdr-graph. */
  constructor(private readonly dir: string) { this.clearedDir = join(dir, 'closed', 'cleared'); }

  /** Every lane of the name. The first call for a name reads its cleared files. */
  readonly of = (lane: string): LaneMark => {
    if (!this.asked.has(lane)) {
      this.asked.add(lane);
      for (const f of this.unread(this.clearedNames ?? [])) this.keep(f, readBoundedSync(join(this.clearedDir, f), VIEW_MAX));
    }
    const broken = this.broken.get(lane);
    return {lanes: [
      ...(this.viewRead ? [] : [unreadable(2)]),
      ...(broken ? [broken] : []),
      ...(this.known.get(lane)?.values() ?? []),
      ...(this.clearedNames ? filesOf(this.clearedNames, lane).map((f) => this.cleared.get(f) ?? unreadable(0)) : [unreadable(0)]),
    ]};
  };

  /** The first read, before any stream is drawn: it blocks. */
  readNow(): void {
    const stat = (f: string): Stats | null => { try { return statSync(f); } catch { return null; } };
    const {files, stamp} = this.pick(stat(join(this.dir, SLIM_FILE)), stat(join(this.dir, FULL_FILE)));
    if (stamp !== this.stamp) {
      for (const f of files) if (this.take(readBoundedSync(join(this.dir, f), VIEW_MAX))) { this.stamp = stamp; break; }
    }
    const s = stat(this.clearedDir);
    try {
      this.clearedNames = readdirSync(this.clearedDir);
      this.clearedStamp = s ? stampOf(s) : '';
    } catch (err) { this.clearedNames = isGone(err) ? [] : null; }
  }

  /** Reads what changed, and what could not be read before; true when a lane of a name asked for changed. A second call waits for the first. */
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
    let names = this.clearedNames;
    let seen = this.clearedStamp;
    if (!names || (s ? stampOf(s) : '') !== seen) {
      try {
        names = await readdir(this.clearedDir);
        seen = s ? stampOf(s) : '';
      } catch (err) { names = isGone(err) ? [] : null; seen = ''; }
    }
    // the files first, then the names: a new file never counts as unreadable while it is read
    for (const f of this.unread(names ?? [])) this.keep(f, await readBounded(join(this.clearedDir, f), VIEW_MAX));
    this.clearedNames = names;
    this.clearedStamp = seen;
    return this.text() !== before;
  }

  private text(): string { return JSON.stringify([...this.asked].sort().map((l) => [l, this.of(l)])); }

  private keep(file: string, r: Bounded): void {
    const lane = clearedLane(r);
    if (lane) this.cleared.set(file, lane);
  }

  private unread(names: readonly string[]): string[] { return [...this.asked].flatMap((l) => filesOf(names, l)).filter((f) => !this.cleared.has(f)); }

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
    // a lane that the view names no more: its file left closed/ (a clear); its mark stays
    for (const lanes of this.known.values()) for (const [id, l] of lanes) if (l.rank !== 0) lanes.set(id, {...l, rank: 0});
    const open = new Set<string>();
    const broken: string[] = [];
    for (const e of v as unknown[]) {
      if (typeof e !== 'object' || e === null) continue;
      const {lane, data, section, created} = e as {lane?: unknown; data?: {tags?: unknown} | null; section?: unknown; created?: unknown};
      if (typeof lane !== 'string') continue;
      if (section === 'not migrated') { broken.push(lane); continue; }
      if (section !== 'closed') open.add(lane);
      const id = typeof created === 'string' ? created : '';
      const of = this.known.get(lane) ?? new Map<string, LaneOfName>();
      const tags = tagsOf(data?.tags);
      // a mark is never removed: an entry with none keeps the one that was read
      this.known.set(lane, of.set(id, {rank: section === 'closed' ? 1 : 2, created: id || null, tags: tags.length ? tags : of.get(id)?.tags ?? null}));
    }
    // a name has one open and one closed file: beside a readable open lane, the broken file is the closed one
    this.broken = new Map(broken.map((l) => [l, unreadable(open.has(l) ? 1 : 2)]));
    this.viewRead = true;
    return true;
  }
}

/** The cleared files of a lane name: <lane>.yaml, <lane>.2.yaml, ... (lane.sh clear_move). */
const filesOf = (names: readonly string[], lane: string): string[] =>
  names.filter((n) => n.startsWith(`${lane}.`) && /^(?:\.\d+)?\.yaml$/.test(n.slice(lane.length)));
