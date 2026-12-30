// view.json text → checked lanes. JSON.parse gives unknown; each entry is
// checked for the fields the panel needs, and optional ones get defaults.
// A bad entry is skipped and counted, never thrown.

import {toLifecycle} from '../model/lifecycle.js';
import {SECTION_ORDER} from '../model/derive.js';
import {toFiles} from '../model/file-refs.js';
import type {AnswerStats, Block, BoardSection, BoardTask, IngestBoard, LiveAsk, CostLoop, CostMissing, CostRun, CostSum, Decision, LaneCosts, Tokens, Entered, Flow, FlowCheck, FlowPost, GateView, GhFacts, IngestFacts, Lane, Loop, MonitorCheckFailed, MonitorFacts, Orchestrator, Pause, PostEvent, Question, RepoFacts, ReviewSummary, Run, Section, Standup, StandupEntry, StartWhen, StateSpan, StatsWindow} from '../model/types.js';

type Raw = Record<string, unknown>;

const isObject = (v: unknown): v is Raw => typeof v === 'object' && v !== null && !Array.isArray(v);
const str = (v: unknown, fallback = ''): string => (typeof v === 'string' ? v : fallback);
const arr = <T>(v: unknown): readonly T[] => (Array.isArray(v) ? (v as T[]) : []);

/** The view.json format this panel reads (the engine's `view_version`). */
export const VIEW_VERSION = 1;

export interface Parsed {
  readonly lanes: readonly Lane[];
  readonly skipped: number;
  /** The highest view_version above VIEW_VERSION, or null: the panel asks to update the plugin. */
  readonly newer: number | null;
}

/** Throws only for text that is not JSON or not an array; the caller keeps the last good lanes. */
/** An orchestrator entry of view.json or view-repos.json, or null when it has no name. */
function parseOrchestrator(o: Record<string, unknown>): Orchestrator | null {
  if (typeof o['name'] !== 'string' || o['name'] === '') return null;
  return {name: o['name'], session: str(o['session'], o['name']), status: str(o['status']), pane: str(o['pane']), tab: str(o['tab']), ...(o['afk'] === true ? {afk: true} : {}), ...(typeof o['digest'] === 'number' && o['digest'] > 0 ? {digest: o['digest']} : {})};
}

/** view-repos.json text → the repository facts; null when it is not an object (an older engine has no file). */
export function parseRepos(text: string): RepoFacts | null {
  let data: unknown;
  try { data = JSON.parse(text); } catch { return null; }
  if (!isObject(data)) return null;
  const orchestrators = (Array.isArray(data['orchestrators']) ? data['orchestrators'] : []).filter(isObject)
    .map(parseOrchestrator).filter((o): o is Orchestrator => o !== null);
  const keeps = (Array.isArray(data['repos']) ? data['repos'] : []).filter(isObject)
    .filter((r) => typeof r['root'] === 'string' && r['root'] !== '')
    .map((r) => {
      const k = isObject(r['closed_keep']) ? r['closed_keep'] : {};
      return typeof k['value'] === 'string'
        ? {root: str(r['root']), value: k['value'], from: str(k['from'])}
        : {root: str(r['root']), value: 'all', from: 'default'};
    });
  const gh = toGhFacts(data['gh']);
  return {orchestrators, keeps, ...(gh ? {gh} : {})};
}

const STANDUP_TYPES: ReadonlySet<string> = new Set(['started', 'main', 'scope', 'review', 'blocker', 'in_review', 'done']);

/** view.json standup: its entries with a numeric id, a known type and a text, oldest first; null when missing. */
function toStandup(v: unknown): Standup | null {
  if (!isObject(v)) return null;
  const entries: StandupEntry[] = arr<unknown>(v['entries']).filter(isObject)
    .filter((e) => typeof e['id'] === 'number' && typeof e['type'] === 'string' && STANDUP_TYPES.has(e['type']) && typeof e['text'] === 'string')
    .map((e) => ({
      id: e['id'] as number, type: e['type'] as StandupEntry['type'], at: typeof e['at'] === 'string' ? e['at'] : null, text: e['text'] as string,
      ...(e['by'] === 'engine' || e['by'] === 'orchestrator' || e['by'] === 'agent' ? {by: e['by']} : {}),
      ...(typeof e['node'] === 'string' ? {node: e['node']} : {}),
      ...(typeof e['reviewer'] === 'string' ? {reviewer: e['reviewer']} : {}),
      ...(typeof e['ref'] === 'string' ? {ref: e['ref']} : {}),
      ...(e['excluded'] === true ? {excluded: true} : {}),
    }));
  const p = v['in_progress'];
  const inProgress = isObject(p) && typeof p['text'] === 'string' ? {at: typeof p['at'] === 'string' ? p['at'] : null, text: p['text']} : null;
  const shared = typeof v['shared'] === 'number' ? v['shared'] : null;
  const unshared = typeof v['unshared'] === 'number' ? v['unshared'] : entries.filter((e) => shared === null || e.id > shared).length;
  return {entries, in_progress: inProgress, shared, unshared};
}

export function parseView(text: string): Parsed {
  const data: unknown = JSON.parse(text);
  if (!Array.isArray(data)) throw new Error('view.json is not an array');
  const lanes: Lane[] = [];
  let skipped = 0;
  let newer: number | null = null;
  for (const raw of data) {
    const version = isObject(raw) && typeof raw['view_version'] === 'number' ? Math.floor(raw['view_version']) : 0;
    if (version > VIEW_VERSION && (newer === null || version > newer)) newer = version;
    const lane = toLane(raw);
    if (lane) lanes.push(lane); else skipped += 1;
  }
  return {lanes, skipped, newer};
}

/** Options the panel can draw as buttons: at most 6 strings, one line of at most 40 characters, no leading -. */
const OPTIONS = 6;
const OPTION_LEN = 40;
function toOptions(raw: unknown): readonly string[] | undefined {
  if (!Array.isArray(raw)) return undefined;
  // eslint-disable-next-line no-control-regex
  const shown = raw.filter((o): o is string => typeof o === 'string' && o.length > 0 && o.length <= OPTION_LEN && !/[\u0000-\u001f\u007f-\u009f]/.test(o) && !o.startsWith('-'));
  return shown.slice(0, OPTIONS);
}

/** One open question: the engine's fields, with the approval fields checked (purpose, approval_ok, ref, options). */
function toAsk(a: Raw): LiveAsk {
  const files = toFiles(a['files']);
  // gen names this one ask: without it a dismiss or a [start] names another ask than the engine's
  const gen = str(a['gen']);
  return {node: str(a['node']), agent: str(a['agent']), text: str(a['text']), ...(gen ? {gen} : {}), ...(files ? {files} : {})};
}

/** An agent that waits for the user in its own pane, or null when the entry names no agent or a kind this panel does not know. */
function toBlock(b: Raw): Block | null {
  const kind = b['kind'];
  if ((kind !== 'refused' && kind !== 'permission' && kind !== 'dialog') || !str(b['node']) || !str(b['agent'])) return null;
  return {node: str(b['node']), agent: str(b['agent']), kind, action: str(b['action']), reason: str(b['reason']), judged: b['judged'] !== false, at: str(b['at']),
    count: typeof b['count'] === 'number' ? b['count'] : 1, gen: str(b['gen'])};
}

function toQuestion(raw: Raw): Question {
  const {purpose, approval_ok: ok, ref, options, files: rawFiles, ...rest} = raw;
  const files = toFiles(rawFiles);
  const opts = toOptions(options);
  return {
    ...(rest as unknown as Question),
    ...(typeof purpose === 'string' ? {purpose} : {}),
    ...(typeof ok === 'boolean' ? {approval_ok: ok} : {}),
    ...(typeof ref === 'string' ? {ref} : {}),
    ...(opts ? {options: opts} : {}),
    ...(files ? {files} : {}),
  };
}

/** The `gh` block, or null when it is missing or not an object. */
function toGhFacts(raw: unknown): GhFacts | null {
  if (!isObject(raw)) return null;
  const time = (v: unknown): string | null => (typeof v === 'string' ? v : null);
  return {
    fetched_at: time(raw['fetched_at']),
    ok_at: time(raw['ok_at']),
    stale_since: time(raw['stale_since']),
    backoff_until: time(raw['backoff_until']),
    error: time(raw['error']),
  };
}

/** The start condition of a queued lane, or null. */
function toStart(raw: unknown): StartWhen | null {
  if (!isObject(raw)) return null;
  return {after: str(raw['after']), text: str(raw['text']), brief: str(raw['brief']), error: str(raw['error'])};
}

/**
 * A monitor lane's row facts (src/view.sh monitor), or undefined when the view has none. Without
 * the row facts (findings_open, last_check), the status summary of its status file (open_findings,
 * updated: the time of its last probe run) stands in, so the row never shows 0 and "-" over a known count.
 */
function toMonitor(raw: unknown): MonitorFacts | undefined {
  if (!isObject(raw)) return undefined;
  const u = isObject(raw['until']) ? raw['until'] : {};
  const n = (v: unknown): number | null => (typeof v === 'number' && Number.isFinite(v) ? Math.floor(v) : null);
  const t = (v: unknown): string | null => (typeof v === 'string' && v !== '' ? v : null);
  return {
    targets: str(raw['targets']),
    last_check: t(raw['last_check']) ?? t(raw['updated']),
    findings_open: n(raw['findings_open']) ?? n(raw['open_findings']) ?? 0,
    stopped: raw['stopped'] === true,
    until: {text: str(u['text']), ends_at: typeof u['ends_at'] === 'string' ? u['ends_at'] : null, left_s: n(u['left_s'])},
    ...((s) => (s !== null && s > 0 ? {streams: s} : {}))(n(raw['streams'])),
    ...(str(raw['source']) ? {source: str(raw['source'])} : {}),
    ...(str(raw['source_win']) ? {source_win: str(raw['source_win'])} : {}),
    ...((f) => (f ? {check_failed: f} : {}))(toCheckFailed(raw['check_failed'])),
  };
}

/** A failed monitor check (src/view.sh monitor.check_failed), or undefined when the view has none. */
function toCheckFailed(raw: unknown): MonitorCheckFailed | undefined {
  if (!isObject(raw)) return undefined;
  const fix = isObject(raw['fix']) ? raw['fix'] : {};
  const fails = raw['fails'];
  return {
    node: str(raw['node']), agent: str(raw['agent']), check: str(raw['check']), ref: str(raw['ref']), at: str(raw['at']),
    summary: str(raw['summary']), fails: typeof fails === 'number' && Number.isFinite(fails) ? Math.floor(fails) : 0, finding: str(raw['finding']),
    tier: raw['tier'] === 'needs' ? 'needs' : 'next',
    fix: {kind: fix['kind'] === 'route' ? 'route' : 'rerun', text: str(fix['text'])},
  };
}

/** An ingest lane's row facts (src/view.sh ingest), or undefined when the view has none. */
function toIngest(raw: unknown): IngestFacts | undefined {
  if (!isObject(raw)) return undefined;
  const n = (v: unknown): number => (typeof v === 'number' && Number.isFinite(v) ? Math.floor(v) : 0);
  const b = isObject(raw['buffer']) ? raw['buffer'] : {};
  const p = raw['proposal'];
  const e = raw['error'];
  return {
    source: str(raw['source']), preset: str(raw['preset']), instance: str(raw['instance']),
    scope: str(raw['scope']), query: str(raw['query']), mode: str(raw['mode'], 'propose'),
    stopped: raw['stopped'] === true,
    buffer: {count: n(b['count']), size: n(b['size']), refill_below: n(b['refill_below'])},
    today: n(raw['today']),
    fed: arr<unknown>(raw['fed']).filter(isObject).map((f) => ({lane: str(f['lane']), id: str(f['id'])})),
    proposal: isObject(p) ? {id: str(p['id']), title: str(p['title']), question: n(p['question'])} : null,
    last_fetch: typeof raw['last_fetch'] === 'string' ? raw['last_fetch'] : null,
    next_fetch: typeof raw['next_fetch'] === 'string' ? raw['next_fetch'] : null,
    error: isObject(e) ? {text: str(e['text']), fails: n(e['fails'])} : null,
    ...((b) => (b ? {board: b} : {}))(toBoard(raw['board'])),
    ...(isObject(raw['writes']) ? {writes: {mode: raw['writes']['mode'] === 'lifecycle' ? ('lifecycle' as const) : ('none' as const),
      ...(typeof raw['writes']['lifecycle'] === 'string' ? {lifecycle: raw['writes']['lifecycle']} : {}),
      ...(typeof raw['writes']['why'] === 'string' ? {why: raw['writes']['why']} : {})}} : {}),
  };
}

/** An ingest lane's board (src/view.sh ingest.board), or undefined: null, or none from an older engine. */
function toBoard(raw: unknown): IngestBoard | undefined {
  if (!isObject(raw)) return undefined;
  const items = arr<unknown>(raw['items']).filter(isObject).map((t): BoardTask => ({
    id: str(t['id']), title: str(t['title']), url: str(t['url']),
    status: typeof t['status'] === 'string' && t['status'] !== '' ? t['status'] : null,
    state: str(t['state'], 'open'),
    lanes: names(t['lanes']),
    assignees: names(t['assignees']),
    group: orNull(t['group']),
  }));
  const sections = arr<unknown>(raw['sections']).filter(isObject).map((s): BoardSection => ({label: str(s['label']), group: orNull(s['group']), statuses: names(s['statuses'])}))
    .filter((s) => s.label !== '');
  const days = raw['done_days'];
  return {statuses: names(raw['statuses']), at: orNull(raw['at']), items, me: orNull(raw['me']),
    done_days: typeof days === 'number' && Number.isFinite(days) && days > 0 ? Math.floor(days) : null, workflow: orNull(raw['workflow']),
    ...(sections.length ? {sections} : {})};
}
/** The non-empty strings of a list. */
const names = (v: unknown): string[] => arr<unknown>(v).filter((x): x is string => typeof x === 'string' && x.trim() !== '');
/** A non-empty string, else null. */
const orNull = (v: unknown): string | null => (typeof v === 'string' && v !== '' ? v : null);

/** An ingest lane in MONITORING shows in its own INGESTION group (references/ingest.md). */
function ingestSection(s: Section, pattern: string): Section {
  return s === 'monitoring' && pattern === 'ingest' ? 'ingestion' : s;
}

/** The lane's last review (src/view.sh "review"), checked field by field; a non-object gives null. */
export function toReview(raw: unknown): ReviewSummary | null {
  if (!isObject(raw)) return null;
  const num = (v: unknown): number | null => (typeof v === 'number' && Number.isFinite(v) ? Math.floor(v) : null);
  const c = raw['counts'];
  return {
    node: str(raw['node']), round: num(raw['round']), verdict: str(raw['verdict']),
    pr: str(raw['pr']), file: str(raw['file']), head: str(raw['head']),
    counts: isObject(c) ? {critical: num(c['critical']) ?? 0, major: num(c['major']) ?? 0, minor: num(c['minor']) ?? 0} : null,
    findings: arr<unknown>(raw['findings']).filter(isObject).map((f) => ({n: num(f['n']), severity: str(f['severity']), title: str(f['title'])})),
    earlier: arr<unknown>(raw['earlier']).filter(isObject).map((f) => ({n: num(f['n']), title: str(f['title']), verdict: str(f['verdict'])})),
  };
}

/** The engine's "queue 2/5" (src/view.sh queue_json) → {place, of}; anything else, also "", gives null. */
function toQueue(raw: unknown): Lane['queue'] {
  const m = typeof raw === 'string' ? /^queue (\d+)\/(\d+)$/.exec(raw) : null;
  return m ? {place: Number(m[1]), of: Number(m[2])} : null;
}

const GATE_NAMES = 20;
const GATE_NAME_LEN = 120;

/** The engine's gate heartbeat → GateView; a non-object gives null, a bad field its empty value. */
export function toGateView(raw: unknown): GateView | null {
  if (!isObject(raw)) return null;
  const count = (v: unknown): number => (typeof v === 'number' && Number.isFinite(v) && v >= 0 ? Math.floor(v) : 0);
  const elapsed = raw['elapsed'];
  const exit = raw['exit'];
  return {
    ok: count(raw['ok']),
    fail: count(raw['fail']),
    elapsedS: typeof elapsed === 'number' && Number.isFinite(elapsed) && elapsed >= 0 ? Math.floor(elapsed) : null,
    finished: raw['finished'] === true,
    exit: typeof exit === 'number' && Number.isFinite(exit) ? exit : null,
    last: str(raw['last']),
    failedNames: arr<unknown>(raw['failed']).filter((n): n is string => typeof n === 'string')
      .slice(0, GATE_NAMES).map((n) => n.slice(0, GATE_NAME_LEN)),
    busy: raw['busy'] === true,
  };
}

// ---- the stats fields (panel-ux PR 4): a bad value is dropped, so the panel says "engine too old", never 0 ----

const count = (v: unknown): v is number => typeof v === 'number' && Number.isInteger(v) && v >= 0;
const timeOrNull = (v: unknown): v is string | null => v === null || typeof v === 'string';

/** A node's runs: each {s, e, result}; a bad entry is dropped. */
function toRuns(raw: unknown): readonly Run[] | undefined {
  if (!Array.isArray(raw)) return undefined;
  return raw.filter(isObject).filter((r) => timeOrNull(r['s']) && timeOrNull(r['e']) && typeof r['result'] === 'string')
    .slice(0, 10).map((r) => ({s: r['s'] as string | null, e: r['e'] as string | null, result: r['result'] as string,
      ...(count(r['n']) ? {n: r['n']} : {}), ...(typeof r['cause'] === 'string' ? {cause: r['cause'].slice(0, 400)} : {})}));
}

function toWindow(raw: unknown): StatsWindow | undefined {
  if (!isObject(raw) || !count(raw['day_start']) || !count(raw['hour_start']) || !count(raw['hours'])) return undefined;
  return {day_start: raw['day_start'], hour_start: raw['hour_start'], hours: raw['hours']};
}

function toHourly(raw: unknown): readonly number[] | undefined {
  return Array.isArray(raw) && raw.length === 12 && raw.every(count) ? (raw as number[]) : undefined;
}

function toAnswerStats(raw: unknown): AnswerStats | undefined {
  if (!isObject(raw)) return undefined;
  const keys = ['answered_user', 'answered_afk', 'answered_unknown', 'withdrawn'] as const;
  const waits = raw['wait_s_user'];
  if (!keys.every((k) => count(raw[k])) || !Array.isArray(waits) || !waits.every((w) => typeof w === 'number' && Number.isFinite(w) && w >= 0)) return undefined;
  const total = raw['wait_total'];
  return {answered_user: raw['answered_user'] as number, answered_afk: raw['answered_afk'] as number, answered_unknown: raw['answered_unknown'] as number,
    withdrawn: raw['withdrawn'] as number, wait_s_user: waits as number[], ...(count(total) ? {wait_total: total} : {})};
}

function toEntered(raw: unknown): readonly Entered[] | undefined {
  if (!Array.isArray(raw)) return undefined;
  return raw.filter(isObject).filter((e) => typeof e['to'] === 'string' && typeof e['at'] === 'string').map((e) => ({to: e['to'] as string, at: e['at'] as string}));
}

/** The stats fields of a lane, each only when the engine sent it in a good shape. */
function toStats(raw: Raw): Partial<Lane> {
  const out: {-readonly [K in keyof Lane]?: Lane[K]} = {};
  const w = toWindow(raw['stats_window']);
  if (w) out.stats_window = w;
  const h = toHourly(raw['runs_hourly']);
  if (h) out.runs_hourly = h;
  const a = toAnswerStats(raw['answer_stats']);
  if (a) out.answer_stats = a;
  const e = toEntered(raw['entered_today']);
  if (e) out.entered_today = e;
  return out;
}

// ---- the lane flow fields (panel-ux PR 6): a bad value is dropped, so the panel says "engine too old" ----

const strOrNull = (v: unknown): string | null => (typeof v === 'string' ? v : null);
const countOr = (v: unknown, fallback: number): number => (count(v) ? v : fallback);

/** A node's retry edges: each {to, on, taken, last_at, pending, stopped}; a bad entry is dropped. */
function toLoops(raw: unknown): readonly Loop[] | undefined {
  if (!Array.isArray(raw)) return undefined;
  return raw.filter(isObject).filter((l) => typeof l['to'] === 'string' && count(l['taken'])).map((l) => {
    const st = l['stopped'];
    const stopped = isObject(st) && typeof st['at'] === 'string' && count(st['max']) ? {at: st['at'], max: st['max']} : null;
    return {to: l['to'] as string, on: str(l['on']), taken: l['taken'] as number, last_at: strOrNull(l['last_at']), pending: l['pending'] === true, stopped};
  });
}

function toSpans(raw: unknown): readonly StateSpan[] {
  return arr<unknown>(raw).filter(isObject).filter((x) => typeof x['state'] === 'string')
    .slice(-20).map((x) => ({state: x['state'] as string, since: strOrNull(x['since']), until: strOrNull(x['until'])}));
}

function toChecks(raw: unknown): readonly FlowCheck[] {
  return arr<unknown>(raw).filter(isObject).filter((c) => typeof c['name'] === 'string').slice(0, 30).map((c) => ({
    name: c['name'] as string, state: str(c['state']), conclusion: strOrNull(c['conclusion']), url: str(c['url']),
    started_at: strOrNull(c['started_at']), completed_at: strOrNull(c['completed_at']), created_at: strOrNull(c['created_at']),
  }));
}

function toEvents(raw: unknown): readonly PostEvent[] {
  return arr<unknown>(raw).filter(isObject).filter((e) => typeof e['kind'] === 'string' && typeof e['at'] === 'string')
    .slice(-20).map((e) => ({kind: e['kind'] as string, at: e['at'] as string, detail: str(e['detail'])}));
}

function toPost(raw: unknown): FlowPost | null {
  if (!isObject(raw)) return null;
  const pr = raw['pr'];
  const rv = raw['reviews'];
  const th = raw['threads'];
  const rd = raw['ready'];
  const q = raw['queue'];
  const bu = raw['bump'];
  const mg = raw['merge'];
  return {
    pr: isObject(pr) && typeof pr['number'] === 'number' ? {number: pr['number'], url: str(pr['url']), draft: pr['draft'] === true, state: str(pr['state']),
      opened_at: strOrNull(pr['opened_at']), merged_at: strOrNull(pr['merged_at'])} : null,
    error: strOrNull(raw['error']),
    events: toEvents(raw['events']),
    events_total: countOr(raw['events_total'], 0),
    checks: toChecks(raw['checks']),
    checks_total: count(raw['checks_total']) ? raw['checks_total'] : null,
    ci_state: strOrNull(raw['ci_state']),
    reviews: isObject(rv) ? {
      decision: str(rv['decision']),
      by: arr<unknown>(rv['by']).filter(isObject).filter((b) => typeof b['login'] === 'string').slice(0, 10)
        .map((b) => ({login: b['login'] as string, state: str(b['state']), at: strOrNull(b['at'])})),
      ...(Array.isArray(rv['events']) ? {events: arr<unknown>(rv['events']).filter(isObject).filter((b) => typeof b['login'] === 'string').slice(-30)
        .map((b) => ({login: b['login'] as string, state: str(b['state']), at: strOrNull(b['at'])}))} : {}),
      reviewers_total: count(rv['reviewers_total']) ? rv['reviewers_total'] : null,
      reviews_fetched: count(rv['reviews_fetched']) ? rv['reviews_fetched'] : null,
      reviews_total: count(rv['reviews_total']) ? rv['reviews_total'] : null,
    } : null,
    threads: isObject(th) && count(th['unresolved']) && count(th['total']) ? {unresolved: th['unresolved'], total: th['total'], fetched: countOr(th['fetched'], th['total'])} : null,
    ready: isObject(rd) ? {draft: typeof rd['draft'] === 'boolean' ? rd['draft'] : null, waits: str(rd['waits'], 'none')} : null,
    queue: isObject(q) && count(q['pos']) && count(q['of']) ? {pos: q['pos'], of: q['of']} : null,
    bump: isObject(bu) ? {state: str(bu['state'], 'n/a'), level: strOrNull(bu['level'])} : null,
    merge: isObject(mg) ? {auto: mg['auto'] === true, waits: str(mg['waits'])} : null,
  };
}

function toFlow(raw: unknown): Flow | undefined {
  if (!isObject(raw)) return undefined;
  const post = toPost(raw['post']);
  if (!post) return undefined;
  const states = toSpans(raw['states']);
  return {states, states_total: countOr(raw['states_total'], states.length), post};
}

/** The flow fields of a lane, each only when the engine sent it in a good shape. */
function toFlowFields(raw: Raw): Partial<Lane> {
  const out: {-readonly [K in keyof Lane]?: Lane[K]} = {};
  const f = toFlow(raw['flow']);
  if (f) out.flow = f;
  if (typeof raw['state'] === 'string') out.state = raw['state'];
  if (typeof raw['why'] === 'string') out.why = raw['why'].slice(0, 400);
  if (typeof raw['lane_file'] === 'string') out.lane_file = raw['lane_file'];
  if (typeof raw['waiting_merge'] === 'string') out.waiting_merge = raw['waiting_merge'];
  // who moves a merged or done lane on (src/afk.sh finish_owner): the next move card hides the engine's
  const fin = raw['finish'];
  if (isObject(fin) && (fin['by'] === 'engine' || fin['by'] === 'user')) out.finish = {by: fin['by'], why: str(fin['why'])};
  const ns = raw['next_step'];
  if (ns === null) out.next_step = null;
  else if (isObject(ns) && typeof ns['station'] === 'string') out.next_step = {station: ns['station'], ...(ns['kind'] === 'node' || ns['kind'] === 'post' ? {kind: ns['kind']} : {}), waits_for: str(ns['waits_for'])};
  return out;
}

/** A node's runs fields: runs only as an array of good entries, runs_total only as a count. */
function toNodeRuns(n: Raw): {runs?: readonly Run[]; runs_total?: number} {
  const runs = toRuns(n['runs']);
  const total = n['runs_total'];
  return {...(runs ? {runs} : {}), ...(count(total) ? {runs_total: total} : {})};
}

/** The pause of a lane, or undefined when it has none or a bad one. */
function toPause(v: unknown): Pause | undefined {
  if (!isObject(v)) return undefined;
  const u = isObject(v['until']) ? v['until'] : {};
  const until = {...(str(u['lane']) ? {lane: str(u['lane'])} : {}), ...(str(u['pr']) ? {pr: str(u['pr'])} : {})};
  return {by: str(v['by']), text: str(v['text']), at: str(v['at']), ...(Object.keys(until).length ? {until} : {})};
}

function toLane(raw: unknown): Lane | null {
  if (!isObject(raw) || typeof raw['lane'] !== 'string') return null;
  const rawSection = str(raw['section']) as Section;
  if (!SECTION_ORDER.includes(rawSection)) return null;
  const section = ingestSection(rawSection, str(raw['pattern_name']));
  const baseSection = ingestSection(str(raw['base_section']) as Section, str(raw['pattern_name']));
  return {
    ...(SECTION_ORDER.includes(baseSection) ? {base_section: baseSection} : {}),
    ...((p) => (p ? {paused: p} : {}))(toPause(raw['paused'])),
    ...(Array.isArray(raw['asks']) ? {asks: raw['asks'].filter(isObject).map(toAsk)} : {}),
    ...(Array.isArray(raw['blocks']) ? {blocks: raw['blocks'].filter(isObject).map(toBlock).filter((b): b is Block => b !== null)} : {}),
    ...(Array.isArray(raw['ui_asks']) ? {ui_asks: raw['ui_asks'].filter(isObject).filter((a) => typeof a['id'] === 'string' && /^https?:\/\//.test(str(a['url'])))
      .map((a) => ({id: str(a['id']), title: str(a['title']), url: str(a['url']), created: typeof a['created'] === 'number' ? a['created'] : 0}))} : {}),
    lane: raw['lane'],
    repo: str(raw['repo']),
    root: str(raw['root'], str(raw['repo'])),
    pattern_name: str(raw['pattern_name'], 'custom'),
    ...(str(raw['pattern']) ? {pattern: str(raw['pattern'])} : {}),
    ...(str(raw['type_why']) ? {type_why: str(raw['type_why'])} : {}),
    ...(str(raw['type_words']) ? {type_words: str(raw['type_words'])} : {}),
    section,
    branch: str(raw['branch']),
    idea: str(raw['idea']),
    owner: str(raw['owner']),
    question: str(raw['question']),
    question_live: raw['question_live'] === true,
    questions: arr<unknown>(raw['questions']).filter(isObject).filter((q) => typeof q['id'] === 'number').map(toQuestion),
    attention: arr<unknown>(raw['attention']).filter((a): a is string => typeof a === 'string'),
    recent: arr<unknown>(raw['recent']).filter((a): a is string => typeof a === 'string'),
    prs: arr<unknown>(raw['prs']).filter(isObject).filter((p) => typeof p['number'] === 'number') as unknown as Lane['prs'],
    nodes: arr<unknown>(raw['nodes']).filter(isObject).filter((n) => typeof n['node'] === 'string')
      .map((n) => {
        const {runs: _runs, runs_total: _total, loops: _loops, role, plan, ...rest} = n;
        const loops = toLoops(n['loops']);
        return {retries: 0, needs: [], when: '', retry: null, agent: '', live: '', ref: '', human: null, progress: '', result: '', ...rest,
          ...toNodeRuns(n), gate: toGateView(n['gate']), ...(loops ? {loops} : {}),
          ...(typeof role === 'string' ? {role} : {}), ...(typeof plan === 'boolean' ? {plan} : {})};
      }) as unknown as Lane['nodes'],
    goal: isObject(raw['goal']) ? (raw['goal'] as unknown as Lane['goal']) : null,
    ...((s) => (s ? {standup: s} : {}))(toStandup(raw['standup'])),
    state_since: typeof raw['state_since'] === 'string' ? raw['state_since'] : null,
    // view.json writes closed "" for a lane that never closed: that is no close time
    closed: typeof raw['closed'] === 'string' && raw['closed'].trim() !== '' ? raw['closed'] : null,
    ...(typeof raw['close_id'] === 'string' ? {close_id: raw['close_id']} : {}),
    ...(str(raw['epic']) ? {epic: str(raw['epic'])} : {}),
    ...(str(raw['created']) ? {created: str(raw['created'])} : {}),
    ...(str(raw['priority']) ? {priority: str(raw['priority'])} : {}),
    ...(str(raw['replaces']) ? {replaces: str(raw['replaces'])} : {}),
    ...(Array.isArray(raw['replaced_by']) ? {replaced_by: raw['replaced_by'].filter((n): n is string => typeof n === 'string')} : {}),
    ...(Array.isArray(raw['orchestrators']) ? {orchestrators: raw['orchestrators'].filter(isObject).map(parseOrchestrator).filter((o): o is Orchestrator => o !== null)} : {}),
    ...(isObject(raw['closed_keep']) && typeof raw['closed_keep']['value'] === 'string'
      ? {closed_keep: {value: raw['closed_keep']['value'], from: str(raw['closed_keep']['from'])}} : {}),
    ...(raw['slim'] === true ? {slim: true} : {}),
    finished: raw['finished'] === true,
    ...(raw['ci_ignored'] === true ? {ci_ignored: true} : {}),
    ...(typeof raw['stuck_after'] === 'number' ? {stuck_after: raw['stuck_after']} : {}),
    ...(raw['conflict'] === true ? {conflict: true} : {}),
    ...(Array.isArray(raw['dismissed_cards']) ? {dismissed_cards: raw['dismissed_cards'].filter((c): c is string => typeof c === 'string')} : {}),
    manual: raw['manual'] === true,
    queue: toQueue(raw['queue']),
    start: toStart(raw['start']),
    ...((m) => (m ? {monitor: m} : {}))(toMonitor(raw['monitor'])),
    ...((g) => (g ? {ingest: g} : {}))(toIngest(raw['ingest'])),
    ...(isObject(raw['ingest_from']) ? {ingest_from: {lane: str(raw['ingest_from']['lane']), id: str(raw['ingest_from']['id'])}} : {}),
    ...(Array.isArray(raw['waiting_needs']) ? {waiting_needs: raw['waiting_needs'].filter(isObject).filter((w) => typeof w['id'] === 'number')
      .map((w) => ({session: str(w['session']), id: w['id'] as number, title: str(w['title'])}))} : {}),
    ...((lc) => (lc ? {lifecycle: lc} : {}))(toLifecycle(raw['lifecycle'])),
    gh: toGhFacts(raw['gh']),
    review: toReview(raw['review']),
    ...toStats(raw),
    ...toFlowFields(raw),
    ...toAudit(raw),
    ...((c) => (c ? {costs: c} : {}))(toCosts(raw['costs'])),
  };
}

/** The observability tab's fields (src/view.sh): audit lines, the history total and the decide.sh records; each only when sent. */
function toAudit(raw: Raw): Partial<Lane> {
  const out: {-readonly [K in keyof Lane]?: Lane[K]} = {};
  if (Array.isArray(raw['audit'])) out.audit = raw['audit'].filter((a): a is string => typeof a === 'string');
  if (count(raw['history'])) out.history_total = raw['history'];
  if (Array.isArray(raw['decisions'])) {
    out.decisions = raw['decisions'].filter(isObject).map((d): Decision => ({
      id: typeof d['id'] === 'number' ? d['id'] : null, at: str(d['at']), tier: str(d['tier'], typeof d['tier'] === 'number' ? String(d['tier']) : ''),
      class: str(d['class']), node: str(d['node']), what: str(d['what']), why: str(d['why']), source: str(d['source']),
    }));
    out.decisions_total = count(raw['decisions_total']) ? raw['decisions_total'] : out.decisions.length;
  }
  return out;
}

/** The cost cache of a lane (view.json "costs", from costs.sh), or undefined when missing or of another schema. Bad fields read as 0 or empty. */
function toCosts(v: unknown): LaneCosts | undefined {
  if (!isObject(v) || v['schema'] !== 1) return undefined;
  const n = (x: unknown): number => (typeof x === 'number' && Number.isFinite(x) && x >= 0 ? x : 0);
  const strs = (x: unknown): string[] => (Array.isArray(x) ? x.filter((s): s is string => typeof s === 'string') : []);
  const tok = (x: unknown): Tokens => {
    const t = isObject(x) ? x : {};
    return {input: n(t['input']), output: n(t['output']), cache_read: n(t['cache_read']), cache_write: n(t['cache_write'])};
  };
  const sum = (x: unknown): CostSum => {
    const s = isObject(x) ? x : {};
    return {tokens: tok(s['tokens']), cost: n(s['cost']), unpriced: strs(s['unpriced']), messages: n(s['messages'])};
  };
  const runs = (Array.isArray(v['runs']) ? v['runs'] : []).filter(isObject).map((r): CostRun => ({
    ...sum(r), cost: typeof r['cost'] === 'number' && Number.isFinite(r['cost']) ? r['cost'] : null,
    node: str(r['node']), n: n(r['n']), kind: str(r['kind']), start: strOrNull(r['start']), unknown: r['unknown'] === true, partial: r['partial'] === true,
  }));
  const missing = (Array.isArray(v['missing']) ? v['missing'] : []).filter(isObject).map((m): CostMissing => ({name: str(m['name']), node: str(m['node']), kind: str(m['kind']), why: str(m['why'])}));
  const loops = (Array.isArray(v['loops']) ? v['loops'] : []).filter(isObject).map((l): CostLoop => ({from: str(l['from']), to: str(l['to']), fired: n(l['fired']), nodes: strs(l['nodes'])}));
  const o = isObject(v['orchestrator']) ? v['orchestrator'] : {};
  const t = isObject(v['total']) ? v['total'] : {};
  const wo = isObject(t['with_orchestrator']) ? t['with_orchestrator'] : {};
  const ad = isObject(v['after_done']) ? v['after_done'] : {};
  const p = isObject(v['prices']) ? v['prices'] : {};
  return {
    at: str(v['at']), until: strOrNull(v['until']), prices: {date: str(p['date']), source: str(p['source'])}, runs, rest: sum(v['rest']), loops, missing,
    afterDone: {tokens: tok(ad['tokens']), cost: n(ad['cost'])},
    orchestrator: {sessions: n(o['sessions']), lane: sum(o['lane']), shared: sum(o['shared']), rule: str(o['rule'])},
    total: {tokens: tok(t['tokens']), cost: n(t['cost']), unknown: t['unknown'] === true, unpriced: strs(t['unpriced']),
      withOrchestrator: {tokens: tok(wo['tokens']), cost: n(wo['cost'])}},
  };
}
