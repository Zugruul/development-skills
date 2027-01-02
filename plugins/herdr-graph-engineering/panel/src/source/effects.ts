// The side effects the panel asks for. mockEffects only reports what the real
// panel would run (--mock). realEffects runs the same commands as the bash panel:
// each one starts after the key's frame, without a shell, and never blocks a key;
// its promise resolves with the line for the footer.

import {spawn} from 'node:child_process';
import {existsSync, readdirSync, readFileSync, statSync} from 'node:fs';
import {join} from 'node:path';
import {fileURLToPath} from 'node:url';
import {cleanText, PANE_LINK} from '../model/markdown.js';
import {focusTarget} from '../model/targets.js';
import {closableMonitor} from '../model/monitor.js';
import {closableIngest} from '../model/ingest.js';
import {shellWord, type StartItem} from '../model/start-message.js';
import {copyable, serverName, webUrl} from '../model/servers.js';
import type {FoldSection} from '../model/row-model.js';
import type {Lane, Server} from '../model/types.js';
import type {AnswerRef} from '../model/requests.js';
import type {Effect} from '../state/update.js';
import {openGuard} from './open-guard.js';
import {runGroup} from './proc.js';
import {epochOk, uiStatePath, writeBoardOwner, writeDismissedAlert, writeEpicsConfig, writeEpicsFolds, writeGraphView, writeLook, writeMapLayout, writeNeedsOpen, writeScreen, writeServersOpen, writeStandupFolds} from './ui-state.js';
import {LOOK_KINDS} from '../model/look.js';
import {SECTION_TITLE} from '../model/derive.js';
import {weekdayText} from '../model/standup-summary.js';

/** What an effect did: ok only when its command exited 0 (the outcome rule); the line for the footer. */
export interface Outcome {
  readonly ok: boolean;
  readonly message: string;
  /** What a command printed for the user to read (the standup note): shown in a popup. */
  readonly text?: string;
}

/** The name of a section that folds as a whole, in a message. */
const FOLD_NAME: Readonly<Record<FoldSection, string>> = {needs: SECTION_TITLE.needs, servers: 'SERVERS'};
const ok = (message: string): Outcome => ({ok: true, message});
const bad = (message: string): Outcome => ({ok: false, message});
/** The first non-empty line of a command's output. */
const firstLine = (out: string): string => out.split('\n').map((l) => l.trim()).find((l) => l !== '') ?? '';

export interface Effects {
  /** Runs one effect; resolves when its command exited, with its outcome. */
  run(effect: Effect): Promise<Outcome>;
  /** Lines that come later, without a key (a waiting prompt typed at last), with the session whose waiting prompt ended (the line may be empty); returns the unsubscribe. */
  listen?(report: (message: string, session?: string) => void): () => void;
}

export const mockEffects: Effects = {
  async run(effect) {
    const message = mockLine(effect);
    if (effect.type === 'standupNote') return {ok: true, message, text: '**Standup since Dec 7**\n\n**Done**\n- **Standup timeline**: [#899](https://github.com/o/r/pull/899)'};
    if (effect.type === 'standupArchive') return {ok: true, message, text: 'Standup archive (before Wed Nov 25)\n\nThu Nov 5\n ✓ Ship the old parser  #1'};
    return {ok: !message.startsWith('no '), message};
  },
};

function mockLine(effect: Effect): string {
    switch (effect.type) {
      case 'focusAgent': {
        const agent = focusTarget(effect.lane);
        return agent ? `mock: herdr agent focus ${agent}` : `no live agent in ${effect.lane.lane}`;
      }
      case 'openUrl': return `mock: open ${cleanText(effect.url)}`;
      case 'openFiles': return `mock: open-files.sh open ${effect.paths.map(cleanText).join(' ')}`;
      case 'sendAnswer': return `mock: herdr agent prompt ${effect.lane.owner} ${answerPrompt(effect.lane, effect.ref, effect.title, effect.text)}`;
      case 'typePrompt': return `mock: sent "${effect.text}" in ${effect.session}`;
      case 'dismiss':
        if (effect.target.kind === 'none') return 'nothing to dismiss here';
        if (effect.target.kind === 'live' || effect.target.kind === 'block') return `mock: ui-asks.sh dismiss-${effect.target.kind} --lane ${effect.lane?.lane ?? ''} --node ${effect.target.node} --agent ${effect.target.agent} --gen ${effect.target.gen}`;
        if (effect.target.kind === 'ui') return `mock: ui-asks.sh dismiss --lane ${effect.lane?.lane ?? ''} --id ${effect.target.id} --created ${effect.target.created}`;
        if (effect.target.kind === 'card') return `mock: ui-asks.sh dismiss-card --lane ${effect.lane?.lane ?? ''} --card "${effect.target.id}"`;
        if (effect.target.kind === 'orch' && effect.target.alert) return `mock: alert ${effect.target.alert.key} dismissed (not saved in --mock)`;
        return effect.target.kind === 'orch'
          ? `mock: session.sh del --session ${effect.target.session} --list needs --id ${effect.target.id}`
          : `mock: lane.sh withdraw --lane ${effect.lane?.lane ?? ''} --id ${effect.target.id} --reason "${DISMISS_REASON}"`;
      case 'stopMonitor': return closableIngest(effect.lane) ? `mock: ingest.sh stop --lane ${effect.lane.lane}` : `mock: monitor.sh stop --monitor ${effect.lane.lane}`;
      case 'startIngest': return `mock: ingest.sh start --lane ${effect.lane.lane}`;
      case 'lifecycleMark': return `mock: lifecycle.sh mark --lane ${effect.lane.lane} --event ${effect.event}`;
      case 'dataToggle': return `mock: panel-action.sh data-toggle --lane ${effect.lane.lane} --repo ${effect.lane.root}`;
      case 'closeLane':
        if (effect.lane.section !== 'closed' && closableMonitor(effect.lane)) return `mock: monitor.sh close --monitor ${effect.lane.lane} --yes`;
        if (effect.lane.section !== 'closed' && closableIngest(effect.lane)) return `mock: ingest.sh close --lane ${effect.lane.lane} --yes`;
        return effect.lane.section === 'closed'
          ? `mock: lane.sh clear --lane ${effect.lane.lane}`
          : `mock: asked ${effect.lane.owner} to clean up ${effect.lane.lane}`;
      case 'doneLane': return `mock: asked ${effect.lane.owner} to mark ${effect.lane.lane} done`;
      case 'startLane': return `mock: lane.sh set --lane ${effect.lane.lane} --key after --value now`;
      case 'disposeWorktree': return `mock: engine.sh dispose-worktree --lane ${effect.lane.lane} --yes`;
      case 'disposeWorktrees': return `mock: engine.sh dispose-worktree for ${effect.lanes.length} CLOSED lanes`;
      // the panel never calls gh: new GitHub facts come from the facts cache, through the engine
      case 'refresh': return 'mock: ghfacts.sh request (the engine loop fetches and ticks; the panel calls no gh)';
      case 'startItem': return effect.owner ? `mock: herdr agent prompt ${effect.owner} "${effect.message.split('\n')[0]} …"` : noOwner(effect.item);
      case 'addressAll': return effect.sends.map((s) => `mock: herdr agent prompt ${s.owner} "Address all NEEDS YOU items v1 …" (${s.count} items)`).join('; ');
      case 'epicsSetup': return `mock: herdr agent prompt ${effect.targets[0] ?? ''} "${effect.message.split('\n')[0]} …"`;
      case 'afkOff': return `mock: herdr agent prompt ${effect.targets[0] ?? ''} "${effect.message.split('\n')[0]} …"`;
      case 'saveView': return `mock: graph tab view ${effect.view} (not saved in --mock)`;
      case 'saveLayout': return `mock: map layout ${effect.layout} (not saved in --mock)`;
      case 'saveScreen': return `mock: top tab ${effect.screen} (not saved in --mock)`;
      case 'saveBoardOwner': return `mock: board owner ${effect.owner} (not saved in --mock)`;
      case 'saveLook': return `mock: look ${LOOK_KINDS.map((k) => `${k} ${effect.look[k]}`).join(', ')} (not saved in --mock)`;
      case 'standupNote': return effect.day ? `mock: lane.sh standup copy --day ${effect.day} --repo ${effect.roots.join(' ')}` : `mock: lane.sh standup summary --note --repo ${effect.roots.join(' ')}`;
      case 'saveStandupFold': return `mock: standup folds ${effect.collapsed.length} (not saved in --mock)`;
      case 'saveEpicsFold': return `mock: epics folds ${effect.folds.length} (not saved in --mock)`;
      case 'saveEpicsConfig': return `mock: epics settings, ${effect.config.hidden.length} states hidden (not saved in --mock)`;
      case 'saveSectionFold': return `mock: ${FOLD_NAME[effect.section]} ${effect.open ? 'open' : 'folded'} (not saved in --mock)`;
      case 'standupArchive': return `mock: lane.sh standup archive --repo ${effect.roots.join(' ')}`;
      case 'serverTick': return cleanText(`mock: servers.sh item ${effect.on ? 'tick' : 'untick'} ${serverArgs(effect.server).join(' ')} --item ${effect.item} --version ${effect.server.version}`);
      case 'serverDelete': return cleanText(`mock: servers.sh del ${serverArgs(effect.server).join(' ')}`);
      case 'terminalShow': return `mock: terminal.sh show --id ${effect.id} --panel`;
      case 'terminalClose': return `mock: terminal.sh close --id ${effect.id} --panel${effect.running ? ' --yes' : ''}`;
      case 'terminalRestage': return `mock: terminal.sh restage --id ${effect.id} --panel`;
      case 'copyText': return `mock: copy ${effect.text}`;
      case 'deleteNote': return `mock: session.sh idea del --session ${effect.session} --name "${effect.name}"`;
      // one lane.sh call per lane, as realEffects runs them: its own --repo, and --closed for a closed lane
      case 'standupShare': return effect.lanes.map((l) => `mock: lane.sh standup share --all --repo ${shellWord(l.root)} --lane ${shellWord(l.lane)}${l.section === 'closed' ? ' --closed' : ''}`).join('; ');
      case 'standupExclude': return `mock: lane.sh standup ${effect.exclude ? 'exclude' : 'include'} --lane ${effect.lane.lane} --id ${effect.id}`;
      case 'standupMark': return effect.write.action === 'mark'
        ? `mock: lane.sh standup mark --lane ${effect.lane.lane} --id ${effect.write.id}`
        : `mock: lane.sh standup unmark --lane ${effect.lane.lane}`;
      case 'closedRequest': return `mock: herdr agent prompt ${effect.targets[0] ?? ''} "${effect.message.split('\n')[0]} …" (${effect.what})`;
      case 'alertFix': return `mock: herdr agent prompt ${effect.targets[0] ?? ''} "${effect.message.split('\n')[0]} …" (fix ${effect.title})`;
    }
}

/** The line when no orchestrator can take a [start]. */
function noOwner(item: StartItem): string {
  return `no orchestrator owns ${item.kind === 'session-need' ? item.session : item.lane.lane}; start it in its chat`;
}

/**
 * The answer as the orchestrator gets it. Its start names the kind, and the orchestrate skill
 * (references/start-item.md, "Answers typed in the panel") has one rule per kind:
 * - "Answer for lane L, recorded question N": lane.sh answer --id N, then the node's agent;
 * - "Answer for lane L, live ask of node N, agent A, ask G": to that agent only, then lane.sh note;
 * - "Answer for lane L, legacy item": an older view's question line, no id and no agent: lane.sh note.
 * Only a recorded question is ever recorded with lane.sh answer. The panel never writes the lane file.
 */
export function answerPrompt(lane: Lane, ref: AnswerRef, title: string, text: string): string {
  const at = `--repo ${shellWord(lane.root)} --lane ${shellWord(lane.lane)}`;
  if (ref.kind === 'line') {
    return `Answer for lane ${lane.lane}, legacy item (no question id, no agent: "${lane.question}"): ${text}. It is no recorded question: find the asking agent (lane.sh item ${at}), send it the answer, then lane.sh note ${at} --text "<the answer>". Never lane.sh answer.`;
  }
  if (ref.kind === 'live') {
    return `Answer for lane ${lane.lane}, live ask of node ${ref.node}, agent ${ref.agent}, ask ${ref.gen} ("${title}"): ${text}. It is no recorded question: send it to agent ${ref.agent} only (herdr agent prompt ${shellWord(ref.agent)} "<the answer>"), then lane.sh note ${at} --node ${shellWord(ref.node)} --text "<the answer>". Never lane.sh answer.`;
  }
  const q = lane.questions.find((x) => x.id === ref.id);
  return `Answer for lane ${lane.lane}, recorded question ${ref.id} (node ${q?.node || '-'}, "${title}"): ${text}. Record it with lane.sh answer ${at} --id ${ref.id} --text "<the answer>", then send it to the node's agent.`;
}

export {focusTarget};

export interface RealEffectsOptions {
  /** The plugin's scripts/ folder (lane.sh, notify.sh, engine.sh). */
  readonly scriptsDir: string;
  /** The orchestrator session folder: <session>.prompt.json marks a prompt that waits to be typed. */
  readonly sessionDir: string;
  readonly env?: NodeJS.ProcessEnv;
  /** How often a waiting prompt is retried (the bash panel: 2 s), and for how long (10 minutes). */
  readonly retryMs?: number;
  readonly retryForMs?: number;
  /** How long an opener may run before it counts as started and is left detached (10 s). */
  readonly openerWindowMs?: number;
  /** The clipboard programs, in order (tests: stubs), and where OSC 52 goes (the terminal). */
  readonly clipboards?: readonly string[];
  readonly terminal?: (text: string) => void;
  /** The clock of the open limit, in ms (open-guard.ts). */
  readonly now?: () => number;
}

interface RunResult {
  readonly code: number;
  readonly out: string;
  readonly stdout?: string;
}

const TIMEOUT_MS = 120_000;

/** Why engine.sh dispose-worktree keeps a checkout (its worktree_kept and dispose_checkout), in short words. */
const KEPT_WHY: readonly (readonly [RegExp, string])[] = [
  [/: the checkout has uncommitted changes/, 'unsaved changes'],
  [/: \d+ commit\(s\) not pushed/, 'unpushed commits'],
  [/: ignored files that are not build output/, 'ignored files'],
  [/: agent .* works in it|: lane .* records the same checkout/, 'in use'],
];
/** The reasons of the kept checkouts ("<path>: <why>"): one reason alone, several with their counts. */
function keptWhy(kept: readonly string[]): string {
  const counts = new Map<string, number>();
  for (const k of kept) {
    const why = KEPT_WHY.find(([re]) => re.test(k))?.[1] ?? 'other reason';
    counts.set(why, (counts.get(why) ?? 0) + 1);
  }
  return counts.size === 1 ? [...counts.keys()].join('') : [...counts].map(([why, n]) => `${n} ${why}`).join(', ');
}

/** A ~/ path with ~ as the home folder; any other target as it is. */
function expandHome(target: string, home: string | undefined): string {
  return target.startsWith('~/') && home ? join(home, target.slice(2)) : target;
}

/**
 * Why a target cannot be opened ('' for a web URL or a regular file): the opener gets only those.
 * A file URL is checked as its local path; one with another host, or that does not parse, is refused.
 */
function notAFile(target: string): string {
  let path = target;
  if (/^file:/i.test(target)) {
    try {
      path = fileURLToPath(target);
    } catch {
      return 'not a local file URL';
    }
  } else if (/^[a-z][a-z0-9+.-]*:/i.test(target)) return '';
  try {
    const st = statSync(path);
    return st.isFile() ? '' : 'not a regular file';
  } catch (err) {
    return (err as NodeJS.ErrnoException).code === 'ENOENT' ? 'no such file' : err instanceof Error ? err.message : String(err);
  }
}

/** An HTML file: a local path, or a file URL, that ends in .html, .htm or .xhtml. */
const isPageFile = (target: string): boolean =>
  /\.x?html?$/i.test(target) && (/^file:/i.test(target) || !/^[a-z][a-z0-9+.-]*:/i.test(target));

/** A path on the message line: cleaned, one line. */
const shownPath = (s: string): string => cleanText(s).replace(/\n/g, ' ');
/** The last non-empty line of a command's output. */
const lastLine = (s: string): string => s.trim().split('\n').at(-1)?.trim() ?? '';
/** ": <last line>" of a failed command's output, or nothing. */
const tail = (s: string): string => (lastLine(s) ? `: ${lastLine(s)}` : '');
/** The epoch fence's own line (hx.sh exit 9: PLUGIN TOO OLD), else nothing: a Herdr failure keeps its plain line. */
const fenced = (code: number, out: string): string => (code === 9 ? tail(out) : '');

/** Plain-English reason for a Herdr JSON error code returned by `herdr agent prompt`. */
const HERDR_PROMPT_ERRORS: Readonly<Record<string, string>> = {
  agent_blocked: 'blocked on a dialog',
  agent_not_found: 'agent not found',
  agent_not_ready: 'not ready yet',
  agent_launch_pending: 'still starting',
  agent_target_ambiguous: 'ambiguous agent target',
  agent_prompt_failed: 'prompt failed',
  empty_agent_prompt: 'empty prompt',
};

/** Extracts Herdr's JSON `error.code` from command output, or null when absent. */
function herdrErrorCode(out: string): string | null {
  for (const line of out.split(/\r?\n/)) {
    const trimmed = line.trim();
    if (!trimmed.startsWith('{') || !trimmed.endsWith('}')) continue;
    try {
      const parsed = JSON.parse(trimmed) as {error?: {code?: unknown}};
      if (typeof parsed?.error?.code === 'string' && parsed.error.code !== '') return parsed.error.code;
    } catch {
      // not a JSON error line
    }
  }
  return null;
}

/** Epoch fence reason (exit 9), else a Herdr JSON error reason (e.g. `: blocked on a dialog`), else ''. */
function promptWhy(code: number, out: string): string {
  if (code === 9) return tail(out);
  const errCode = herdrErrorCode(out);
  if (!errCode) return '';
  return `: ${HERDR_PROMPT_ERRORS[errCode] ?? cleanText(errCode)}`;
}

/** The options that name exactly this server: a local one by its repository, each other one by its project. */
const serverArgs = (s: Server): string[] => ['--type', s.type, '--id', s.id, ...(s.type === 'local' ? ['--repo', s.repo] : ['--project', s.project])];

/** Windows (also from WSL), macOS, Wayland, X11. */
const CLIPBOARDS = ['clip.exe', 'pbcopy', 'wl-copy', 'xclip'] as const;
const CLIPBOARD_MS = 3000;

/** Gives the text to the first program that takes it (standard input, no shell). Its output is not read: wl-copy and xclip stay to serve the clipboard. */
async function toClipboard(text: string, programs: readonly string[], env: NodeJS.ProcessEnv): Promise<boolean> {
  for (const program of programs) {
    const done = await new Promise<boolean>((resolve) => {
      const child = spawn(program, program === 'xclip' ? ['-selection', 'clipboard'] : [], {env, stdio: ['pipe', 'ignore', 'ignore']});
      const timer = setTimeout(() => { child.kill(); resolve(false); }, CLIPBOARD_MS);
      const end = (good: boolean): void => { clearTimeout(timer); resolve(good); };
      child.on('error', () => end(false));
      child.on('exit', (code) => end(code === 0));
      child.stdin.on('error', () => undefined); // a program that ends before it reads
      child.stdin.end(text);
    });
    if (done) return true;
  }
  return false;
}

/** Unquotes a single-line YAML scalar value (plain, single-quoted, or double-quoted). */
function unquoteYaml(raw: string): string {
  const v = raw.trim();
  if (v.length >= 2 && v.startsWith('"') && v.endsWith('"')) {
    try { return String(JSON.parse(v)); } catch { return v.slice(1, -1); }
  }
  if (v.length >= 2 && v.startsWith("'") && v.endsWith("'")) return v.slice(1, -1).replace(/''/g, "'");
  return v;
}

/** Authoritative orchestrator owner recorded in `<state>/panes/<pane_key>.orch`, or null when absent. */
function paneOrchOwner(
  sessionDir: string,
  pane: string,
  bySession: ReadonlyMap<string, {readonly owner: string; readonly pane: string}>,
): string | null {
  const key = pane.replace(/[^A-Za-z0-9]/g, '_');
  try {
    const session = readFileSync(join(sessionDir, '..', 'panes', `${key}.orch`), 'utf8').trim();
    if (!session) return null;
    return bySession.get(session)?.owner ?? session;
  } catch {
    return null;
  }
}

/**
 * Finds the unique recorded Herdr pane for an orchestrator name from the session directory.
 * Reads `<session>.json` mirrors first (written by session.sh), falling back to top-level
 * `pane:` / `orchestrator:` lines in `<session>.yaml`. When multiple session files mention the
 * same pane (e.g. an older session left a stale `pane:` after another session took over the pane),
 * `<state>/panes/<pane_key>.orch` (written by `session.sh set --key pane`) disambiguates the
 * active owner. Returns null when none match or when ownership remains ambiguous.
 */
function sessionPaneFor(sessionDir: string, owner: string): string | null {
  let names: string[];
  try {
    names = readdirSync(sessionDir);
  } catch {
    return null;
  }
  const bySession = new Map<string, {readonly owner: string; readonly pane: string}>();
  const take = (session: string, orch: string, pane: string): void => {
    if (!pane) return;
    bySession.set(session, {owner: orch || session, pane});
  };
  for (const file of names) {
    if (!file.endsWith('.json') || file.endsWith('.events.json') || file.endsWith('.prompt.json')) continue;
    const session = file.slice(0, -'.json'.length);
    try {
      const data = JSON.parse(readFileSync(join(sessionDir, file), 'utf8')) as Record<string, unknown>;
      if (!data || typeof data !== 'object' || Array.isArray(data)) continue;
      const pane = typeof data['pane'] === 'string' ? data['pane'].trim() : '';
      const orch = typeof data['orchestrator'] === 'string' ? data['orchestrator'].trim() : '';
      take(session, orch, pane);
    } catch {
      // ignore unreadable or partial session mirror
    }
  }
  for (const file of names) {
    if (!file.endsWith('.yaml')) continue;
    const session = file.slice(0, -'.yaml'.length);
    if (bySession.has(session)) continue;
    try {
      const text = readFileSync(join(sessionDir, file), 'utf8');
      let pane = '';
      let orch = '';
      for (const line of text.split(/\r?\n/)) {
        const pm = /^pane:[ \t]+(.+)$/.exec(line);
        if (pm?.[1]) pane = unquoteYaml(pm[1]);
        const om = /^orchestrator:[ \t]+(.+)$/.exec(line);
        if (om?.[1]) orch = unquoteYaml(om[1]);
      }
      take(session, orch, pane);
    } catch {
      // ignore unreadable session file
    }
  }
  const entries = [...bySession.values()];
  const panes = [...new Set(entries.filter((e) => e.owner === owner).map((e) => e.pane))].filter((p) => {
    const active = paneOrchOwner(sessionDir, p, bySession);
    return active === null || active === owner;
  });
  if (panes.length !== 1) return null;
  const [pane] = panes;
  if (!pane) return null;
  if (entries.some((e) => e.pane === pane && e.owner !== owner)) {
    if (paneOrchOwner(sessionDir, pane, bySession) !== owner) return null;
  }
  return pane;
}

export function realEffects(opt: RealEffectsOptions): Effects {
  const env = opt.env ?? process.env;
  const reporters = new Set<(message: string, session?: string) => void>();
  const retrying = new Set<string>();
  /** D7: a failed write of panel-ui.json is said once; the choice still holds in memory. */
  let saveFailed = false;

  /**
   * Runs a command without a shell, after the current frame, in a process group of its own (F16:
   * past the time limit the whole group stops, so no child of the script outlives it); resolves
   * with its exit code and output.
   */
  const run = (cmd: string, args: readonly string[]): Promise<RunResult> =>
    new Promise((resolve) => {
      setTimeout(() => {
        void runGroup(cmd, args, {env, timeoutMs: TIMEOUT_MS}).then((r) => resolve({code: r.code, out: r.all, stdout: r.out}));
      }, 0);
    });

  /**
   * Starts the opener (a browser may keep running): a spawn error or an exit other than 0
   * within the window is a failure; exit 0 within it is done; still running after it is done,
   * and it is left detached.
   */
  const open = (cmd: string, args: readonly string[]): Promise<{code: number | 'running'; out: string}> =>
    new Promise((resolve) => {
      setTimeout(() => {
        let out = '';
        let settled = false;
        const finish = (r: {code: number | 'running'; out: string}): void => { if (!settled) { settled = true; resolve(r); } };
        const child = spawn(cmd, args, {env, stdio: ['ignore', 'pipe', 'pipe'], detached: true});
        child.stdout.on('data', (d: Buffer) => { out += d.toString(); });
        child.stderr.on('data', (d: Buffer) => { out += d.toString(); });
        child.on('error', (err) => finish({code: 127, out: (err as NodeJS.ErrnoException).code === 'ENOENT' ? 'ENOENT' : err.message}));
        child.on('close', (code) => finish({code: code ?? 1, out}));
        const window = setTimeout(() => {
          finish({code: 'running', out});
          child.stdout.destroy();
          child.stderr.destroy();
          child.unref();
        }, opt.openerWindowMs ?? 10_000);
        window.unref();
        child.on('close', () => clearTimeout(window));
      }, 0);
    });

  const script = (name: string, args: readonly string[]): Promise<RunResult> => run('bash', [join(opt.scriptsDir, name), ...args]);
  /** engine.sh dispose-worktree of a CLOSED lane: the folders it removed, those it kept ("<path>: <why>"), and why it failed ('' when it did not). */
  const disposeWorktree = async ({lane, root}: Lane): Promise<{readonly removed: readonly string[]; readonly kept: readonly string[]; readonly failed: string}> => {
    const {code, out} = await script('engine.sh', ['dispose-worktree', '--repo', root, '--lane', lane, '--yes']);
    const said = (start: string): string[] => out.split('\n').filter((l) => l.startsWith(start)).map((l) => cleanText(l.slice(start.length)));
    const kept = said('KEPT ');
    return {removed: said(`WORKTREE REMOVED ${lane}: `), kept, failed: code !== 0 && !kept.length ? lastLine(cleanText(out)) || `exit ${code}` : ''};
  };
  /**
   * Every Herdr call of the panel (multi-server P1): hx.sh checks the storage epoch at this moment
   * (a later one: exit 9, PLUGIN TOO OLD, no call) and runs herdr on the one endpoint hx picks.
   */
  const herdr = (args: readonly string[]): Promise<RunResult> => script('hx.sh', args);
  /** Focus the agent in a pane, else the tab of the pane. */
  const goToPane = async (pane: string): Promise<Outcome> => {
    if ((await herdr(['agent', 'focus', pane])).code === 0) return ok(`focused ${pane}`);
    const got = await herdr(['pane', 'get', pane]);
    const tab = got.code === 0 ? /"tab_id"\s*:\s*"([^"]+)"/.exec(got.out)?.[1] : undefined;
    if (!tab) return bad(`could not go to ${pane}: no such pane${fenced(got.code, got.out)}`);
    const {code, out} = await herdr(['tab', 'focus', tab]);
    return code === 0 ? ok(`focused ${pane}`) : bad(`could not go to ${pane} (exit ${code})${fenced(code, out)}`);
  };

  /** Before anything opens on the user's screen: '' or why not (open-guard.ts). One per panel: it holds the limit. */
  const guard = openGuard({env, run, herdr, ...(opt.now ? {now: opt.now} : {})});

  /**
   * Sends a prompt to an orchestrator by name. When Herdr reports `agent_not_found` (nothing was
   * delivered, e.g. after a Herdr restart or manual resume of a client without a SessionStart hook
   * such as agy), checks whether an unnamed agent sits in that orchestrator's recorded session pane,
   * restores its Herdr name (falling back to the pane id if rename fails), and submits once.
   */
  const promptOrchestrator = async (owner: string, message: string): Promise<RunResult> => {
    const first = await herdr(['agent', 'prompt', owner, message]);
    if (first.code === 0 || !/agent_not_found/.test(first.out)) return first;
    const pane = sessionPaneFor(opt.sessionDir, owner);
    if (!pane) return first;
    const got = await herdr(['agent', 'get', pane]);
    if (got.code !== 0) return first;
    let agentName: string | null = null;
    try {
      const parsed = JSON.parse(got.stdout ?? got.out) as {result?: {agent?: {name?: unknown}}};
      const agent = parsed?.result?.agent;
      if (!agent || typeof agent !== 'object') return first;
      agentName = typeof agent.name === 'string' && agent.name !== '' ? agent.name : null;
    } catch {
      return first;
    }
    if (agentName !== null && agentName !== owner) return first;
    let target = owner;
    if (agentName === null) {
      const renamed = await herdr(['agent', 'rename', pane, owner]);
      if (renamed.code !== 0) target = pane;
    }
    return herdr(['agent', 'prompt', target, message]);
  };

  /**
   * One message to the first live orchestrator: the next one only when Herdr says this one does not
   * exist, so nothing was delivered; any other failure may have delivered it, so nothing is sent again.
   */
  const askFirst = async (targets: readonly string[], message: string, what: string): Promise<Outcome> => {
    const gone: string[] = [];
    const said = (): string => gone.map((g) => `${g} is gone; `).join('');
    for (const name of targets) {
      const {code, out} = await promptOrchestrator(name, message);
      if (code === 0) return ok(`${said()}asked ${name} to ${what}`);
      if (/agent_not_found/.test(out)) { gone.push(name); continue; }
      return bad(`${said()}could not reach ${name} (exit ${code})${promptWhy(code, out)}; not sent again; ask in its chat`);
    }
    return bad(`no live orchestrator${gone.length ? ` (${gone.join(', ')} ${gone.length === 1 ? 'is' : 'are'} gone)` : ''}; start one, or ask in its chat`);
  };

  /** The bash panel's prompt poll: retry the waiting prompt while its mark is there. */
  const retryPrompt = (session: string): void => {
    if (retrying.has(session)) return;
    retrying.add(session);
    const mark = join(opt.sessionDir, `${session}.prompt.json`);
    const end = Date.now() + (opt.retryForMs ?? 600_000);
    const again = (): void => {
      if (!existsSync(mark) || Date.now() > end) { retrying.delete(session); return; }
      void script('notify.sh', ['prompt', '--session', session, '--retry']).then(({code, out}) => {
        const line = lastLine(out);
        // exit 0: the mark changed (typed, dropped with its reason, or gone): the line ends its [waiting]
        if (code === 0) for (const r of reporters) r(line, session);
        setTimeout(again, opt.retryMs ?? 2000).unref();
      });
    };
    setTimeout(again, opt.retryMs ?? 2000).unref();
  };

  return {
    listen(report) {
      reporters.add(report);
      return () => reporters.delete(report);
    },
    async run(effect) {
      switch (effect.type) {
        case 'focusAgent': {
          const agent = focusTarget(effect.lane);
          if (!agent) return bad(`no live agent in ${effect.lane.lane}`);
          const {code, out} = await herdr(['agent', 'focus', agent]);
          return code === 0 ? ok(`focused ${agent}`) : bad(`could not focus ${agent} (exit ${code})${fenced(code, out)}`);
        }
        case 'openUrl': {
          // a plan view: one stat; a missing file says so and starts no opener
          if (effect.missing !== undefined && !existsSync(effect.url)) return bad(effect.missing);
          // a pane's [go to]: focus the agent in it, else the pane's tab
          if (effect.url.startsWith(PANE_LINK)) return goToPane(effect.url.slice(PANE_LINK.length));
          // a server's link: checked again here, and as an opener may get it
          const web = effect.web ? webUrl(effect.url) : null;
          if (effect.web && web === null) return bad(`could not open ${shownPath(effect.url)}: not a web link`);
          // a file goes to the opener only when it is a regular file (never a folder, a FIFO or a device)
          // a ~/ path is in the home folder; the footer line shows the target cleaned, the opener gets it as written
          const target = web ?? expandHome(effect.url, env['HOME']);
          const shown = cleanText(effect.url).replace(/\n/g, ' ');
          const refused = notAFile(target);
          if (refused) return bad(`could not open ${shown}: ${refused}`);
          // under the tests (HERDR_GRAPH_TEST_RUN) the system opener is never reached: GRAPH_BROWSER must name a stub
          if (!env['GRAPH_BROWSER'] && env['HERDR_GRAPH_TEST_RUN']) return bad(`could not open ${shown}: no real opener under the tests; set GRAPH_BROWSER`);
          const closed = await guard(target);
          if (closed) return bad(closed);
          let browser = env['GRAPH_BROWSER'] || (process.platform === 'darwin' ? 'open' : 'xdg-open');
          let args = [target];
          // a server's link, and an HTML file as a file URL, go to the web browser (browser-cmd.sh): a bare path opens in the
          // program of its file type, which can be a code editor
          if (!env['GRAPH_BROWSER'] && (web !== null || isPageFile(target))) {
            const got = await script('browser-cmd.sh', [target]);
            const argv = got.out.replace(/\n$/, '').split('\n');
            if (got.code !== 0 || !argv[0]) return bad(`could not open ${shown}: ${lastLine(got.out) || 'no browser found'}`);
            [browser, ...args] = argv as [string, ...string[]];
          }
          const {code, out} = await open(browser, args);
          if (code === 'running') return ok(`opened ${shown} (the opener still runs)`);
          if (code === 0) return ok(`opened ${shown}`);
          if (out === 'ENOENT') return bad(`could not open ${shown}: ${browser} not found; set GRAPH_BROWSER`);
          return bad(`could not open ${shown}: ${browser} failed (exit ${code})${lastLine(out) ? `: ${lastLine(out)}` : ''}`);
        }
        case 'openFiles': {
          // several files of one button are one action; open-files.sh has its own limit on their number
          const closed = await guard(effect.paths.join('\n'));
          if (closed) return bad(closed);
          // open-files.sh checks each path again and picks the program; a path is one argument, after --
          const {code, out} = await script('open-files.sh', ['open', '--', ...effect.paths]);
          const [first] = effect.paths;
          if (code === 0) return ok(`opened ${effect.paths.length === 1 ? shownPath(first ?? '') : `${effect.paths.length} files`}`);
          const refused = out.split('\n').filter((l) => l.startsWith('NOT OPENED ')).map((l) => l.slice('NOT OPENED '.length));
          if (!refused.length) return bad(`could not open the files (exit ${code})${tail(out)}`);
          return bad(`could not open ${shownPath(refused[0] ?? '')}${refused.length > 1 ? ` (and ${refused.length - 1} more)` : ''}`);
        }
        case 'sendAnswer': {
          const {lane, owner} = effect.lane;
          if (!owner) return bad(`no orchestrator owns ${lane}; answer in its chat`);
          const {code, out} = await promptOrchestrator(owner, answerPrompt(effect.lane, effect.ref, effect.title, effect.text));
          return code === 0 ? ok(`answer sent to ${owner} for ${lane}`) : bad(`could not reach ${owner} (exit ${code})${promptWhy(code, out)}; answer in its chat`);
        }
        case 'typePrompt': {
          // notify.sh types it in the orchestrator's input box, never with Enter, or says why not
          const {code, out} = await script('notify.sh', ['prompt', '--session', effect.session, '--id', String(effect.entry), '--index', String(effect.index)]);
          const line = lastLine(out);
          if (line.startsWith('waiting')) retryPrompt(effect.session);
          if (code === 0) return ok(line || `typed "${effect.text}" in ${effect.session}`);
          return bad(line || `could not type in ${effect.session} (exit ${code})`);
        }
        case 'stopMonitor': {
          const {lane, root} = effect.lane;
          if (closableIngest(effect.lane)) {
            const {code, out} = await script('ingest.sh', ['stop', '--repo', root, '--lane', lane]);
            return code === 0 ? ok(`stopped ${lane}: DONE, its files stay`) : bad(`could not stop ${lane}: ${firstLine(out) || `exit ${code}`}`);
          }
          const {code, out} = await script('monitor.sh', ['stop', '--repo', root, '--monitor', lane]);
          return code === 0 ? ok(`stopped ${lane}: its final report, then DONE`) : bad(`could not stop ${lane}: ${firstLine(out) || `exit ${code}`}`);
        }
        case 'startIngest': {
          const {lane, root} = effect.lane;
          const {code, out} = await script('ingest.sh', ['start', '--repo', root, '--lane', lane]);
          return code === 0 ? ok(lastLine(out) || `started the next item of ${lane}`) : bad(`could not start an item of ${lane}: ${firstLine(out) || `exit ${code}`}`);
        }
        case 'lifecycleMark': {
          const {lane, root} = effect.lane;
          const {code, out} = await script('lifecycle.sh', ['mark', '--repo', root, '--lane', lane, '--event', effect.event]);
          return code === 0 ? ok(`${lane}: ${firstLine(out) || effect.event}`) : bad(`could not mark ${lane} ${effect.event}: ${firstLine(out) || `exit ${code}`}`);
        }
        case 'dataToggle': {
          // this panel's own pane id: the data pane follows this panel's selection and opens right of it
          const {lane, root} = effect.lane;
          const pane = env['HERDR_PANE_ID'];
          const {code, out} = await script('panel-action.sh', ['data-toggle', '--lane', lane, '--repo', root, ...(pane ? ['--source', pane] : [])]);
          const line = lastLine(out);
          return code === 0 ? ok(line.startsWith('DATA CLOSED') ? 'data pane closed' : `data pane for ${lane}: ${line.replace(/^DATA OPEN /, '') || 'open'}`)
            : bad(`could not toggle the data pane: ${firstLine(out) || `exit ${code}`}`);
        }
        case 'closeLane': {
          const {lane, root, owner} = effect.lane;
          if (effect.lane.section === 'closed') {
            const {code} = await script('lane.sh', ['clear', '--repo', root, '--lane', lane]);
            return code === 0 ? ok(`cleared ${lane}`) : bad(`could not clear ${lane} (exit ${code})`);
          }
          // a monitor lane: the user said yes in the confirm; monitor.sh close stops and closes it
          if (closableMonitor(effect.lane)) {
            const {code, out} = await script('monitor.sh', ['close', '--repo', root, '--monitor', lane, '--yes']);
            return code === 0 ? ok(`closed ${lane}`) : bad(`could not close ${lane}: ${firstLine(out) || `exit ${code}`}`);
          }
          // an ingest lane: the user said yes in the confirm; ingest.sh close stops and closes it
          if (closableIngest(effect.lane)) {
            const {code, out} = await script('ingest.sh', ['close', '--repo', root, '--lane', lane, '--yes']);
            return code === 0 ? ok(`closed ${lane}`) : bad(`could not close ${lane}: ${firstLine(out) || `exit ${code}`}`);
          }
          if (!effect.lane.finished) return bad(`${lane} is still finishing; close it later`);
          if (!owner) return bad(`no orchestrator owns ${lane}; close it in its chat`);
          // the panel sends this only after its own confirm ([confirm?] or the confirm popup): the orchestrator asks no second time
          const {code, out} = await promptOrchestrator(owner,
            `Close lane ${lane} (${root}): the user pressed close on it in the graph panel and confirmed it there. Do not ask again: run engine.sh close --lane ${lane} --repo ${root} --yes now (it releases what the lane created; a worktree with changes stops the close, then tell the user why).`);
          return code === 0 ? ok(`asked ${owner} to clean up ${lane}`) : bad(`could not reach ${owner} (exit ${code})${promptWhy(code, out)}; close ${lane} in its chat`);
        }
        case 'doneLane': {
          // [move to DONE], confirmed in the panel: the lane's owner releases its agents (dispose.sh), the lane moves to DONE
          const {lane, root, owner} = effect.lane;
          if (!owner) return bad(`no orchestrator owns ${lane}; mark it done in its chat`);
          const {code, out} = await promptOrchestrator(owner,
            `Mark lane ${lane} (${root}) done: the user pressed [move to DONE] in the graph panel and confirmed it there. Do not ask again: run dispose.sh --lane ${lane} --repo ${root} --yes now (it releases the lane's agents; the lane moves to DONE).`);
          return code === 0 ? ok(`asked ${owner} to mark ${lane} done`) : bad(`could not reach ${owner} (exit ${code})${promptWhy(code, out)}; mark ${lane} done in its chat`);
        }
        case 'startLane': {
          // the user's "start it now": lane.sh asks the engine for a tick of the lane, which starts it
          const {lane, root} = effect.lane;
          const {code, out} = await script('lane.sh', ['set', '--repo', root, '--lane', lane, '--key', 'after', '--value', 'now']);
          return code === 0 ? ok(`${lane} starts now: the engine makes its worktree and starts its first step`) : bad(`could not start ${lane}: ${firstLine(out) || `exit ${code}`}`);
        }
        case 'disposeWorktree': {
          // confirmed in the panel; the script checks the checkout and never forces: KEPT <path>: <why> (exit 6)
          const {lane} = effect.lane;
          const {removed, kept, failed} = await disposeWorktree(effect.lane);
          if (kept.length) return bad(`worktree of ${lane} not removed: ${kept.join('; ')}`);
          if (failed) return bad(`could not remove the worktree of ${lane}: ${failed}`);
          return ok(removed.length ? `removed ${removed.join(', ')}; the branch stays` : `${lane} has no worktree left: nothing to remove`);
        }
        case 'disposeWorktrees': {
          // one lane after the other, by the command of the single button: a lane that refuses does not stop the next one
          let removed = 0;
          let gone = 0;
          const kept: string[] = [];
          const failed: string[] = [];
          for (const lane of effect.lanes) {
            const r = await disposeWorktree(lane);
            removed += r.removed.length;
            kept.push(...r.kept);
            if (r.failed) failed.push(`${lane.lane}: ${r.failed}`);
            else if (!r.removed.length && !r.kept.length) gone += 1;
          }
          const more = [...(kept.length ? [`${kept.length} skipped: ${keptWhy(kept)}`] : []), ...(gone ? [`${gone} already gone`] : []),
            ...(failed.length ? [`${failed.length} failed: ${failed[0]}`] : [])];
          const text = `disposed ${removed} worktree${removed === 1 ? '' : 's'}${more.length ? ` (${more.join('; ')})` : ''}`;
          return failed.length ? bad(text) : ok(text);
        }
        case 'dismiss': {
          const {target} = effect;
          if (target.kind === 'orch' && target.alert) {
            // a panel alert: this occurrence stays hidden, also after a restart
            if (!epochOk(env)) return bad(`could not dismiss "${effect.title}": plugin too old for the state folder; update the plugin`);
            try {
              writeDismissedAlert(uiStatePath(env), target.alert);
              return ok(`dismissed "${effect.title}"`);
            } catch (err) {
              return bad(`could not dismiss "${effect.title}" (${err instanceof Error ? err.message : String(err)})`);
            }
          }
          if (target.kind === 'orch') {
            // the entry leaves NEEDS YOU at once
            const {code, out} = await script('session.sh', ['del', '--session', target.session, '--list', 'needs', '--id', String(target.id)]);
            return code === 0 ? ok(`dismissed "${effect.title}"`) : bad(`could not remove "${effect.title}" (exit ${code})${tail(out)}`);
          }
          if (target.kind === 'none') return bad('nothing to dismiss here: answer it or start it');
          if (target.kind === 'live' || target.kind === 'block') {
            // hides this ask, or this prompt or dialog in the agent's pane, from NEEDS YOU (the engine's own record): nothing goes to the agent, its next one shows again
            const lane = effect.lane;
            if (!lane) return bad('that lane is gone');
            const {code, out} = await script('ui-asks.sh', [`dismiss-${target.kind}`, '--repo', lane.root, '--lane', lane.lane, '--node', target.node, '--agent', target.agent, '--gen', target.gen]);
            return code === 0 ? ok(`dismissed "${effect.title}": the agent still waits${target.kind === 'block' ? ' in its pane' : ''}`) : bad(`could not dismiss "${effect.title}" (exit ${code})${tail(out)}`);
          }
          if (target.kind === 'ui') {
            // hides it from NEEDS YOU (ui-asks.sh, the engine's own record): the agent still waits, the hub keeps the card
            const lane = effect.lane;
            if (!lane) return bad('that lane is gone');
            const {code, out} = await script('ui-asks.sh', ['dismiss', '--repo', lane.root, '--lane', lane.lane, '--id', target.id, '--created', String(target.created)]);
            return code === 0 ? ok(`dismissed "${effect.title}": the hub keeps the card`) : bad(`could not dismiss "${effect.title}" (exit ${code})${tail(out)}`);
          }
          if (target.kind === 'card') {
            // hides the lane's card while it is about the same thing (the engine's own record): nothing changes in the lane
            const lane = effect.lane;
            if (!lane) return bad('that lane is gone');
            const {code, out} = await script('ui-asks.sh', ['dismiss-card', '--repo', lane.root, '--lane', lane.lane, '--card', target.id]);
            return code === 0 ? ok(`dismissed the card of ${lane.lane}: the lane goes on as before`) : bad(`could not dismiss the card of ${lane.lane} (exit ${code})${tail(out)}`);
          }
          // awaited: the row shows [x …] until lane.sh (and its tick) exits; only exit 0 withdraws
          const lane = effect.lane;
          if (!lane) return bad('that lane is gone');
          const {code, out} = await script('lane.sh', ['withdraw', '--repo', lane.root, '--lane', lane.lane, '--id', String(target.id), '--reason', DISMISS_REASON]);
          return code === 0 ? ok(`question ${target.id} of ${lane.lane} withdrawn: ${DISMISS_REASON}`)
            : bad(`could not withdraw question ${target.id} (exit ${code})${tail(out)}`);
        }
        case 'standupExclude': {
          // the user's toggle in the standup tab: lane.sh is the only writer of an entry's exclusion
          const {lane, root} = effect.lane;
          const {code, out} = await script('lane.sh', ['standup', effect.exclude ? 'exclude' : 'include', '--repo', root, '--lane', lane, '--id', String(effect.id)]);
          const what = effect.exclude ? `entry ${effect.id} left out of the standup` : `entry ${effect.id} back in the standup`;
          return code === 0 ? ok(`${lane}: ${what}`) : bad(`could not update the standup of ${lane} (exit ${code})${tail(out)}`);
        }
        case 'standupShare': {
          // [share all] and [share]: lane.sh is the only writer of the shared marker; one call per lane
          for (const l of effect.lanes) {
            const args = ['standup', 'share', '--all', '--repo', l.root, '--lane', l.lane, ...(l.section === 'closed' ? ['--closed'] : [])];
            const {code, out} = await script('lane.sh', args);
            if (code !== 0) return bad(`could not share the standup of ${l.lane} (exit ${code})${tail(out)}`);
          }
          return ok(`standup: every update of ${effect.what} shared`);
        }
        case 'standupMark': {
          // the user's [x] in the standup tab: lane.sh is the only writer of the shared marker
          const {lane, root} = effect.lane;
          const {write} = effect;
          const args = write.action === 'mark' ? ['standup', 'mark', '--repo', root, '--lane', lane, '--id', String(write.id)] : ['standup', 'unmark', '--repo', root, '--lane', lane];
          const {code, out} = await script('lane.sh', args);
          const what = write.action === 'mark' ? `shared up to entry ${write.id}` : 'no entry shared';
          return code === 0 ? ok(`${lane}: ${what}`) : bad(`could not update the standup of ${lane} (exit ${code})${tail(out)}`);
        }
        case 'serverTick': {
          // servers.sh is the only writer; it refuses a tick for a version that is not on the screen any more
          const {code, out} = await script('servers.sh', ['item', effect.on ? 'tick' : 'untick', ...serverArgs(effect.server), '--item', String(effect.item), '--version', effect.server.version]);
          return code === 0 ? ok(`${effect.on ? 'ticked' : 'unticked'} "${effect.text}"`) : bad(lastLine(cleanText(out)) || `could not tick "${effect.text}" (exit ${code})`);
        }
        case 'serverDelete': {
          const {code, out} = await script('servers.sh', ['del', ...serverArgs(effect.server)]);
          return code === 0 ? ok(`deleted server "${serverName(effect.server)}"`) : bad(`could not delete server "${serverName(effect.server)}" (exit ${code})${tail(cleanText(out))}`);
        }
        // OPENED: the new pane has the focus already; FOCUS: the pane that is open gets it
        case 'terminalShow': {
          const {code, out} = await script('terminal.sh', ['show', '--id', String(effect.id), '--panel']);
          const pane = /^FOCUS ([A-Za-z0-9][A-Za-z0-9:_-]*)/m.exec(out)?.[1];
          if (code === 0 && pane) return goToPane(pane);
          return code === 0 ? ok(`opened "${effect.title}" below the chat`) : bad(lastLine(cleanText(out)) || `could not show "${effect.title}" (exit ${code})`);
        }
        // terminal.sh is the only writer; it refuses a close without --yes when the command started since the screen was drawn
        case 'terminalClose': {
          const {code, out} = await script('terminal.sh', ['close', '--id', String(effect.id), '--panel', ...(effect.running ? ['--yes'] : [])]);
          return code === 0 ? ok(`closed terminal "${effect.title}"`) : bad(`could not close terminal "${effect.title}" (exit ${code})${tail(cleanText(out))}`);
        }
        case 'terminalRestage': {
          const {code, out} = await script('terminal.sh', ['restage', '--id', String(effect.id), '--panel']);
          return code === 0 ? ok(`"${effect.title}" waits for you again`) : bad(`could not stage "${effect.title}" again (exit ${code})${tail(cleanText(out))}`);
        }
        case 'copyText': {
          const text = copyable(effect.text);
          if (text === null) return bad('not copied: not a web link and not host:port');
          if (await toClipboard(text, opt.clipboards ?? CLIPBOARDS, env)) return ok(`copied ${effect.what}: ${text}`);
          // OSC 52 asks the terminal; it gives no answer, so the link shows too
          (opt.terminal ?? ((s: string) => { process.stdout.write(s); }))(`\x1b]52;c;${Buffer.from(text, 'utf8').toString('base64')}\x07`);
          return ok(`no clipboard program; sent to the terminal, which can ignore it. The link: ${text}`);
        }
        case 'deleteNote': {
          // the user's own note (the note skill): it leaves NOTES at once
          const {code, out} = await script('session.sh', ['idea', 'del', '--session', effect.session, '--name', effect.name]);
          return code === 0 ? ok(`deleted note "${effect.name}"`) : bad(`could not delete note "${effect.name}" (exit ${code})${tail(out)}`);
        }
        // references/closing.md, "Closed lanes request"
        case 'closedRequest': return askFirst(effect.targets, effect.message, effect.what);
        // [fix] of a panel alert: the orchestrator finds the cause with the user (references/start-item.md, "Panel alert fix request")
        case 'alertFix': return askFirst(effect.targets, effect.message, `fix "${effect.title}"`);
        // the epic skill, "Epics setup request"
        case 'epicsSetup': return askFirst(effect.targets, effect.message, 'set up epics');
        // the settings skill, afk, "When the user is back": the orchestrator runs afk off
        case 'afkOff': return askFirst(effect.targets, effect.message, 'turn AFK off');
        case 'startItem': {
          // one message to the orchestrator; it checks the item and asks the user (references/start-item.md)
          if (!effect.owner) return bad(noOwner(effect.item));
          const {code, out} = await promptOrchestrator(effect.owner, effect.message);
          return code === 0 ? ok(`started "${effect.item.title}" with ${effect.owner}`) : bad(`could not reach ${effect.owner} (exit ${code})${promptWhy(code, out)}; start it in its chat`);
        }
        case 'addressAll': {
          // one message per orchestrator, typed and submitted by herdr agent prompt, as [start]; a failure
          // stops the rest, so nothing is sent twice when the user presses it again
          const done: string[] = [];
          for (const s of effect.sends) {
            const {code, out} = await promptOrchestrator(s.owner, s.message);
            if (code !== 0) return bad(`${done.length ? `${done.join(', ')}; ` : ''}could not reach ${s.owner} (exit ${code})${promptWhy(code, out)}; address its items in its chat`);
            done.push(`${s.count} item${s.count === 1 ? '' : 's'} sent to ${s.owner}`);
          }
          return ok(`address all: ${done.join(', ')}`);
        }
        case 'saveView': {
          // D7: the one file the panel writes, only on t, atomically; the choice stays in memory when it fails
          // a later storage epoch (multi-server P1): the panel writes nothing, checked at the key
          if (!epochOk(env)) return bad(`graph tab: ${effect.view === 'time' ? 'time view' : 'map'} (not saved: plugin too old for the state folder; update the plugin)`);
          try {
            writeGraphView(uiStatePath(env), effect.view);
            saveFailed = false;
            return ok(`graph tab: ${effect.view === 'time' ? 'time view' : 'map'}`);
          } catch (err) {
            if (saveFailed) return ok(`graph tab: ${effect.view === 'time' ? 'time view' : 'map'}`);
            saveFailed = true;
            return bad(`graph tab: ${effect.view} (not kept after a restart: ${err instanceof Error ? err.message : String(err)})`);
          }
        }
        case 'saveLook': {
          // the Look popup: the same file as D7, atomically, on each change; the choice stays in memory when it fails
          if (!epochOk(env)) return bad('look (not saved: plugin too old for the state folder; update the plugin)');
          try {
            writeLook(uiStatePath(env), effect.look);
            saveFailed = false;
            return ok('');
          } catch (err) {
            if (saveFailed) return ok('');
            saveFailed = true;
            return bad(`look (not kept after a restart: ${err instanceof Error ? err.message : String(err)})`);
          }
        }
        case 'saveBoardOwner': {
          // an ingest board's owner filter: the same file as D7, atomically; the choice stays in memory when it fails
          if (!epochOk(env)) return bad(`owner ${effect.owner} (not saved: plugin too old for the state folder; update the plugin)`);
          try {
            writeBoardOwner(uiStatePath(env), effect.key, effect.owner);
            saveFailed = false;
            return ok('');
          } catch (err) {
            if (saveFailed) return ok('');
            saveFailed = true;
            return bad(`owner ${effect.owner} (not kept after a restart: ${err instanceof Error ? err.message : String(err)})`);
          }
        }
        case 'saveScreen': {
          // the top tab: the same file as D7, atomically; the choice stays in memory when it fails
          if (!epochOk(env)) return bad(`${effect.screen} (not saved: plugin too old for the state folder; update the plugin)`);
          try {
            writeScreen(uiStatePath(env), effect.screen);
            saveFailed = false;
            return ok(effect.screen === 'standup' ? 'standup: everything since the start' : '');
          } catch (err) {
            if (saveFailed) return ok('');
            saveFailed = true;
            return bad(`${effect.screen} (not kept after a restart: ${err instanceof Error ? err.message : String(err)})`);
          }
        }
        case 'standupNote': {
          // the note of what the standup screen shows: lane.sh standup summary --note, one per repository;
          // a day ([copy] of a day heading): lane.sh standup copy --day, that day only
          const parts: string[] = [];
          for (const root of effect.roots) {
            const args = effect.day ? ['standup', 'copy', '--day', effect.day, '--repo', root] : ['standup', 'summary', '--note', '--repo', root];
            const {code, out} = await script('lane.sh', args);
            if (code !== 0) return bad(`could not make the standup note (exit ${code})${tail(out)}`);
            parts.push(out.trim());
          }
          const n = effect.items ?? 0;
          const message = effect.day ? `copied the standup of ${weekdayText(effect.day)}: ${n} change${n === 1 ? '' : 's'}; select it and copy it` : 'standup note: select it and copy it';
          return {ok: true, message, text: parts.join('\n\n')};
        }
        case 'saveEpicsFold': {
          // the folds of the epics screen, kept like the standup folds; the choice stays in memory when it fails
          if (!epochOk(env)) return bad('epics fold (not saved: plugin too old for the state folder; update the plugin)');
          try {
            writeEpicsFolds(uiStatePath(env), effect.folds);
            saveFailed = false;
            return ok('');
          } catch (err) {
            if (saveFailed) return ok('');
            saveFailed = true;
            return bad(`epics fold (not kept after a restart: ${err instanceof Error ? err.message : String(err)})`);
          }
        }
        case 'saveEpicsConfig': {
          // the settings of the epics screen, kept like its folds; the choice stays in memory when it fails
          if (!epochOk(env)) return bad('epics settings (not saved: plugin too old for the state folder; update the plugin)');
          try {
            writeEpicsConfig(uiStatePath(env), effect.config);
            saveFailed = false;
            return ok('');
          } catch (err) {
            if (saveFailed) return ok('');
            saveFailed = true;
            return bad(`epics settings (not kept after a restart: ${err instanceof Error ? err.message : String(err)})`);
          }
        }
        case 'saveSectionFold': {
          // the fold of NEEDS YOU or SERVERS, kept like the standup folds; the choice stays in memory when it fails
          if (!epochOk(env)) return bad(`${FOLD_NAME[effect.section]} fold (not saved: plugin too old for the state folder; update the plugin)`);
          try {
            (effect.section === 'needs' ? writeNeedsOpen : writeServersOpen)(uiStatePath(env), effect.open);
            saveFailed = false;
            return ok('');
          } catch (err) {
            if (saveFailed) return ok('');
            saveFailed = true;
            return bad(`${FOLD_NAME[effect.section]} fold (not kept after a restart: ${err instanceof Error ? err.message : String(err)})`);
          }
        }
        case 'saveStandupFold': {
          // the collapsed standup days and repositories, kept like the screen; the choice stays in memory when it fails
          if (!epochOk(env)) return bad('standup folds (not saved: plugin too old for the state folder; update the plugin)');
          try {
            writeStandupFolds(uiStatePath(env), effect.collapsed);
            saveFailed = false;
            return ok('');
          } catch (err) {
            if (saveFailed) return ok('');
            saveFailed = true;
            return bad(`standup folds (not kept after a restart: ${err instanceof Error ? err.message : String(err)})`);
          }
        }
        case 'standupArchive': {
          // the standup archive (older and shared updates): lane.sh standup archive, one per repository
          const parts: string[] = [];
          for (const root of effect.roots) {
            const {code, out} = await script('lane.sh', ['standup', 'archive', '--repo', root]);
            if (code !== 0) return bad(`could not read the standup archive (exit ${code})${tail(out)}`);
            parts.push(out.trim());
          }
          return {ok: true, message: 'standup archive', text: parts.join('\n\n')};
        }
        case 'saveLayout': {
          // the map layout control: the same file as D7, atomically; the choice stays in memory when it fails
          // a later storage epoch (multi-server P1): the panel writes nothing, checked at the click
          if (!epochOk(env)) return bad(`map layout: ${effect.layout} (not saved: plugin too old for the state folder; update the plugin)`);
          try {
            writeMapLayout(uiStatePath(env), effect.layout);
            saveFailed = false;
            return ok(`map layout: ${effect.layout}`);
          } catch (err) {
            if (saveFailed) return ok(`map layout: ${effect.layout}`);
            saveFailed = true;
            return bad(`map layout: ${effect.layout} (not kept after a restart: ${err instanceof Error ? err.message : String(err)})`);
          }
        }
        case 'refresh': {
          // the panel never calls gh and never ticks: it only asks the engine loop, which honours
          // the request within 5 s (ghfacts.sh request, as the Herdr "Graph: refresh" action)
          // the servers are checked in the background: a host that gives no answer never holds the refresh
          if (existsSync(join(opt.sessionDir, '..', 'servers.json'))) void script('servers.sh', ['check', '--now']);
          const {code, out} = await script('ghfacts.sh', ['request']);
          return code === 0 ? ok(REFRESH_REQUESTED) : bad(`could not request a refresh (exit ${code})${tail(out)}`);
        }
      }
    },
  };
}
/** The footer line of r: the request is written, the loop does the rest. */
export const REFRESH_REQUESTED = 'refresh requested; the loop fetches within 5 s';

/** The reason a lane question dismissed in the panel records (lane.sh withdraw --reason). */
export const DISMISS_REASON = 'dismissed by the user in the panel';

