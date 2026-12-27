// D7 of panel-ux PR 6: the graph tab's remembered view (map or time) and the map layout
// (auto, tall or wide), kept across panel restarts in
// ${XDG_STATE_HOME:-~/.local/state}/herdr-graph/panel-ui.json as
// {"graph_view": "map", "map_layout": "auto"}, with the top tab (screen) and the collapsed standup
// days and repositories (standup_collapsed, at most 100 fold ids), the folds of the epics screen
// (epics_folds, at most 100 ids), the settings of the epics screen (epics_config: hidden states,
// columns that are off, the order; model/epics-config.ts), and the Look (look: a drawing style per
// chart kind, model/look.ts) and the owner filter of each ingest board (board_owner: lane key -> owner,
// model/ingest-board.ts), and the folds of the NEEDS YOU and the SERVERS section (needs_open, servers_open). Read once at start with the bounded reader;
// the dismissed panel alerts (dismissed_alerts: alert key -> the occurrence dismissed) are also read when the
// file changes (source/live-source.ts). It is written only when the user changes one (t or a click), atomically (a temporary file in the
// same folder, then a rename), never on a poll. A write keeps the other key of the file.
// A missing, broken or unknown value means "map" and "auto": the file is never needed to draw.

import {existsSync, mkdirSync, readFileSync, renameSync, rmSync, writeFileSync} from 'node:fs';
import {homedir} from 'node:os';
import {dirname, join} from 'node:path';
import {NO_FILE, readBounded, readBoundedSync, type Bounded} from './bounded-read.js';
import {epicsConfigOf, type EpicsConfig} from '../model/epics-config.js';
import {parseLook, type Look} from '../model/look.js';
import type {AlertRef, Screen} from '../model/types.js';

export type SavedView = 'map' | 'time';
/** The map's layout: auto picks tall or wide by the detail's width; tall and wide force one. */
export type MapLayout = 'auto' | 'tall' | 'wide';
export const MAP_LAYOUTS: readonly MapLayout[] = ['auto', 'tall', 'wide'];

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

/** The file as an object, or {} when it is missing, too big, broken or not an object. */
const readState = (path: string): Record<string, unknown> => stateOf(readBoundedSync(path, STATE_MAX));
const STATE_MAX = 16384;

function stateOf(r: Bounded): Record<string, unknown> {
  if (!r.ok || r.cut) return {};
  try {
    const v: unknown = JSON.parse(r.text);
    return typeof v === 'object' && v !== null && !Array.isArray(v) ? (v as Record<string, unknown>) : {};
  } catch {
    return {};
  }
}

/** The saved view, or "map" when the file is missing, too big, broken or names anything else. */
export function readGraphView(path: string): SavedView {
  return readState(path)['graph_view'] === 'time' ? 'time' : 'map';
}

/** The saved map layout, or "auto" when the file is missing, too big, broken or names anything else. */
export function readMapLayout(path: string): MapLayout {
  const v = readState(path)['map_layout'];
  return v === 'tall' || v === 'wide' ? v : 'auto';
}

/** The saved top tab, or "control" when the file is missing, too big, broken or names anything else. */
export function readScreen(path: string): Screen {
  const v = readState(path)['screen'];
  return v === 'standup' || v === 'epics' ? v : 'control';
}

/** At most this many fold ids are kept: the file stays far under the 16 KiB the reader takes. */
const MAX_FOLDS = 100;
/** At most this many dismissed alerts are kept: one per alert key. */
const MAX_ALERTS = 20;

/** The saved collapsed standup days and repositories (fold ids, model/standup-summary.ts standupItems); none when the file is missing, too big, broken or holds anything else. */
export function readStandupFolds(path: string): Set<string> {
  const v = readState(path)['standup_collapsed'];
  return new Set(Array.isArray(v) ? v.filter((x): x is string => typeof x === 'string' && x.length > 0 && x.length <= 120).slice(0, MAX_FOLDS) : []);
}

/** The fold ids that are kept: the newest ones, each at most 120 characters. */
const epicFolds = (v: readonly unknown[]): string[] => v.filter((x): x is string => typeof x === 'string' && x.length > 0 && x.length <= 120).slice(-MAX_FOLDS);

/** The saved folds of the epics screen (model/epics.ts EpicFolds); none when the file is missing, too big, broken or holds anything else. */
export function readEpicsFolds(path: string): Set<string> {
  const v = readState(path)['epics_folds'];
  return new Set(Array.isArray(v) ? epicFolds(v) : []);
}

/** The saved settings of the epics screen (model/epics-config.ts): the states that hide, the columns that are off, the order; the default when the file is missing, broken or holds anything else. */
export function readEpicsConfig(path: string): EpicsConfig {
  return epicsConfigOf(readState(path)['epics_config']);
}

/** The saved NEEDS YOU fold: true when the user opened the section; false (folded under the next move card) when the file is missing, broken or holds anything else. */
export function readNeedsOpen(path: string): boolean {
  return readState(path)['needs_open'] === true;
}

/** The saved SERVERS fold: false when the user folded the section; true (open) when the file is missing, broken or holds anything else. */
export function readServersOpen(path: string): boolean {
  return readState(path)['servers_open'] !== false;
}

/** The dismissed panel alerts, alert key -> its occurrence; none when the file is missing, broken or holds anything else. */
export function readDismissedAlerts(path: string): Readonly<Record<string, string>> {
  return dismissedOf(readState(path));
}

/** The same without waiting on the main thread (the poll of source/live-source.ts); null when the file is there and could not be read. */
export async function pollDismissedAlerts(path: string): Promise<Readonly<Record<string, string>> | null> {
  const r = await readBounded(path, STATE_MAX);
  return r.ok || r.reason === NO_FILE ? dismissedOf(stateOf(r)) : null;
}

function dismissedOf(state: Record<string, unknown>): Readonly<Record<string, string>> {
  const v = state['dismissed_alerts'];
  if (typeof v !== 'object' || v === null || Array.isArray(v)) return {};
  return Object.fromEntries(Object.entries(v).filter((e): e is [string, string] => typeof e[1] === 'string').slice(0, MAX_ALERTS));
}

/** The saved Look (model/look.ts): each kind's known style, else today for that kind; today's look when the file is missing, too big or broken. */
export function readLook(path: string): Look {
  return parseLook(readState(path)['look']);
}

/** At most this many owner choices of ingest boards are kept: one per lane key. */
const MAX_OWNERS = 50;

/** The saved owner choices of the ingest boards, lane key -> owner (model/ingest-board.ts BoardUi.owners); none when the file is missing, broken or holds anything else. */
export function readBoardOwners(path: string): Readonly<Record<string, string>> {
  const v = readState(path)['board_owner'];
  if (typeof v !== 'object' || v === null || Array.isArray(v)) return {};
  return Object.fromEntries(Object.entries(v).filter((e): e is [string, string] => typeof e[1] === 'string' && e[1] !== '' && e[0].length <= 600).slice(-MAX_OWNERS));
}

/** Writes the owner choice of one lane's board and keeps every other key. */
export function writeBoardOwner(path: string, key: string, owner: string): void {
  const owners = {...readBoardOwners(path)};
  delete owners[key];
  writeState(path, {graph_view: readGraphView(path), map_layout: readMapLayout(path), board_owner: Object.fromEntries(Object.entries({...owners, [key]: owner}).slice(-MAX_OWNERS))});
}

/** Writes the keys atomically, with the saved screen, standup folds, look, NEEDS YOU and SERVERS folds and dismissed alerts kept; throws on a failure (the caller says so once in the footer). */
function writeState(path: string, state: {graph_view: SavedView; map_layout: MapLayout; screen?: Screen; standup_collapsed?: readonly string[]; epics_folds?: readonly string[]; epics_config?: EpicsConfig; look?: Look; needs_open?: boolean; servers_open?: boolean; dismissed_alerts?: Readonly<Record<string, string>>; board_owner?: Readonly<Record<string, string>>}): void {
  mkdirSync(dirname(path), {recursive: true});
  const tmp = `${path}.${process.pid}.tmp`;
  // the screen key only once it was chosen (the file of an older panel stays as it was)
  const screen = state.screen ?? (['control', 'epics', 'standup'].includes(String(readState(path)['screen'])) ? readScreen(path) : undefined);
  // the standup folds only once one was made; every other write keeps them
  const folds = state.standup_collapsed ?? (Array.isArray(readState(path)['standup_collapsed']) ? [...readStandupFolds(path)] : undefined);
  const epics = state.epics_folds ?? (Array.isArray(readState(path)['epics_folds']) ? [...readEpicsFolds(path)] : undefined);
  // the settings of the epics screen only once they were set; every other write keeps them
  const epicsConfig = state.epics_config ?? (readState(path)['epics_config'] !== undefined ? readEpicsConfig(path) : undefined);
  // the look and the folds of NEEDS YOU and SERVERS only once each was set; every other write keeps them
  const look = state.look ?? (readState(path)['look'] !== undefined ? readLook(path) : undefined);
  const needsOpen = state.needs_open ?? (typeof readState(path)['needs_open'] === 'boolean' ? readNeedsOpen(path) : undefined);
  const serversOpen = state.servers_open ?? (typeof readState(path)['servers_open'] === 'boolean' ? readServersOpen(path) : undefined);
  const alerts = state.dismissed_alerts ?? readDismissedAlerts(path);
  const owners = state.board_owner ?? readBoardOwners(path);
  const full = {graph_view: state.graph_view, map_layout: state.map_layout, ...(screen ? {screen} : {}), ...(needsOpen !== undefined ? {needs_open: needsOpen} : {}), ...(serversOpen !== undefined ? {servers_open: serversOpen} : {}),
    ...(folds ? {standup_collapsed: folds.filter((x) => x.length > 0 && x.length <= 120).slice(0, MAX_FOLDS)} : {}),
    ...(epics ? {epics_folds: epicFolds(epics)} : {}),
    ...(epicsConfig ? {epics_config: epicsConfigOf(epicsConfig)} : {}),
    ...(look ? {look} : {}), ...(Object.keys(alerts).length ? {dismissed_alerts: alerts} : {}), ...(Object.keys(owners).length ? {board_owner: owners} : {})};
  try {
    writeFileSync(tmp, `${JSON.stringify(full)}\n`, {mode: 0o600});
    renameSync(tmp, path);
  } catch (err) {
    rmSync(tmp, {force: true});
    throw err;
  }
}

/** Writes the view and keeps the saved map layout. */
export function writeGraphView(path: string, view: SavedView): void {
  writeState(path, {graph_view: view, map_layout: readMapLayout(path)});
}

/** Writes the map layout and keeps the saved view. */
export function writeMapLayout(path: string, layout: MapLayout): void {
  writeState(path, {graph_view: readGraphView(path), map_layout: layout});
}

/** Writes the top tab and keeps the saved view and map layout. */
export function writeScreen(path: string, screen: Screen): void {
  writeState(path, {graph_view: readGraphView(path), map_layout: readMapLayout(path), screen});
}

/** Writes the NEEDS YOU fold and keeps every other key. */
export function writeNeedsOpen(path: string, open: boolean): void {
  writeState(path, {graph_view: readGraphView(path), map_layout: readMapLayout(path), needs_open: open});
}

/** Writes the SERVERS fold and keeps every other key. */
export function writeServersOpen(path: string, open: boolean): void {
  writeState(path, {graph_view: readGraphView(path), map_layout: readMapLayout(path), servers_open: open});
}

/** Records the dismissed occurrence of a panel alert (it replaces the alert's earlier one) and keeps every other key. */
export function writeDismissedAlert(path: string, alert: AlertRef): void {
  writeState(path, {graph_view: readGraphView(path), map_layout: readMapLayout(path), dismissed_alerts: {...readDismissedAlerts(path), [alert.key]: alert.of}});
}

/** Writes the collapsed standup days and repositories and keeps the view, the map layout and the screen. */
export function writeStandupFolds(path: string, collapsed: readonly string[]): void {
  writeState(path, {graph_view: readGraphView(path), map_layout: readMapLayout(path), standup_collapsed: collapsed});
}

/** Writes the folds of the epics screen and keeps every other key. */
export function writeEpicsFolds(path: string, folds: readonly string[]): void {
  writeState(path, {graph_view: readGraphView(path), map_layout: readMapLayout(path), epics_folds: folds});
}

/** Writes the settings of the epics screen and keeps every other key. */
export function writeEpicsConfig(path: string, config: EpicsConfig): void {
  writeState(path, {graph_view: readGraphView(path), map_layout: readMapLayout(path), epics_config: config});
}

/** Writes the Look (the Look popup, on each change) and keeps the view, the map layout, the screen and the standup folds. */
export function writeLook(path: string, look: Look): void {
  writeState(path, {graph_view: readGraphView(path), map_layout: readMapLayout(path), look});
}
