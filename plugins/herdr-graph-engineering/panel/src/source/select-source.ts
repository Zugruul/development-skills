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

/**
 * How the data pane closes itself (D or x): in a popup it ends (Herdr 0.9.5 gives a popup no pane id
 * and lists it nowhere, so data-toggle cannot close it; its process ending closes it); a split runs
 * panel-action.sh data-toggle, which closes it and gives the widths back.
 */
export function dataCloseMode(env: Readonly<Record<string, string | undefined>>): 'exit' | 'toggle' {
  return env['HERDR_PLUGIN_ENTRYPOINT_ID'] === 'data-popup' ? 'exit' : 'toggle';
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

/**
 * The graph panel's selection file key (plan section 1, "Selection"): its pane id, else its tab id as
 * "tab-<id>", else none (no file). Herdr 0.9.5 sets both HERDR_PANE_ID and HERDR_TAB_ID in a plugin
 * pane; the tab key is the fallback for a Herdr that sets only the tab. The data pane reads its graph
 * panel's pane file (DATA_SOURCE), else the tab file (DATA_TAB).
 */
export function selectionKey(env: Readonly<Record<string, string | undefined>>): string {
  const pane = env['HERDR_PANE_ID'] ?? '';
  if (paneFileOk(pane)) return pane;
  const tab = env['HERDR_TAB_ID'] ?? '';
  return tab && paneFileOk(`tab-${tab}`) ? `tab-${tab}` : '';
}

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
  /** The files it follows, the first that exists wins: the pane file, then the tab file. */
  private readonly files: readonly string[];
  private file = '';
  private stamp = '';
  private sel: Selection | null = null;
  private timer: NodeJS.Timeout | null = null;
  private watcher: FSWatcher | null = null;
  private cb: ((s: Selection | null) => void) | null = null;

  constructor(private readonly dir: string, keys: string | readonly string[], private readonly opt: {readonly watch: boolean; readonly pollMs: number}) {
    this.files = (typeof keys === 'string' ? [keys] : keys).filter(paneFileOk).map((k) => join(dir, `${k}.json`));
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
    const names = this.files.map((f) => f.slice(this.dir.length + 1));
    try {
      const w = fsWatch(this.dir, {persistent: false}, (_e, f) => { if (f === null || names.includes(String(f))) this.check(true); });
      w.on('error', () => { w.close(); this.watcher = null; });
      this.watcher = w;
    } catch {
      // no folder yet, or no watch: the poll goes on and tries again
    }
  }

  /** One stat a file; a changed stamp reads the file (at most 4 KiB). A selection that did not change is no event. */
  private check(notify: boolean): void {
    let stamp = '';
    for (const f of this.files) {
      try { stamp = stampOf(statSync(f)); } catch { stamp = ''; }
      if (stamp) { this.file = f; break; }
    }
    stamp = stamp ? `${this.file}|${stamp}` : '';
    if (stamp === this.stamp) return;
    this.stamp = stamp;
    const next = stamp ? readSelection(this.file) : null;
    if (!next) return; // a missing or broken file keeps the current lane
    if (this.sel && next.repo === this.sel.repo && next.lane === this.sel.lane && next.at === this.sel.at
      && (next.lanes ?? []).join('\t') === (this.sel.lanes ?? []).join('\t')) return;
    this.sel = next;
    if (notify) this.cb?.(next);
  }
}

const keyOf = (s: {readonly repo: string; readonly lane: string; readonly lanes?: readonly string[]}): string =>
  `${s.repo}\t${s.lane}\t${(s.lanes ?? []).join(',')}`;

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
    // the lane order is part of the key: a new monitor in the graph panel's list reaches the data pane
    const key = keyOf(sel);
    if (key === (this.pending ? keyOf(this.pending) : this.last)) return;
    this.pending = {...sel};
    const wait = this.gapMs - (Date.now() - this.lastAt);
    if (wait <= 0 && !this.timer) { this.flush(); return; }
    if (!this.timer) {
      this.timer = setTimeout(() => { this.timer = null; this.flush(); }, Math.max(wait, 0));
      this.timer.unref?.();
    }
  }

  /**
   * The selection when no monitor is selected: written only while this writer has written nothing and
   * the file does not exist, so a data pane opened before any monitor click still reads the repository.
   */
  selectDefault(sel: {readonly repo: string; readonly lane: string; readonly lanes?: readonly string[]}): void {
    if (this.last || this.pending || !paneFileOk(this.paneId)) return;
    try { statSync(join(this.dir, `${this.paneId}.json`)); return; } catch { /* no file: write it */ }
    this.select(sel);
  }

  stop(): void {
    if (this.timer) clearTimeout(this.timer);
    this.timer = null;
  }

  private flush(): void {
    const p = this.pending;
    this.pending = null;
    if (!p) return;
    const key = keyOf(p);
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
