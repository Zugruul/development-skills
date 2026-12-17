// The GitHub facts stale line, from the per-user status.json of the facts
// fetcher (ghfacts.sh). The same text as `ghfacts.sh stale-line`, made here so
// the panel spawns nothing for it. Shown as an alert line, never the message line.

const isObject = (v: unknown): v is Record<string, unknown> => typeof v === 'object' && v !== null && !Array.isArray(v);

/** The local "HH:MM" of an ISO time, or "?" when there is none. */
function hm(value: unknown): string {
  if (typeof value !== 'string' || value === '') return '?';
  const t = new Date(value);
  if (Number.isNaN(t.getTime())) return '?';
  return `${String(t.getHours()).padStart(2, '0')}:${String(t.getMinutes()).padStart(2, '0')}`;
}

/** The stale facts as the panel shows them: the footer line, the text of the NEEDS YOU item, and since when (ISO). */
export interface GhStale {
  readonly since: string;
  readonly line: string;
  readonly text: string;
}

/** The stale facts of status.json, or null while the facts are fresh. */
export function ghStaleOf(status: unknown): GhStale | null {
  if (!isObject(status)) return null;
  const since = status['stale_since'];
  if (typeof since !== 'string' || since === '') return null;
  const error = typeof status['error'] === 'string' && status['error'] !== '' ? status['error'] : 'error';
  const kind = status['kind'];
  const why = kind === 'ratelimit' ? 'rate limited' : kind === 'network' ? 'network error' : error;
  const next = hm(status['backoff_until']);
  return {
    since,
    line: `GitHub facts stale since ${hm(since)} (${why}; next try ${next})`,
    text: `GitHub could not be read since ${hm(since)}: ${(why.trim().split(/[.!?]\s/)[0] ?? '').replace(/[.!?]+$/, '')}. No lane merges on stale facts. ${next === '?' ? 'The engine tries again by itself.' : `The next try is at ${next}.`}`,
  };
}

/** "GitHub facts stale since HH:MM (why; next try HH:MM)" while stale, else "". */
export function staleLine(status: unknown): string {
  return ghStaleOf(status)?.line ?? '';
}
