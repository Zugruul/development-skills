// The GitHub facts age for the status line. The panel calls no gh: the engine
// copies the state of the facts cache (gh-facts.json) into view-repos.json, the
// file source gives it to each lane as `gh`, and `r` asks the engine loop for a new fetch (`ghfacts.sh request`).

import {duration} from './derive.js';
import type {Lane} from './types.js';

/** A lane that wants no facts: done or closed. Its repository's cache can stay stale for good. */
const ended = (l: Lane): boolean => l.section === 'done' || l.section === 'closed' || (l.closed ?? null) !== null;

/** The repository's last path segment ("/work/example-app" gives "example-app"). */
const shortRepo = (repo: string): string => repo.replace(/[\\/]+$/, '').split(/[\\/]/).pop() || repo;

/**
 * "facts 3m": the age of the newest fetch over the open lanes. Adds "(stale: repo)" when an open
 * lane's repository has stale facts, and "(GitHub backoff)" while a backoff has not ended.
 * Done and closed lanes count for neither: no fetch clears a repository nobody wants facts for.
 */
export function factsStatus(lanes: readonly Lane[], now: string): string {
  let newest: string | null = null;
  const stale: string[] = [];
  let backoff = false;
  for (const lane of lanes) {
    const gh = lane.gh;
    if (!gh || ended(lane)) continue;
    if (gh.fetched_at && (newest === null || Date.parse(gh.fetched_at) > Date.parse(newest))) newest = gh.fetched_at;
    if (gh.stale_since) {
      const name = shortRepo(lane.repo);
      if (!stale.includes(name)) stale.push(name);
    }
    if (gh.backoff_until && Date.parse(gh.backoff_until) > Date.parse(now)) backoff = true;
  }
  if (newest === null) return 'facts: none yet';
  const age = duration(newest, now) || '0m';
  const notes = [stale.length > 0 ? `(stale: ${stale.join(', ')})` : '', backoff ? '(GitHub backoff)' : ''].filter((n) => n !== '');
  return ['facts', age, ...notes].join(' ');
}
