// The real paths the approval banner compares (model/approval.ts): for each lane with an open plan
// approval question, the question's ref and every report file of the lane, through realpath. Run once
// per new snapshot, outside the render path; only lanes with such a question cost a syscall, and a
// path that does not resolve (gone, no access) is left out, so it shows no banner.

import {realpathSync} from 'node:fs';
import {PLAN_APPROVAL} from '../model/approval.js';
import {reportFiles} from '../model/targets.js';
import type {ViewSnapshot} from '../model/types.js';

/** At most this many paths a snapshot: a bound on the syscalls of one resolve. */
const MAX_PATHS = 200;

export function resolveRealPaths(snap: ViewSnapshot): Map<string, string> {
  const out = new Map<string, string>();
  const add = (p: string): void => {
    if (out.has(p) || out.size >= MAX_PATHS) return;
    try {
      out.set(p, realpathSync(p));
    } catch {
      // unresolved: no banner for it
    }
  };
  for (const lane of snap.lanes) {
    const refs = lane.questions.filter((q) => q.purpose === PLAN_APPROVAL && q.approval_ok === true && q.ref).map((q) => q.ref as string);
    if (!refs.length) continue;
    for (const r of refs) add(r);
    for (const f of reportFiles(lane)) add(f.path);
  }
  return out;
}
