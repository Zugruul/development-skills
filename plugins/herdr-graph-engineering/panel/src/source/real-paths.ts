// The real paths the approval banner compares (model/approval.ts): for each lane with an open plan
// approval question, the question's ref and the lane's report files, through realpath. Run once per
// new snapshot, outside the render path; only lanes with such a question cost a syscall, and a path
// that does not resolve (gone, no access) is left out, so it shows no banner.
//
// The work is bounded by what the lanes hold, never by a count that drops a path: each lane with such a
// question resolves its refs, then its report files in their order (one per graph node, deduplicated by
// reportFiles) until every resolved ref has its file (the banner takes the first file that matches, so
// the rest would change nothing). A path is resolved once a snapshot, and a report file that is the ref
// itself needs no second syscall. No later file is ever skipped for a budget, so a valid banner never
// goes missing (review round 2 of #744).

import {realpathSync} from 'node:fs';
import {PLAN_APPROVAL} from '../model/approval.js';
import {reportFiles} from '../model/targets.js';
import type {ViewSnapshot} from '../model/types.js';

export function resolveRealPaths(snap: ViewSnapshot): Map<string, string> {
  const out = new Map<string, string>();
  const tried = new Set<string>();
  for (const lane of snap.lanes) {
    const refs = [...new Set(lane.questions.filter((q) => q.purpose === PLAN_APPROVAL && q.approval_ok === true && q.ref).map((q) => q.ref as string))];
    if (!refs.length) continue;
    const resolve = (p: string): string | undefined => {
      if (!tried.has(p)) {
        tried.add(p);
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
      if (!want.size) break;
      const r = resolve(f.path);
      if (r !== undefined) want.delete(r);
    }
  }
  return out;
}
