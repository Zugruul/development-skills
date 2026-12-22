// The files a question is about (references/file-refs.md): the checked references of view.json and the
// session file, and the open buttons that fit them. The limits: up to FILES_FEW files get a button
// each; more get [open all], up to FILES_ALL, and their folder. The files of the answer options always
// get their own button, next to the option. A file open-files.sh never opens (kind blocked) offers its
// folder. Data: model/file-cells.ts places the buttons on lines.

import {cleanText} from './clean.js';
import type {Button} from './targets.js';

/** One reference: an absolute path, what it is (blocked: a script, a program, an unknown type), a short label. */
export interface FileRef {
  readonly path: string;
  readonly kind: 'file' | 'folder' | 'blocked';
  readonly label?: string;
}

/** The most files with a button each; more are many. */
export const FILES_FEW = 4;
/** The most files [open all] opens; above it only their folder is offered. */
export const FILES_ALL = 12;
/** The most references an item keeps, the longest label, and the most folder buttons (scripts/src/files.sh). */
const FILES_MAX = 40;
const LABEL_MAX = 24;
const FOLDERS_MAX = 3;

const ABSOLUTE = /^(?:\/|[A-Za-z]:[\\/])/;
// eslint-disable-next-line no-control-regex
const CONTROL = /[\u0000-\u001f\u007f-\u009f]/;

/** Words of an agent as a button shows them: no control or direction characters, no brackets, one line. */
const word = (s: string): string => {
  const t = cleanText(s).replace(/[\n[\]]/g, '').trim();
  return t.length > LABEL_MAX ? `${t.slice(0, LABEL_MAX - 1).trimEnd()}…` : t;
};

/** An option as a button shows it once scripts/src/files.sh file_ref kept it as a label: the same steps, 24 characters. */
const asLabel = (option: string): string =>
  word(Array.from(option.replace(/[\p{Cc}\p{Cf}[\]]/gu, '').replace(/\s+/g, ' ').replace(/^ /, '')).slice(0, LABEL_MAX).join('').replace(/ $/, ''));

/** The references of raw view or session data: a bad entry is dropped; undefined when none is left. */
export function toFiles(raw: unknown): readonly FileRef[] | undefined {
  if (!Array.isArray(raw)) return undefined;
  const out: FileRef[] = [];
  for (const r of raw as readonly unknown[]) {
    if (typeof r !== 'object' || r === null) continue;
    const {path, kind, label} = r as Readonly<Record<string, unknown>>;
    if (typeof path !== 'string' || !ABSOLUTE.test(path) || CONTROL.test(path)) continue;
    const l = typeof label === 'string' ? word(label) : '';
    out.push({path, kind: kind === 'folder' || kind === 'blocked' ? kind : 'file', ...(l ? {label: l} : {})});
    if (out.length === FILES_MAX) break;
  }
  return out.length ? out : undefined;
}

const separator = (path: string): string => (path.startsWith('/') ? '/' : path.includes('\\') ? '\\' : '/');

/** The folder a path is in ("/a" for "/a/b"; a root is its own). */
export function parentOf(path: string): string {
  const sep = separator(path);
  const p = path.length > 1 && path.endsWith(sep) ? path.slice(0, -1) : path;
  const at = p.lastIndexOf(sep);
  return at > 0 ? (/^[A-Za-z]:$/.test(p.slice(0, at)) ? p.slice(0, at + 1) : p.slice(0, at)) : p.slice(0, at + 1) || p;
}

const isRoot = (path: string): boolean => path === '/' || /^[A-Za-z]:[\\/]?$/.test(path);

const baseName = (path: string): string => word(path.split(separator(path)).filter(Boolean).at(-1) ?? path) || 'file';

/** The folder that holds every one of these folders, or null when only a root does. */
function commonFolder(dirs: readonly string[]): string | null {
  let top = dirs[0] ?? '';
  while (top && !isRoot(top) && !dirs.every((d) => d === top || d.startsWith(top + separator(top)))) top = parentOf(top);
  return top && !isRoot(top) ? top : null;
}

const openButton = (text: string, paths: readonly string[]): Button => ({text, intent: {type: 'openFiles', paths}});

/** What opens for a reference: the path itself, or the folder of a file that never opens. */
const target = (f: FileRef): string => (f.kind === 'blocked' ? parentOf(f.path) : f.path);

/** An answer option and the button of its file; lead '' for an ask that recorded no options; no button: the option has no file. */
export interface OptionFile {
  readonly lead: string;
  readonly button?: Button;
}

export interface FileButtons {
  readonly options: readonly OptionFile[];
  readonly others: readonly Button[];
}

/** The open buttons of an item's references: one per answer option that has a file, then those of the other files. */
export function fileButtons(files: readonly FileRef[], options: readonly string[]): FileButtons {
  const used = new Set<FileRef>();
  const optionButton = (f: FileRef, name: string): Button => {
    used.add(f);
    return openButton(f.kind === 'blocked' ? `[open folder of ${name}]` : `[open ${name}]`, [target(f)]);
  };
  const same = (l: string | undefined, text: string): boolean => l !== undefined && l.toLowerCase() === text.toLowerCase();
  let byOption: OptionFile[];
  if (options.length) {
    byOption = options.map((option, i): OptionFile => {
      const letter = String.fromCharCode(65 + i);
      const lead = `${letter}. ${option}`;
      const label = asLabel(option);
      // options with one label share their files in order, when there is one for each; their letter names them
      const twins = options.filter((o) => same(asLabel(o), label)).length;
      const own = files.filter((f) => same(f.label, label));
      const free = own.length >= twins ? own.find((f) => !used.has(f)) : undefined;
      if (free) return {lead, button: optionButton(free, twins > 1 ? `option ${letter}` : word(option))};
      const nth = files.find((f) => !used.has(f) && (same(f.label, `option ${letter}`) || same(f.label, letter)));
      return nth ? {lead, button: optionButton(nth, `option ${letter}`)} : {lead};
    });
    if (!used.size) byOption = [];
  } else {
    byOption = files.filter((f) => /^option [a-z0-9]$/i.test(f.label ?? '')).map((f) => ({lead: '', button: optionButton(f, f.label ?? '')}));
  }
  return {options: byOption, others: otherButtons(files.filter((f) => !used.has(f)), used.size > 0)};
}

function otherButtons(files: readonly FileRef[], beside: boolean): Button[] {
  const plain = files.filter((f) => f.kind === 'file');
  const folders = files.filter((f) => f.kind === 'folder');
  const blocked = files.filter((f) => f.kind === 'blocked');
  const out: Button[] = [];
  const many = plain.length > FILES_FEW;
  if (many) {
    if (plain.length <= FILES_ALL) out.push(openButton('[open all]', plain.map((f) => f.path)));
  } else {
    for (const f of plain) out.push(openButton(files.length === 1 && !beside ? '[open]' : `[open ${f.label ?? baseName(f.path)}]`, [f.path]));
  }
  // the folders: those named, those of files that never open, and that of the files when they share it (many: each one)
  const names = new Map<string, string>();
  for (const f of folders) names.set(f.path, f.label ?? baseName(f.path));
  const implied = [...new Set(plain.map((f) => parentOf(f.path)))];
  const also = [...blocked.map((f) => parentOf(f.path)), ...(many || (plain.length > 1 && implied.length === 1) ? implied : [])];
  for (const d of also) if (!names.has(d)) names.set(d, baseName(d));
  let dirs = [...names.keys()];
  if (dirs.length > FOLDERS_MAX) {
    const top = commonFolder(dirs);
    dirs = top ? [top] : dirs.slice(0, FOLDERS_MAX);
  }
  for (const d of dirs) out.push(openButton(dirs.length === 1 ? '[open folder]' : `[open folder ${names.get(d) ?? baseName(d)}]`, [d]));
  return out;
}

/** Every button of an item as one list (the O key's popup, the card), the options first. */
export function fileButtonList(files: readonly FileRef[] | undefined, options: readonly string[] | undefined): Button[] {
  if (!files?.length) return [];
  const b = fileButtons(files, options ?? []);
  return [...b.options.flatMap((o) => (o.button ? [o.button] : [])), ...b.others];
}

/** The most files of the answer popup a key opens (Alt+1 to Alt+9). */
export const ANSWER_FILE_KEYS = 9;

/** What a click on one file of the answer popup opens: the path itself, or the folder of a file that never opens (the card's rule). */
export const fileTarget = (f: FileRef): string => target(f);

/** A path in at most `width` columns: a long one keeps its end (the file name) after …; the click still opens the full path. */
export function shortPath(path: string, width: number): string {
  if (path.length <= width) return path;
  return width <= 1 ? '…' : `…${path.slice(path.length - (width - 1))}`;
}
