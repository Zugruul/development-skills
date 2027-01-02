// The real data path: each lane folder's view, read when it changes. The engine
// writes view-panel.json beside view.json (src/view.sh view_slim): every lane,
// a CLOSED one as a summary. That file is read when it is there; view.json, some
// MB, only when it is missing, or stays over SLIM_LAG older than view.json for
// SLIM_WAIT (an engine that stopped writing it: a tick writes it some seconds
// after view.json). A view.json over VIEW_MAX is not read while the small file is
// there: that one stays, and the footer says so. A closed lane the user opens
// (want) gets its full record from its own small file of view.d when that agrees
// with its summary (a tick can leave it old), else from view.json, read once and
// kept while it is open and its summary is the same.
// Two ways to learn of a change, both cheap:
//   watch  fs.watch on the folder (the engine writes view.json with mv, so the
//          folder sees a rename); a short debounce joins a burst of events.
//   poll   one stat per file every pollMs, for file systems where watch is
//          silent (WSL /mnt/*, network folders). It only reads on a change.
// A file is read and parsed once per change; a bad or missing file keeps its
// last good lanes, and the footer shows why until a valid file returns. A file
// that is there and could not be read is tried again on the next check.
// Only the first read (and that of a new folder) blocks. Each later stat and
// read waits outside the main thread, which takes the keys: one check at a
// time, its results shown together.
// The folders can change while it runs (setDirs): LiveSource finds them.

import {statSync, watch, type FSWatcher, type Stats} from 'node:fs';
import {NO_FILE, readBounded, readBoundedSync, stampOf, statOf, type Bounded} from './bounded-read.js';
import {basename, join} from 'node:path';
import {laneKey} from '../model/derive.js';
import type {Lane, Orchestrator, RepoFacts, StandupSummary, ViewSnapshot} from '../model/types.js';
import {mergeStandupSummaries, parseStandupSummary} from '../model/standup-summary.js';
import {parseRepos, parseView} from './parse-view.js';
import type {ViewSource} from './view-source.js';

export interface FileSourceOptions {
  readonly debounceMs: number;
  readonly pollMs: number;
  readonly watch: boolean;
  /** How long a newer view-panel.json is waited for before view.json is read (SLIM_WAIT_MS). */
  readonly slimWaitMs?: number;
  /** After each refresh that read a changed file: its start and end (epoch ms), for the time log (optime.ts). */
  readonly onRefresh?: (startMs: number, endMs: number) => void;
}

/** At most this much of a view.json is read (readBounded); a larger file is a file problem. */
export const VIEW_MAX = 8 * 1024 * 1024;

const VIEW_FILE = 'view.json';
/** The panel's slim view beside view.json, and how much older than view.json it may be and still be read. */
export const SLIM_FILE = 'view-panel.json';
export const SLIM_LAG_MS = 30_000;
/** How long the panel waits for the small file of a new view.json. */
export const SLIM_WAIT_MS = 30_000;
/** The repository facts beside view.json (engine.sh write_view writes it just before view.json). */
export const REPOS_FILE = 'view-repos.json';
const REPOS_MAX = 1024 * 1024;
/** The standup summary beside view.json (engine.sh write_view, src/standup.sh), read when its own stamp changes. */
export const STANDUP_FILE = 'view-standup.json';
const STANDUP_MAX = 1024 * 1024;
/** Why the engine could not build it (src/standup.sh standup_view_write), one line; gone after a good build. */
export const STANDUP_ERROR_FILE = 'view-standup.error';
/** The per-lane view files and their index (references/view-contract.md, "view.d and view.seq"). */
const LANE_DIR = 'view.d';
const LANE_INDEX = 'index.json';
const INDEX_MAX = 4 * 1024 * 1024;
const LANE_MAX = 4 * 1024 * 1024;
/** A read outside the main thread may take this long: a slow disk under load is no file problem. */
const READ_MS = 30_000;

export const FILE_SOURCE_DEFAULTS: FileSourceOptions = {debounceMs: 20, pollMs: 1000, watch: true};

interface FileState {
  stamp: string;
  lanes: readonly Lane[];
  problem: string;
  /** The view.json of a view_version this panel does not know, else null. */
  newer: {readonly version: number; readonly path: string} | null;
  mtimeMs: number;
  watcher: FSWatcher | null;
  /** The full records of the open summaries, by lane key, with the summary they were read for. */
  full: Map<string, {sig: string; lane: Lane}>;
  /** Why the full record of an open closed lane is not shown; empty when it is, or when none is open. */
  fullProblem: string;
  /** The last read of the view or of its repository facts failed: the next check tries again. */
  retry: boolean;
  /** The same for the full record of an open closed lane. */
  retryFull: boolean;
  /** Since when view-panel.json lags behind view.json (performance.now); null while it does not. */
  lagSince: number | null;
  /** view-repos.json as last read with the view; null when it is missing or bad (an older engine). */
  repos: RepoFacts | null;
  /** view-standup.json's stamp and its summary as last read; null when it is missing or bad (an older engine). */
  standupStamp: string;
  standup: StandupSummary | null;
  /** view-standup.error's stamp and its first line as last read; empty when it is missing. */
  standupErrorStamp: string;
  standupError: string;
}

/** The stats of the watched files of one lane folder, taken together. */
interface Look {
  readonly full: Stats | null;
  readonly slim: Stats | null;
  readonly standup: Stats | null;
  readonly error: Stats | null;
}

/** A read that a reload asks for (readNow and readLater answer it). */
interface Ask {
  readonly path: string;
  readonly max: number;
}
type Reload = Generator<Ask, boolean, Bounded>;

/**
 * A summary's identity: a new summary of the lane reads its full record again. Its gh (the
 * facts fetch times) is left out: a fetch changes it on every lane and the record stays good.
 */
const sig = ({gh: _gh, ...rest}: Lane): string => JSON.stringify(rest);

/** The lane with its repository's GitHub facts (view-repos.json); an entry of an older engine has its own. */
const withGh = (l: Lane, repos: RepoFacts | null): Lane => (l.gh || !repos?.gh ? l : {...l, gh: repos.gh});

export class FileSource implements ViewSource {
  private readonly files = new Map<string, FileState>();
  private readonly listeners = new Set<(snap: ViewSnapshot) => void>();
  private snap: ViewSnapshot;
  private poll: NodeJS.Timeout | null = null;
  private debounce: NodeJS.Timeout | null = null;
  private heldUntil = 0;
  private wanted: ReadonlySet<string> = new Set();
  /** The checks and the wants run one after the other. */
  private queue: Promise<void> = Promise.resolve();
  /** Checks that wait or run. */
  private checks = 0;

  constructor(dirs: readonly string[], private readonly opt: FileSourceOptions = FILE_SOURCE_DEFAULTS) {
    for (const dir of dirs) this.addDir(dir);
    this.snap = this.build();
  }

  current(): ViewSnapshot {
    return this.snap;
  }

  /** The lane folders now; read at once, and watched while anyone listens. */
  dirs(): readonly string[] {
    return [...this.files.keys()];
  }

  subscribe(onChange: (snap: ViewSnapshot) => void): () => void {
    this.listeners.add(onChange);
    if (this.listeners.size === 1) this.start();
    return () => {
      this.listeners.delete(onChange);
      if (this.listeners.size === 0) this.stop();
    };
  }

  /** Replaces the lane folders: a new one is read now, a dropped one takes its lanes away. */
  setDirs(dirs: readonly string[]): void {
    const wanted = new Set(dirs);
    let changed = false;
    for (const [dir, st] of this.files) {
      if (wanted.has(dir)) continue;
      st.watcher?.close();
      this.files.delete(dir);
      changed = true;
    }
    for (const dir of dirs) {
      if (this.files.has(dir)) continue;
      const st = this.addDir(dir);
      if (this.poll) this.watchDir(dir, st);
      changed = true;
    }
    if (changed) this.emit();
  }

  private start(): void {
    for (const [dir, st] of this.files) this.watchDir(dir, st);
    // a poll that comes while a check waits or runs is dropped: the next one is soon
    this.poll = setInterval(() => { if (!this.checks) void this.refresh(); }, this.opt.pollMs);
  }

  private stop(): void {
    if (this.poll) clearInterval(this.poll);
    if (this.debounce) clearTimeout(this.debounce);
    this.poll = null;
    this.debounce = null;
    for (const st of this.files.values()) {
      st.watcher?.close();
      st.watcher = null;
    }
  }

  private watchDir(dir: string, st: FileState): void {
    if (!this.opt.watch || st.watcher) return;
    try {
      st.watcher = watch(dir, (_event, name) => {
        if (name !== null && !(FILES as readonly string[]).includes(String(name))) return;
        if (this.debounce) clearTimeout(this.debounce);
        this.debounce = setTimeout(() => void this.refresh(), this.opt.debounceMs);
      });
      st.watcher.on('error', () => { st.watcher?.close(); st.watcher = null; });
    } catch {
      // a folder that cannot be watched is still polled
    }
  }

  /** Looks for changed files and reads them, after what runs now; resolves when they are shown. While the user types, after it. */
  refresh(): Promise<void> {
    const left = this.heldUntil - Date.now();
    if (left > 0) {
      if (this.debounce) clearTimeout(this.debounce);
      this.debounce = setTimeout(() => void this.refresh(), left);
      return Promise.resolve();
    }
    this.checks += 1;
    return this.next(() => this.check()).finally(() => { this.checks -= 1; });
  }

  /** The user types: the changed files are read and parsed after `ms`, not under the keys. */
  hold(ms: number): void {
    this.heldUntil = Date.now() + ms;
  }

  /**
   * The lanes the user has open (lane keys): each summary among them is shown
   * with its full record; a summary no longer open drops it.
   */
  want(keys: readonly string[]): Promise<void> {
    this.wanted = new Set(keys);
    return this.next(async () => { if (await this.loadWanted()) this.emit(); });
  }

  private next(run: () => Promise<void>): Promise<void> {
    this.queue = this.queue.then(run).catch(() => undefined);
    return this.queue;
  }

  private async check(): Promise<void> {
    const t0 = Date.now();
    const dirs = [...this.files];
    const looks = await Promise.all(dirs.map(([dir]) => lookLater(dir)));
    const changed = await Promise.all(dirs.map(([dir, st], i) => readLater(this.reload(dir, st, looks[i] as Look))));
    const any = changed.some(Boolean);
    if (!any && !dirs.some(([, st]) => st.retryFull)) return;
    if (await this.loadWanted() || any) {
      this.emit();
      this.opt.onRefresh?.(t0, Date.now());
    }
  }

  /** A new lane folder, read at once: nothing of it is on the screen yet. */
  private addDir(dir: string): FileState {
    const st = newState();
    this.files.set(dir, st);
    readNow(this.reload(dir, st, lookNow(dir)));
    return st;
  }

  /** Reads the full records the open summaries lack, drops the ones no longer open; true when any changed. */
  private async loadWanted(): Promise<boolean> {
    let changed = false;
    for (const [dir, st] of [...this.files]) {
      const open = new Map<string, Lane>();
      for (const l of st.lanes) if (l.slim && this.wanted.has(laneKey(l))) open.set(laneKey(l), l);
      for (const key of [...st.full.keys()]) {
        const l = open.get(key);
        if (l && st.full.get(key)?.sig === sig(l)) continue;
        st.full.delete(key);
        changed = true;
      }
      const missing = [...open.values()].filter((l) => !st.full.has(laneKey(l)));
      const {lanes, problem, failed} = missing.length ? await fullRecords(dir, missing) : {lanes: [], problem: '', failed: false};
      st.retryFull = failed;
      for (const lane of lanes) {
        st.full.set(laneKey(lane), {sig: sig(open.get(laneKey(lane)) as Lane), lane: withGh(lane, st.repos)});
        changed = true;
      }
      if (problem !== st.fullProblem) {
        st.fullProblem = problem;
        changed = true;
      }
    }
    return changed;
  }

  private emit(): void {
    this.snap = this.build();
    for (const listener of this.listeners) listener(this.snap);
  }

  /** Takes the files of one folder whose stamp changed, and asks for each read; true when any changed. */
  private *reload(dir: string, st: FileState, look: Look): Reload {
    let any = false;
    // the standup summary: its own stamp; read only when it changed
    const ss = stampOr(look.standup);
    if (ss !== st.standupStamp) {
      const r = look.standup ? yield {path: join(dir, STANDUP_FILE), max: STANDUP_MAX} : null;
      if (!notRead(r)) {
        any = true;
        st.standupStamp = ss;
        st.standup = r && r.ok && !r.cut ? parseStandupSummary(r.text, rootOf(st.lanes, '')) : null;
      }
    }
    const es = stampOr(look.error);
    if (es !== st.standupErrorStamp) {
      const r = look.error ? yield {path: join(dir, STANDUP_ERROR_FILE), max: 4096} : null;
      if (!notRead(r)) {
        any = true;
        st.standupErrorStamp = es;
        st.standupError = r && r.ok ? (r.text.split('\n')[0] ?? '').trim() : '';
      }
    }
    const {path, stamp, mtimeMs, instead} = this.pick(dir, st, look);
    if (stamp === st.stamp && !st.retry) return any;
    const again = stamp === st.stamp;
    st.stamp = stamp;
    st.retry = false;
    st.mtimeMs = mtimeMs;
    if (stamp === 'missing') {
      // A file that went away (a mount drops, a rename races) keeps its last
      // good lanes, so a lane that needs the user never vanishes; the footer
      // says so until a valid file returns.
      st.problem = st.lanes.length ? `view missing (last good view kept): ${path}` : `no view yet: ${path}`;
      return true;
    }
    // the repository facts, written just before the view: read with each new view
    const facts = yield {path: join(dir, REPOS_FILE), max: REPOS_MAX};
    if (notRead(facts)) st.retry = true;
    else st.repos = facts.ok && !facts.cut ? parseRepos(facts.text) : null;
    const read = yield {path, max: VIEW_MAX};
    if (!read.ok || read.cut) {
      // a FIFO, a folder or a file over the limit is never parsed: the last good lanes stay
      const problem = `${read.ok ? `${basename(path)} over 8 MiB` : `${basename(path)} ${read.reason}`} (last good view kept): ${path}`;
      st.retry ||= !read.ok;
      // a try that fails as the one before shows nothing new
      if (again && problem === st.problem) return any;
      st.problem = problem;
      return true;
    }
    try {
      const parsed = parseView(read.text);
      st.lanes = parsed.lanes.map((l) => withGh(l, st.repos));
      st.newer = parsed.newer !== null ? {version: parsed.newer, path} : null;
      st.problem = [instead ? `${VIEW_FILE} over 8 MiB: the older ${SLIM_FILE} is shown: ${path}` : '', parsed.skipped ? `${parsed.skipped} view entries skipped: ${path}` : ''].filter(Boolean).join('; ');
    } catch (err) {
      st.problem = `bad view (last good view kept): ${path}: ${err instanceof Error ? err.message : String(err)}`;
    }
    return true;
  }

  /** The file to read in a lane folder, with its stamp: view-panel.json while it is current or can still come, else view.json; instead: the old view-panel.json, as view.json is over VIEW_MAX. */
  private pick(dir: string, st: FileState, {full, slim}: Look): {path: string; stamp: string; mtimeMs: number; instead?: boolean} {
    const of = (name: string, s: Stats): {path: string; stamp: string; mtimeMs: number} => ({path: join(dir, name), stamp: `${name}:${stampOf(s)}`, mtimeMs: s.mtimeMs});
    if (slim && (!full || slim.mtimeMs + SLIM_LAG_MS >= full.mtimeMs)) {
      st.lagSince = null;
      return of(SLIM_FILE, slim);
    }
    // the small file is the one shown and a tick has just written view.json: the new small one comes some seconds later
    if (slim && st.stamp.startsWith(`${SLIM_FILE}:`)) {
      st.lagSince ??= performance.now();
      if (performance.now() - st.lagSince < (this.opt.slimWaitMs ?? SLIM_WAIT_MS)) return of(SLIM_FILE, slim);
    }
    if (slim && full && full.size > VIEW_MAX) {
      const old = of(SLIM_FILE, slim);
      return {...old, stamp: `instead:${old.stamp}`, instead: true};
    }
    return full ? of(VIEW_FILE, full) : {path: join(dir, VIEW_FILE), stamp: 'missing', mtimeMs: 0};
  }

  private build(): ViewSnapshot {
    const states = [...this.files.values()];
    const newest = Math.max(0, ...states.map((s) => s.mtimeMs));
    return {
      lanes: states.flatMap((s) => (s.full.size ? s.lanes.map((l) => (l.slim ? s.full.get(laneKey(l))?.lane ?? l : l)) : s.lanes)),
      needs: [],
      writtenAt: new Date(newest || Date.now()).toISOString(),
      now: new Date().toISOString(),
      problems: states.flatMap((s) => [s.newer ? `${newerLine(s.newer.version)} (${s.newer.path})` : '', s.problem, s.fullProblem]).filter(Boolean),
      ...((v) => (v > 0 ? {viewNewer: v} : {}))(Math.max(0, ...states.map((s) => s.newer?.version ?? 0))),
      ...mergeRepos(states.map((s) => s.repos)),
      ...((st) => (st ? {standup: st} : {}))(mergeStandupSummaries(states.map((s) => s.standup && s.standup.roots[0] === '' && s.lanes.length ? withRoot(s.standup, rootOf(s.lanes, '')) : s.standup))),
      ...((e) => (e ? {standupError: e} : {}))(states.map((s) => s.standupError).find(Boolean)),
    };
  }
}

/** The alert line of a view.json newer than this panel, without its path. */
export function newerLine(version: number): string {
  return `view.json version ${version} is newer than this panel: update the plugin`;
}

/** The repository facts of every folder: each orchestrator and each repository once (the first folder's copy); none when no folder has the file. */
function mergeRepos(all: readonly (RepoFacts | null)[]): {repos?: RepoFacts} {
  const have = all.filter((r): r is RepoFacts => r !== null);
  if (!have.length) return {};
  const orch = new Map<string, Orchestrator>();
  const keeps = new Map<string, RepoFacts['keeps'][number]>();
  for (const r of have) {
    for (const o of r.orchestrators) if (!orch.has(o.name)) orch.set(o.name, o);
    for (const k of r.keeps) if (!keeps.has(k.root)) keeps.set(k.root, k);
  }
  return {repos: {orchestrators: [...orch.values()], keeps: [...keeps.values()]}};
}

function newState(): FileState {
  return {stamp: '', lanes: [], problem: '', newer: null, mtimeMs: 0, watcher: null, full: new Map(), fullProblem: '', retry: false, retryFull: false, lagSince: null, repos: null, standupStamp: '', standup: null, standupErrorStamp: '', standupError: ''};
}

/** The files a check looks at, in the order of Look. */
const FILES = [VIEW_FILE, SLIM_FILE, STANDUP_FILE, STANDUP_ERROR_FILE] as const;
const toLook = ([full = null, slim = null, standup = null, error = null]: readonly (Stats | null)[]): Look => ({full, slim, standup, error});
const lookLater = async (dir: string): Promise<Look> => toLook(await Promise.all(FILES.map((f) => statOf(join(dir, f)))));
function lookNow(dir: string): Look {
  return toLook(FILES.map((f) => {
    try {
      return statSync(join(dir, f));
    } catch {
      return null;
    }
  }));
}

/** A file's change stamp, or "missing". */
const stampOr = (s: Stats | null): string => (s ? stampOf(s) : 'missing');

/** Whether a file is there and could not be read (a disk too slow, an I/O error): its last content stays, and its stamp is not taken. */
const notRead = (r: Bounded | null): boolean => r !== null && !r.ok && r.reason !== NO_FILE;

/** Runs a reload with reads that block: the first read of a folder. */
function readNow(run: Reload): boolean {
  let at = run.next();
  while (!at.done) at = run.next(readBoundedSync(at.value.path, at.value.max));
  return at.value;
}

/** Runs a reload with reads that leave the main thread free. */
async function readLater(run: Reload): Promise<boolean> {
  let at = run.next();
  while (!at.done) at = run.next(await readBounded(at.value.path, at.value.max, {timeoutMs: READ_MS}));
  return at.value;
}

/** The fields that the engine's summary of a closed lane (src/view.sh VIEW_SLIM_JQ) copies as they are and that tell one state of the lane from another. */
const SAME = ['section', 'base_section', 'state', 'branch', 'owner', 'question_live', 'asks', 'attention', 'closed', 'close_id', 'kept_worktrees', 'epic', 'created', 'priority', 'state_since', 'finished', 'manual', 'queue', 'next_step', 'waiting_merge'] as const satisfies readonly (keyof Lane)[];
/** The fields that it cuts to 200 characters. */
const CUT = ['idea', 'why', 'question'] as const satisfies readonly (keyof Lane)[];

/** What a lane and its summary have in common, from either of them. Not the facts times (gh), nor what is the same for every lane (orchestrators, the stats window). */
const common = (l: Lane): string => JSON.stringify([
  SAME.map((k) => l[k] ?? null), CUT.map((k) => [...(l[k] ?? '')].slice(0, 200).join('')), l.recent.at(-1) ?? null,
  l.questions.map((q) => [q.id, q.text]),
  l.prs.map((p) => [p.number, p.url, p.state, p.isDraft, p.reviewDecision, p.mergedAt].map((v) => v ?? null)),
  l.nodes.map((n) => [n.node, n.status, n.runs_total ?? null]), l.costs?.total ?? null]);

/**
 * The full records of closed lanes: each from its own file of view.d; all of view.json only for a lane that
 * has none, or whose file does not agree with its summary. The engine can leave that file old: a tick that
 * does not get the lock of view.d writes none, and HERDR_GRAPH_VIEW_D=0 stops the writes and keeps the files.
 */
async function fullRecords(dir: string, missing: readonly Lane[]): Promise<{lanes: Lane[]; problem: string; failed: boolean}> {
  const lanes: Lane[] = [];
  const take = (text: string, want: readonly Lane[], ok: (full: Lane, summary: Lane) => boolean = () => true): void => {
    const summaries = new Map(want.map((l) => [laneKey(l), l]));
    try {
      const byKey = new Map(parseView(text).lanes.map((l) => [laneKey(l), l]));
      for (const [key, l] of byKey) {
        const summary = summaries.get(key);
        if (summary && ok(l, summary)) lanes.push(l);
      }
    } catch {
      // not JSON: the next file, else the summary stays
    }
  };
  const files = await laneFiles(dir);
  await Promise.all(missing.map(async (l) => {
    const file = files.find((f) => f.lane === l.lane && f.root === l.root && f.section === l.section && (!l.lane_file || f.lane_file === l.lane_file));
    if (!file) return;
    const read = await readBounded(join(dir, LANE_DIR, file.file), LANE_MAX, {timeoutMs: READ_MS});
    if (read.ok && !read.cut) take(`[${read.text}]`, [l], (full, summary) => common(full) === common(summary));
  }));
  const found = new Set(lanes.map(laneKey));
  const rest = missing.filter((l) => !found.has(laneKey(l)));
  if (!rest.length) return {lanes, problem: '', failed: false};
  const path = join(dir, VIEW_FILE);
  const read = await readBounded(path, VIEW_MAX, {timeoutMs: READ_MS});
  if (!read.ok) return {lanes, problem: '', failed: true};
  if (read.cut) return {lanes, problem: `the full record of ${rest.map((l) => l.lane).join(', ')} is too large to show (view.json over 8 MiB): its summary is shown: ${path}`, failed: false};
  take(read.text, rest);
  return {lanes, problem: '', failed: false};
}

/** One entry of view.d/index.json. */
interface LaneFile {
  readonly file: string;
  readonly lane?: unknown;
  readonly lane_file?: unknown;
  readonly root?: unknown;
  readonly section?: unknown;
}

/** The entries of view.d/index.json that name a plain file of view.d; none when it is missing or bad (an older engine, HERDR_GRAPH_VIEW_D=0). */
async function laneFiles(dir: string): Promise<readonly LaneFile[]> {
  const read = await readBounded(join(dir, LANE_DIR, LANE_INDEX), INDEX_MAX, {timeoutMs: READ_MS});
  if (!read.ok || read.cut) return [];
  try {
    const lanes = (JSON.parse(read.text) as {lanes?: unknown} | null)?.lanes;
    return (Array.isArray(lanes) ? lanes : []).filter((x): x is LaneFile => typeof x?.file === 'string' && /^[A-Za-z0-9_~-][A-Za-z0-9._~-]*\.json$/.test(x.file));
  } catch {
    return [];
  }
}

/** The repository of a lane folder: its lanes' root (every lane of a folder has the same one), else the fallback. */
function rootOf(lanes: readonly Lane[], fallback: string): string {
  return lanes.find((l) => l.root)?.root ?? fallback;
}

/** A summary read before its folder's lanes were known, given their root. */
function withRoot(s: StandupSummary, root: string): StandupSummary {
  return {...s, roots: [root], still_going: s.still_going.map((g) => ({...g, root})), days: s.days.map((d) => ({...d, done: d.done.map((x) => ({...x, root}))}))};
}
