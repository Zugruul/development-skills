// Reads one stream folder s/<id>/ into a StreamHistory (plan section 3, "History in memory" and
// "Live updates"). The files are the only truth (references/monitor.md, "Data streams"):
//   meta.json, state.json   replaced whole by a rename: read whole (at most 8 KiB) when their stamp changes
//   old.jsonl, active.jsonl appended lines; rotation deletes old.jsonl and renames active.jsonl to it
// At open (and at a lane switch) it reads meta, state, then old.jsonl and active.jsonl. Afterwards it
// reads only what was appended since its last read: each JSONL file is tracked by inode and offset.
//   - Rotation: the tracked inode is now old.jsonl: its remaining bytes, then the new active.jsonl from 0.
//     No line is copied by a rotation, so nothing repeats.
//   - A smaller size with the same inode, a missing file, or a new inode that is no rotation (eviction,
//     age, a drop): the history in memory stays, it is labelled deleted, the new file is read from 0.
//   - A partial last line waits for its newline; a line over 4 KiB is skipped and counted.
// Every read follows the bounded-read rules: a regular file only (no FIFO, device or folder; O_NOFOLLOW
// and O_NONBLOCK), in 64 KiB chunks, parsed and released chunk by chunk (each chunk yields to the event
// loop), at most FILE_READ_MAX of one file.

import {constants, lstatSync, statSync} from 'node:fs';
import {open} from 'node:fs/promises';
import {join} from 'node:path';
import {readBounded, readBoundedSync, stampOf} from './bounded-read.js';
import {applyClass, applyLine, applyMeta, applyState, emptyHistory, LINE_MAX, type StreamHistory} from '../model/stream-history.js';

const CHUNK = 64 * 1024;
/** One JSONL file is at most 1 MiB (the writer rotates there); a larger one is read from its last 4 MiB. */
export const FILE_READ_MAX = 4 * 1024 * 1024;
const WHOLE_MAX = 8 * 1024;
const FLAGS = constants.O_RDONLY | (constants.O_NONBLOCK ?? 0) | (constants.O_NOFOLLOW ?? 0);
export const STREAM_FILES = ['meta.json', 'state.json', 'old.jsonl', 'active.jsonl', 'class.json'] as const;

interface Tracked {
  ino: number;
  offset: number;
  /** The bytes after the last newline read so far. */
  partial: Buffer;
  /** The current line passed 4 KiB: skip to its newline. */
  overflow: boolean;
}

const track = (ino: number): Tracked => ({ino, offset: 0, partial: Buffer.alloc(0), overflow: false});

/** lstat without throwing: a regular file's stats, else null. */
function fileStat(path: string): {ino: number; size: number} | null {
  try {
    const s = lstatSync(path);
    return s.isFile() ? {ino: s.ino, size: s.size} : null;
  } catch {
    return null;
  }
}

export class StreamReader {
  history: StreamHistory;
  private active: Tracked | null = null;
  private old: {ino: number} | null = null;
  private stamps = {meta: '', state: '', class: ''};
  private chain: Promise<unknown> = Promise.resolve();

  constructor(readonly dir: string, readonly id: string) {
    // loading until open() has read the files: the pane shows the stream at once, as "loading <id>…"
    this.history = {...emptyHistory(id), loading: true};
  }

  /** The files' stamps (5 stats): the poll compares them to see a change without reading. */
  fileStamps(): string {
    return STREAM_FILES.map((f) => {
      try { return stampOf(statSync(join(this.dir, f))); } catch { return '-'; }
    }).join('|');
  }

  /** Rebuilds the history from the files (open, lane switch). */
  open(): Promise<void> {
    return this.queue(async () => {
      this.history = {...emptyHistory(this.id), loading: true};
      this.active = null;
      this.old = null;
      this.stamps = {meta: '', state: '', class: ''};
      this.readClass();
      await this.readWhole('meta');
      await this.readWhole('state');
      const so = fileStat(join(this.dir, 'old.jsonl'));
      if (so) {
        const t = track(so.ino);
        await this.readFrom('old.jsonl', t, true);
        this.old = {ino: so.ino};
      }
      const sa = fileStat(join(this.dir, 'active.jsonl'));
      if (sa) {
        this.active = track(sa.ino);
        await this.readFrom('active.jsonl', this.active, false);
      }
      this.readClass();
      this.history.loading = false;
      this.history.version++;
      return true;
    }).then(() => undefined);
  }

  /** Reads what changed since the last read; true when the history changed. */
  refresh(): Promise<boolean> {
    return this.queue(() => this.update());
  }

  private queue<T>(fn: () => Promise<T>): Promise<T> {
    const next = this.chain.then(fn, fn);
    this.chain = next.catch(() => undefined);
    return next;
  }

  private async update(): Promise<boolean> {
    const h = this.history;
    const before = h.version;
    const wasDeleted = h.deleted;
    this.readClass();
    await this.readWhole('meta');
    await this.readWhole('state');
    const so = fileStat(join(this.dir, 'old.jsonl'));
    const sa = fileStat(join(this.dir, 'active.jsonl'));
    let rotated = false;
    if (this.active && so && so.ino === this.active.ino) {
      // a rotation: the file read so far is old.jsonl now; read its rest, then the new active.jsonl from 0
      await this.readFrom('old.jsonl', this.active, true);
      this.old = {ino: so.ino};
      this.active = null;
      rotated = true;
    } else if (this.old && (!so || so.ino !== this.old.ino)) {
      // old.jsonl went without a rotation (eviction, age): what was read stays, labelled
      if (!so) h.deleted = 'deleted';
      this.old = so ? {ino: so.ino} : null;
    }
    if (sa) {
      if (!this.active || this.active.ino !== sa.ino) {
        if (this.active && !rotated) h.deleted = 'deleted'; // a new file that is no rotation
        this.active = track(sa.ino);
      } else if (sa.size < this.active.offset) {
        h.deleted = 'deleted'; // truncated: start the file again
        this.active = track(sa.ino);
      }
      if (sa.size > this.active.offset) await this.readFrom('active.jsonl', this.active, false);
    } else if (this.active) {
      h.deleted = 'deleted'; // active.jsonl went (eviction, age, a drop)
      this.active = null;
    }
    if (h.deleted !== wasDeleted) h.version++;
    return h.version !== before;
  }

  /** meta.json or state.json: read whole when its stamp changed (a rename gives a new inode). */
  private async readWhole(which: 'meta' | 'state'): Promise<void> {
    const path = join(this.dir, `${which}.json`);
    let stamp = '';
    try { stamp = stampOf(statSync(path)); } catch { stamp = ''; }
    if (stamp === this.stamps[which]) return;
    this.stamps[which] = stamp;
    if (!stamp) return;
    const r = await readBounded(path, WHOLE_MAX);
    if (!r.ok || r.cut || Buffer.byteLength(r.text) > LINE_MAX) return;
    let v: unknown;
    try { v = JSON.parse(r.text); } catch { this.history.skipped++; return; }
    if (typeof v !== 'object' || v === null || Array.isArray(v)) return;
    this.readClass();
    if (which === 'meta') applyMeta(this.history, v as Record<string, unknown>);
    else applyState(this.history, v as Record<string, unknown>);
  }

  /**
   * class.json (the data rules class), read when its stamp changed. The push writes it before any text, so
   * a look after the text was read and before it is applied never shows text without its lock. It does not
   * wait: a wait would let the pane draw in between. A file that holds no class locks the stream
   * (applyClass), and is read again next time.
   */
  private readClass(): void {
    const path = join(this.dir, 'class.json');
    let stamp = '';
    try { stamp = stampOf(statSync(path)); } catch { stamp = ''; }
    if (stamp === this.stamps.class) return;
    this.stamps.class = stamp;
    if (!stamp) { applyClass(this.history, null); return; }
    const r = readBoundedSync(path, WHOLE_MAX);
    let v: unknown = null;
    if (r.ok && !r.cut) { try { v = JSON.parse(r.text); } catch { v = null; } }
    const good = typeof v === 'object' && v !== null && !Array.isArray(v);
    if (!good) this.stamps.class = '';
    applyClass(this.history, good ? v as Record<string, unknown> : {});
  }

  /** Reads the file from t.offset to its size, line by line; `final` drops a cut last line (old.jsonl). */
  private async readFrom(name: string, t: Tracked, final: boolean): Promise<void> {
    let handle;
    try {
      handle = await open(join(this.dir, name), FLAGS);
    } catch {
      return;
    }
    try {
      const s = await handle.stat();
      if (!s.isFile() || s.ino !== t.ino) return;
      if (s.size - t.offset > FILE_READ_MAX) {
        // too much to read: the last part only, from a line start
        t.offset = s.size - FILE_READ_MAX;
        t.partial = Buffer.alloc(0);
        t.overflow = true;
      }
      const buf = Buffer.allocUnsafe(CHUNK);
      while (t.offset < s.size) {
        const {bytesRead} = await handle.read(buf, 0, Math.min(CHUNK, s.size - t.offset), t.offset);
        if (bytesRead === 0) break;
        t.offset += bytesRead;
        this.readClass();
        this.lines(buf.subarray(0, bytesRead), t);
      }
      if (final && (t.partial.length > 0 || t.overflow)) {
        this.history.skipped++; // a cut line at the end of a file that grows no more
        t.partial = Buffer.alloc(0);
        t.overflow = false;
      }
    } finally {
      await handle.close();
    }
  }

  private lines(chunk: Buffer, t: Tracked): void {
    let start = 0;
    for (;;) {
      const nl = chunk.indexOf(0x0a, start);
      if (nl < 0) break;
      const piece = chunk.subarray(start, nl);
      if (t.overflow) {
        t.overflow = false;
        t.partial = Buffer.alloc(0);
        this.history.skipped++;
      } else {
        const line = t.partial.length ? Buffer.concat([t.partial, piece]) : piece;
        t.partial = Buffer.alloc(0);
        if (line.length > LINE_MAX) this.history.skipped++;
        else applyLine(this.history, line.toString('utf8'));
      }
      start = nl + 1;
    }
    if (start < chunk.length && !t.overflow) {
      const rest = chunk.subarray(start);
      if (t.partial.length + rest.length > LINE_MAX) {
        t.overflow = true;
        t.partial = Buffer.alloc(0);
      } else {
        t.partial = Buffer.concat([t.partial, rest]);
      }
    }
  }
}
