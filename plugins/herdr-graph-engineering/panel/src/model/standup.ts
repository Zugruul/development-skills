// The standup tab's data (tab 6): a lane's standup timeline as view.json gives it (lane.sh standup,
// scripts/src/standup.sh), the A and B split, the tab's badge and what a click on an entry's box asks.
// Data only (panel/module-kinds.txt): no terminal cells; model/standup-cells.ts draws it.

import {laneKey} from './derive.js';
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
  if (s.shared === null) return {mode: 'A', entries: s.entries};
  return {mode: 'B', entries: s.entries.filter((e) => !isShared(s, e))};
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

/** The panel's own record of its last marker write per lane (laneKey → the marker it wrote, and when):
 * shown until view.json agrees, so the box, the badge and A or B follow a click at once, and a second
 * click reads the marker it set (not the view's old one). In memory only. */
export type StandupShared = ReadonlyMap<string, {readonly shared: number | null; readonly at: number}>;

/** How long a write the view never agrees with stays shown (as model/addressed.ts). */
export const STANDUP_SHARED_TIMEOUT_MS = 10 * 60_000;

/** The marker after a write: the entry it marks, or null for unmark. */
export function sharedAfter(write: MarkWrite): number | null {
  return write.action === 'mark' ? write.id : null;
}

/** The lane with marker `shared`, its unshared count recomputed. */
export function withShared(lane: Lane, shared: number | null): Lane {
  const s = standupOf(lane);
  const unshared = shared === null ? s.entries.length : s.entries.filter((e) => e.id > shared).length;
  return {...lane, standup: {...s, shared, unshared}};
}

/** The snapshot as shown: each lane with the panel's own marker while the view has not caught up. */
export function applyStandupShared<T extends {readonly lanes: readonly Lane[]}>(snap: T, map: StandupShared, now = Date.now()): T {
  if (!map.size) return snap;
  let changed = false;
  const lanes = snap.lanes.map((l) => {
    const o = map.get(laneKey(l));
    if (!o || now - o.at >= STANDUP_SHARED_TIMEOUT_MS || (standupOf(l).shared ?? null) === o.shared) return l;
    changed = true;
    return withShared(l, o.shared);
  });
  return changed ? {...snap, lanes} : snap;
}

/** Only the writes the view does not show yet (a lane gone, or past the timeout, is dropped). */
export function reconcileStandupShared(map: StandupShared, snap: {readonly lanes: readonly Lane[]}, now = Date.now()): StandupShared {
  if (!map.size) return map;
  const byKey = new Map(snap.lanes.map((l) => [laneKey(l), l]));
  const kept = new Map([...map].filter(([k, o]) => {
    const l = byKey.get(k);
    return l !== undefined && now - o.at < STANDUP_SHARED_TIMEOUT_MS && (standupOf(l).shared ?? null) !== o.shared;
  }));
  return kept.size === map.size ? map : kept;
}
