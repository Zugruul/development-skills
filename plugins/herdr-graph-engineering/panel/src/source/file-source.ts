// The real data path: each lane folder's view.json, read when it changes.
// Two ways to learn of a change, both cheap:
//   watch  fs.watch on the folder (the engine writes view.json with mv, so the
//          folder sees a rename); a short debounce joins a burst of events.
//   poll   one stat per file every pollMs, for file systems where watch is
//          silent (WSL /mnt/*, network folders). It only reads on a change.
// A file is read and parsed once per change; a bad or missing file keeps its
// last good lanes, and the footer shows why until a valid file returns.
// The folders can change while it runs (setDirs): LiveSource finds them.

import {statSync, watch, type FSWatcher} from 'node:fs';
import {readBoundedSync} from './bounded-read.js';
import {join} from 'node:path';
import type {Lane, ViewSnapshot} from '../model/types.js';
import {parseView} from './parse-view.js';
import type {ViewSource} from './view-source.js';

export interface FileSourceOptions {
  readonly debounceMs: number;
  readonly pollMs: number;
  readonly watch: boolean;
}

/** At most this much of a view.json is read (readBounded); a larger file is a file problem. */
export const VIEW_MAX = 8 * 1024 * 1024;

export const FILE_SOURCE_DEFAULTS: FileSourceOptions = {debounceMs: 20, pollMs: 1000, watch: true};

interface FileState {
  stamp: string;
  lanes: readonly Lane[];
  problem: string;
  mtimeMs: number;
  watcher: FSWatcher | null;
}

export class FileSource implements ViewSource {
  private readonly files = new Map<string, FileState>();
  private readonly listeners = new Set<(snap: ViewSnapshot) => void>();
  private snap: ViewSnapshot;
  private poll: NodeJS.Timeout | null = null;
  private debounce: NodeJS.Timeout | null = null;

  constructor(dirs: readonly string[], private readonly opt: FileSourceOptions = FILE_SOURCE_DEFAULTS) {
    for (const dir of dirs) this.files.set(dir, newState());
    this.reload();
    this.snap = this.build();
  }

  current(): ViewSnapshot {
    return this.snap;
  }

  /** The lane folders now; read at once, and watched while anyone listens. */
  dirs(): readonly string[] {
    return [...this.files.keys()];
  }

  subscribe(onChange: (snap: ViewSnapshot) => void): () => void {
    this.listeners.add(onChange);
    if (this.listeners.size === 1) this.start();
    return () => {
      this.listeners.delete(onChange);
      if (this.listeners.size === 0) this.stop();
    };
  }

  /** Replaces the lane folders: a new one is read now, a dropped one takes its lanes away. */
  setDirs(dirs: readonly string[]): void {
    const wanted = new Set(dirs);
    let changed = false;
    for (const [dir, st] of this.files) {
      if (wanted.has(dir)) continue;
      st.watcher?.close();
      this.files.delete(dir);
      changed = true;
    }
    for (const dir of dirs) {
      if (this.files.has(dir)) continue;
      const st = newState();
      this.files.set(dir, st);
      if (this.poll) this.watchDir(dir, st);
      changed = true;
    }
    if (!changed) return;
    this.reload();
    this.emit();
  }

  private start(): void {
    for (const [dir, st] of this.files) this.watchDir(dir, st);
    this.poll = setInterval(() => this.check(), this.opt.pollMs);
  }

  private stop(): void {
    if (this.poll) clearInterval(this.poll);
    if (this.debounce) clearTimeout(this.debounce);
    this.poll = null;
    this.debounce = null;
    for (const st of this.files.values()) {
      st.watcher?.close();
      st.watcher = null;
    }
  }

  private watchDir(dir: string, st: FileState): void {
    if (!this.opt.watch || st.watcher) return;
    try {
      st.watcher = watch(dir, (_event, name) => {
        if (name !== null && String(name) !== 'view.json') return;
        if (this.debounce) clearTimeout(this.debounce);
        this.debounce = setTimeout(() => this.check(), this.opt.debounceMs);
      });
      st.watcher.on('error', () => { st.watcher?.close(); st.watcher = null; });
    } catch {
      // a folder that cannot be watched is still polled
    }
  }

  /** Reads the changed files now (tests; the watch and the poll call it). */
  refresh(): void {
    this.check();
  }

  private check(): void {
    if (this.reload()) this.emit();
  }

  private emit(): void {
    this.snap = this.build();
    for (const listener of this.listeners) listener(this.snap);
  }

  /** Re-reads the files whose stamp changed; true when any did. */
  private reload(): boolean {
    let any = false;
    for (const [dir, st] of this.files) {
      const path = join(dir, 'view.json');
      let stamp = '';
      let mtimeMs = 0;
      try {
        const s = statSync(path);
        stamp = `${s.mtimeMs}:${s.size}:${s.ino}`;
        mtimeMs = s.mtimeMs;
      } catch {
        stamp = 'missing';
      }
      if (stamp === st.stamp) continue;
      any = true;
      st.stamp = stamp;
      st.mtimeMs = mtimeMs;
      if (stamp === 'missing') {
        // A file that went away (a mount drops, a rename races) keeps its last
        // good lanes, so a lane that needs the user never vanishes; the footer
        // says so until a valid file returns.
        st.problem = st.lanes.length ? `view missing (last good view kept): ${path}` : `no view yet: ${path}`;
        continue;
      }
      const read = readBoundedSync(path, VIEW_MAX);
      if (!read.ok || read.cut) {
        // a FIFO, a folder or a file over the limit is never parsed: the last good lanes stay
        st.problem = `${read.ok ? 'view.json over 8 MiB' : `view.json ${read.reason}`} (last good view kept): ${path}`;
        continue;
      }
      try {
        const parsed = parseView(read.text);
        st.lanes = parsed.lanes;
        const notes = [
          parsed.newer !== null ? `view.json version ${parsed.newer} is newer than this panel: update the plugin (${path})` : '',
          parsed.skipped ? `${parsed.skipped} view entries skipped: ${path}` : '',
        ];
        st.problem = notes.filter(Boolean).join('; ');
      } catch (err) {
        st.problem = `bad view (last good view kept): ${path}: ${err instanceof Error ? err.message : String(err)}`;
      }
    }
    return any;
  }

  private build(): ViewSnapshot {
    const states = [...this.files.values()];
    const newest = Math.max(0, ...states.map((s) => s.mtimeMs));
    return {
      lanes: states.flatMap((s) => s.lanes),
      needs: [],
      writtenAt: new Date(newest || Date.now()).toISOString(),
      now: new Date().toISOString(),
      problems: states.map((s) => s.problem).filter(Boolean),
    };
  }
}

function newState(): FileState {
  return {stamp: '', lanes: [], problem: '', mtimeMs: 0, watcher: null};
}
