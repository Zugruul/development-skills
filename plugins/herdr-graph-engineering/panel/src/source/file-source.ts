// The real data path: each lane folder's view.json, read when it changes.
// Two ways to learn of a change, both cheap:
//   watch  fs.watch on the folder (the engine writes view.json with mv, so the
//          folder sees a rename); a short debounce joins a burst of events.
//   poll   one stat per file every pollMs, for file systems where watch is
//          silent (WSL /mnt/*, network folders). It only reads on a change.
// A file is read and parsed once per change; a bad or missing file keeps its
// last good lanes, and the footer shows why until a valid file returns.

import {readFileSync, statSync, watch, type FSWatcher} from 'node:fs';
import {join} from 'node:path';
import type {Lane, ViewSnapshot} from '../model/types.js';
import {parseView} from './parse-view.js';
import type {ViewSource} from './view-source.js';

export interface FileSourceOptions {
  readonly debounceMs: number;
  readonly pollMs: number;
  readonly watch: boolean;
}

export const FILE_SOURCE_DEFAULTS: FileSourceOptions = {debounceMs: 20, pollMs: 1000, watch: true};

interface FileState {
  stamp: string;
  lanes: readonly Lane[];
  problem: string;
  mtimeMs: number;
}

export class FileSource implements ViewSource {
  private readonly files = new Map<string, FileState>();
  private snap: ViewSnapshot;

  constructor(private readonly dirs: readonly string[], private readonly opt: FileSourceOptions = FILE_SOURCE_DEFAULTS) {
    for (const dir of dirs) this.files.set(join(dir, 'view.json'), {stamp: '', lanes: [], problem: '', mtimeMs: 0});
    this.reload();
    this.snap = this.build();
  }

  current(): ViewSnapshot {
    return this.snap;
  }

  subscribe(onChange: (snap: ViewSnapshot) => void): () => void {
    let timer: NodeJS.Timeout | null = null;
    const changed = (): void => {
      if (!this.reload()) return;
      this.snap = this.build();
      onChange(this.snap);
    };
    const soon = (): void => {
      if (timer) clearTimeout(timer);
      timer = setTimeout(changed, this.opt.debounceMs);
    };
    const watchers: FSWatcher[] = [];
    if (this.opt.watch) {
      for (const dir of this.dirs) {
        try {
          watchers.push(watch(dir, (_event, name) => { if (name === null || String(name) === 'view.json') soon(); }));
        } catch {
          // a folder that cannot be watched is still polled
        }
      }
    }
    const poll = setInterval(changed, this.opt.pollMs);
    return () => {
      clearInterval(poll);
      if (timer) clearTimeout(timer);
      for (const w of watchers) w.close();
    };
  }

  /** Re-reads the files whose stamp changed; true when any did. */
  private reload(): boolean {
    let any = false;
    for (const [path, st] of this.files) {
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
      try {
        const parsed = parseView(readFileSync(path, 'utf8'));
        st.lanes = parsed.lanes;
        st.problem = parsed.skipped ? `${parsed.skipped} view entries skipped: ${path}` : '';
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
