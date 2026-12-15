// The links of the next move card's Reason (model/reason.ts): which of its references exist, and the file URL
// of each. Run once per new snapshot, outside the render path, as real-paths.ts. Only a regular file or a
// folder gets a link. A path comes from an agent, so it is data: it is never part of a shell string (wslpath
// gets it as one argument), and its URL is escaped.

import {execFileSync} from 'node:child_process';
import {existsSync, readFileSync, realpathSync, statSync} from 'node:fs';
import {join} from 'node:path';
import {pathToFileURL} from 'node:url';
import {winFileUrl} from '../model/monitor.js';
import {moves} from '../model/next-move.js';
import {reasonOf, type ReasonLink} from '../model/reason.js';
import type {ViewSnapshot} from '../model/types.js';
import {isWindowsForm} from '../platform/paths.js';

let wsl: boolean | null = null;
function onWsl(): boolean {
  if (wsl === null) {
    try {
      wsl = Boolean(process.env['WSL_DISTRO_NAME']) || /microsoft/i.test(readFileSync('/proc/version', 'utf8'));
    } catch {
      wsl = false;
    }
  }
  return wsl;
}

/** On WSL the Windows form of a path (as src/view.sh win_path); '' elsewhere or when wslpath fails. */
export function wslWinPath(path: string): string {
  if (!onWsl()) return '';
  try {
    return execFileSync('wslpath', ['-w', path], {encoding: 'utf8', timeout: 2000, stdio: ['ignore', 'pipe', 'ignore']}).trim();
  } catch {
    return '';
  }
}

/** The file URL of a path: its Windows form on WSL (so a Windows terminal opens it), else the path's own. */
export function fileUrl(path: string, win: string): string {
  return winFileUrl(win || (isWindowsForm(path) ? path : '')) || pathToFileURL(path).href;
}

// What a terminal may open by itself from its link: documents and pictures, which no system runs, and a folder
// that is no package (an entry Contents makes it one, as in scripts/open-files.sh). Any other file has no terminal link: a click on it goes through open-files.sh, which checks it.
const SAFE = /\.(?:md|markdown|txt|log|json|jsonl|yaml|yml|csv|pdf|html?|png|jpe?g|gif|webp|svg)$/i;
const terminalMay = (path: string, folder: boolean): boolean => {
  const name = path.split(/[\\/]/).filter(Boolean).at(-1) ?? '';
  return folder ? !name.includes('.') : SAFE.test(name);
};

/** Each reference of the snapshot's moves that exists, with its link. `prev`: the last result, so wslpath runs once per path. */
export function resolveReasonLinks(snap: ViewSnapshot, prev: ReadonlyMap<string, ReasonLink> = new Map(), winPath: (path: string) => string = wslWinPath): Map<string, ReasonLink> {
  const out = new Map<string, ReasonLink>();
  for (const path of new Set(moves(snap, '').flatMap((m) => reasonOf(m).refs))) {
    try {
      // a symbolic link is judged by its own name and by the name of what it opens
      const real = realpathSync(path);
      const st = statSync(real);
      const folder = st.isDirectory();
      const may = terminalMay(path, folder) && terminalMay(real, folder) && !(folder && existsSync(join(real, 'Contents')));
      if (st.isFile() || folder) out.set(path, {url: may ? prev.get(path)?.url || fileUrl(path, winPath(path)) : '', folder});
    } catch {
      // gone, or no access: no link
    }
  }
  return out;
}
