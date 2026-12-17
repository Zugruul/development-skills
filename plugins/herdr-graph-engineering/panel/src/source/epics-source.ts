// The epics of the panel: the output of `epic.sh show --json`, which adds the repositories up
// (references/view-contract.md, "view-epics.json and the epics"). It runs at the start, when the
// view-epics.json of a lane folder or epics.json changes (one stat per file on each poll of
// LiveSource) and on r. One run at a time; a change during a run starts one more after it. A failed
// run keeps the last good data and says why. With no epic.sh, or with none of these files (an older
// engine), nothing runs and there are no epics.

import {join} from 'node:path';
import {stampAt, statOf} from './bounded-read.js';
import {parseEpics} from '../model/epics.js';
import type {EpicsRead} from '../model/types.js';
import {runGroup} from './proc.js';

export const EPICS_TIMEOUT_MS = 10_000;
export const EPICS_MAX = 1024 * 1024;
const VIEW_FILE = 'view-epics.json';

export interface EpicsSourceOptions {
  /** scripts/epic.sh of this plugin. */
  readonly script: string;
  /** <state>/herdr-graph/epics/epics.json: the names, the order and the states that the user decided. */
  readonly epicsFile: string;
  readonly env?: NodeJS.ProcessEnv;
  readonly timeoutMs?: number;
  readonly maxBytes?: number;
}

export class EpicsSource {
  /** The lane folders; null until they are found. */
  private dirs: readonly string[] | null = null;
  private stamp = '';
  private read: EpicsRead | undefined = {data: null, error: ''};
  private text = '';
  private running = false;
  private again = false;
  private closed = false;

  constructor(private readonly opt: EpicsSourceOptions, private readonly onChange: () => void) {}

  /** The last read; data null before the first one; undefined when nothing gives epics. */
  current(): EpicsRead | undefined {
    return this.read;
  }

  /** The lane folders now: their files are checked at once. */
  setDirs(dirs: readonly string[]): Promise<void> {
    this.dirs = dirs;
    return this.check();
  }

  /** One stat per file; a change starts a run. */
  async check(): Promise<void> {
    const dirs = this.dirs;
    if (this.closed || !dirs) return;
    const files = [...dirs.map((d) => join(d, VIEW_FILE)), this.opt.epicsFile];
    const [script, ...stamps] = await Promise.all([statOf(this.opt.script), ...files.map((f) => stampAt(f, ''))]);
    // other folders while it looked: their own check follows
    if (this.closed || dirs !== this.dirs) return;
    const stamp = stamps.some(Boolean) ? files.map((f, i) => `${f} ${stamps[i]}`).join('\n') : '';
    if (stamp === this.stamp && (stamp || !this.read)) return;
    this.stamp = stamp;
    if (!stamp || !script) {
      this.text = '';
      this.set(undefined);
      return;
    }
    this.run();
  }

  /** r: reads again, also with no change. */
  async refresh(): Promise<void> {
    await this.check();
    if (!this.closed && this.read && this.stamp) this.run();
  }

  close(): void {
    this.closed = true;
  }

  private set(next: EpicsRead | undefined): void {
    if (next === this.read) return;
    this.read = next;
    this.onChange();
  }

  private run(): void {
    if (this.running) { this.again = true; return; }
    this.running = true;
    const timeoutMs = this.opt.timeoutMs ?? EPICS_TIMEOUT_MS;
    const maxBuffer = this.opt.maxBytes ?? EPICS_MAX;
    runGroup('bash', [this.opt.script, 'show', '--json'], {timeoutMs, maxBuffer, ...(this.opt.env ? {env: this.opt.env} : {})}).then((r) => {
      this.running = false;
      // the files went away while it ran: there is nothing to show
      if (this.closed || !this.stamp) { this.again = false; return; }
      const why = r.timedOut ? `epic.sh took more than ${timeoutMs / 1000} s`
        : r.overflow ? `epic.sh gave more than ${maxBuffer === EPICS_MAX ? '1 MiB' : `${maxBuffer} bytes`}`
          : r.code !== 0 ? `epic.sh: ${r.err.trim().split('\n')[0] || `exit ${r.code}`}` : '';
      this.take(r.out, why);
      if (this.again) { this.again = false; this.run(); }
    }, () => { this.running = false; });
  }

  private take(text: string, why: string): void {
    const old = this.read?.data ?? null;
    if (!why && old && text === this.text) { this.set(this.read?.error ? {data: old, error: ''} : this.read); return; }
    let error = why;
    if (!error) {
      try {
        const data = parseEpics(text);
        this.text = text;
        this.set({data, error: ''});
        return;
      } catch (err) {
        error = `the answer of epic.sh cannot be read: ${err instanceof Error ? err.message : String(err)}`;
      }
    }
    if (error !== this.read?.error) this.set({data: old, error});
  }
}
