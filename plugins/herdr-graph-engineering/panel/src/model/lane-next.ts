// What a lane asks of the user, as data: who acts next, the button that resolves it or hands it to the lane's
// orchestrator, its Reason in plain words, and the card's identity (what it is about), which [dismiss] keeps.
// Only a lane the user can act on has a card: the engine, CI, an agent or the orchestrator acts on the others,
// until a problem stays for longer than the stuck limit with nobody at work on it. Pure.
// Data module (panel/module-kinds.txt): it imports only data modules.

import {failingTag} from './derive.js';
import {checkVerdict} from './stats.js';
import type {Check, GraphNode, Lane, PullRequest} from './types.js';

/** What the hand-over asks for: repair it, merge it (the user approves), or mark its pull request ready. */
export type Wanted = 'fix' | 'merge' | 'ready';

export interface LaneNext {
  /** Who acts next: the user; the orchestrator (a problem: a card only once nobody handles it, unhandled()); the engine, CI or an agent (no card). */
  readonly by: 'user' | 'orchestrator' | 'engine';
  /** The card's hand-over; null: nothing to hand over. */
  readonly wanted: Wanted | null;
  /** What it is about, one stable word: the message's id and a part of the card's identity. */
  readonly about: string;
  /** What is the case, in plain words; the card adds what to do, or that the orchestrator has it. */
  readonly says: string;
  /** The Reason while the button can be pressed: at most 3 short sentences. */
  readonly text: string;
}

/** The button of each hand-over. */
export const WANTED_LABEL: Readonly<Record<Wanted, string>> = {fix: 'fix', merge: 'approve merge', ready: 'mark ready'};

/** An open PR with a failed check (a check run, a status context, or the roll-up 'fail'). A merged or closed PR never counts. */
export function prFailing(p: PullRequest): boolean {
  if (p.state !== 'OPEN') return false;
  if (p.checks === 'fail') return true;
  return Array.isArray(p.checks) && (p.checks as readonly Check[]).some((c) => checkVerdict(c) === 'failed');
}

/** The open PRs whose failed checks block the lane: none while its failed checks are ignored (view.json ci_ignored). */
export function failingPrs(l: Lane): PullRequest[] {
  return l.ci_ignored ? [] : l.prs.filter(prFailing);
}

/** The failed checks of a PR, by name, each with its page. */
export function failedChecks(p: PullRequest): {readonly name: string; readonly url: string}[] {
  if (!Array.isArray(p.checks)) return [];
  return (p.checks as readonly Check[]).filter((c) => checkVerdict(c) === 'failed')
    .map((c) => ({name: c.name ?? c.context ?? 'check', url: c.detailsUrl ?? c.targetUrl ?? ''})).sort((a, b) => (a.name < b.name ? -1 : 1));
}

/** The end of a Reason whose problem nobody handles, for the button that hands it over. */
export const nobody = (button: string): string => `Nobody works on it. Press ${button} to hand it to the orchestrator.`;
const fix = (about: string, says: string): LaneNext => ({by: 'orchestrator', wanted: 'fix', about, says, text: `${says} ${nobody('fix')}`});
const engine = (about: string): LaneNext => ({by: 'engine', wanted: null, about, says: '', text: ''});
const user = (wanted: Wanted, about: string, says: string, act: string): LaneNext => ({by: 'user', wanted, about, says, text: `${says} ${act}`});

/** The stuck limit of an older view (src/view.sh HERDR_GRAPH_STUCK_AGE), in seconds. */
const STUCK_AFTER = 7200;

/**
 * Nobody handles the lane's problem: no agent works on it, and its last sign of work (its state, a run, a line of
 * its history, the end of a failed check) is older than the stuck limit. With no time recorded at all: nobody does.
 */
export function unhandled(l: Lane, now: string): boolean {
  if (l.nodes.some((n) => n.status === 'running' && (n.live === 'working' || n.background))) return false;
  const times = [l.state_since, ...l.nodes.flatMap((n) => [n.started_at, n.ended_at]), ...l.recent.map((r) => r.split(' ')[0]),
    ...l.prs.flatMap((p) => (Array.isArray(p.checks) ? (p.checks as readonly Check[]).filter((c) => checkVerdict(c) === 'failed').map((c) => c.completedAt) : []))];
  const last = Math.max(...times.map((t) => Date.parse(t ?? '')).filter((t) => !Number.isNaN(t)));
  return !(Date.parse(now) - last < (l.stuck_after ?? STUCK_AFTER) * 1000);
}

/** A failed lane: its failed steps, else the failed checks of its pull request. */
export function failedNext(l: Lane): LaneNext {
  const names = l.nodes.filter((n) => n.status === 'failed').map((n) => n.node);
  if (failingTag(l, 999)) return fix('failed-step', names.length === 1 ? `The ${names[0]} step failed.` : `${names.length} steps failed: ${names.join(', ')}.`);
  return fix('failed-checks', `Pull request #${failingPrs(l)[0]?.number ?? '?'} has failed checks.`);
}

/** What merge.sh's last refusal means, in plain words; the first match counts. */
const REFUSALS: readonly (readonly [RegExp, string, string])[] = [
  [/has a conflict/, 'conflict', 'The pull request has a merge conflict.'],
  [/review is CHANGES_REQUESTED/, 'changes-requested', 'A reviewer asked for changes on the pull request.'],
  [/review is REVIEW_REQUIRED/, 'review-required', 'The pull request needs an approving review on GitHub.'],
  [/^nodes not passed/, 'steps-not-passed', 'Some steps of the lane did not pass.'],
  [/has no gate/, 'no-check', 'No step of the lane tested the work.'],
  [/^a bot has not approved/, 'bot-review', 'A review bot did not approve the pull request yet.'],
  [/^an ask is not met|^a done check/, 'request-not-done', 'A part of the request is not done.'],
  [/uncommitted changes/, 'uncommitted', 'The branch has work that is not committed.'],
  [/passed on an older commit/, 'old-pass', 'A check or a review passed on an older commit.'],
  [/is not the checked branch head/, 'not-pushed', 'The branch and the pull request are not at the same commit.'],
  [/^GitHub refused/, 'refused', 'GitHub refused the merge.'],
];
/** Reasons of merge.sh that the engine's next check clears by itself. */
const PASSES = /^(ready to merge|the merge check$|not checked yet|new commits since|held for queue|could not fetch|GitHub has not said|CI checks not passed|only the version lines|the pull request is MERGED)|the version is not set|version bump/;

function stepNext(name: string, waits: string): LaneNext {
  const about = `step-${name}`;
  if (/^(runs$|waits for data|its start$|needs: |asked for changes)/.test(waits)) return engine(about);
  if (waits === 'you' || waits.startsWith('blocked')) return user('fix', about, `The ${name} step waits for your decision.`, 'Press fix, and the orchestrator asks you.');
  return fix(about, `The ${name} step did not pass yet.`);
}

/** A landable lane: what it waits for, from the engine's next step (src/state.sh next_step_of), and who acts. */
export function landableNext(l: Lane): LaneNext {
  const step = l.next_step;
  const waits = step?.waits_for || l.waiting_merge || '';
  const failed = l.prs.some(prFailing) || ['FAILURE', 'ERROR'].includes(l.flow?.post.ci_state ?? '');
  const done = l.ci_ignored && failed ? 'The failed checks are ignored.' : 'The work is finished.';
  if (step?.kind === 'node') return stepNext(step.station, waits);
  if (/^(a|a new) pull request of /.test(waits)) return fix('no-pull-request', 'The work is finished, but it has no pull request.');
  if (waits.startsWith('the pull request is ') && !waits.endsWith('MERGED')) return fix('pull-request-closed', 'The pull request is closed and not merged.');
  if (waits.startsWith('PR facts unknown') || waits.startsWith('CI state unknown')) return fix('stale-facts', 'The facts from GitHub are missing or incomplete.');
  if (step?.station === 'done') return engine('ends');
  if (l.conflict) return fix('conflict', 'The pull request has a merge conflict.');
  if (l.gh?.stale_since) return fix('stale-facts', 'The facts from GitHub are old, so the lane cannot go on.');
  switch (step?.station) {
    case 'ci': return waits.includes('failed') ? fix('failed-checks', 'The pull request has failed checks.') : engine('ci');
    case 'reviews': return waits === 'changes requested' ? fix('changes-requested', 'A reviewer asked for changes on the pull request.') : fix('review-required', 'The pull request needs an approving review on GitHub.');
    case 'ready': return waits.startsWith('you') ? user('ready', 'draft', `${done} Its pull request is a draft.`, 'You must mark it ready.') : engine('draft');
    case 'queue': return engine('queue');
  }
  if (waits === 'you: auto-merge is off' || (step && l.flow?.post.merge?.auto === false && PASSES.test(waits))) return user('merge', 'approve-merge', done, 'Auto-merge is off. You must approve the merge.');
  if (PASSES.test(waits)) return engine('merge');
  if (!waits) return fix('not-recorded', 'The work is finished, but the next step is not recorded.');
  const hit = REFUSALS.find(([re]) => re.test(waits));
  return hit ? fix(hit[1], hit[2]) : fix('merge-check', 'The merge check found a problem.');
}

/** Whether a lane has a failed step, or a failed check that blocks it. */
export function laneFailed(l: Lane): boolean {
  return failingTag(l, 999) !== '' || failingPrs(l).length > 0;
}

/** What the lane's card asks of the user; null for a lane whose card has its own button (needs you, merged, done) or no card. */
export function laneNext(l: Lane): LaneNext | null {
  if (l.section === 'closed' || l.section === 'needs') return null;
  return laneFailed(l) ? failedNext(l) : l.section === 'landable' ? landableNext(l) : null;
}

/** Whether a failed or landable lane has a card: the user acts next, or a problem that nobody handles. */
export function laneAsks(l: Lane, now: string): boolean {
  const next = laneNext(l);
  return next !== null && (next.by === 'user' || (next.by === 'orchestrator' && unhandled(l, now)));
}

// ---- the card's identity ----

const runOf = (n: GraphNode): string => `${n.node}@${n.runs_total ?? n.runs?.[0]?.n ?? n.started_at ?? ''}`;
const headOf = (p: PullRequest): string => `#${p.number}@${p.headRefOid ?? ''}`;
/** A text with no time in it: "30h 5m", "12m", "3 days" and a gate's last line go. */
const timeless = (s: string): string => s.replace(/\(last: .*$/, '').replace(/\b\d+\s?(?:d|h|m|s|min|days?|hours?|minutes?|seconds?)\b/g, '');

/**
 * What a lane card is about, one line: the same problem gives the same id, whatever time passes; a new run of
 * the failed step, a new head of the PR or another failed check gives a new one. [dismiss] keeps it
 * (ui-asks.sh dismiss-card), and the view gives it back (dismissed_cards). null: the lane has no card.
 */
export function cardId(l: Lane): string | null {
  const id = (kind: string, ...parts: readonly string[]): string => [kind, ...parts].filter(Boolean).join(' ').replace(/[\s\x00-\x1f\x7f]+/g, ' ').trim();
  if (l.section === 'closed') return null;
  // a failed monitor check (model/monitor-check.ts): its id is the check, so a dismiss holds until another check fails
  if (l.section === 'monitoring') return l.monitor?.check_failed ? id('check', l.monitor.check_failed.check) : null;
  if (l.section === 'needs') {
    // "answer sent 12s ago" is the panel's own line (model/addressed.ts)
    const lines = l.attention.filter((a) => !a.startsWith('answer sent '));
    const manual = lines.filter((a) => a.includes('needs manual intervention: '));
    const named = l.nodes.filter((n) => n.status === 'blocked' || manual.some((a) => a.includes(`${n.node} `)));
    return id('needs', l.question, ...named.map(runOf), ...(manual.length ? manual : named.length ? [] : lines).map(timeless));
  }
  if (laneFailed(l)) {
    return id('failed', ...l.nodes.filter((n) => n.status === 'failed').map(runOf), ...failingPrs(l).map((p) => `${headOf(p)}:${failedChecks(p).map((c) => c.name).join(',')}`));
  }
  if (l.section === 'landable') return id('landable', landableNext(l).about, ...l.prs.filter((p) => p.state === 'OPEN').map(headOf));
  if (l.section === 'merged' || l.section === 'done') return id(l.section, l.state_since ?? '', ...l.prs.map((p) => `#${p.number}`), timeless(l.finish?.why ?? '').replace(/waits since\s*:/, 'waits:'));
  return null;
}

/** The user dismissed this lane's card, and what it is about did not change. */
export function cardDismissed(l: Lane): boolean {
  if (!l.dismissed_cards?.length) return false;
  const id = cardId(l);
  return id !== null && l.dismissed_cards.includes(id);
}
