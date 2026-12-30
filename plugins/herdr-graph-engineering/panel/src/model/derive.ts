// Pure facts derived from one lane: marks, durations, chain text, PR labels.
// No I/O and no React here, so each function has a plain unit test.

import type {Check, GateView, GraphNode, Lane, MergeStatus, PullRequest, Question, Section, LiveAsk} from './types.js';

export const SECTION_ORDER: readonly Section[] = [
  'needs', 'monitoring', 'ingestion', 'paused', 'planning', 'working', 'reviewing', 'landable', 'queued', 'merged', 'done', 'closed',
];

export const SECTION_TITLE: Readonly<Record<Section, string>> = {
  needs: 'NEEDS YOU',
  monitoring: 'MONITORING',
  ingestion: 'INGESTION',
  paused: 'PAUSED',
  planning: 'PLANNING',
  working: 'WORKING',
  reviewing: 'REVIEWING',
  landable: 'LANDABLE',
  queued: 'QUEUED',
  merged: 'MERGED',
  done: 'DONE',
  closed: 'CLOSED',
};

/** The mark of a node, the same set as the bash panel (src/graphview.sh). */
export function nodeMark(n: GraphNode): string {
  if (n.status === 'done' && n.result === 'changes') return '✗';
  switch (n.status) {
    case 'done': return '✓';
    case 'starting': case 'running': return '⟳';
    case 'paused': return '‖';
    case 'failed': return '✗';
    case 'blocked': return '?';
    case 'skipped': return '–';
    case 'waiting': return '·';
  }
}

/** Minutes between two ISO times as "45m" or "2h 05m"; empty when unknown. */
export function duration(fromIso: string | null | undefined, toIso: string): string {
  if (!fromIso) return '';
  const ms = Date.parse(toIso) - Date.parse(fromIso);
  if (!Number.isFinite(ms) || ms < 0) return '';
  const minutes = Math.floor(ms / 60_000);
  if (minutes < 60) return `${minutes}m`;
  return `${Math.floor(minutes / 60)}h ${String(minutes % 60).padStart(2, '0')}m`;
}

/** How long a node ran (ended) or runs (now). */
export function nodeTime(n: GraphNode, now: string): string {
  return duration(n.started_at, n.ended_at ?? now);
}

/** "impl ✓ 40m → tests ⟳ 45m 212✓ 3✗ → review ·" */
export function chainText(lane: Lane, now: string): string {
  return lane.nodes
    .map((n) => {
      const parts = [n.node, nodeMark(n)];
      const t = n.status === 'waiting' ? '' : nodeTime(n, now);
      if (t) parts.push(t);
      if (n.gate) parts.push(gateCounts(n.gate));
      if (n.retries > 0) parts.push(`↺${n.retries}`);
      return parts.join(' ');
    })
    .join(' → ');
}

/**
 * The "<node> failing" tag of a lane head: every node with status failed, in chain
 * order ("tests, review failing"); when that is longer than max, the first one and
 * +N ("tests +1 failing"). A retried node that runs again is running, not failed.
 * Empty when no node failed.
 */
export function failingTag(lane: Lane, max: number): string {
  const failed = lane.nodes.filter((n) => n.status === 'failed').map((n) => n.node);
  if (failed.length === 0) return '';
  const all = `${failed.join(', ')} failing`;
  if (failed.length === 1 || all.length <= max) return all;
  return `${failed[0]} +${failed.length - 1} failing`;
}

export type PrTone = MergeStatus | 'unknown';

/**
 * The colour class of a pull request (model/tones.ts PR_COLOR): its merge status as the engine gives it.
 * Without one (an older view, the summary of a closed lane) only what the state itself says: whether an
 * open one is ready or blocked is the engine's rule, never the panel's.
 */
export function prTone(p: PullRequest): PrTone {
  if (p.merge_status) return p.merge_status;
  if (p.state === 'MERGED') return 'merged';
  if (p.state === 'CLOSED') return 'closed';
  return p.state === 'OPEN' && p.isDraft ? 'draft' : 'unknown';
}

/** The state of a pull request in words. */
function prWord(p: PullRequest): string {
  if (p.error && !p.state) return 'unknown';
  if (p.state === 'MERGED') return 'merged';
  if (p.state === 'CLOSED') return 'closed';
  if (p.isDraft) return 'draft';
  if (p.reviewDecision === 'APPROVED') return 'approved';
  return p.reviewDecision === 'CHANGES_REQUESTED' ? 'changes requested' : 'open';
}

/** One check as "name state": a CheckRun's conclusion (else its status), a StatusContext's state. */
export function checkText(c: Check): string {
  const name = c.name ?? c.context ?? '?';
  const state = (c.conclusion || c.status || c.state || '').toLowerCase();
  return state ? `${name} ${state}` : name;
}

/** "#820 draft · checks fail" */
export function prLabel(p: PullRequest): string {
  const words: string[] = [`#${p.number}`, prWord(p)];
  if (p.state === 'OPEN' && p.reviewDecision === 'REVIEW_REQUIRED') words.push('review required');
  if (typeof p.checks === 'string') words.push(`checks ${p.checks}`);
  else if (Array.isArray(p.checks) && p.checks.length) words.push(`checks ${p.checks.map(checkText).join(', ')}`);
  return words.join(' · ');
}

/** The two parts of prLabel: the number (the link) and the state words after it. */
export function prParts(label: string): {readonly num: string; readonly rest: string} {
  const cut = label.indexOf(' ');
  return cut < 0 ? {num: label, rest: ''} : {num: label.slice(0, cut), rest: label.slice(cut)};
}

/** A gate's counts for the chain: "12✓ 1✗", and "exit 1" when it finished with a failure. No total: the engine has none. */
export function gateCounts(g: GateView): string {
  const parts = [`${g.ok}✓`];
  if (g.fail > 0) parts.push(`${g.fail}✗`);
  if (g.finished && g.exit !== null && g.exit !== 0) parts.push(`exit ${g.exit}`);
  return parts.join(' ');
}

/** Seconds as "3m 05s", "45s" or "1h 02m"; empty when unknown. */
export function seconds(s: number | null): string {
  if (s === null || s < 0) return '';
  if (s < 60) return `${s}s`;
  const m = Math.floor(s / 60);
  if (m < 60) return `${m}m ${String(s % 60).padStart(2, '0')}s`;
  return `${Math.floor(m / 60)}h ${String(m % 60).padStart(2, '0')}m`;
}

/** Kinds of question that wait for nobody: the close question, the retry-clock advice, the cleanup question. */
const QUIET_KINDS: readonly string[] = ['cleanup', 'merged-early', 'advice', 'close'];

/**
 * Whether a question waits for the user. The engine decides (view.json questions[].waits, the
 * waits_for_user rule of src/state.sh); an older view without it gets the same rule here: not
 * decided by AFK, not a quiet kind, not a cleanup question written before kinds existed.
 */
export function waitsForUser(q: Question): boolean {
  if (typeof q.waits === 'boolean') return q.waits;
  return q.afk !== true && !QUIET_KINDS.includes(q.kind) && !(q.kind === '' && (q.text ?? '').startsWith('Cleanup '));
}

/** What "changed since the last look" compares: the lane's section and its last activity line. */
export function laneSignature(l: Lane): string {
  return `${l.section}\u001f${l.recent.at(-1) ?? ''}`;
}

/** Each lane's signature, by lane key. */
export function laneSignatures(lanes: readonly Lane[]): ReadonlyMap<string, string> {
  return new Map(lanes.map((l) => [laneKey(l), laneSignature(l)]));
}

/** A lane's identity across repositories: two repositories may share a lane name. */
export function laneKey(l: Lane): string {
  return `${l.root}#${l.lane}`;
}

/** A starting node's progress, with how long its start runs (view.json starting_at): "its start runs 2m; waits for its brief". */
export function startText(n: GraphNode, now: string): string {
  const t = n.starting_at && now ? duration(n.starting_at, now) : '';
  return t ? n.progress.replace('its start runs', `its start runs ${t === '0m' ? '<1m' : t}`) : n.progress;
}

/** The node that waits on the user, else the running one, else null. */
/**
 * Who works now (monitor item 9): each running node and its worker, so an idle lane agent
 * while the gate runs never reads as stuck. '' when no node runs, or the lane is done or closed.
 */
export function nowText(l: Lane, now = ''): string {
  if (l.section === 'done' || l.section === 'closed') return '';
  const who = (n: GraphNode): string => {
    // its agent has no brief yet (engine.sh start_node): it does not work, whatever Herdr shows
    if (n.status === 'starting') return startText(n, now) || 'starts';
    if (n.gate) return 'the gate runs; no agent works now';
    if (n.agent) return `${n.agent} ${n.background ? 'running (background)' : n.live || 'not live'}`;
    return 'no agent recorded';
  };
  const parts = l.nodes.filter((n) => n.status === 'running' || n.status === 'starting').map((n) => `${n.node} (${who(n)})`);
  return parts.length ? `now: ${parts.join('; ')}` : '';
}

export function focusNode(l: Lane): GraphNode | null {
  return l.nodes.find((n) => n.status === 'blocked') ?? l.nodes.find((n) => n.status === 'running') ?? null;
}

/**
 * The lane's current inner-graph step for its head row ("<pattern> · <step> · <repo>"):
 * the active node (blocked, else running, else starting, else paused), or '' when none
 * is active (queued, all nodes done/skipped, done/closed, or specialized monitor/ingest).
 */
export function currentStep(l: Lane): string {
  if (l.section === 'done' || l.section === 'closed' || l.monitor || l.ingest) return '';
  const active =
    l.nodes.find((n) => n.status === 'blocked')
    ?? l.nodes.find((n) => n.status === 'running')
    ?? l.nodes.find((n) => n.status === 'starting')
    ?? l.nodes.find((n) => n.status === 'paused');
  return active?.node.trim() ?? '';
}

/** Text after the ISO time of a "recent" line, and that time (ISO, "" when none): draw it with stats.ts clockText. */
export function splitRecent(line: string): {iso: string; text: string} {
  const m = /^(\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ)\s+(.*)$/.exec(line);
  return m ? {iso: m[1] ?? '', text: m[2] ?? ''} : {iso: '', text: line};
}

/** Words to lines of at most `width` columns; a long word is cut. */
export function wrap(text: string, width: number): string[] {
  if (width <= 1) return [text];
  const lines: string[] = [];
  let line = '';
  for (const word of text.split(/\s+/).filter(Boolean)) {
    let w = word;
    while (w.length > width) {
      if (line) { lines.push(line); line = ''; }
      lines.push(w.slice(0, width));
      w = w.slice(width);
    }
    if (!line) line = w;
    else if (line.length + 1 + w.length <= width) line += ` ${w}`;
    else { lines.push(line); line = w; }
  }
  if (line) lines.push(line);
  return lines.length ? lines : [''];
}

/** The footer's message lines at `width` columns: a long message (such as why a prompt was not sent) wraps
 * to as many lines as it needs and is never cut; a word wider than `width` goes on over the next line. */
export function messageLines(text: string, width: number): readonly string[] {
  return text.length <= width ? [text] : wrap(text, width);
}

/** Words a NEEDS YOU title may hold when it comes from the text (src/common.sh TITLE_JQ, the same rule). */
const TITLE_WORDS = 5;

/** The short title of a NEEDS YOU entry: its own title, else the first words of its text's first line. */
export function shortTitle(title: string | undefined, text: string): string {
  if (title) return title;
  const words = (text.split('\n')[0] ?? '').split(/\s+/).filter(Boolean);
  return words.slice(0, TITLE_WORDS).join(' ') + (words.length > TITLE_WORDS ? '…' : '');
}

/** Text cut to `width` columns, ending with … when cut. */
export function fit(text: string, width: number): string {
  if (width <= 0) return '';
  return text.length <= width ? text : `${text.slice(0, Math.max(0, width - 1))}…`;
}
