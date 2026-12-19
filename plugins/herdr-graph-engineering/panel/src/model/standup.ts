// The standup tab's data (tab 6): a lane's standup timeline as view.json gives it (lane.sh standup,
// scripts/src/standup.sh), the A and B split, the tab's badge and what a click on an entry's box asks.
// Data only (panel/module-kinds.txt): no terminal cells; model/standup-cells.ts draws it.

import {laneKey} from './derive.js';
import {openFirst} from './epics.js';
import type {Lane, Standup, StandupEntry} from './types.js';

export const NO_STANDUP: Standup = {entries: [], in_progress: null, shared: null, unshared: 0};

/** The lane's timeline, or an empty one (an older view, a lane with none). */
export function standupOf(lane: Lane): Standup {
  return lane.standup ?? NO_STANDUP;
}

/** Shared: the entry is at or before the marker (the marker covers it and every older entry). */
export function isShared(s: Standup, e: StandupEntry): boolean {
  return s.shared !== null && e.id <= s.shared;
}

/**
 * The entries a standup tells: B, every entry after the shared marker, or A, every entry when the
 * lane was never shared. Oldest first, as the lane file keeps them.
 */
export function unsharedEntries(lane: Lane): {readonly mode: 'A' | 'B'; readonly entries: readonly StandupEntry[]} {
  const s = standupOf(lane);
  const live = s.entries.filter((e) => !isExcluded(e));
  if (s.shared === null) return {mode: 'A', entries: live};
  return {mode: 'B', entries: live.filter((e) => !isShared(s, e))};
}

/** Excluded: the user left the entry out of the standup (lane.sh standup exclude); it stays, dimmed. */
export function isExcluded(e: StandupEntry): boolean {
  return e.excluded === true;
}

/** The tab's badge: the entries after the marker (every entry when none); counted from the entries. */
export function standupBadge(lane: Lane | null): number {
  return lane ? unsharedEntries(lane).entries.length : 0;
}

/** The pinned first line's text: the In progress line, or null when the lane has none. */
export function pinnedLine(lane: Lane): string | null {
  const p = standupOf(lane).in_progress;
  return p && p.text.trim() !== '' ? p.text : null;
}

/** What a click on an entry's box writes: lane.sh standup mark --id E, or lane.sh standup unmark. */
export type MarkWrite = {readonly action: 'mark'; readonly id: number} | {readonly action: 'unmark'};

/**
 * A click on [ ] marks the entry shared (it and every older one); a click on a checked entry moves
 * the marker back to the entry before it, or unmarks when it is the first. Null: no such entry.
 */
export function markWrite(lane: Lane, id: number): MarkWrite | null {
  const s = standupOf(lane);
  const i = s.entries.findIndex((e) => e.id === id);
  const entry = s.entries[i];
  if (!entry) return null;
  if (!isShared(s, entry)) return {action: 'mark', id};
  const before = s.entries[i - 1];
  return before ? {action: 'mark', id: before.id} : {action: 'unmark'};
}

/** The prefix of a lane's standup write targets (state/update.ts effectTarget): one write per lane at a time. */
export function standupTargetPrefix(lane: Lane): string {
  return `standup:${laneKey(lane)}:`;
}

/** The panel's own record of its last writes per lane (laneKey → the marker it wrote, the entries it
 * excluded or included, and when): shown until view.json agrees, so the boxes, toggles, the badge and A
 * or B follow a click at once, and a second click reads what it set (not the view's old data). shared
 * undefined: no marker write. In memory only. */
export interface StandupOverride {
  readonly shared?: number | null;
  readonly excluded?: ReadonlyMap<number, boolean>;
  readonly at: number;
}
export type StandupShared = ReadonlyMap<string, StandupOverride>;

/** How long a write the view never agrees with stays shown (as model/addressed.ts). */
export const STANDUP_SHARED_TIMEOUT_MS = 10 * 60_000;

/** The marker after a write: the entry it marks, or null for unmark. */
export function sharedAfter(write: MarkWrite): number | null {
  return write.action === 'mark' ? write.id : null;
}

/** The record with a marker write (now). */
export function withMarkerWrite(map: StandupShared, key: string, shared: number | null, at: number): StandupShared {
  return new Map(map).set(key, {...map.get(key), shared, at});
}

/** The record with an exclude (true) or include (false) write of entry `id` (now). */
export function withExcludeWrite(map: StandupShared, key: string, id: number, excluded: boolean, at: number): StandupShared {
  const o = map.get(key);
  return new Map(map).set(key, {...o, excluded: new Map(o?.excluded).set(id, excluded), at});
}

/** The record without a failed write: the marker (id undefined) or entry `id`'s exclusion. */
export function withoutWrite(map: StandupShared, key: string, id?: number): StandupShared {
  const o = map.get(key);
  if (!o) return map;
  const excluded = new Map(o.excluded);
  if (id !== undefined) excluded.delete(id);
  const next: StandupOverride = {at: o.at, ...(id === undefined || o.shared === undefined ? {} : {shared: o.shared}), ...(excluded.size ? {excluded} : {})};
  const m = new Map(map);
  if (next.shared === undefined && !next.excluded) m.delete(key); else m.set(key, next);
  return m;
}

/** The lane with marker `shared`, its unshared count recomputed. */
export function withShared(lane: Lane, shared: number | null): Lane {
  return recount({...lane, standup: {...standupOf(lane), shared}});
}

function recount(lane: Lane): Lane {
  const s = standupOf(lane);
  const unshared = s.entries.filter((e) => !isExcluded(e) && (s.shared === null || e.id > s.shared)).length;
  return {...lane, standup: {...s, unshared}};
}

/** Whether the view already shows every write of the record. */
function agrees(l: Lane, o: StandupOverride): boolean {
  const s = standupOf(l);
  if (o.shared !== undefined && (s.shared ?? null) !== o.shared) return false;
  for (const [id, v] of o.excluded ?? []) {
    const e = s.entries.find((x) => x.id === id);
    if (e && isExcluded(e) !== v) return false;
  }
  return true;
}

function applied(l: Lane, o: StandupOverride): Lane {
  const s = standupOf(l);
  const shared = o.shared === undefined ? s.shared : o.shared;
  const entries = o.excluded?.size
    ? s.entries.map((e) => {
        const v = o.excluded?.get(e.id);
        if (v === undefined || isExcluded(e) === v) return e;
        if (v) return {...e, excluded: true};
        const {excluded: _x, ...rest} = e;
        return rest;
      })
    : s.entries;
  return recount({...l, standup: {...s, shared, entries}});
}

/** The snapshot as shown: each lane with the panel's own writes while the view has not caught up. */
export function applyStandupShared<T extends {readonly lanes: readonly Lane[]}>(snap: T, map: StandupShared, now = Date.now()): T {
  if (!map.size) return snap;
  let changed = false;
  const lanes = snap.lanes.map((l) => {
    const o = map.get(laneKey(l));
    if (!o || now - o.at >= STANDUP_SHARED_TIMEOUT_MS || agrees(l, o)) return l;
    changed = true;
    return applied(l, o);
  });
  return changed ? {...snap, lanes} : snap;
}

/** Only the writes the view does not show yet (a lane gone, or past the timeout, is dropped). */
export function reconcileStandupShared(map: StandupShared, snap: {readonly lanes: readonly Lane[]}, now = Date.now()): StandupShared {
  if (!map.size) return map;
  const byKey = openFirst(snap.lanes);
  const kept = new Map([...map].filter(([k, o]) => {
    const l = byKey.get(k);
    return l !== undefined && now - o.at < STANDUP_SHARED_TIMEOUT_MS && !agrees(l, o);
  }));
  return kept.size === map.size ? map : kept;
}

/** The newest entry of a lane's standup: where [share all] puts the marker (as the [ ] click on it); null with no entry. */
export function newestEntry(lane: Lane): number | null {
  const ids = standupOf(lane).entries.map((e) => e.id);
  return ids.length ? Math.max(...ids) : null;
}

/** Whether [share all] has something to share: an entry (not excluded) the marker does not cover yet. */
export function canShareAll(lane: Lane): boolean {
  return standupBadge(lane) > 0;
}
