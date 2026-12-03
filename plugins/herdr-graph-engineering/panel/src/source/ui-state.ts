// D7 of panel-ux PR 6: the graph tab's remembered view (map or time), kept across panel
// restarts in ${XDG_STATE_HOME:-~/.local/state}/herdr-graph/panel-ui.json as
// {"graph_view": "map"}. Read once at start with the bounded reader; written only when t is
// pressed, atomically (a temporary file in the same folder, then a rename), never on a poll.
// A missing, broken or unknown file means "map": the file is never needed to draw.

import {existsSync, mkdirSync, readFileSync, renameSync, rmSync, writeFileSync} from 'node:fs';
import {homedir} from 'node:os';
import {dirname, join} from 'node:path';
import {readBoundedSync} from './bounded-read.js';

export type SavedView = 'map' | 'time';

/** The state file's path from the environment (XDG_STATE_HOME, else HOME/.local/state). */
export function uiStatePath(env: Readonly<Record<string, string | undefined>> = process.env): string {
  const base = env['XDG_STATE_HOME'] || join(env['HOME'] || homedir(), '.local', 'state');
  return join(base, 'herdr-graph', 'panel-ui.json');
}

/**
 * The storage epoch fence of scripts/src/epoch.sh (epoch_ok), for the one file the panel writes
 * itself: ${XDG_STATE_HOME}/herdr-graph/epoch absent, or "1", is epoch 1 (today); any other value,
 * or a file that cannot be read, is a later storage this panel does not know.
 */
export function epochOk(env: Readonly<Record<string, string | undefined>> = process.env): boolean {
  const file = join(dirname(uiStatePath(env)), 'epoch');
  if (!existsSync(file)) return true;
  try {
    return readFileSync(file, 'utf8').replace(/[ \t\r\n]/g, '') === '1';
  } catch {
    return false;
  }
}

/** The saved view, or "map" when the file is missing, too big, broken or names anything else. */
export function readGraphView(path: string): SavedView {
  const r = readBoundedSync(path, 4096);
  if (!r.ok || r.cut) return 'map';
  try {
    const v: unknown = JSON.parse(r.text);
    return typeof v === 'object' && v !== null && (v as Record<string, unknown>)['graph_view'] === 'time' ? 'time' : 'map';
  } catch {
    return 'map';
  }
}

/** Writes the view atomically; throws on a failure (the caller says so once in the footer). */
export function writeGraphView(path: string, view: SavedView): void {
  mkdirSync(dirname(path), {recursive: true});
  const tmp = `${path}.${process.pid}.tmp`;
  try {
    writeFileSync(tmp, `${JSON.stringify({graph_view: view})}\n`, {mode: 0o600});
    renameSync(tmp, path);
  } catch (err) {
    rmSync(tmp, {force: true});
    throw err;
  }
}
