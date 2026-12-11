// The next move card and the next-by-kind keys (n b e d), as data. The moves come from the snapshot,
// never from the drawn rows, so a folded lane or a folded group loses nothing. Pure.
// Data module (panel/module-kinds.txt): it imports only data modules.

import {failingTag, laneKey} from './derive.js';
import {checkVerdict} from './stats.js';
import type {Check, Lane, PullRequest} from './types.js';

/** The kinds of the next-by-kind keys: n waiting, b blocked, e failed, d done. */
export type NextKind = 'needs' | 'blocked' | 'failed' | 'done';

/** An open PR with a failed check (a check run, a status context, or the roll-up 'fail'). A merged or closed PR never counts. */
export function prFailing(p: PullRequest): boolean {
  if (p.state !== 'OPEN') return false;
  if (p.checks === 'fail') return true;
  return Array.isArray(p.checks) && (p.checks as readonly Check[]).some((c) => checkVerdict(c) === 'failed');
}

/** A lane that waits on the user (NEEDS YOU). */
export function isWaiting(l: Lane): boolean {
  return l.section === 'needs';
}

/** A paused lane, or a lane outside NEEDS YOU (and not CLOSED) with a node of status blocked. */
export function isBlocked(l: Lane): boolean {
  if (l.section === 'paused') return true;
  if (l.section === 'needs' || l.section === 'closed') return false;
  return l.nodes.some((n) => n.status === 'blocked');
}

/** A lane, not CLOSED and not in NEEDS YOU, with a failed node or an open PR with a failed check. */
export function isFailed(l: Lane): boolean {
  if (l.section === 'closed' || l.section === 'needs') return false;
  return failingTag(l, 999) !== '' || l.prs.some(prFailing);
}

/** A landable, merged or done lane. */
export function isDone(l: Lane): boolean {
  return l.section === 'landable' || l.section === 'merged' || l.section === 'done';
}

export const KIND_TEST: Readonly<Record<NextKind, (l: Lane) => boolean>> = {needs: isWaiting, blocked: isBlocked, failed: isFailed, done: isDone};

/** The footer word of a kind ("blocked 1 of 2 · …") and the line when no lane matches. */
export const KIND_WORD: Readonly<Record<NextKind, string>> = {needs: 'waiting', blocked: 'blocked', failed: 'failed', done: 'done'};
export const KIND_NONE: Readonly<Record<NextKind, string>> = {needs: 'nothing needs you', blocked: 'nothing is blocked', failed: 'nothing failed', done: 'no lane is done'};

/** Why a lane is of its kind, a few words: "paused", "impl blocked", "tests failing", "#820 checks failing", "landable". */
export function kindReason(l: Lane, kind: NextKind): string {
  switch (kind) {
    case 'needs': return 'needs you';
    case 'blocked': {
      if (l.section === 'paused') return 'paused';
      const n = l.nodes.find((x) => x.status === 'blocked');
      return n ? `${n.node} blocked` : 'blocked';
    }
    case 'failed': {
      const tag = failingTag(l, 40);
      if (tag) return tag;
      const p = l.prs.find(prFailing);
      return p ? `#${p.number} checks failing` : 'failing';
    }
    case 'done': return l.section;
  }
}

/** A lane head of the list, as the key search sees it: its row index and its lane. */
export interface HeadAt {
  readonly index: number;
  readonly lane: Lane;
}

/**
 * The next lane head of a kind after (delta 1) or before (delta -1) row `from`, wrapping, with its place
 * among the lanes of that kind (1-based) and their count; null when no lane is of that kind.
 */
export function nextOfKind(heads: readonly HeadAt[], from: number, kind: NextKind, delta: 1 | -1): {readonly index: number; readonly lane: Lane; readonly nth: number; readonly count: number} | null {
  const all = heads.filter((h) => KIND_TEST[kind](h.lane));
  if (!all.length) return null;
  const at = delta > 0
    ? all.findIndex((h) => h.index > from)
    : all.findLastIndex((h) => h.index < from);
  const i = at >= 0 ? at : delta > 0 ? 0 : all.length - 1;
  const h = all[i] as HeadAt;
  return {index: h.index, lane: h.lane, nth: i + 1, count: all.length};
}

/** The footer line of a jump: "blocked 1 of 2 · semver-fix · paused"; n keeps its old empty line. */
export function kindLine(kind: NextKind, hit: {readonly lane: Lane; readonly nth: number; readonly count: number}): string {
  if (kind === 'needs') return '';
  return `${KIND_WORD[kind]} ${hit.nth} of ${hit.count} · ${hit.lane.lane} · ${kindReason(hit.lane, kind)}`;
}

/** The lane key, for callers that only hold a lane. */
export {laneKey};
