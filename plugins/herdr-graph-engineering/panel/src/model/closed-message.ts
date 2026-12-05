// The CLOSED group's request to an orchestrator ("Closed lanes request v1", references/closing.md):
// a fixed set of short fields, no repository path, no lane name, no free text, so its size does
// not grow with the lanes. The snapshot hash names every CLOSED lane of the view at the second
// click; lane.sh clear-closed builds the same hash from the lane files and clears nothing when the
// two differ (tests/fixtures/closed-snapshot holds lines and their hash for both sides).

import {createHash} from 'node:crypto';
import type {Lane, RepoFacts} from './types.js';

export type ClosedRequest = 'remove-all' | 'remove-some' | 'configure';

/** A built message over this many bytes is a bug: it is not sent (the panel never cuts a message). */
export const MESSAGE_MAX = 2048;

/** Lines sorted by their UTF-8 bytes (LC_ALL=C sort), not by locale. */
export function sortBytes(lines: readonly string[]): string[] {
  return [...lines].sort((a, b) => Buffer.compare(Buffer.from(a, 'utf8'), Buffer.from(b, 'utf8')));
}

/** The canonical lines "<root>\t<lane>\t<close_id>" of every CLOSED lane, sorted bytewise. */
export function snapshotLines(lanes: readonly Lane[]): string[] {
  return sortBytes(lanes.filter((l) => l.section === 'closed').map((l) => `${l.root}\t${l.lane}\t${l.close_id ?? ''}`));
}

/** SHA-256 of the sorted lines, each with its newline, lower-case hex; the empty set: the hash of "". */
export function snapshotHash(sorted: readonly string[]): string {
  const h = createHash('sha256');
  for (const line of sorted) h.update(`${line}\n`, 'utf8');
  return h.digest('hex');
}

/** CLOSED lanes in view with no close id (the engine gives one each tick): no remove request then. */
export function missingCloseId(lanes: readonly Lane[]): number {
  return lanes.filter((l) => l.section === 'closed' && !l.close_id).length;
}

/**
 * The closed-keep values of the repositories in view: the smallest and largest, and the "keep N" hint
 * (the smallest number, else null). view-repos.json's repositories first (also those with no lane),
 * then the copy on the lanes of any other repository (an older engine).
 */
export function keepSeen(lanes: readonly Lane[], repos?: RepoFacts): {readonly smallest: string; readonly largest: string; readonly hint: string | null} {
  const byRoot = new Map<string, string>();
  for (const k of repos?.keeps ?? []) if (!byRoot.has(k.root)) byRoot.set(k.root, k.value);
  for (const l of lanes) if (!byRoot.has(l.root)) byRoot.set(l.root, l.closed_keep?.value ?? 'all');
  const values = [...byRoot.values()];
  const nums = values.filter((v) => /^[0-9]+$/.test(v)).map(Number);
  const min = nums.length ? String(Math.min(...nums)) : null;
  const largest = values.includes('all') || !nums.length ? 'all' : String(Math.max(...nums));
  return {smallest: min ?? 'all', largest, hint: min};
}

/** How many CLOSED lanes, in how many repositories. */
export function closedSummary(lanes: readonly Lane[]): {readonly lanes: number; readonly repos: number} {
  const closed = lanes.filter((l) => l.section === 'closed');
  return {lanes: closed.length, repos: new Set(closed.map((l) => l.root)).size};
}

/** What the status line says the request asks for. */
export function closedWhat(request: ClosedRequest, lanes: readonly Lane[], facts?: RepoFacts): string {
  const {lanes: n, repos} = closedSummary(lanes);
  if (request === 'configure') return `set the CLOSED limit (keep ${keepSeen(lanes, facts).hint ?? 'all'} now)`;
  return `remove ${request === 'remove-all' ? 'all' : 'some'} CLOSED lanes (${n} in ${repos} repositories)`;
}

/** The message: request, the click time (information only), the snapshot and the commands. */
export function closedMessage(request: ClosedRequest, at: string, lanes: readonly Lane[], facts?: RepoFacts): string {
  const hash = snapshotHash(snapshotLines(lanes));
  const {lanes: n, repos} = closedSummary(lanes);
  const keep = keepSeen(lanes, facts);
  return [
    'Closed lanes request v1',
    `request: ${request}`,
    `at: ${at}`,
    `snapshot: sha256:${hash} (${n} lanes, ${repos} repositories: every CLOSED lane of the view)`,
    `closed-keep seen: smallest ${keep.smallest}, largest ${keep.largest}`,
    'commands:',
    '  list:    lane.sh clear-closed --every-repo --list',
    `  all:     lane.sh clear-closed --every-repo --all --expect-snapshot ${hash}`,
    '  keep:    session.sh setting closed-keep <N|all> [--repo R]',
    'Follow "Closed lanes request" in references/closing.md.',
  ].join('\n');
}
