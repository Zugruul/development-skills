// The report tab's file: read with readBounded when the tab shows it, and again only when its
// stat stamp changes. The live source's poll calls check() (one stat of the shown file each
// poll); nothing here starts a timer, a watcher or a process.

import type {ReportDoc} from '../model/report-doc.js';
import {readBounded, REPORT_MAX, stampAt, type Bounded} from './bounded-read.js';

export class ReportReader {
  private path: string | null = null;
  private doc: ReportDoc | null = null;
  private stamp = '';
  private token = 0;
  private running: Promise<void> = Promise.resolve();
  private checking = false;
  /** A read of the shown file runs: a check waits for it, so a slow read ends and shows. */
  private reading = false;
  private readonly listeners = new Set<() => void>();

  /** read: how a file is read (readBounded, its start; readTail, its end for the notification log). */
  constructor(private readonly opt: {readonly max?: number; readonly timeoutMs?: number; readonly read?: (path: string, max: number, o: {readonly timeoutMs?: number}) => Promise<Bounded>} = {}) {}

  /** The shown file's doc, or null when the tab shows none. */
  readonly current = (): ReportDoc | null => this.doc;

  readonly subscribe = (onChange: () => void): (() => void) => {
    this.listeners.add(onChange);
    return () => { this.listeners.delete(onChange); };
  };

  /** The file the tab shows now (null: none). A new path is read at once. */
  want(path: string | null): void {
    if (path === this.path) return;
    this.path = path;
    this.stamp = '';
    this.doc = path ? {path, state: 'reading'} : null;
    this.token += 1;
    this.reading = false;
    this.emit();
    if (path) this.read(path);
  }

  /** One stat of the shown file; a changed stamp reads it again. */
  check(): void {
    const path = this.path;
    if (!path || this.checking || this.reading) return;
    const token = this.token;
    this.checking = true;
    this.running = stampAt(path).then((stamp) => {
      this.checking = false;
      if (token !== this.token || stamp === this.stamp) return undefined;
      this.read(path);
      return this.running;
    });
  }

  /** Resolves when the last read has finished (tests). */
  settled(): Promise<void> {
    return this.running;
  }

  private read(path: string): void {
    const token = ++this.token;
    this.reading = true;
    this.running = (this.opt.read ?? readBounded)(path, this.opt.max ?? REPORT_MAX, {timeoutMs: this.opt.timeoutMs ?? 2000}).then((r) => {
      if (token !== this.token) return;
      this.reading = false;
      // a file that could not be read has no stamp: the next check reads it again, and draws only another reason
      this.stamp = r.ok ? r.stamp : '';
      if (!r.ok && this.doc?.state === 'error' && this.doc.reason === r.reason) return;
      this.doc = r.ok ? {path, state: 'ok', text: r.text, cut: r.cut, size: r.size} : {path, state: 'error', reason: r.reason};
      this.emit();
    });
  }

  private emit(): void {
    for (const l of this.listeners) l();
  }
}
