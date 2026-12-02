// The panel's real source: everything the bash panel's refresh read, read on
// change instead of on a timer.
//   lanes   FileSource over the lane folders. The folders are given (--view-dir)
//           or found by `discover` (scripts/panel-sources.sh) at the start, and
//           again only when the repository registry file changes.
//   needs   what the orchestrators need from the user: `needs` of each session
//           file (<state>/herdr-graph/sessions/*.yaml), turned into JSON by
//           `sessionToJson` (yq) once per changed file.
//   ghStale the GitHub facts stale line, from the fetcher's status.json.
//   now     a clock for the durations; it reads no file and spawns nothing.
// While nothing changes it spawns nothing: one stat per watched file per poll.

import {readdirSync, readFileSync, statSync, watch, type FSWatcher} from 'node:fs';
import {basename, dirname, join} from 'node:path';
import type {OrchestratorNeed, ViewSnapshot} from '../model/types.js';
import {FileSource} from './file-source.js';
import {staleLine} from './gh-stale.js';
import type {ViewSource} from './view-source.js';

export interface LiveSourceOptions {
  /** Fixed lane folders (--view-dir); without them `discover` finds them. */
  readonly laneDirs?: readonly string[];
  readonly discover?: () => Promise<readonly string[]>;
  /** The repository registry: a change runs `discover` again. */
  readonly registryPath?: string;
  readonly sessionDir: string;
  readonly ghStatusPath: string;
  /** One session file as JSON text (yq -o=json). */
  readonly sessionToJson: (path: string) => Promise<string>;
  readonly pollMs: number;
  readonly debounceMs: number;
  readonly watch: boolean;
  /** How often "now" moves for the durations. */
  readonly clockMs: number;
}

interface SessionState {
  stamp: string;
  needs: readonly OrchestratorNeed[];
}

const isObject = (v: unknown): v is Record<string, unknown> => typeof v === 'object' && v !== null && !Array.isArray(v);

/** A file's change stamp, or "missing". */
function stampOf(path: string): string {
  try {
    const s = statSync(path);
    return `${s.mtimeMs}:${s.size}:${s.ino}`;
  } catch {
    return 'missing';
  }
}

/** The `needs` of one session file's JSON; throws when it is not a session object. */
export function sessionNeeds(session: string, text: string): OrchestratorNeed[] {
  const data: unknown = JSON.parse(text);
  if (!isObject(data)) throw new Error('not a session object');
  const raw = Array.isArray(data['needs']) ? data['needs'] : [];
  const needs: OrchestratorNeed[] = [];
  for (const n of raw) {
    if (!isObject(n) || typeof n['id'] !== 'number') continue;
    const prompts = Array.isArray(n['prompts']) ? n['prompts'].filter((p): p is string => typeof p === 'string') : [];
    const title = typeof n['title'] === 'string' && n['title'] !== '' ? {title: n['title']} : {};
    const str = (k: string, v: unknown): Record<string, string> => (typeof v === 'string' && v !== '' ? {[k]: v} : {});
    needs.push({session, id: n['id'], ...title, text: typeof n['text'] === 'string' ? n['text'] : '', prompts,
      ...str('at', n['at']), ...str('lane', n['lane']), ...str('repo', n['repo']), ...str('orchestrator', data['orchestrator'])});
  }
  return needs;
}

export class LiveSource implements ViewSource {
  private readonly files: FileSource;
  private readonly listeners = new Set<(snap: ViewSnapshot) => void>();
  private readonly pollers = new Set<() => void>();
  private readonly sessions = new Map<string, SessionState>();
  private readonly watchers: FSWatcher[] = [];
  private readonly timers: NodeJS.Timeout[] = [];
  private readonly stopFiles: () => void;
  private snap: ViewSnapshot;
  private ghStamp = '';
  private ghStale = '';
  private registryStamp = '';
  private discovering = false;
  private discoverAgain = false;
  private discoverProblem = '';
  private debounce: NodeJS.Timeout | null = null;
  private closed = false;

  constructor(private readonly opt: LiveSourceOptions) {
    this.files = new FileSource(opt.laneDirs ?? [], {debounceMs: opt.debounceMs, pollMs: opt.pollMs, watch: opt.watch});
    this.checkGh();
    this.snap = this.build();
    this.stopFiles = this.files.subscribe(() => this.emit());
    if (!opt.laneDirs) {
      if (opt.registryPath) this.registryStamp = stampOf(opt.registryPath);
      this.runDiscover();
    }
    this.checkSessions();
    if (opt.watch) {
      const dirs = new Set([opt.sessionDir, dirname(opt.ghStatusPath), ...(opt.registryPath && !opt.laneDirs ? [dirname(opt.registryPath)] : [])]);
      for (const dir of dirs) this.watchDir(dir);
    }
    this.timers.push(setInterval(() => this.checkAll(), opt.pollMs));
    this.timers.push(setInterval(() => this.emit(), opt.clockMs));
  }

  current(): ViewSnapshot {
    return this.snap;
  }

  subscribe(onChange: (snap: ViewSnapshot) => void): () => void {
    this.listeners.add(onChange);
    return () => { this.listeners.delete(onChange); };
  }

  onPoll(onPoll: () => void): () => void {
    this.pollers.add(onPoll);
    return () => { this.pollers.delete(onPoll); };
  }

  /** Stops every watcher and timer (tests; the panel ends with its process). */
  close(): void {
    this.closed = true;
    this.stopFiles();
    for (const t of this.timers) clearInterval(t);
    if (this.debounce) clearTimeout(this.debounce);
    for (const w of this.watchers) w.close();
    this.listeners.clear();
  }

  private watchDir(dir: string): void {
    try {
      const w = watch(dir, () => {
        if (this.debounce) clearTimeout(this.debounce);
        this.debounce = setTimeout(() => this.checkAll(), this.opt.debounceMs);
      });
      w.on('error', () => w.close());
      this.watchers.push(w);
    } catch {
      // a folder that does not exist yet, or cannot be watched, is still polled
    }
  }

  private checkAll(): void {
    if (this.closed) return;
    if (!this.opt.laneDirs && this.opt.registryPath) {
      const stamp = stampOf(this.opt.registryPath);
      if (stamp !== this.registryStamp) {
        this.registryStamp = stamp;
        this.runDiscover();
      }
    }
    this.checkSessions();
    if (this.checkGh()) this.emit();
    for (const p of this.pollers) p();
  }

  /** Finds the lane folders; a run asked for while one runs follows it. */
  private runDiscover(): void {
    const discover = this.opt.discover;
    if (!discover) return;
    if (this.discovering) { this.discoverAgain = true; return; }
    this.discovering = true;
    discover().then(
      (dirs) => {
        this.discoverProblem = dirs.length ? '' : 'no lane folder found (scripts/panel-sources.sh): start a lane, or pass --view-dir';
        this.files.setDirs(dirs);
      },
      (err: unknown) => {
        this.discoverProblem = `lane folders not found: ${err instanceof Error ? err.message : String(err)}`;
      },
    ).finally(() => {
      this.discovering = false;
      if (this.closed) return;
      this.emit();
      if (this.discoverAgain) { this.discoverAgain = false; this.runDiscover(); }
    });
  }

  /** Reads the session files whose stamp changed; a removed file takes its needs away. */
  private checkSessions(): void {
    let names: string[] = [];
    try {
      names = readdirSync(this.opt.sessionDir).filter((n) => n.endsWith('.yaml'));
    } catch {
      names = [];
    }
    const present = new Set(names.map((n) => join(this.opt.sessionDir, n)));
    let removed = false;
    for (const path of this.sessions.keys()) {
      if (!present.has(path)) { this.sessions.delete(path); removed = true; }
    }
    for (const path of present) {
      const stamp = stampOf(path);
      const st = this.sessions.get(path) ?? {stamp: '', needs: []};
      if (stamp === st.stamp) continue;
      st.stamp = stamp;
      this.sessions.set(path, st);
      const session = basename(path, '.yaml');
      this.opt.sessionToJson(path).then(
        (text) => {
          if (this.closed || this.sessions.get(path) !== st || st.stamp !== stamp) return;
          try {
            st.needs = sessionNeeds(session, text);
          } catch {
            return; // a session file that cannot be read keeps its last needs
          }
          this.emit();
        },
        () => undefined,
      );
    }
    if (removed) this.emit();
  }

  /** Re-reads status.json when it changed; true when the stale line changed. */
  private checkGh(): boolean {
    const stamp = stampOf(this.opt.ghStatusPath);
    if (stamp === this.ghStamp) return false;
    this.ghStamp = stamp;
    let line = '';
    if (stamp !== 'missing') {
      try {
        line = staleLine(JSON.parse(readFileSync(this.opt.ghStatusPath, 'utf8')));
      } catch {
        line = this.ghStale; // a half-written file keeps the last line
      }
    }
    if (line === this.ghStale) return false;
    this.ghStale = line;
    return true;
  }

  private emit(): void {
    if (this.closed) return;
    this.snap = this.build();
    for (const listener of this.listeners) listener(this.snap);
  }

  private build(): ViewSnapshot {
    const lanes = this.files.current();
    const needs = [...this.sessions.entries()]
      .sort(([a], [b]) => (a < b ? -1 : a > b ? 1 : 0))
      .flatMap(([, st]) => st.needs);
    return {
      ...lanes,
      needs,
      now: new Date().toISOString(),
      problems: [...(lanes.problems ?? []), ...(this.discoverProblem ? [this.discoverProblem] : [])],
      ghStale: this.ghStale,
    };
  }
}
