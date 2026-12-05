// The data pane's selection (plan section 1, "Selection: each data pane follows its own graph panel").
// Each graph panel writes its own file ${XDG_STATE_HOME}/herdr-graph/data-select/<its pane id>.json:
//   {"repo": "<git common dir>", "lane": "<lane>", "at": "<ISO time>", "lanes": ["<monitor lanes in list order>"]}
// only when its selected row changes to a monitor lane, at most once in 200 ms, by a temporary file
// and a rename. panel-ui.json is never used for it (one file for every graph panel). Each data pane
// gets its graph panel's pane id (DATA_SOURCE) and follows only that file: one fs.watch on the folder
// (events for that name only) and a 1 s stat poll of the file. A missing or broken file is no selection.

import {mkdirSync, renameSync, rmSync, statSync, watch as fsWatch, writeFileSync, type FSWatcher} from 'node:fs';
import {homedir} from 'node:os';
import {join} from 'node:path';
import {readBoundedSync, stampOf} from './bounded-read.js';

/** A lane's git common dir: the part of its lane file before /herdr-graph/, else <root>/.git. */
export function commonDirOf(lane: {readonly lane_file?: string; readonly root: string}): string {
  const f = lane.lane_file ?? '';
  const i = f.lastIndexOf('/herdr-graph/');
  return i > 0 ? f.slice(0, i) : `${lane.root.replace(/\/+$/, '')}/.git`;
}

export interface Selection {
  readonly repo: string;
  readonly lane: string;
  readonly at: string;
  readonly lanes?: readonly string[];
}

const SELECT_MAX = 4096;

export function selectDir(env: Readonly<Record<string, string | undefined>> = process.env): string {
  const base = env['XDG_STATE_HOME'] || join(env['HOME'] || homedir(), '.local', 'state');
  return join(base, 'herdr-graph', 'data-select');
}

/** A pane id as a file name: Herdr's ids are like w1:p2; anything with a slash or a dot start is refused. */
export const paneFileOk = (id: string): boolean => /^[A-Za-z0-9:_-]{1,64}$/.test(id);

export function writeSelection(dir: string, paneId: string, sel: {readonly repo: string; readonly lane: string; readonly lanes?: readonly string[]}): void {
  if (!paneFileOk(paneId)) return;
  mkdirSync(dir, {recursive: true});
  const path = join(dir, `${paneId}.json`);
  const tmp = `${path}.${process.pid}.tmp`;
  const body: Selection = {repo: sel.repo, lane: sel.lane, at: new Date().toISOString(), ...(sel.lanes ? {lanes: sel.lanes.slice(0, 64)} : {})};
  try {
    writeFileSync(tmp, `${JSON.stringify(body)}\n`, {mode: 0o600});
    renameSync(tmp, path);
  } catch (err) {
    rmSync(tmp, {force: true});
    throw err;
  }
}

export function readSelection(path: string): Selection | null {
  const r = readBoundedSync(path, SELECT_MAX);
  if (!r.ok || r.cut) return null;
  try {
    const v = JSON.parse(r.text) as Record<string, unknown>;
    if (typeof v !== 'object' || v === null || typeof v['repo'] !== 'string' || typeof v['lane'] !== 'string') return null;
    const lanes = Array.isArray(v['lanes']) ? v['lanes'].filter((l): l is string => typeof l === 'string') : undefined;
    return {repo: v['repo'], lane: v['lane'], at: typeof v['at'] === 'string' ? v['at'] : '', ...(lanes ? {lanes} : {})};
  } catch {
    return null;
  }
}

/** What the data pane follows: its graph panel's selection file. */
export interface SelectFeed {
  current(): Selection | null;
  start(cb: (s: Selection | null) => void): void;
  stop(): void;
}

export class SelectSource implements SelectFeed {
  private readonly file: string;
  private stamp = '';
  private sel: Selection | null = null;
  private timer: NodeJS.Timeout | null = null;
  private watcher: FSWatcher | null = null;
  private cb: ((s: Selection | null) => void) | null = null;

  constructor(private readonly dir: string, paneId: string, private readonly opt: {readonly watch: boolean; readonly pollMs: number}) {
    this.file = join(dir, `${paneId}.json`);
    this.check(false);
  }

  current(): Selection | null { return this.sel; }

  start(cb: (s: Selection | null) => void): void {
    this.cb = cb;
    this.timer = setInterval(() => { this.check(true); this.watchDir(); }, this.opt.pollMs);
    this.timer.unref?.();
    this.watchDir();
  }

  stop(): void {
    if (this.timer) clearInterval(this.timer);
    this.timer = null;
    this.watcher?.close();
    this.watcher = null;
    this.cb = null;
  }

  private watchDir(): void {
    if (!this.opt.watch || this.watcher) return;
    const name = this.file.slice(this.dir.length + 1);
    try {
      const w = fsWatch(this.dir, {persistent: false}, (_e, f) => { if (f === null || String(f) === name) this.check(true); });
      w.on('error', () => { w.close(); this.watcher = null; });
      this.watcher = w;
    } catch {
      // no folder yet, or no watch: the poll goes on and tries again
    }
  }

  /** One stat; a changed stamp reads the file (at most 4 KiB). A selection that did not change is no event. */
  private check(notify: boolean): void {
    let stamp = '';
    try { stamp = stampOf(statSync(this.file)); } catch { stamp = ''; }
    if (stamp === this.stamp) return;
    this.stamp = stamp;
    const next = stamp ? readSelection(this.file) : null;
    if (!next) return; // a missing or broken file keeps the current lane
    if (this.sel && next.repo === this.sel.repo && next.lane === this.sel.lane && next.at === this.sel.at) return;
    this.sel = next;
    if (notify) this.cb?.(next);
  }
}

/**
 * The graph panel's side: write the selection when the selected row changes to a monitor lane, at once
 * for the first change and then at most once in `gapMs` (the last one wins). No pane id: no file.
 */
export class SelectionWriter {
  private last = '';
  private lastAt = 0;
  private pending: {repo: string; lane: string; lanes?: readonly string[]} | null = null;
  private timer: NodeJS.Timeout | null = null;

  constructor(private readonly dir: string, private readonly paneId: string, private readonly gapMs = 200) {}

  select(sel: {readonly repo: string; readonly lane: string; readonly lanes?: readonly string[]} | null): void {
    if (!sel || !paneFileOk(this.paneId)) return;
    const key = `${sel.repo}\t${sel.lane}`;
    if (key === (this.pending ? `${this.pending.repo}\t${this.pending.lane}` : this.last)) return;
    this.pending = {...sel};
    const wait = this.gapMs - (Date.now() - this.lastAt);
    if (wait <= 0 && !this.timer) { this.flush(); return; }
    if (!this.timer) {
      this.timer = setTimeout(() => { this.timer = null; this.flush(); }, Math.max(wait, 0));
      this.timer.unref?.();
    }
  }

  stop(): void {
    if (this.timer) clearTimeout(this.timer);
    this.timer = null;
  }

  private flush(): void {
    const p = this.pending;
    this.pending = null;
    if (!p) return;
    const key = `${p.repo}\t${p.lane}`;
    if (key === this.last) return;
    try {
      writeSelection(this.dir, this.paneId, p);
      this.last = key;
      this.lastAt = Date.now();
    } catch {
      // the state folder is not writable: the data pane keeps its lane
    }
  }
}
