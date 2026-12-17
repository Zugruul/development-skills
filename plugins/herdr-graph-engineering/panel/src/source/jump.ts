// The Herdr actions next-blocked, next-failed and next-done (scripts/panel-action.sh next --kind K) write
// ${XDG_STATE_HOME:-~/.local/state}/herdr-graph/panel-jump.json as {"kind", "at", "tab", "id"}: the kind,
// the time (ISO), the Herdr tab the action ran in, and an id new for each press. Several panels can run,
// one per tab: each reads the same file on its poll, and only the panel of that tab acts. A jump older
// than 10 s is ignored: a panel that starts more than 10 s after the press does not jump; a panel that
// the action opens, or that restarts, within 10 s jumps on its first poll. A jump runs once (by its id).

import {homedir} from 'node:os';
import {join} from 'node:path';
import {readBounded} from './bounded-read.js';
import type {NextKind} from '../model/next-move.js';

const KINDS: readonly NextKind[] = ['needs', 'blocked', 'failed', 'done'];
/** A jump older than this is ignored. */
export const JUMP_MAX_AGE_MS = 10_000;

/** The jump file's path from the environment (XDG_STATE_HOME, else HOME/.local/state). */
export function jumpPath(env: Readonly<Record<string, string | undefined>> = process.env): string {
  const base = env['XDG_STATE_HOME'] || join(env['HOME'] || homedir(), '.local', 'state');
  return join(base, 'herdr-graph', 'panel-jump.json');
}

/** Reads the jump file on each check; gives the kind of a new jump for this panel's tab, once. */
export class JumpReader {
  private last = '';

  constructor(private readonly path: string, private readonly tab: string, private readonly now: () => number = Date.now) {}

  async check(): Promise<NextKind | null> {
    if (!this.tab) return null;
    const r = await readBounded(this.path, 4096);
    if (!r.ok || r.cut) return null;
    let v: {kind?: unknown; at?: unknown; tab?: unknown; id?: unknown};
    try { v = JSON.parse(r.text) as typeof v; } catch { return null; }
    if (typeof v !== 'object' || v === null || v.tab !== this.tab || typeof v.at !== 'string') return null;
    const stamp = `${v.at}\t${String(v.id ?? '')}`;
    if (stamp === this.last) return null;
    this.last = stamp;
    const at = Date.parse(v.at);
    if (!Number.isFinite(at) || this.now() - at > JUMP_MAX_AGE_MS) return null;
    return KINDS.includes(v.kind as NextKind) ? (v.kind as NextKind) : null;
  }
}
