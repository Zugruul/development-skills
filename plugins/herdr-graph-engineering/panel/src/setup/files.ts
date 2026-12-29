// The files of a guided set-up. The values are in one file outside each repository, for the user alone, written
// whole or not at all. The env file of a project is a second place, on the user's own word only: it is opened to
// add at its end and never to read. No sentence of this file holds a value.

import {spawnSync} from 'node:child_process';
import {closeSync, constants, existsSync, fchmodSync, fstatSync, fsyncSync, ftruncateSync, lstatSync, mkdirSync, openSync, readFileSync, realpathSync, renameSync, rmSync, statSync, writeSync} from 'node:fs';
import {basename, dirname, join} from 'node:path';
import {oneLine} from './text.js';
import type {Saved} from './setup.js';

const WORDS: Record<string, string> = {
  ENOSPC: 'the disk is full', EDQUOT: 'the disk is full', EACCES: 'the file or its folder does not permit it', EPERM: 'the file or its folder does not permit it',
  EROFS: 'the disk can only be read', ENOENT: 'there is no folder for it', ENOTDIR: 'there is no folder for it', EISDIR: 'a folder is in its place', ELOOP: 'it is a link to another place', ENXIO: 'it is not a file',
};
/** A fault in words. The text of an error can hold a value, so only its code is used. */
export const faultWords = (e: unknown): string => {
  const code = (e as NodeJS.ErrnoException | null)?.code ?? '';
  return WORDS[code] ?? `the system said ${/^[A-Z0-9_]{1,40}$/.test(code) ? code : 'no'}`;
};
const octal = (mode: number): string => (mode & 0o777).toString(8).padStart(3, '0');
function writeAll(fd: number, text: string): void {
  const b = Buffer.from(text, 'utf8');
  for (let at = 0; at < b.length;) at += writeSync(fd, b, at);
}

/** Writes the file whole, or leaves the old one: '' or why not. */
export function saveWhole(path: string, data: unknown): string {
  const tmp = `${path}.tmp`;
  try {
    mkdirSync(dirname(path), {recursive: true, mode: 0o700});
    rmSync(tmp, {force: true});
    const fd = openSync(tmp, 'wx', 0o600);
    let m: number;
    try {
      m = fstatSync(fd).mode;
      if (!(m & 0o077)) { writeAll(fd, `${JSON.stringify(data)}\n`); fsyncSync(fd); }
    } finally { closeSync(fd); }
    if (m & 0o077) { rmSync(tmp, {force: true}); return `this place does not keep a file for you alone (mode ${octal(m)})`; }
    renameSync(tmp, path);
    return '';
  } catch (e) {
    try { rmSync(tmp, {force: true}); } catch { /* it was not ours */ }
    return faultWords(e);
  }
}

const isTexts = (x: unknown): x is Record<string, string> => typeof x === 'object' && x !== null && !Array.isArray(x) && Object.values(x).every((v) => typeof v === 'string');
/** What is saved; nothing yet is good. A file that cannot be read is never written over. */
export function readSaved(path: string): {ok: true; saved?: Saved} | {ok: false} {
  let text: string;
  try { text = readFileSync(path, 'utf8'); } catch (e) { return (e as NodeJS.ErrnoException).code === 'ENOENT' ? {ok: true} : {ok: false}; }
  try {
    const x = JSON.parse(text) as Saved;
    const points = Object.values(x.points);
    return x.v === 1 && isTexts(x.values) && isTexts(x.answers) && points.every((p) => typeof p.ok === 'boolean' && typeof p.say === 'string' && typeof p.of === 'string') ? {ok: true, saved: x} : {ok: false};
  } catch { return {ok: false}; }
}

/** The real path of the nearest folder above the file that is there. */
function folderOf(path: string): string {
  let d = dirname(path);
  while (!existsSync(d) && dirname(d) !== d) d = dirname(d);
  return realpathSync(d);
}
/** Why the values may not be there, or '': never in a repository, a bare one too. */
export function placeFault(path: string): string {
  for (let d = folderOf(path); ; d = dirname(d)) {
    if (existsSync(join(d, '.git')) || (existsSync(join(d, 'HEAD')) && existsSync(join(d, 'objects')) && existsSync(join(d, 'refs')))) return `The place of the values is in a repository (${d}). Name a file outside each repository in "values_file"`;
    if (dirname(d) === d) return '';
  }
}

/** Git in the folder of the file, with none of its variables from outside: they can name another repository. */
function git(folder: string, ...args: string[]): number | null {
  const env = Object.fromEntries(Object.entries(process.env).filter(([k]) => !k.startsWith('GIT_')));
  return spawnSync('git', ['-C', folder, '-c', 'core.fsmonitor=false', ...args], {env, stdio: 'ignore', timeout: 10_000}).status;
}
/** Why the env file may not be used, or ''. In a repository only a file that Git ignores. */
export function envFault(path: string): string {
  const folder = dirname(path);
  try { if (!statSync(folder).isDirectory()) return 'There is no folder for this file.'; } catch { return 'There is no folder for this file.'; }
  try {
    const st = lstatSync(path);
    if (st.isSymbolicLink()) return 'This is a link to another place. Name the real file.';
    if (!st.isFile()) return 'This is not a file.';
  } catch (e) { if ((e as NodeJS.ErrnoException).code !== 'ENOENT') return `This file cannot be used: ${faultWords(e)}.`; }
  if (!placeFault(path)) return '';
  if (git(folder, 'ls-files', '--error-unmatch', '--', basename(path)) === 0) return 'Git tracks this file, so the values would go into the repository. Take it out of Git first (git rm --cached), and let Git ignore it.';
  const ignored = git(folder, 'check-ignore', '-q', '--', basename(path));
  if (ignored === 0) return '';
  return ignored === 1 ? 'Git does not ignore this file, so the values could go into the repository. Add its name to .gitignore first.' : 'Git gave no answer about this file, so it is not used.';
}

/** A value as each reader of env files takes it; null: they do not agree on it. */
export function envValue(v: string): string | null {
  if (/^[A-Za-z0-9_.,:/+=@%~-]+$/.test(v)) return v;
  if (!v.includes("'")) return `'${v}'`;
  return /["\\$`\n]/.test(v) ? null : `"${v}"`;
}
/** Adds the values at the end, under one line with the title and the date. */
export function envAdd(path: string, title: string, pairs: readonly (readonly [string, string])[], now: Date): {ok: boolean; say: string} {
  const why = envFault(path);
  if (why) return {ok: false, say: why};
  const lines: string[] = [];
  for (const [name, v] of pairs) {
    const x = envValue(v);
    if (x === null) return {ok: false, say: `The value of ${name} has characters that the readers of env files do not read in the same way. Nothing was added. Add the values yourself.`};
    lines.push(`${name}=${x}\n`);
  }
  const two = (n: number): string => String(n).padStart(2, '0');
  const day = `${now.getFullYear()}-${two(now.getMonth() + 1)}-${two(now.getDate())}`;
  let fd: number | null = null;
  try {
    const old = existsSync(path);
    fd = openSync(path, constants.O_WRONLY | constants.O_APPEND | constants.O_CREAT | constants.O_NOFOLLOW | constants.O_NONBLOCK, 0o600);
    if (!old) try { fchmodSync(fd, 0o600); } catch { /* the mode is looked at below */ }
    const st = fstatSync(fd);
    if (!st.isFile()) return {ok: false, say: 'This is not a file.'};
    // the file is not read, so the new line at the start is always there: its last line can have no end
    try { writeAll(fd, `${st.size ? '\n' : ''}# ${oneLine(title)}, ${day}\n${lines.join('')}`); fsyncSync(fd); } catch (e) {
      try { ftruncateSync(fd, st.size); } catch { return {ok: false, say: `The file was not written to its end: ${faultWords(e)}. Look at its last lines.`}; }
      return {ok: false, say: `Nothing was added: ${faultWords(e)}.`};
    }
    const m = st.mode & 0o777;
    return {ok: true, say: m & 0o077 ? `Other users of this computer can read this file (mode ${octal(m)}). ${old ? 'If you do not want that: chmod 600 on it.' : 'This disk does not keep the mode 600.'}` : ''};
  } catch (e) { return {ok: false, say: `Nothing was added: ${faultWords(e)}.`}; } finally { if (fd !== null) closeSync(fd); }
}
