// The crash log: every uncaught exception and unhandled rejection of the panel and the data pane,
// with its full stack, appended to $XDG_STATE_HOME/herdr-graph/panel-crash.log (~/.local/state when
// unset), so a monitor can send it. scripts/panel-ink.sh appends a non-zero node exit and the last
// 50 lines of stderr to the same file. Past 256 KiB the file moves to panel-crash.log.1.
// The process still ends with exit 1 and the stack on stderr, as it did without the log.

import {appendFileSync, mkdirSync, renameSync, statSync, writeFileSync} from 'node:fs';
import {homedir} from 'node:os';
import {dirname, join} from 'node:path';
import {ID_SEP} from '../model/rows.js';
import type {Intent} from '../state/intent.js';

export const CRASH_MAX = 256 * 1024;

export function crashLogPath(env: NodeJS.ProcessEnv = process.env, home = homedir()): string {
  return join(env['XDG_STATE_HOME'] || join(home, '.local', 'state'), 'herdr-graph', 'panel-crash.log');
}

/** Appends one entry; past `max` bytes the file moves to .1 first. Never throws: a log must not crash. */
export function appendCrash(path: string, text: string, max = CRASH_MAX): void {
  try {
    mkdirSync(dirname(path), {recursive: true});
    let size = 0;
    try { size = statSync(path).size; } catch { /* no file yet */ }
    if (size > 0 && size + Buffer.byteLength(text) > max) renameSync(path, `${path}.1`);
    appendFileSync(path, text);
  } catch { /* the log is best effort */ }
}

export interface CrashFacts {
  readonly kind: 'uncaughtException' | 'unhandledRejection' | 'exit';
  readonly error: unknown;
  readonly at: string;
  readonly pid: number;
  readonly version: string;
  readonly mode: string;
  readonly action: string;
}

export function crashEntry(f: CrashFacts): string {
  const stack = f.error instanceof Error ? f.error.stack || `${f.error.name}: ${f.error.message}` : String(f.error);
  return `=== ${f.at} ${f.kind} pid ${f.pid} version ${f.version || '?'} mode ${f.mode}\nlast action: ${f.action || 'none'}\n${stack}\n\n`;
}

let last = '';
/** The last user action, for the next entry ("click lane needs-x-click"). */
export function noteAction(text: string): void {
  last = text;
}

/** An intent in a few words, with the lane of the cursor row (row ids start L<root>#<lane>). */
export function actionText(intent: Intent, cursorId: string | null): string {
  const head = cursorId?.split(ID_SEP)[0] ?? '';
  const lane = head.startsWith('L') && head.includes('#') ? head.slice(head.lastIndexOf('#') + 1) : '';
  return lane ? `${intent.type} lane ${lane}` : intent.type;
}

export interface CrashLogOptions {
  readonly path: string;
  readonly version: string;
  readonly mode: string;
}

let opts: CrashLogOptions | null = null;

/** Logs an error, prints its stack to stderr, and ends the process with exit 1. */
export function fatal(kind: CrashFacts['kind'], error: unknown): never {
  if (opts) appendCrash(opts.path, crashEntry({kind, error, at: new Date().toISOString(), pid: process.pid, version: opts.version, mode: opts.mode, action: last}));
  try { process.stderr.write(`${error instanceof Error ? error.stack || error.message : String(error)}\n`); } catch { /* no stderr */ }
  process.exit(1);
}

/** The exit code of a closed pane (a hangup): panel-ink.sh logs no crash for it. */
export const CLOSED_PANE_EXIT = 129;

/**
 * A write to a closed terminal (the pane closed while Ink wrote its last frame at unmount) fails
 * with EIO or EPIPE: that is a closed pane, no crash. Every later write is dropped (no Ink frame
 * goes to the closed terminal) and the process ends with exit 129. Any other stream error is fatal.
 */
export function guardClosedPane(stream: NodeJS.WritableStream, exit: (code: number) => void = (c) => process.exit(c)): void {
  stream.on('error', (e: NodeJS.ErrnoException) => {
    if (e?.code !== 'EIO' && e?.code !== 'EPIPE') fatal('uncaughtException', e);
    (stream as {write: unknown}).write = () => true;
    exit(CLOSED_PANE_EXIT);
  });
}

/**
 * Installs the handlers once. HERDR_GRAPH_PANEL_STATUS (set by panel-ink.sh): the file that gets the
 * exit code, so the launcher, which exec'd node, knows a non-zero exit.
 */
export function installCrashLog(o: CrashLogOptions): void {
  if (opts) return;
  opts = o;
  process.on('uncaughtException', (e) => fatal('uncaughtException', e));
  process.on('unhandledRejection', (e) => fatal('unhandledRejection', e));
  guardClosedPane(process.stdout);
  const status = process.env['HERDR_GRAPH_PANEL_STATUS'];
  if (status) {
    process.on('exit', (code) => {
      try { writeFileSync(status, `${code}\n`); } catch { /* the launcher logs nothing then */ }
    });
  }
}
