// The observability tab (5): one lane's numbers, time view, audit, notification events, charts
// and costs (model/costs.ts), as sub-tabs in a row under the tab bar. Every number names its source and its
// coverage ("10 of 14 runs", "n/a: engine too old"); the lane facts come from the lane file
// through view.json. events.jsonl is shown only as notifications, never as a lane fact.

import type {Decision, GraphNode, Lane, Run} from './types.js';

export type ObsTab = 'metrics' | 'timeline' | 'audit' | 'events' | 'charts' | 'costs';
export const OBS_TABS: readonly ObsTab[] = ['metrics', 'timeline', 'audit', 'events', 'charts', 'costs'];

export type AuditFilter = 'all' | 'state' | 'nodes' | 'asks' | 'decisions' | 'merges';
export const AUDIT_FILTERS: readonly AuditFilter[] = ['all', 'state', 'nodes', 'asks', 'decisions', 'merges'];

export const TOO_OLD = 'n/a: engine too old';
export const plural = (n: number, word: string): string => `${n} ${word}${n === 1 ? '' : 's'}`;
export const ms = (iso: string | null | undefined): number => (iso ? Date.parse(iso) : NaN);

/** A run's length in seconds, or null with no end record (a running run counts to now). */
export function runSeconds(r: Run, nowMs: number): number | null {
  const s = ms(r.s);
  const e = r.e ? ms(r.e) : r.result === 'running' ? nowMs : NaN;
  const d = (e - s) / 1000;
  return Number.isFinite(d) && d >= 0 ? Math.round(d) : null;
}

/** The node's kept runs, oldest first (view.json keeps the last 10, newest first). */
export const runsOldest = (n: GraphNode): Run[] => (n.runs ? [...n.runs].reverse() : []);

/** "10 of 14 runs" when the node ran more than it kept; "3 runs" otherwise. */
export function runCoverage(n: GraphNode): string {
  const kept = n.runs?.length ?? 0;
  const total = n.runs_total ?? kept;
  return total > kept ? `${kept} of ${total} runs` : plural(kept, 'run');
}

/** Who made a decide.sh record: a tier 1 or 2 decision is AFK's; merge, close, record and dispose records are the engine's own. */
export function whoDecided(d: Decision): 'AFK' | 'engine' {
  return d.tier === '1' || d.tier === '2' ? 'AFK' : 'engine';
}

// ---- audit ----

/** One audit entry: when, who, what kind, the words. */
export interface AuditEntry {
  readonly at: string;
  readonly who: 'user' | 'AFK' | 'engine' | 'agent' | '';
  readonly kind: Exclude<AuditFilter, 'all'> | 'other';
  readonly text: string;
}

const MERGE_PREFIX: readonly (readonly [RegExp, AuditEntry['who']])[] = [
  // merge.sh run --bypass-checks: the lane note with the user's words
  [/^note: merged by the user's word, checks bypassed: /, 'user'],
  // merge.sh after a verified auto-merge, and lane.sh settle after the PR merged
  [/^note: auto-merged /, 'engine'],
  [/^settled: the PR merged\b/, 'engine'],
];

/**
 * A history line as an audit entry. Only the record's structured prefix, as lane.sh and merge.sh
 * write it, decides its kind and who acted; the free words after the prefix never do. `nodes`:
 * the lane's node names (a node record starts with one).
 */
export function auditEntry(line: string, nodes: readonly string[] = []): AuditEntry {
  const m = /^(\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ)\s+(.*)$/.exec(line);
  const at = m?.[1] ?? '';
  const text = m?.[2] ?? line;
  const entry = (kind: AuditEntry['kind'], who: AuditEntry['who']): AuditEntry => ({at, who, kind, text});
  // lane.sh: "state <from> -> <to>: why", "state migrated: <from> -> <to>"
  if (/^state (migrated: )?\S+ -> /.test(text)) return entry('state', 'engine');
  for (const [re, who] of MERGE_PREFIX) if (re.test(text)) return entry('merges', who);
  // lane.sh answer: "answer by user: ...", "answer by afk: ...", an older "answer: ..." (no author)
  const ans = /^answer( by (user|afk))?: /.exec(text);
  if (ans) return entry('asks', ans[2] === 'user' ? 'user' : ans[2] === 'afk' ? 'AFK' : '');
  // lane.sh ask, asked, withdraw: "question: ...", "question from <node>: ...", "question <id> put to the user",
  // "question <id> withdrawn: ...", "<kind> question withdrawn"; the retry clock's "advice question ..."
  if (/^question( from \S+)?: |^question \d+ (put to the user|withdrawn\b)|^[\w-]+ question withdrawn$|^advice question\b/.test(text)) return entry('asks', '');
  // lane.sh node, result, retry: "<node> running", "<node> failed, retry <to> 1/3", "<node> asked for changes, retry ..."
  const first = text.split(' ', 1)[0] ?? '';
  if (text.includes(' ') && nodes.includes(first)) {
    // lane.sh node writes "<node> <status> by <who>" right after the status (--by user|merge|when|agent|blocked|setting):
    // the user and an agent act themselves; merge, when, blocked and setting are the engine's own rules
    const by = /^\S+ \S+ by (\w+)(\s|$)/.exec(text)?.[1];
    return entry('nodes', by === 'user' ? 'user' : by === 'agent' ? 'agent' : 'engine');
  }
  return entry('other', '');
}

/** The audit: the history lines and the decide.sh records, newest first. An older view: the last 10 lines (recent). */
export function auditEntries(lane: Lane): AuditEntry[] {
  const lines = lane.audit ?? lane.recent;
  const names = lane.nodes.map((n) => n.node);
  const hist = lines.map((l) => auditEntry(l, names));
  const decs = (lane.decisions ?? []).map((d): AuditEntry => ({
    at: d.at, who: whoDecided(d), kind: 'decisions',
    text: `decided ${d.class}${d.node ? ` at ${d.node}` : ''}: ${d.what}${d.why ? ` (why: ${d.why})` : ''}${d.source ? ` · your words: "${d.source}"` : ''}`,
  }));
  // a stable merge by time: equal times keep the history before the record
  return [...hist, ...decs].map((e, i) => ({e, i})).sort((x, y) => (y.e.at.localeCompare(x.e.at)) || (y.i - x.i)).map((x) => x.e);
}

// ---- events ----

/** One notification of the event log (src/events.sh event_log). */
export interface EventLine {
  readonly time: string;
  readonly kind: string;
  readonly node: string;
  readonly reason: string;
  readonly ref: string;
  readonly reminders: number;
}

/** The lane's lines of the log's text, newest first. */
export function laneEvents(text: string, lane: Lane): EventLine[] {
  const out: EventLine[] = [];
  for (const l of text.split('\n')) {
    if (!l.trim()) continue;
    let o: unknown;
    try { o = JSON.parse(l); } catch { continue; }
    if (typeof o !== 'object' || o === null) continue;
    const e = o as Record<string, unknown>;
    if (e['lane'] !== lane.lane) continue;
    if (typeof e['repo'] === 'string' && e['repo'] !== '' && e['repo'] !== lane.root) continue;
    const s = (k: string): string => (typeof e[k] === 'string' ? (e[k] as string) : '');
    out.push({time: s('time') || (typeof e['at'] === 'number' ? new Date((e['at'] as number) * 1000).toISOString() : ''), kind: s('kind'), node: s('node'), reason: s('reason'), ref: s('ref'),
      reminders: typeof e['reminders'] === 'number' ? e['reminders'] : 0});
  }
  return out.reverse();
}

// ---- charts ----

const SPARK = '▁▂▃▄▅▆▇█';

/** A sparkline of values; null is an unknown cell (▒). */
export function spark(values: readonly (number | null)[]): string {
  const max = Math.max(0, ...values.map((v) => v ?? 0));
  return values.map((v) => (v === null ? '▒' : v === 0 || max === 0 ? SPARK[0] : SPARK[Math.max(1, Math.round((v / max) * (SPARK.length - 1)))])).join('');
}
