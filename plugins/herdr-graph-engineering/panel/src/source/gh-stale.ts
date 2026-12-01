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

/** "GitHub facts stale since HH:MM (why; next try HH:MM)" while stale, else "". */
export function staleLine(status: unknown): string {
  if (!isObject(status)) return '';
  const since = status['stale_since'];
  if (typeof since !== 'string' || since === '') return '';
  const error = typeof status['error'] === 'string' && status['error'] !== '' ? status['error'] : 'error';
  const why = status['kind'] === 'ratelimit' ? 'rate limited' : error;
  return `GitHub facts stale since ${hm(since)} (${why}; next try ${hm(status['backoff_until'])})`;
}
