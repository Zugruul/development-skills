// One way to read a file, with a limit the operation enforces (panel UX plan, PR 2). Every
// file the panel reads goes through it: report files, view.json, status.json, session files.
//   1. lstat: a path that is not a regular file (FIFO, socket, device, folder) is refused at
//      once; a symbolic link is followed once with stat and must end at a regular file.
//   2. open the resolved path with O_RDONLY | O_NONBLOCK | O_NOFOLLOW: an open never waits,
//      even when the file turned into a FIFO after the lstat.
//   3. stat the open handle: not a regular file is refused (closes the race of 1 and 2).
//   4. read at most max + 1 bytes: a sparse or huge file costs at most that much memory.
//   5. close the handle on every path.
//   6. more than max bytes: the text is cut at max, back to a whole UTF-8 character.
// It never calls readFile on a whole file.

import {isUtf8} from 'node:buffer';
import {closeSync, constants, fstatSync, lstatSync, openSync, readSync, realpathSync, statSync, type Stats} from 'node:fs';
import {lstat, open, realpath, stat} from 'node:fs/promises';
import {basename} from 'node:path';

/** The report tab's limit (the bash panel's DOC_MAX). */
export const REPORT_MAX = 256 * 1024;

export type Bounded =
  | {readonly ok: true; readonly text: string; readonly cut: boolean; readonly size: number; readonly stamp: string;
      /** False: some of the bytes are no UTF-8, and the text has the replacement character for them. */
      readonly utf8?: boolean}
  | {readonly ok: false; readonly reason: string};

const FLAGS = constants.O_RDONLY | (constants.O_NONBLOCK ?? 0) | (constants.O_NOFOLLOW ?? 0);
/** The reason of a file that is not there: the one failed read that says what the file holds (nothing). */
export const NO_FILE = 'no such file';
const NOT_REGULAR: Bounded = {ok: false, reason: 'not a regular file'};

/** A file's change stamp, as the sources compare it. */
export const stampOf = (s: Stats): string => `${s.mtimeMs}:${s.size}:${s.ino}`;

/** A path's stat (it follows a link) without waiting on the main thread; null when it is missing. */
export const statOf = (path: string): Promise<Stats | null> => stat(path).catch(() => null);

/** A path's change stamp, read the same way; `missing` when there is none. */
export const stampAt = async (path: string, missing = 'missing'): Promise<string> => {
  const s = await statOf(path);
  return s ? stampOf(s) : missing;
};

/** The first `max` bytes of `buf` as text, cut back to the last whole UTF-8 character. */
export function cutUtf8(buf: Buffer, max: number): string {
  let end = Math.min(max, buf.length);
  if (end < buf.length) {
    // the lead byte of the last character that starts before `end`
    let lead = end - 1;
    while (lead > 0 && lead > end - 4 && ((buf[lead] ?? 0) & 0xc0) === 0x80) lead -= 1;
    const b = buf[lead] ?? 0;
    const len = b < 0x80 ? 1 : b >= 0xf0 ? 4 : b >= 0xe0 ? 3 : b >= 0xc0 ? 2 : 1;
    if (lead + len > end) end = lead;
  }
  return buf.subarray(0, end).toString('utf8');
}

const reasonOf = (err: unknown): string => {
  const code = (err as NodeJS.ErrnoException).code;
  if (code === 'ENOENT') return NO_FILE;
  if (code === 'ELOOP') return 'not a regular file';
  return err instanceof Error ? err.message : String(err);
};

/** The first buffer: the file's size and one byte (to see growth), never more than max + 1. */
const first = (s: Stats, max: number): number => Math.min(max + 1, Math.max(s.size + 1, 4096));

/** A buffer twice as large, never more than max + 1, holding what was read. */
function grow(buf: Buffer, max: number): Buffer {
  const next = Buffer.allocUnsafe(Math.min(max + 1, buf.length * 2));
  buf.copy(next);
  return next;
}

function result(buf: Buffer, got: number, max: number, s: Stats): Bounded {
  return {ok: true, text: cutUtf8(buf.subarray(0, got), max), cut: got > max, size: s.size, stamp: stampOf(s), utf8: isUtf8(buf.subarray(0, got))};
}

/** Reads at most `max` bytes of a regular file; gives up after `timeoutMs` (2 s). */
export async function readBounded(path: string, max: number, opt: {readonly timeoutMs?: number} = {}): Promise<Bounded> {
  const ms = opt.timeoutMs ?? 2000;
  let timer: NodeJS.Timeout | undefined;
  const late = new Promise<Bounded>((resolve) => {
    timer = setTimeout(() => resolve({ok: false, reason: `could not read ${basename(path)} in ${ms / 1000} s`}), ms);
  });
  try {
    return await Promise.race([readAsync(path, max), late]);
  } finally {
    clearTimeout(timer);
  }
}

async function readAsync(path: string, max: number): Promise<Bounded> {
  try {
    const l = await lstat(path);
    if (l.isSymbolicLink() ? !(await stat(path)).isFile() : !l.isFile()) return NOT_REGULAR;
    const handle = await open(await realpath(path), FLAGS);
    try {
      const s = await handle.stat();
      if (!s.isFile()) return NOT_REGULAR;
      let buf: Buffer = Buffer.allocUnsafe(first(s, max));
      let got = 0;
      for (;;) {
        const {bytesRead} = await handle.read(buf, got, buf.length - got, got);
        if (bytesRead === 0) break;
        got += bytesRead;
        if (got === buf.length) {
          if (buf.length > max) break;
          buf = grow(buf, max); // the file grew after the stat
        }
      }
      return result(buf, got, max, s);
    } finally {
      await handle.close();
    }
  } catch (err) {
    return {ok: false, reason: reasonOf(err)};
  }
}

/** The notification log's limit (the observability tab's events sub-tab reads its last bytes). */
export const EVENTS_MAX = 256 * 1024;

/**
 * The last `max` bytes of a regular file, by the same rules (lstat, a non-blocking open, a stat
 * of the handle, at most max bytes): for a log that grows at its end. A cut text starts at its
 * first whole line; cut says older bytes were not read. Gives up after `timeoutMs` (2 s).
 */
export async function readTail(path: string, max: number, opt: {readonly timeoutMs?: number} = {}): Promise<Bounded> {
  const ms = opt.timeoutMs ?? 2000;
  let timer: NodeJS.Timeout | undefined;
  const late = new Promise<Bounded>((resolve) => {
    timer = setTimeout(() => resolve({ok: false, reason: `could not read ${basename(path)} in ${ms / 1000} s`}), ms);
  });
  try {
    return await Promise.race([tailAsync(path, max), late]);
  } finally {
    clearTimeout(timer);
  }
}

async function tailAsync(path: string, max: number): Promise<Bounded> {
  try {
    const l = await lstat(path);
    if (l.isSymbolicLink() ? !(await stat(path)).isFile() : !l.isFile()) return NOT_REGULAR;
    const handle = await open(await realpath(path), FLAGS);
    try {
      const s = await handle.stat();
      if (!s.isFile()) return NOT_REGULAR;
      const from = Math.max(0, s.size - max);
      const buf = Buffer.allocUnsafe(Math.min(max, s.size));
      let got = 0;
      while (got < buf.length) {
        const {bytesRead} = await handle.read(buf, got, buf.length - got, from + got);
        if (bytesRead === 0) break;
        got += bytesRead;
      }
      let text = buf.subarray(0, got).toString('utf8');
      // a cut start is mid-line: drop it, up to the first newline
      if (from > 0) text = text.slice(text.indexOf('\n') + 1);
      return {ok: true, text, cut: from > 0, size: s.size, stamp: stampOf(s)};
    } finally {
      await handle.close();
    }
  } catch (err) {
    return {ok: false, reason: reasonOf(err)};
  }
}

/** The same rules, blocking: for the first read at the start, before any key (a poll reads with readBounded). */
export function readBoundedSync(path: string, max: number): Bounded {
  try {
    const l = lstatSync(path);
    if (l.isSymbolicLink() ? !statSync(path).isFile() : !l.isFile()) return NOT_REGULAR;
    const fd = openSync(realpathSync(path), FLAGS);
    try {
      const s = fstatSync(fd);
      if (!s.isFile()) return NOT_REGULAR;
      let buf: Buffer = Buffer.allocUnsafe(first(s, max));
      let got = 0;
      for (;;) {
        const n = readSync(fd, buf, got, buf.length - got, got);
        if (n === 0) break;
        got += n;
        if (got === buf.length) {
          if (buf.length > max) break;
          buf = grow(buf, max);
        }
      }
      return result(buf, got, max, s);
    } finally {
      closeSync(fd);
    }
  } catch (err) {
    return {ok: false, reason: reasonOf(err)};
  }
}
