// What a lane card asks of the user, as data: who acts next, the button that resolves it or hands it to the
// lane's orchestrator, its Reason in plain words, and the card's identity (what it is about), which [dismiss]
// keeps. A lane that the engine, CI or a running agent moves on by itself says so and has no such button. Pure.
// Data module (panel/module-kinds.txt): it imports only data modules.

import {failingTag} from './derive.js';
import {checkVerdict} from './stats.js';
import type {Check, GraphNode, Lane, PullRequest} from './types.js';

/** What the hand-over asks for: repair it, merge it (the user approves), or mark its pull request ready. */
export type Wanted = 'fix' | 'merge' | 'ready';

export interface LaneNext {
  /** What to do; null: nothing is needed from the user. */
  readonly wanted: Wanted | null;
  /** What it is about, one stable word: the message's id and a part of the card's identity. */
  readonly about: string;
  /** The Reason: at most 3 short sentences. */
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

const NOTHING = 'You do not need to do anything.';
const HAND = 'Press fix to hand it to the orchestrator.';
const fix = (about: string, says: string): LaneNext => ({wanted: 'fix', about, text: `${says} ${HAND}`});
const engine = (about: string, says: string): LaneNext => ({wanted: null, about, text: `${says} ${NOTHING}`});

/** A failed lane: its failed steps, else the failed checks of its pull request. */
export function failedNext(l: Lane): LaneNext {
  const nodes = l.nodes.filter((n) => n.status === 'failed');
  const p = failingPrs(l)[0];
  const names = nodes.map((n) => n.node);
  const says = failingTag(l, 999) ? (names.length === 1 ? `The ${names[0]} step failed.` : `${names.length} steps failed: ${names.join(', ')}.`)
    : `Pull request #${p?.number ?? '?'} has failed checks.`;
  const about = names.length ? 'failed-step' : 'failed-checks';
  // a retry that is due, or the implementer at work: the lane moves on by itself
  if (nodes.length && nodes.every((n) => n.loops?.some((x) => x.pending))) return engine(about, `${says} The engine runs it again next.`);
  const at = l.nodes.find((n) => n.role === 'implementer' && n.status === 'running' && n.live !== 'blocked');
  if (at) return engine(about, `${says} The ${at.node} step works on the lane now.`);
  return fix(about, says);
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

function stepNext(done: string, name: string, waits: string): LaneNext {
  const about = `step-${name}`;
  if (waits === 'runs' || waits.startsWith('waits for data')) return engine(about, `${done} The ${name} step runs now.`);
  if (waits === 'its start' || waits.startsWith('needs: ')) return engine(about, `${done} The ${name} step starts next.`);
  if (waits.startsWith('asked for changes')) return engine(about, `The ${name} step asked for changes. The engine starts the work again next.`);
  if (waits === 'you' || waits.startsWith('blocked')) return fix(about, `The ${name} step waits for your decision.`);
  return fix(about, `The ${name} step did not pass yet.`);
}

/** A landable lane: what it waits for, from the engine's next step (src/state.sh next_step_of), and who acts. */
export function landableNext(l: Lane): LaneNext {
  const step = l.next_step;
  const waits = step?.waits_for || l.waiting_merge || '';
  const failed = l.prs.some(prFailing) || ['FAILURE', 'ERROR'].includes(l.flow?.post.ci_state ?? '');
  const done = l.ci_ignored && failed ? 'The failed checks are ignored.' : 'The work is finished.';
  if (step?.kind === 'node') return stepNext(done, step.station, waits);
  if (/^(a|a new) pull request of /.test(waits)) return fix('no-pull-request', `${done.replace(/\.$/, '')}, but it has no pull request.`);
  if (waits.startsWith('the pull request is ') && !waits.endsWith('MERGED')) return fix('pull-request-closed', 'The pull request is closed and not merged.');
  if (waits.startsWith('PR facts unknown') || waits.startsWith('CI state unknown')) return fix('stale-facts', 'The facts from GitHub are missing or incomplete.');
  if (step?.station === 'done') return engine('ends', `${done} The engine moves the lane to DONE next.`);
  if (l.conflict) return fix('conflict', 'The pull request has a merge conflict.');
  if (l.gh?.stale_since) return fix('stale-facts', 'The facts from GitHub are old, so the lane cannot go on.');
  switch (step?.station) {
    case 'ci': return waits.includes('failed') ? fix('failed-checks', 'The pull request has failed checks.') : engine('ci', `${done} The checks on GitHub still run.`);
    case 'reviews': return waits === 'changes requested' ? fix('changes-requested', 'A reviewer asked for changes on the pull request.') : fix('review-required', 'The pull request needs an approving review on GitHub.');
    case 'ready': return waits.startsWith('you') ? {wanted: 'ready', about: 'draft', text: `${done} Its pull request is a draft. You must mark it ready.`}
      : engine('draft', `${done} Its pull request is a draft, and the engine marks it ready next.`);
    case 'queue': return engine('queue', `${done} It is number ${waits.replace(/^place /, '').replace('/', ' of ')} in the merge queue.`);
  }
  if (waits === 'you: auto-merge is off' || (step && l.flow?.post.merge?.auto === false && PASSES.test(waits))) {
    return {wanted: 'merge', about: 'approve-merge', text: `${done} Auto-merge is off. You must approve the merge.`};
  }
  if (PASSES.test(waits)) return engine('merge', `${done} The engine merges it next.`);
  if (!waits) return fix('not-recorded', `${done.replace(/\.$/, '')}, but the next step is not recorded.`);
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
