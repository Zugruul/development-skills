// The real data path: each lane folder's view, read when it changes. The engine
// writes view-panel.json beside view.json (src/view.sh view_slim): every lane,
// a CLOSED one as a summary. That file is read when it is there and not over
// SLIM_LAG older than view.json (an engine that stopped writing it); else
// view.json. A closed lane the user opens (want) gets its full record from
// view.json, read once and kept while it is open and its summary is the same.
// Two ways to learn of a change, both cheap:
//   watch  fs.watch on the folder (the engine writes view.json with mv, so the
//          folder sees a rename); a short debounce joins a burst of events.
//   poll   one stat per file every pollMs, for file systems where watch is
//          silent (WSL /mnt/*, network folders). It only reads on a change.
// A file is read and parsed once per change; a bad or missing file keeps its
// last good lanes, and the footer shows why until a valid file returns.
// The folders can change while it runs (setDirs): LiveSource finds them.

import {statSync, watch, type FSWatcher} from 'node:fs';
import {readBoundedSync} from './bounded-read.js';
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
}

/** At most this much of a view.json is read (readBounded); a larger file is a file problem. */
export const VIEW_MAX = 8 * 1024 * 1024;

/** The panel's slim view beside view.json, and how much older than view.json it may be and still be read. */
export const SLIM_FILE = 'view-panel.json';
export const SLIM_LAG_MS = 30_000;
/** The repository facts beside view.json (engine.sh write_view writes it just before view.json). */
export const REPOS_FILE = 'view-repos.json';
const REPOS_MAX = 1024 * 1024;
/** The standup summary beside view.json (engine.sh write_view, src/standup.sh), read when its own stamp changes. */
export const STANDUP_FILE = 'view-standup.json';
const STANDUP_MAX = 1024 * 1024;
/** Why the engine could not build it (src/standup.sh standup_view_write), one line; gone after a good build. */
export const STANDUP_ERROR_FILE = 'view-standup.error';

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
  /** view-repos.json as last read with the view; null when it is missing or bad (an older engine). */
  repos: RepoFacts | null;
  /** view-standup.json's stamp and its summary as last read; null when it is missing or bad (an older engine). */
  standupStamp: string;
  standup: StandupSummary | null;
  /** view-standup.error's stamp and its first line as last read; empty when it is missing. */
  standupErrorStamp: string;
  standupError: string;
}

/**
 * A summary's identity: a new summary of the lane reads its full record again. Its gh (the
 * facts fetch times) is left out: a fetch changes it on every lane and the record stays good.
 */
const sig = ({gh: _gh, ...rest}: Lane): string => JSON.stringify(rest);

export class FileSource implements ViewSource {
  private readonly files = new Map<string, FileState>();
  private readonly listeners = new Set<(snap: ViewSnapshot) => void>();
  private snap: ViewSnapshot;
  private poll: NodeJS.Timeout | null = null;
  private debounce: NodeJS.Timeout | null = null;
  private heldUntil = 0;
  private wanted: ReadonlySet<string> = new Set();

  constructor(dirs: readonly string[], private readonly opt: FileSourceOptions = FILE_SOURCE_DEFAULTS) {
    for (const dir of dirs) this.files.set(dir, newState());
    this.reload();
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
      const st = newState();
      this.files.set(dir, st);
      if (this.poll) this.watchDir(dir, st);
      changed = true;
    }
    if (!changed) return;
    this.reload();
    this.emit();
  }

  private start(): void {
    for (const [dir, st] of this.files) this.watchDir(dir, st);
    this.poll = setInterval(() => this.check(), this.opt.pollMs);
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
        if (name !== null && String(name) !== 'view.json' && String(name) !== SLIM_FILE && String(name) !== STANDUP_FILE && String(name) !== STANDUP_ERROR_FILE) return;
        if (this.debounce) clearTimeout(this.debounce);
        this.debounce = setTimeout(() => this.check(), this.opt.debounceMs);
      });
      st.watcher.on('error', () => { st.watcher?.close(); st.watcher = null; });
    } catch {
      // a folder that cannot be watched is still polled
    }
  }

  /** Reads the changed files now (tests; the watch and the poll call it). */
  refresh(): void {
    this.check();
  }

  /** The user types: the changed files are read after `ms`, not under the keys. */
  hold(ms: number): void {
    this.heldUntil = Date.now() + ms;
  }

  private check(): void {
    const left = this.heldUntil - Date.now();
    if (left > 0) {
      if (this.debounce) clearTimeout(this.debounce);
      this.debounce = setTimeout(() => this.check(), left);
      return;
    }
    if (this.reload()) {
      this.loadWanted();
      this.emit();
    }
  }

  /**
   * The lanes the user has open (lane keys): each summary among them is shown
   * with its full record from view.json; a summary no longer open drops it.
   */
  want(keys: readonly string[]): void {
    this.wanted = new Set(keys);
    if (this.loadWanted()) this.emit();
  }

  /** Reads the full records the open summaries lack, drops the ones no longer open; true when any changed. */
  private loadWanted(): boolean {
    let changed = false;
    for (const [dir, st] of this.files) {
      const open = new Map<string, Lane>();
      for (const l of st.lanes) if (l.slim && this.wanted.has(laneKey(l))) open.set(laneKey(l), l);
      for (const key of [...st.full.keys()]) {
        const l = open.get(key);
        if (l && st.full.get(key)?.sig === sig(l)) continue;
        st.full.delete(key);
        changed = true;
      }
      const missing = [...open.keys()].filter((k) => !st.full.has(k));
      if (!missing.length) continue;
      const read = readBoundedSync(join(dir, 'view.json'), VIEW_MAX);
      if (!read.ok || read.cut) continue;
      try {
        const byKey = new Map(parseView(read.text).lanes.map((l) => [laneKey(l), l]));
        for (const key of missing) {
          const full = byKey.get(key);
          const summary = open.get(key);
          if (!full || !summary) continue;
          st.full.set(key, {sig: sig(summary), lane: full});
          changed = true;
        }
      } catch {
        // a bad view.json: the summaries stay
      }
    }
    return changed;
  }

  private emit(): void {
    this.snap = this.build();
    for (const listener of this.listeners) listener(this.snap);
  }

  /** Re-reads the files whose stamp changed; true when any did. */
  private reload(): boolean {
    let any = false;
    for (const [dir, st] of this.files) {
      // the standup summary: its own stamp, one stat per poll; read only when it changed
      const ss = stampOf(join(dir, STANDUP_FILE));
      if (ss !== st.standupStamp) {
        any = true;
        st.standupStamp = ss;
        const r = ss === 'missing' ? null : readBoundedSync(join(dir, STANDUP_FILE), STANDUP_MAX);
        st.standup = r && r.ok && !r.cut ? parseStandupSummary(r.text, rootOf(st.lanes, '')) : null;
      }
      const es = stampOf(join(dir, STANDUP_ERROR_FILE));
      if (es !== st.standupErrorStamp) {
        any = true;
        st.standupErrorStamp = es;
        const r = es === 'missing' ? null : readBoundedSync(join(dir, STANDUP_ERROR_FILE), 4096);
        st.standupError = r && r.ok ? (r.text.split('\n')[0] ?? '').trim() : '';
      }
      const {path, stamp, mtimeMs} = pick(dir);
      if (stamp === st.stamp) continue;
      any = true;
      st.stamp = stamp;
      st.mtimeMs = mtimeMs;
      if (stamp === 'missing') {
        // A file that went away (a mount drops, a rename races) keeps its last
        // good lanes, so a lane that needs the user never vanishes; the footer
        // says so until a valid file returns.
        st.problem = st.lanes.length ? `view missing (last good view kept): ${path}` : `no view yet: ${path}`;
        continue;
      }
      // the repository facts, written just before the view: read with each new view
      const facts = readBoundedSync(join(dir, REPOS_FILE), REPOS_MAX);
      st.repos = facts.ok && !facts.cut ? parseRepos(facts.text) : null;
      const read = readBoundedSync(path, VIEW_MAX);
      if (!read.ok || read.cut) {
        // a FIFO, a folder or a file over the limit is never parsed: the last good lanes stay
        st.problem = `${read.ok ? `${basename(path)} over 8 MiB` : `${basename(path)} ${read.reason}`} (last good view kept): ${path}`;
        continue;
      }
      try {
        const parsed = parseView(read.text);
        st.lanes = parsed.lanes;
        st.newer = parsed.newer !== null ? {version: parsed.newer, path} : null;
        st.problem = parsed.skipped ? `${parsed.skipped} view entries skipped: ${path}` : '';
      } catch (err) {
        st.problem = `bad view (last good view kept): ${path}: ${err instanceof Error ? err.message : String(err)}`;
      }
    }
    return any;
  }

  private build(): ViewSnapshot {
    const states = [...this.files.values()];
    const newest = Math.max(0, ...states.map((s) => s.mtimeMs));
    return {
      lanes: states.flatMap((s) => (s.full.size ? s.lanes.map((l) => (l.slim ? s.full.get(laneKey(l))?.lane ?? l : l)) : s.lanes)),
      needs: [],
      writtenAt: new Date(newest || Date.now()).toISOString(),
      now: new Date().toISOString(),
      problems: states.flatMap((s) => [s.newer ? `${newerLine(s.newer.version)} (${s.newer.path})` : '', s.problem]).filter(Boolean),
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
  return {stamp: '', lanes: [], problem: '', newer: null, mtimeMs: 0, watcher: null, full: new Map(), repos: null, standupStamp: '', standup: null, standupErrorStamp: '', standupError: ''};
}

/** The file to read in a lane folder: view-panel.json when it is there and current, else view.json; its stamp. */
function pick(dir: string): {path: string; stamp: string; mtimeMs: number} {
  const at = (name: string): {path: string; stamp: string; mtimeMs: number} | null => {
    const path = join(dir, name);
    try {
      const s = statSync(path);
      return {path, stamp: `${name}:${s.mtimeMs}:${s.size}:${s.ino}`, mtimeMs: s.mtimeMs};
    } catch {
      return null;
    }
  };
  const full = at('view.json');
  const slim = at(SLIM_FILE);
  if (slim && (!full || slim.mtimeMs + SLIM_LAG_MS >= full.mtimeMs)) return slim;
  return full ?? {path: join(dir, 'view.json'), stamp: 'missing', mtimeMs: 0};
}

/** A file's change stamp, or "missing". */
function stampOf(path: string): string {
  try {
    const s = statSync(path);
    return `${s.mtimeMs}:${s.size}:${s.ino}`;
  } catch {
    return 'missing';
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
