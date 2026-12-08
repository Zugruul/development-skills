// Path helpers in pure JS for the mod platform, with the results of node:path (join, isAbsolute,
// basename without a suffix, dirname). A Windows-form input (a backslash, or a drive letter at the
// start) gets path.win32's result; any other input gets path.posix's. The Herdr app on Windows can
// show lanes of WSL (POSIX paths) and of Windows itself, so the form of the input decides, not the OS.
// Windows device names (CON, \\?\ and \\.\ paths) are out of scope: lane paths never use them.

const SLASH = 47; // '/'
const BACKSLASH = 92; // '\\'
const COLON = 58; // ':'

const isPosixSep = (c: number): boolean => c === SLASH;
const isWinSep = (c: number): boolean => c === SLASH || c === BACKSLASH;
const isDriveLetter = (c: number): boolean => (c >= 65 && c <= 90) || (c >= 97 && c <= 122);

/** Resolves . and .. in the segments of path (node:path normalizeString); no root, no trailing separator. */
function normalizeSegments(path: string, allowAboveRoot: boolean, sep: string, isSep: (c: number) => boolean): string {
  const out: string[] = [];
  let start = 0;
  for (let i = 0; i <= path.length; i++) {
    if (i < path.length && !isSep(path.charCodeAt(i))) continue;
    const s = path.slice(start, i);
    start = i + 1;
    if (s === '' || s === '.') continue;
    if (s === '..') {
      if (out.length && out[out.length - 1] !== '..') out.pop();
      else if (allowAboveRoot) out.push('..');
    } else out.push(s);
  }
  return out.join(sep);
}

// ---- POSIX (path.posix)

function posixNormalize(path: string): string {
  if (path.length === 0) return '.';
  const abs = isPosixSep(path.charCodeAt(0));
  const trailing = isPosixSep(path.charCodeAt(path.length - 1));
  let p = normalizeSegments(path, !abs, '/', isPosixSep);
  if (p.length === 0) {
    if (abs) return '/';
    return trailing ? './' : '.';
  }
  if (trailing) p += '/';
  return abs ? `/${p}` : p;
}

function posixJoin(parts: readonly string[]): string {
  const joined = parts.filter((p) => p.length > 0).join('/');
  return joined.length === 0 ? '.' : posixNormalize(joined);
}

const posixIsAbsolute = (path: string): boolean => path.length > 0 && isPosixSep(path.charCodeAt(0));

function posixBasename(path: string): string {
  let start = 0;
  let end = -1;
  let matchedSlash = true;
  for (let i = path.length - 1; i >= 0; --i) {
    if (isPosixSep(path.charCodeAt(i))) {
      if (!matchedSlash) { start = i + 1; break; }
    } else if (end === -1) {
      matchedSlash = false;
      end = i + 1;
    }
  }
  return end === -1 ? '' : path.slice(start, end);
}

function posixDirname(path: string): string {
  if (path.length === 0) return '.';
  const hasRoot = isPosixSep(path.charCodeAt(0));
  let end = -1;
  let matchedSlash = true;
  for (let i = path.length - 1; i >= 1; --i) {
    if (isPosixSep(path.charCodeAt(i))) {
      if (!matchedSlash) { end = i; break; }
    } else matchedSlash = false;
  }
  if (end === -1) return hasRoot ? '/' : '.';
  if (hasRoot && end === 1) return '//';
  return path.slice(0, end);
}

// ---- Windows (path.win32)

/** The end of a UNC root \\server\share in path (from index 2), or -1; whole: the path is only the root. */
function uncRoot(path: string): {readonly server: string; readonly share: string; readonly end: number; readonly whole: boolean} | null {
  const len = path.length;
  let j = 2;
  let last = j;
  while (j < len && !isWinSep(path.charCodeAt(j))) j++;
  if (j >= len || j === last) return null;
  const server = path.slice(last, j);
  last = j;
  while (j < len && isWinSep(path.charCodeAt(j))) j++;
  if (j >= len || j === last) return null;
  last = j;
  while (j < len && !isWinSep(path.charCodeAt(j))) j++;
  if (j === len) return {server, share: path.slice(last), end: j, whole: true};
  if (j === last) return null;
  return {server, share: path.slice(last, j), end: j, whole: false};
}

function winNormalize(path: string): string {
  const len = path.length;
  if (len === 0) return '.';
  let rootEnd = 0;
  let device: string | undefined;
  let abs = false;
  const code = path.charCodeAt(0);
  if (len === 1) return isPosixSep(code) ? '\\' : path;
  if (isWinSep(code)) {
    abs = true;
    if (isWinSep(path.charCodeAt(1))) {
      const unc = uncRoot(path);
      if (unc?.whole) return `\\\\${unc.server}\\${unc.share}\\`;
      if (unc) { device = `\\\\${unc.server}\\${unc.share}`; rootEnd = unc.end; }
    } else rootEnd = 1;
  } else if (isDriveLetter(code) && path.charCodeAt(1) === COLON) {
    device = path.slice(0, 2);
    rootEnd = 2;
    if (len > 2 && isWinSep(path.charCodeAt(2))) { abs = true; rootEnd = 3; }
  }
  let tail = rootEnd < len ? normalizeSegments(path.slice(rootEnd), !abs, '\\', isWinSep) : '';
  if (tail.length === 0 && !abs) tail = '.';
  if (tail.length > 0 && isWinSep(path.charCodeAt(len - 1))) tail += '\\';
  if (device === undefined) return abs ? `\\${tail}` : tail;
  return abs ? `${device}\\${tail}` : `${device}${tail}`;
}

function winJoin(parts: readonly string[]): string {
  const given = parts.filter((p) => p.length > 0);
  if (given.length === 0) return '.';
  let joined = given.join('\\');
  const first = given[0]!;
  // a first part that starts with two separators is a UNC root: keep it; collapse other leading runs
  let needsReplace = true;
  let slashCount = 0;
  if (isWinSep(first.charCodeAt(0))) {
    ++slashCount;
    if (first.length > 1 && isWinSep(first.charCodeAt(1))) {
      ++slashCount;
      if (first.length > 2) {
        if (isWinSep(first.charCodeAt(2))) ++slashCount;
        else needsReplace = false;
      }
    }
  }
  if (needsReplace) {
    while (slashCount < joined.length && isWinSep(joined.charCodeAt(slashCount))) slashCount++;
    if (slashCount >= 2) joined = `\\${joined.slice(slashCount)}`;
  }
  return winNormalize(joined);
}

function winIsAbsolute(path: string): boolean {
  const len = path.length;
  if (len === 0) return false;
  const code = path.charCodeAt(0);
  return isWinSep(code) || (len > 2 && isDriveLetter(code) && path.charCodeAt(1) === COLON && isWinSep(path.charCodeAt(2)));
}

function winBasename(path: string): string {
  let start = 0;
  let end = -1;
  let matchedSlash = true;
  if (path.length >= 2 && isDriveLetter(path.charCodeAt(0)) && path.charCodeAt(1) === COLON) start = 2;
  for (let i = path.length - 1; i >= start; --i) {
    if (isWinSep(path.charCodeAt(i))) {
      if (!matchedSlash) { start = i + 1; break; }
    } else if (end === -1) {
      matchedSlash = false;
      end = i + 1;
    }
  }
  return end === -1 ? '' : path.slice(start, end);
}

function winDirname(path: string): string {
  const len = path.length;
  if (len === 0) return '.';
  let rootEnd = -1;
  let offset = 0;
  const code = path.charCodeAt(0);
  if (len === 1) return isWinSep(code) ? path : '.';
  if (isWinSep(code)) {
    rootEnd = offset = 1;
    if (isWinSep(path.charCodeAt(1))) {
      const unc = uncRoot(path);
      if (unc?.whole) return path;
      if (unc) rootEnd = offset = unc.end + 1;
    }
  } else if (isDriveLetter(code) && path.charCodeAt(1) === COLON) {
    rootEnd = len > 2 && isWinSep(path.charCodeAt(2)) ? 3 : 2;
    offset = rootEnd;
  }
  let end = -1;
  let matchedSlash = true;
  for (let i = len - 1; i >= offset; --i) {
    if (isWinSep(path.charCodeAt(i))) {
      if (!matchedSlash) { end = i; break; }
    } else matchedSlash = false;
  }
  if (end === -1) {
    if (rootEnd === -1) return '.';
    end = rootEnd;
  }
  return path.slice(0, end);
}

// ---- the form decides

/** A Windows-form path: a backslash anywhere, or a drive letter and colon at the start. */
export function isWindowsForm(path: string): boolean {
  return path.includes('\\') || (path.length >= 2 && isDriveLetter(path.charCodeAt(0)) && path.charCodeAt(1) === COLON);
}

export const modPath = {
  join: (parts: readonly string[]): string => (parts.some(isWindowsForm) ? winJoin(parts) : posixJoin(parts)),
  isAbsolute: (path: string): boolean => (isWindowsForm(path) ? winIsAbsolute(path) : posixIsAbsolute(path)),
  basename: (path: string): string => (isWindowsForm(path) ? winBasename(path) : posixBasename(path)),
  dirname: (path: string): string => (isWindowsForm(path) ? winDirname(path) : posixDirname(path)),
};
