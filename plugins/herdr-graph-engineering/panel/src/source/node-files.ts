// The files of one graph node, for the graph tab's "Node:" box: its report (the newest round and a
// count), the report's .result.json, .summary.md and .posting.md, its gate log, and for a plan node
// the plan views (Markdown and HTML, as plan-view.sh open md|html shows them). Read from the lane's
// herdr-graph folder: reports/<lane>-<node>-<stamp>.md and gates/<lane>/<node>.<run>.log. A folder
// is listed again only when its modification time changes, so a render costs one stat per folder.

import {existsSync, readdirSync, statSync} from 'node:fs';
import {join} from 'node:path';
import {PLAN_APPROVAL, planHtml} from '../model/approval.js';
import type {NodeFile} from '../model/node-file.js';
import type {Lane} from '../model/types.js';

export type {NodeFile} from '../model/node-file.js';

/** A plan node by name, as the isplan rule of scripts/src/state.sh: plan, replan, plan-2. */
export const isPlanNode = (node: string): boolean => /^(re)?plan($|-)/.test(node);

const esc = (s: string): string => s.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');

/** The lane's herdr-graph folder: the one a node's report sits in, else <repo>/.git/herdr-graph. */
export function graphDir(lane: Lane): string {
  for (const n of lane.nodes) {
    const m = /^(\/\S*\/herdr-graph)\/reports\/[^/\s]+$/.exec(n.ref.trim());
    if (m) return m[1] as string;
  }
  return join(lane.repo || lane.root, '.git', 'herdr-graph');
}

const listed = new Map<string, {mtime: number; names: readonly string[]}>();

/** The names in a folder, listed again only when the folder changed; none when it is missing. */
function namesIn(dir: string): readonly string[] {
  let mtime: number;
  try { mtime = statSync(dir).mtimeMs; } catch { return []; }
  const hit = listed.get(dir);
  if (hit && hit.mtime === mtime) return hit.names;
  let names: string[] = [];
  try { names = readdirSync(dir); } catch { names = []; }
  listed.set(dir, {mtime, names});
  return names;
}

const plural = (n: number, w: string): string => `${n} ${w}${n === 1 ? '' : 's'}`;

/** The node's files, each with its key; none when the node has none. */
export function nodeFiles(lane: Lane, node: string): NodeFile[] {
  const out: NodeFile[] = [];
  const add = (key: string, label: string, path: string, note = ''): void => {
    if (!out.some((f) => f.path === path)) out.push({key, label, path, ...(note ? {note} : {})});
  };
  const g = graphDir(lane);
  const reports = join(g, 'reports');
  const names = namesIn(reports);
  const has = (name: string): boolean => names.includes(name);
  // an earlier lane of the same name left its files here: only those from this lane's own time are its
  const since = (lane.created ?? '').replace(/[-:]/g, '').slice(0, 15);
  const madeAt = Date.parse(lane.created ?? '') || 0;
  const round = new RegExp(`^${esc(lane.lane)}-${esc(node)}-(\\d{8}T\\d{6}Z?)\\.md$`);
  const stamps = names.map((n) => round.exec(n)?.[1]).filter((s): s is string => s !== undefined && s.slice(0, 15) >= since).sort();
  const plan = isPlanNode(node);
  if (plan) {
    // the plan the approval question names (plan-view.sh newest), and its HTML beside it
    const md = lane.questions.find((q) => q.purpose === PLAN_APPROVAL && q.ref)?.ref;
    if (md && existsSync(md)) {
      add('P', 'plan md', md);
      if (existsSync(planHtml(md))) add('H', 'plan html', planHtml(md));
    }
  }
  const newest = stamps[stamps.length - 1];
  if (newest) {
    const base = `${lane.lane}-${node}-${newest}`;
    add('R', 'report', join(reports, `${base}.md`), stamps.length > 1 ? `newest of ${plural(stamps.length, 'round')}` : '');
    if (plan && !out.some((f) => f.key === 'H')) {
      const html = [`${base}-preview.html`, `${base}.html`].find(has);
      if (html) add('H', 'plan html', join(reports, html));
    }
    if (has(`${base}.md.result.json`)) add('J', 'result', join(reports, `${base}.md.result.json`));
    if (has(`${base}.md.summary.md`)) add('U', 'summary', join(reports, `${base}.md.summary.md`));
    if (has(`${base}.md.summary.json`)) add('F', 'findings', join(reports, `${base}.md.summary.json`));
    if (has(`${base}.md.posting.md`)) add('T', 'posting', join(reports, `${base}.md.posting.md`));
  } else {
    // a report outside the reports folder: the node's ref when it is a file that is there
    const ref = node ? lane.nodes.find((n) => n.node === node)?.ref.trim() ?? '' : '';
    if (ref.startsWith('/') && !/\s/.test(ref) && existsSync(ref)) add('R', 'report', ref);
  }
  // the gate's newest log: gates/<lane>/<node>.<run>.log (gate.sh run_log)
  const gates = join(g, 'gates', lane.lane);
  const log = new RegExp(`^${esc(node)}\\.([^.]+)\\.log$`);
  const mtime = (n: string): number => { try { return statSync(join(gates, n)).mtimeMs; } catch { return 0; } };
  const logs = namesIn(gates).filter((n) => log.test(n) && mtime(n) >= madeAt);
  if (logs.length) {
    const last = [...logs].sort((a, b) => mtime(a) - mtime(b))[logs.length - 1] as string;
    add('L', 'gate log', join(gates, last), logs.length > 1 ? `newest of ${plural(logs.length, 'run')}` : '');
  }
  return out;
}

