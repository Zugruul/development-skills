// The real paths the approval banner compares (model/approval.ts): for each lane with an open plan
// approval question, the question's ref and the lane's report files, through realpath. Run once per
// new snapshot, outside the render path; only lanes with such a question cost a syscall, and a path
// that does not resolve (gone, no access) is left out, so it shows no banner.
//
// The bound is per lane, not per snapshot, so one lane never uses up another's: each lane resolves its
// refs, then its report files in their order only until every resolved ref has its file (the banner
// takes the first file that matches, so the rest would change nothing), and at most PATHS_PER_LANE
// paths. The work of one update is then bounded by the lanes it shows.

import {realpathSync} from 'node:fs';
import {PLAN_APPROVAL} from '../model/approval.js';
import {reportFiles} from '../model/targets.js';
import type {ViewSnapshot} from '../model/types.js';

/** At most this many paths a lane: a bound on the syscalls one lane costs a resolve. */
export const PATHS_PER_LANE = 64;

export function resolveRealPaths(snap: ViewSnapshot): Map<string, string> {
  const out = new Map<string, string>();
  const tried = new Set<string>();
  for (const lane of snap.lanes) {
    const refs = [...new Set(lane.questions.filter((q) => q.purpose === PLAN_APPROVAL && q.approval_ok === true && q.ref).map((q) => q.ref as string))];
    if (!refs.length) continue;
    let budget = PATHS_PER_LANE;
    const resolve = (p: string): string | undefined => {
      if (!tried.has(p) && budget > 0) {
        tried.add(p);
        budget -= 1;
        try {
          out.set(p, realpathSync(p));
        } catch {
          // unresolved: no banner for it
        }
      }
      return out.get(p);
    };
    const want = new Set(refs.map(resolve).filter((r): r is string => r !== undefined));
    for (const f of reportFiles(lane)) {
      if (!want.size || budget <= 0) break;
      const r = resolve(f.path);
      if (r !== undefined) want.delete(r);
    }
  }
  return out;
}
