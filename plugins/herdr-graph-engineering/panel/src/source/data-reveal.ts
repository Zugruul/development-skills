// The reveal file of the data pane (the data rules, phase 5; references/data-rules.md, "Monitor marks"):
// while the pane shows a protected stream in the clear, <state>/herdr-graph/data-reveal/<pid>.json holds
// {lane, stream, until} (until: epoch ms). A monitor's panel: probe is refused while any such file is in
// force (scripts/src/probe.sh probe_revealed), so no agent reads the revealed screen. The pane removes
// its file when the reveal ends and when it exits.

import {mkdirSync, renameSync, rmSync, writeFileSync} from 'node:fs';
import {join} from 'node:path';

export interface RevealFile {
  readonly lane: string;
  readonly stream: string;
  readonly until: number;
}

/** Writes (a temporary file and a rename) or removes (null) this process's reveal file; returns its path. */
export function writeReveal(stateDir: string, pid: number, r: RevealFile | null): string {
  const dir = join(stateDir, 'herdr-graph', 'data-reveal');
  const path = join(dir, `${pid}.json`);
  if (!r) {
    rmSync(path, {force: true});
    return path;
  }
  mkdirSync(dir, {recursive: true, mode: 0o700});
  const tmp = `${path}.${process.pid}.tmp`;
  writeFileSync(tmp, `${JSON.stringify({lane: r.lane, stream: r.stream, until: r.until})}\n`, {mode: 0o600});
  renameSync(tmp, path);
  return path;
}
