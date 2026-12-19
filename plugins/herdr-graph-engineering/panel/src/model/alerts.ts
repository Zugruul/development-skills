// Things the user must see whatever else the footer says: a view file that is
// missing or bad, the GitHub facts stale line, and lanes that need the user but the filter hides. They get
// their own footer lines, so no action message, filter text or popup can
// cover them. Pure: the same snapshot and rows give the same alerts.

import {laneMatches, type Row} from './row-model.js';
import type {Lane, ViewSnapshot} from './types.js';

/** At most this many alert lines; more fold into the last one. */
export const MAX_ALERT_LINES = 3;

/**
 * `filter` is the list filter: with NEEDS YOU folded, the rows hold no item, so the hidden ones are counted from it.
 * `shows`: the epics screen with a filter, where the rows of control do not show: whether a lane passes that filter.
 */
export function alertsFor(snap: ViewSnapshot, rows: readonly Row[], filter = '', shows?: (l: Lane) => boolean): string[] {
  const alerts: string[] = [...(snap.problems ?? [])];
  if (snap.ghStale) alerts.push(snap.ghStale);
  const shownNeeds = new Set(rows.flatMap((r) => (r.kind === 'lane' && r.lane.section === 'needs' ? [r.key] : [])));
  const hiddenLanes = snap.lanes.filter((l) => l.section === 'needs' && !shownNeeds.has(`${l.root}#${l.lane}`)).length;
  const shownOrch = new Set(rows.flatMap((r) => (r.kind === 'title' && r.dismiss.kind === 'orch' ? [r.id] : [])));
  const hiddenOrch = snap.needs.filter((n) => !shownOrch.has(`O${n.session}:${n.id}`)).length;
  // NEEDS YOU folded under the next move card: the card holds the items that match the filter (model/next-move.ts
  // moves); hidden are the NEEDS YOU lanes that do not match, and every orchestrator need while a filter is set
  const folded = shows !== undefined || rows.some((r) => r.kind === 'header' && r.needs === 'folded');
  const hidden = folded
    ? snap.lanes.filter((l) => l.section === 'needs' && !(shows ? shows(l) : laneMatches(l, filter))).length + (filter ? snap.needs.length : 0)
    : hiddenLanes + hiddenOrch;
  if (hidden > 0) alerts.push(`${hidden} that need you hidden by the filter (Esc clears it)`);
  return alerts;
}

/** The alert lines to draw: all of them, or the first ones and "+ n more". */
export function alertLines(alerts: readonly string[]): string[] {
  if (alerts.length <= MAX_ALERT_LINES) return [...alerts];
  const head = alerts.slice(0, MAX_ALERT_LINES - 1);
  return [...head, `+ ${alerts.length - head.length} more problems`];
}
