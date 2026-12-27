// The panel's real source: everything the bash panel's refresh read, read on
// change instead of on a timer.
//   lanes   FileSource over the lane folders. The folders are given (--view-dir)
//           or found by `discover` (scripts/panel-sources.sh) at the start, and
//           again only when the repository registry file changes.
//   needs   what the orchestrators need from the user: `needs` of each session
//           file (<state>/herdr-graph/sessions/*.yaml), read with readBounded
//           (1 MiB) once per changed file, and that text turned into JSON by
//           `sessionToJson` (yq on standard input: it never gets the path).
//   notes   the user's notes: `ideas` of the same session files (session.sh idea, the note skill).
//   servers servers.json and servers-state.json (scripts/servers.sh writes them): the SERVERS group.
//   terminals terminals.json (scripts/terminal.sh writes it): the TERMINALS group.
//   ghStale the GitHub facts stale line, from the fetcher's status.json.
//   alerts  a footer alert that asks something of the user (stale GitHub facts, a view newer than
//           the panel, no lane folder) is also one NEEDS YOU item (OrchestratorNeed.alert). The user's
//           dismissal of an occurrence (panel-ui.json dismissed_alerts) hides the item and the line.
//   epics   what `epic.sh show --json` gives (source/epics-source.ts), run when a file of the epics changes.
//   now     a clock for the durations; it reads no file and spawns nothing.
// While nothing changes it spawns nothing: one stat per watched file per poll. Only the first reads
// block; a poll waits for its files outside the main thread, which takes the keys, and one poll runs
// at a time. A file that could not be read keeps its last content, and the next poll reads it again.

import {statSync, watch, type FSWatcher} from 'node:fs';
import {readdir} from 'node:fs/promises';
import {readBounded, readBoundedSync, stampAt, stampOf, type Bounded} from './bounded-read.js';
import {basename, dirname, join} from 'node:path';
import {toFiles} from '../model/file-refs.js';
import {parseResults, parseServers} from '../model/servers.js';
import {parseTerminals} from '../model/terminals.js';
import type {OrchestratorNeed, Server, ServerResult, Terminal, UserNote, ViewSnapshot} from '../model/types.js';
import {EpicsSource, type EpicsSourceOptions} from './epics-source.js';
import {FileSource, newerLine} from './file-source.js';
import {ghStaleOf, type GhStale} from './gh-stale.js';
import {pollDismissedAlerts, readDismissedAlerts} from './ui-state.js';
import type {ViewSource} from './view-source.js';

export interface LiveSourceOptions {
  /** Fixed lane folders (--view-dir); without them `discover` finds them. */
  readonly laneDirs?: readonly string[];
  readonly discover?: () => Promise<readonly string[]>;
  /** The repository registry: a change runs `discover` again. */
  readonly registryPath?: string;
  readonly sessionDir: string;
  readonly ghStatusPath: string;
  /** servers.json and servers-state.json; without them the snapshot has no servers part. */
  readonly serversPath?: string;
  readonly serversStatePath?: string;
  /** terminals.json; without it the snapshot has no terminals part. */
  readonly terminalsPath?: string;
  /** panel-ui.json, for the dismissed alerts; without it none is dismissed. */
  readonly uiStatePath?: string;
  /** One session file's text (YAML) as JSON text: yq -o=json -p=yaml - (source/yq.ts). */
  readonly sessionToJson: (text: string) => Promise<string>;
  readonly pollMs: number;
  readonly debounceMs: number;
  readonly watch: boolean;
  /** How often "now" moves for the durations. */
  readonly clockMs: number;
  /** The epics: epic.sh and its file; without it the panel has none. */
  readonly epics?: EpicsSourceOptions;
  /** After each refresh of the lane folders that read a changed file (FileSource onRefresh). */
  readonly onRefresh?: (startMs: number, endMs: number) => void;
}

interface SessionState {
  stamp: string;
  needs: readonly OrchestratorNeed[];
  notes: readonly UserNote[];
  /** Why the last read was refused (a FIFO, over 1 MiB); the last needs stay. */
  problem: string;
}

/** At most this much of a session file is read; at most this much of status.json. */
export const SESSION_MAX = 1024 * 1024;
export const STATUS_MAX = 64 * 1024;

const isObject = (v: unknown): v is Record<string, unknown> => typeof v === 'object' && v !== null && !Array.isArray(v);

/** The session name of the alert items: no session file has it. */
const ALERT_SESSION = '(panel)';
const NO_FOLDER = 'no lane folder found (scripts/panel-sources.sh): start a lane, or pass --view-dir';

/** A file's change stamp, or "missing"; it blocks (the first reads). */
function stampNow(path: string): string {
  try {
    return stampOf(statSync(path));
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
    // no reason that needs a person: the orchestrator decides it (an item of an older release)
    if (typeof n['terminal'] !== 'number' && (typeof n['person'] !== 'string' || n['person'] === '')) continue;
    const prompts = Array.isArray(n['prompts']) ? n['prompts'].filter((p): p is string => typeof p === 'string') : [];
    const title = typeof n['title'] === 'string' && n['title'] !== '' ? {title: n['title']} : {};
    const str = (k: string, v: unknown): Record<string, string> => (typeof v === 'string' && v !== '' ? {[k]: v} : {});
    const files = toFiles(n['files']);
    needs.push({session, id: n['id'], ...title, text: typeof n['text'] === 'string' ? n['text'] : '', prompts, ...(n['group'] === true ? {group: true} : {}),
      ...str('at', n['at']), ...str('lane', n['lane']), ...str('repo', n['repo']), ...str('pane', n['pane']), ...(typeof n['terminal'] === 'number' ? {terminal: n['terminal']} : {}), ...str('orchestrator', data['orchestrator']), ...(files ? {files} : {})});
  }
  return needs;
}

/** The user's notes (`ideas`) of one session file's JSON; an entry without a name is skipped. */
export function sessionNotes(session: string, text: string): UserNote[] {
  const data: unknown = JSON.parse(text);
  if (!isObject(data)) throw new Error('not a session object');
  const raw = Array.isArray(data['ideas']) ? data['ideas'] : [];
  const notes: UserNote[] = [];
  for (const n of raw) {
    if (!isObject(n) || typeof n['name'] !== 'string' || n['name'] === '') continue;
    const entries = (Array.isArray(n['entries']) ? n['entries'] : [])
      .filter(isObject)
      .map((e) => ({text: typeof e['text'] === 'string' ? e['text'] : '', at: typeof e['at'] === 'string' ? e['at'] : ''}));
    notes.push({session, name: n['name'], ...(typeof n['at'] === 'string' && n['at'] !== '' ? {at: n['at']} : {}), entries});
  }
  return notes;
}

/** One of the two files of the servers, or the one of the terminals: read again when it changes; one that cannot be read keeps the last good list; a removed one is empty. */
class ListFile<T> {
  list: readonly T[] = [];
  problem = '';
  private stamp: string;

  constructor(private readonly path: string, private readonly parse: (text: string) => T[]) {
    this.stamp = stampNow(path);
    this.take(this.stamp === 'missing' ? null : readBoundedSync(path, SESSION_MAX));
  }

  /** True when the list or the problem changed. */
  async check(): Promise<boolean> {
    const stamp = await stampAt(this.path);
    if (stamp === this.stamp) return false;
    this.stamp = stamp;
    const {list, problem} = this;
    this.take(stamp === 'missing' ? null : await readBounded(this.path, SESSION_MAX));
    return list !== this.list || problem !== this.problem;
  }

  private take(read: Bounded | null): void {
    if (read && !read.ok) this.stamp = ''; // read again on the next poll
    try {
      if (read && (!read.ok || read.cut)) throw new Error('not read');
      this.list = read ? this.parse(read.text) : [];
      this.problem = '';
    } catch {
      this.problem = `${basename(this.path)} cannot be read (the last good list stays): ${this.path}`;
    }
  }
}

export class LiveSource implements ViewSource {
  private readonly files: FileSource;
  private readonly epics: EpicsSource | null;
  private readonly listeners = new Set<(snap: ViewSnapshot) => void>();
  private readonly pollers = new Set<() => void>();
  private readonly sessions = new Map<string, SessionState>();
  private readonly watchers: FSWatcher[] = [];
  private readonly timers: NodeJS.Timeout[] = [];
  private readonly stopFiles: () => void;
  private snap: ViewSnapshot;
  private ghStamp = '';
  private ghStale: GhStale | null = null;
  private uiStamp = '';
  private dismissed: Readonly<Record<string, string>> = {};
  private readonly servers: ListFile<Server> | null;
  private readonly results: ListFile<ServerResult> | null;
  private readonly terminals: ListFile<Terminal> | null;
  private registryStamp = '';
  private discovering = false;
  private discoverAgain = false;
  private discoverProblem = '';
  private debounce: NodeJS.Timeout | null = null;
  private checking = false;
  private checkAgain = false;
  private closed = false;

  constructor(private readonly opt: LiveSourceOptions) {
    this.files = new FileSource(opt.laneDirs ?? [], {debounceMs: opt.debounceMs, pollMs: opt.pollMs, watch: opt.watch, ...(opt.onRefresh ? {onRefresh: opt.onRefresh} : {})});
    this.epics = opt.epics ? new EpicsSource(opt.epics, () => this.emit()) : null;
    this.ghStamp = stampNow(opt.ghStatusPath);
    if (this.ghStamp !== 'missing') this.takeGh(readBoundedSync(opt.ghStatusPath, STATUS_MAX));
    if (opt.uiStatePath) {
      this.uiStamp = stampNow(opt.uiStatePath);
      this.dismissed = readDismissedAlerts(opt.uiStatePath);
    }
    this.servers = opt.serversPath ? new ListFile(opt.serversPath, parseServers) : null;
    this.results = opt.serversStatePath ? new ListFile(opt.serversStatePath, parseResults) : null;
    this.terminals = opt.terminalsPath ? new ListFile(opt.terminalsPath, parseTerminals) : null;
    this.snap = this.build();
    this.stopFiles = this.files.subscribe(() => this.emit());
    if (opt.laneDirs) void this.epics?.setDirs(opt.laneDirs);
    if (!opt.laneDirs) {
      if (opt.registryPath) this.registryStamp = stampNow(opt.registryPath);
      this.runDiscover();
    }
    void this.checkSessions();
    if (opt.watch) {
      const dirs = new Set([opt.sessionDir, ...(opt.serversPath ? [dirname(opt.serversPath)] : []), ...(opt.terminalsPath ? [dirname(opt.terminalsPath)] : []), dirname(opt.ghStatusPath), ...(opt.registryPath && !opt.laneDirs ? [dirname(opt.registryPath)] : [])]);
      for (const dir of dirs) this.watchDir(dir);
    }
    this.timers.push(setInterval(() => { if (!this.checking) void this.checkAll(); }, opt.pollMs));
    this.timers.push(setInterval(() => this.emit(), opt.clockMs));
  }

  current(): ViewSnapshot {
    return this.snap;
  }

  subscribe(onChange: (snap: ViewSnapshot) => void): () => void {
    this.listeners.add(onChange);
    return () => { this.listeners.delete(onChange); };
  }

  want(keys: readonly string[]): void {
    void this.files.want(keys);
  }

  hold(ms: number): void {
    this.files.hold(ms);
  }

  /** r: the epics are read again, also with no change of their files. */
  refresh(): void {
    void this.epics?.refresh();
  }

  onPoll(onPoll: () => void): () => void {
    this.pollers.add(onPoll);
    return () => { this.pollers.delete(onPoll); };
  }

  /** Stops every watcher and timer (tests; the panel ends with its process). */
  close(): void {
    this.closed = true;
    this.epics?.close();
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
        this.debounce = setTimeout(() => void this.checkAll(), this.opt.debounceMs);
      });
      w.on('error', () => w.close());
      this.watchers.push(w);
    } catch {
      // a folder that does not exist yet, or cannot be watched, is still polled
    }
  }

  /** One look at every file; one asked for while it runs (a folder event) follows it. */
  private async checkAll(): Promise<void> {
    if (this.closed) return;
    if (this.checking) { this.checkAgain = true; return; }
    this.checking = true;
    try {
      const [, , , gh, dismissed, servers, results, terminals] = await Promise.all([this.checkRegistry(), this.checkSessions(), this.epics?.check(), this.checkGh(), this.checkDismissed(), this.servers?.check(), this.results?.check(), this.terminals?.check()]);
      if (this.closed) return;
      if (gh || dismissed || servers || results || terminals) this.emit();
      for (const p of this.pollers) p();
    } finally {
      this.checking = false;
    }
    if (this.checkAgain) { this.checkAgain = false; void this.checkAll(); }
  }

  private async checkRegistry(): Promise<void> {
    if (this.opt.laneDirs || !this.opt.registryPath) return;
    const stamp = await stampAt(this.opt.registryPath);
    if (this.closed || stamp === this.registryStamp) return;
    this.registryStamp = stamp;
    this.runDiscover();
  }

  /** Finds the lane folders; a run asked for while one runs follows it. */
  private runDiscover(): void {
    const discover = this.opt.discover;
    if (!discover) return;
    if (this.discovering) { this.discoverAgain = true; return; }
    this.discovering = true;
    discover().then(
      (dirs) => {
        this.discoverProblem = dirs.length ? '' : NO_FOLDER;
        this.files.setDirs(dirs);
      },
      (err: unknown) => {
        this.discoverProblem = `lane folders not found: ${err instanceof Error ? err.message : String(err)}`;
      },
    ).finally(() => {
      this.discovering = false;
      if (this.closed) return;
      void this.epics?.setDirs(this.files.dirs());
      this.emit();
      if (this.discoverAgain) { this.discoverAgain = false; this.runDiscover(); }
    });
  }

  /** Reads the session files whose stamp changed; a removed file takes its needs away. */
  private async checkSessions(): Promise<void> {
    const names = (await readdir(this.opt.sessionDir).catch((): string[] => [])).filter((n) => n.endsWith('.yaml'));
    const present = new Map(await Promise.all(names.map(async (n) => {
      const path = join(this.opt.sessionDir, n);
      return [path, await stampAt(path)] as const;
    })));
    if (this.closed) return;
    let removed = false;
    for (const path of this.sessions.keys()) {
      if (!present.has(path)) { this.sessions.delete(path); removed = true; }
    }
    for (const [path, stamp] of present) {
      const st = this.sessions.get(path) ?? {stamp: '', needs: [], notes: [], problem: ''};
      if (stamp === st.stamp) continue;
      st.stamp = stamp;
      this.sessions.set(path, st);
      const session = basename(path, '.yaml');
      // a bounded snapshot of the file goes to yq on standard input: a file that turned into a
      // FIFO or grew past the limit after the stamp is refused here, never handed on
      const current = (): boolean => !this.closed && this.sessions.get(path) === st && st.stamp === stamp;
      readBounded(path, SESSION_MAX).then((read) => {
        if (!current()) return undefined;
        const problem = !read.ok ? `session file ${read.reason} (last needs kept): ${path}` : read.cut ? `session file over 1 MiB (last needs kept): ${path}` : '';
        if (problem || !read.ok || read.cut) {
          if (!read.ok) st.stamp = '';
          if (problem !== st.problem) { st.problem = problem; this.emit(); }
          return undefined;
        }
        return this.opt.sessionToJson(read.text).then((json) => {
          if (!current()) return;
          try {
            st.needs = sessionNeeds(session, json);
            st.notes = sessionNotes(session, json);
          } catch {
            return; // a session file that cannot be parsed keeps its last needs
          }
          st.problem = '';
          this.emit();
        });
      }).catch(() => undefined);
    }
    if (removed) this.emit();
  }

  /** Re-reads status.json when it changed; true when the stale line changed. */
  private async checkGh(): Promise<boolean> {
    const stamp = await stampAt(this.opt.ghStatusPath);
    if (stamp === this.ghStamp) return false;
    this.ghStamp = stamp;
    const read = stamp === 'missing' ? null : await readBounded(this.opt.ghStatusPath, STATUS_MAX);
    if (read && !read.ok) this.ghStamp = '';
    return this.takeGh(read);
  }

  /** Takes status.json as read (null: there is none); true when the stale line changed. */
  private takeGh(read: Bounded | null): boolean {
    let stale: GhStale | null = null;
    if (read) {
      try {
        if (!read.ok || read.cut) throw new Error('not read');
        stale = ghStaleOf(JSON.parse(read.text));
      } catch {
        stale = this.ghStale; // a half-written, refused or too large file keeps the last line
      }
    }
    if (stale?.line === this.ghStale?.line && stale?.since === this.ghStale?.since && JSON.stringify(stale?.detail) === JSON.stringify(this.ghStale?.detail)) return false;
    this.ghStale = stale;
    return true;
  }

  /** Re-reads the dismissed alerts when panel-ui.json changed (this panel or another wrote it); true when it was read. */
  private async checkDismissed(): Promise<boolean> {
    if (!this.opt.uiStatePath) return false;
    const stamp = await stampAt(this.opt.uiStatePath);
    if (stamp === this.uiStamp) return false;
    const dismissed = await pollDismissedAlerts(this.opt.uiStatePath);
    if (!dismissed) return false;
    this.uiStamp = stamp;
    this.dismissed = dismissed;
    return true;
  }

  private emit(): void {
    if (this.closed) return;
    this.snap = this.build();
    for (const listener of this.listeners) listener(this.snap);
  }

  private build(): ViewSnapshot {
    const lanes = this.files.current();
    const sorted = [...this.sessions.entries()].sort(([a], [b]) => (a < b ? -1 : a > b ? 1 : 0));
    // a need linked to a lane that still works waits under that lane (view.json waiting_needs), not under NEEDS YOU
    const held = new Set(lanes.lanes.flatMap((l) => (l.waiting_needs ?? []).map((w) => `${w.session}:${w.id}`)));
    const needs = sorted.flatMap(([, st]) => st.needs).filter((n) => !held.has(`${n.session}:${n.id}`));
    const notes = sorted.flatMap(([, st]) => st.notes);
    const problems = [...(lanes.problems ?? []), ...(this.discoverProblem ? [this.discoverProblem] : []),
      ...[...this.sessions.values()].map((s) => s.problem).filter(Boolean), ...[this.servers?.problem, this.results?.problem, this.terminals?.problem].filter((p): p is string => Boolean(p))];
    // the alerts that ask something of the user: `of` names this occurrence, `line` its footer lines
    const newer = lanes.viewNewer;
    const alerts = [
      ...(this.ghStale ? [{id: 1, key: 'gh-facts', of: this.ghStale.since, at: this.ghStale.since, title: 'GitHub facts are stale', text: this.ghStale.text, line: this.ghStale.line, detail: this.ghStale.detail}] : []),
      ...(newer ? [{id: 2, key: 'view-newer', of: String(newer), title: 'Update the plugin', text: `The engine writes view.json version ${newer}, which this panel does not know. The panel can miss new data. Update the plugin and restart the panel.`, line: newerLine(newer)}] : []),
      ...(this.discoverProblem === NO_FOLDER ? [{id: 3, key: 'no-lane-folder', of: this.registryStamp, title: 'No lane folder found', text: 'The panel found no lane folder, so it shows no lane. Start a lane, or start the panel with --view-dir.', line: NO_FOLDER}] : []),
    ];
    const hidden = alerts.filter((a) => this.dismissed[a.key] === a.of);
    const items = alerts.flatMap((a): OrchestratorNeed[] => (hidden.includes(a) ? [] : [{session: ALERT_SESSION, id: a.id, title: a.title, text: a.text, prompts: [],
      ...(a.at ? {at: a.at} : {}), alert: {key: a.key, of: a.of, ...('detail' in a && a.detail ? {detail: a.detail} : {})}}]));
    const epics = this.epics?.current();
    return {
      ...lanes,
      ...(epics ? {epics} : {}),
      ...(this.servers ? {servers: {servers: this.servers.list, results: this.results?.list ?? []}} : {}),
      ...(this.terminals ? {terminals: this.terminals.list} : {}),
      needs: [...needs, ...items],
      notes,
      now: new Date().toISOString(),
      problems: problems.filter((p) => !hidden.some((a) => p.startsWith(a.line))),
      ghStale: hidden.some((a) => a.key === 'gh-facts') ? '' : this.ghStale?.line ?? '',
    };
  }
}
