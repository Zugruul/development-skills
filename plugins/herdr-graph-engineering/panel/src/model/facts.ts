// The GitHub facts age for the status line. The panel calls no gh: the engine
// copies the facts cache (gh-facts.json) into each view.json entry's `gh`
// block, and `r` asks the engine loop for a new fetch (`ghfacts.sh request`).

import {duration} from './derive.js';
import type {Lane} from './types.js';

/**
 * "facts 3m": the age of the newest fetch over all lanes. Adds "(stale)" when a
 * repository's facts are stale, and "(GitHub backoff)" while a backoff has not ended.
 */
export function factsStatus(lanes: readonly Lane[], now: string): string {
  let newest: string | null = null;
  let stale = false;
  let backoff = false;
  for (const lane of lanes) {
    const gh = lane.gh;
    if (!gh) continue;
    if (gh.fetched_at && (newest === null || Date.parse(gh.fetched_at) > Date.parse(newest))) newest = gh.fetched_at;
    if (gh.stale_since) stale = true;
    if (gh.backoff_until && Date.parse(gh.backoff_until) > Date.parse(now)) backoff = true;
  }
  if (newest === null) return 'facts: none yet';
  const age = duration(newest, now) || '0m';
  const notes = [stale ? '(stale)' : '', backoff ? '(GitHub backoff)' : ''].filter((n) => n !== '');
  return ['facts', age, ...notes].join(' ');
}
