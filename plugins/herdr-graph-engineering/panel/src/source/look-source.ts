// The Look as the data pane reads it (chart-styles plan, step 7): panel-ui.json's look key at start, and
// again when the file changes. One non-persistent fs.watch on the folder (events for that name only; a
// folder watch survives the graph panel's atomic rename) and a stat poll of the file, as
// source/select-source.ts follows its selection file. It only reads: the data pane persists nothing.

import {statSync, watch as fsWatch, type FSWatcher} from 'node:fs';
import {basename, dirname} from 'node:path';
import {stampOf} from './bounded-read.js';
import {readLook} from './ui-state.js';
import {TODAY, type Look} from '../model/look.js';

const same = (a: Look, b: Look): boolean => JSON.stringify(a) === JSON.stringify(b);

export class LookSource {
  private look: Look = TODAY;
  private stamp = '';
  private timer: NodeJS.Timeout | null = null;
  private watcher: FSWatcher | null = null;
  private cb: ((l: Look) => void) | null = null;

  constructor(private readonly path: string, private readonly opt: {readonly watch: boolean; readonly pollMs: number}) {
    this.check(false);
  }

  current(): Look { return this.look; }

  start(cb: (l: Look) => void): void {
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
    const name = basename(this.path);
    try {
      const w = fsWatch(dirname(this.path), {persistent: false}, (_e, f) => { if (f === null || String(f) === name) this.check(true); });
      w.on('error', () => { w.close(); this.watcher = null; });
      this.watcher = w;
    } catch {
      // no folder yet, or no watch: the poll goes on and tries again
    }
  }

  /** One stat; a changed stamp reads the file. A look that did not change is no event. */
  private check(notify: boolean): void {
    let stamp = '';
    try { stamp = stampOf(statSync(this.path)); } catch { stamp = ''; }
    if (stamp === this.stamp) return;
    this.stamp = stamp;
    const look = stamp ? readLook(this.path) : TODAY;
    if (same(look, this.look)) return;
    this.look = look;
    if (notify) this.cb?.(look);
  }
}
