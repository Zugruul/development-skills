// The operation time log of the scripts (scripts/src/optime.sh): one JSON line per timed command in
// $XDG_STATE_HOME/herdr-graph/optime.jsonl (~/.local/state when unset). The panel adds the kind
// panel-refresh: one line per refresh of its view that read a changed file, from the look at the
// files to the new snapshot handed on. The plugin-health monitor reads the file for its percentiles.
// HERDR_GRAPH_TICKTIME=0 turns it off, as for the scripts. A state folder that is not there yet is
// left alone (the scripts write none then either). The scripts' writes trim the file.

import {appendFileSync, existsSync} from 'node:fs';
import {homedir} from 'node:os';
import {dirname, join} from 'node:path';

export function opTimePath(env: NodeJS.ProcessEnv = process.env, home = homedir()): string {
  return join(env['XDG_STATE_HOME'] || join(home, '.local', 'state'), 'herdr-graph', 'optime.jsonl');
}

/** One line, the shape of optime.sh: ts (end, epoch s), start (epoch s with ms), op, ms, dir. */
export function opTimeLine(op: string, startMs: number, endMs: number, dir: string | null = null): string {
  const start = Math.max(0, Math.floor(startMs));
  const ms = Math.max(0, Math.round(endMs - startMs));
  return `${JSON.stringify({ts: Math.floor(endMs / 1000), start: Number((start / 1000).toFixed(3)), op, ms, dir})}\n`;
}

/** The recorder of one kind, or undefined when the log is off. Never throws: a log must not crash. */
export function opTimeRecorder(op: string, env: NodeJS.ProcessEnv = process.env, path = opTimePath(env)): ((startMs: number, endMs: number) => void) | undefined {
  if (env['HERDR_GRAPH_TICKTIME'] === '0') return undefined;
  return (startMs, endMs) => {
    try {
      if (!existsSync(dirname(path))) return;
      appendFileSync(path, opTimeLine(op, startMs, endMs));
    } catch { /* the log is best effort */ }
  };
}
