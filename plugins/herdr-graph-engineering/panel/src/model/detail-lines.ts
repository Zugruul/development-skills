// A detail tab as lines (model/lines.ts): every word of the lane's graph,
// question, goal, activity and facts, wrapped to the width. DetailView shows
// a window of them and scrolls; nothing is cut.

import {duration, fit, nodeMark, nodeTime, prLabel, prTone, seconds, splitRecent} from './derive.js';
import {hasLiveRequest, laneReason, openRequests, requestLine} from './requests.js';
import {fitSegs, seg, type Line, type Seg} from './lines.js';
import {PR_COLOR, STATUS_COLOR} from './tones.js';
import type {GateView, GraphNode, Lane} from './types.js';
import type {DetailTab} from '../state/intent.js';
import {basename, dirname} from 'node:path';
import {cleanText, MAX_DOC_LINES, renderMarkdown, type Rendered} from './markdown.js';
import type {ReportDoc} from './report-doc.js';
import {reportFiles, type ReportFile} from './targets.js';
import {bannerLines} from './approval.js';
import {slowNode} from './stats.js';
import {timeLines} from './time-lines.js';
import {laneBoxes} from './mermaid.js';
import {REPORT_MAX} from '../source/bounded-read.js';

/** The graph tab's view: its node list with the boxes and the selected node under it, or the time view (key t, model/time-lines.ts). */
export type GraphView = 'nodes' | 'time';

/** What a detail tab needs besides the lane: the graph tab's view, and the lanes shown (the slow-node median). */
export interface DetailOpts {
  readonly graphView?: GraphView;
  /** The node the user selected in the graph tab's boxes (click, < >); null: the current or last-run node. */
  readonly graphNode?: string | null;
  readonly peers?: readonly Lane[];
  /** The report tab's shown file as read (source/report-reader.ts). */
  readonly report?: ReportDoc | null;
  /** The report tab shows a mermaid fence's source, not its drawing (key v). */
  readonly mermaidSource?: boolean;
  /** The report tab's approval banner: real paths (source/real-paths.ts) and the effects' marks. */
  readonly real?: ReadonlyMap<string, string>;
  readonly pending?: ReadonlyMap<string, unknown>;
  readonly outcomes?: ReadonlyMap<string, {readonly ok: boolean}>;
}

/** Depth of each node from its needs, for the indent; a cycle is drawn flat. */
export function depths(nodes: readonly GraphNode[]): Map<string, number> {
  const d = new Map<string, number>();
  const of = (n: GraphNode, seen: Set<string>): number => {
    const known = d.get(n.node);
    if (known !== undefined) return known;
    if (seen.has(n.node)) return 0;
    seen.add(n.node);
    const parents = n.needs.map((p) => nodes.find((x) => x.node === p)).filter((x): x is GraphNode => Boolean(x));
    const v = parents.length ? Math.max(...parents.map((p) => of(p, seen))) + 1 : 0;
    d.set(n.node, v);
    return v;
  };
  for (const n of nodes) of(n, new Set());
  return d;
}

/** The tree indent of a node: 2 columns a level, at most a quarter of the width; deeper levels show ┄. */
export function indentFor(depth: number, width: number): string {
  const cap = Math.max(1, Math.floor(width / 8));
  return depth <= cap ? '  '.repeat(depth) : `${'  '.repeat(cap - 1)}┄ `;
}

const GATE_NAMES_SHOWN = 5;

/** A gate: one line of counts, time and the last log line, then up to 5 failing names. No bar: the engine gives no total. */
function gateLines(g: GateView, sub: string, width: number): Line[] {
  const words = [`${g.ok} ok`, `${g.fail} fail`];
  const t = seconds(g.elapsedS);
  if (t) words.push(t);
  if (g.finished && g.exit !== null) words.push(`exit ${g.exit}`);
  if (g.busy) words.push('quiet, using the CPU');
  if (g.last) words.push(`last: ${g.last}`);
  const out = fitSegs([seg(sub), seg(words.join(' · '), g.fail > 0 ? 'amber' : 'grey')], width, sub.length);
  for (const name of g.failedNames.slice(0, GATE_NAMES_SHOWN)) out.push(...fitSegs([seg(`${sub}✗ ${name}`, 'red')], width, sub.length + 2));
  const more = g.failedNames.length - GATE_NAMES_SHOWN;
  if (more > 0) out.push([seg(`${sub}… ${more} more`, 'dim')]);
  return out;
}

function nodeLines(n: GraphNode, depth: number, now: string, width: number, slow = false): Line[] {
  const pad = indentFor(depth, width);
  const sub = pad + '    ';
  const t = n.status === 'waiting' ? '' : nodeTime(n, now);
  const head: Seg[] = [
    seg(pad + (depth ? '└ ' : ''), 'dim'),
    seg(`${nodeMark(n)} `, STATUS_COLOR[n.status]),
    seg(n.node, undefined, true),
    seg(`  ${n.status}${n.result ? `: ${n.result}` : ''}${t ? `  ${t}` : ''}${n.retries ? `  ↺${n.retries}` : ''}`, 'grey'),
  ];
  // over twice the median of earlier runs of the same node name (model/stats.ts slowNode); t shows why
  if (slow) head.push(seg('  ⏱', 'amber'));
  if (n.agent) head.push(seg(`  ${n.agent} (${n.live || 'gone'})`, 'dim'));
  const out = fitSegs(head, width, sub.length);
  if (n.gate) out.push(...gateLines(n.gate, sub, width));
  if (n.retry) out.push(...fitSegs([seg(`${sub}↺ ${n.node}→${n.retry.to} on ${n.retry.on}`, 'dim')], width, sub.length));
  if (n.when) out.push(...fitSegs([seg(`${sub}if ${n.when}`, 'dim')], width, sub.length));
  if (n.progress) out.push(...fitSegs([seg(`${sub}${n.progress}`, 'grey')], width, sub.length));
  if (n.ref) out.push(...fitSegs([seg(`${sub}${n.ref}`, 'blue')], width, sub.length));
  return out;
}

/** The goal line on top, then the question in full, then the graph: the question is never below a long graph. */
function graphLines(lane: Lane, now: string, width: number, opts: DetailOpts = {}): Line[] {
  const out: Line[] = [];
  if (lane.goal) out.push(...fitSegs([seg(`◎ ${lane.goal.node}: ${lane.goal.text}`, 'cyan')], width, 2), []);
  const requests = openRequests(lane);
  if (requests.length) {
    out.push([seg(`${requests.length > 1 ? `Questions (${requests.length})` : 'Question'}${hasLiveRequest(lane) ? ' (live, a: answer)' : ''}`, 'red', true)]);
    for (const r of requests) {
      // each request in full, with its identity: a live ask names its node and agent
      const [first = '', ...rest] = (r.ref.kind === 'live' ? requestLine(r) : r.text).split('\n');
      const lead = requests.length > 1 ? '? ' : '';
      out.push(...fitSegs([seg(`${lead}${first}`, 'red')], width, lead.length));
      for (const line of rest) out.push(...(line.trim() ? fitSegs([seg(`${' '.repeat(lead.length)}${line}`, 'grey')], width, lead.length) : [[]]));
    }
    out.push([]);
  } else if (laneReason(lane)) {
    out.push([seg('Needs you', 'red', true)], ...fitSegs([seg(laneReason(lane), 'red')], width), []);
  }
  if (opts.graphView === 'time') return [...out, ...timeLines(lane, now, width, opts.peers ?? [])];
  const d = depths(lane.nodes);
  const peers = opts.peers ?? [];
  for (const n of lane.nodes) out.push(...nodeLines(n, d.get(n.node) ?? 0, now, width, slowNode(lane, n, peers, now) !== null));
  const sel = selectedNode(lane, opts.graphNode ?? null);
  if (!sel) return out;
  const boxes = laneBoxes(lane.nodes, width, sel.node);
  out.push([]);
  if (boxes) out.push([seg('graph (click a box or < > to select a node)', 'dim')], ...boxes);
  else out.push(...fitSegs([seg(`the boxes do not fit ${width} columns: the node list above is the graph`, 'dim')], width, 2));
  out.push([], ...nodeDetail(lane, sel, now, width));
  return out;
}

/** The node the graph tab shows in detail: the chosen one, else the running one, else the last started, else the first. */
export function selectedNode(lane: Lane, chosen: string | null): GraphNode | null {
  const picked = chosen ? lane.nodes.find((n) => n.node === chosen) : undefined;
  if (picked) return picked;
  const running = lane.nodes.findLast((n) => n.status === 'running');
  if (running) return running;
  const started = lane.nodes.filter((n) => n.started_at).sort((a, b) => (a.started_at ?? '').localeCompare(b.started_at ?? ''));
  return started[started.length - 1] ?? lane.nodes.find((n) => n.status !== 'waiting') ?? lane.nodes[0] ?? null;
}

const HISTORY_SHOWN = 5;

/** "Node: impl": the selected node's facts, its links (a click opens them) and its last history lines. */
function nodeDetail(lane: Lane, n: GraphNode, now: string, width: number): Line[] {
  const fact = (k: string, v: Seg[]): Line[] => fitSegs([seg(k.padEnd(9), 'grey'), ...v], width, 9);
  const out: Line[] = [[seg('Node: ', 'grey', true), seg(n.node, STATUS_COLOR[n.status], true)]];
  out.push(...fact('status', [seg(`${nodeMark(n)} ${n.status}`, STATUS_COLOR[n.status])]));
  if (n.result) out.push(...fact('result', [seg(n.result)]));
  out.push(...fact('retries', [seg(String(n.retries))]));
  if (n.agent) out.push(...fact('agent', [seg(`${n.agent} (${n.live || 'gone'})`)]));
  const t = nodeTime(n, now);
  const times = [n.started_at ? `started ${n.started_at}` : '', n.ended_at ? `ended ${n.ended_at}` : '', t].filter(Boolean).join(' · ');
  if (times) out.push(...fact('time', [seg(times)]));
  if (n.needs.length) out.push(...fact('needs', [seg(n.needs.join(', '))]));
  if (n.retry) out.push(...fact('retry', [seg(`↺ to ${n.retry.to} on ${n.retry.on}`)]));
  for (const e of lane.nodes.filter((x) => x.retry?.to === n.node)) out.push(...fact('retry in', [seg(`↺ from ${e.node} on ${e.retry?.on ?? ''}`)]));
  if (n.when) out.push(...fact('if', [seg(n.when)]));
  if (n.progress) out.push(...fact('progress', [seg(n.progress, 'grey')]));
  const ref = n.ref.trim();
  if (ref) {
    // each URL word and the node's report file open on a click
    const file = reportFiles(lane).find((f) => f.node === n.node && (f.path === ref || f.path.endsWith(`/${ref}`)));
    const words = ref.split(/(\s+)/).map((w): Seg => (/^[a-z]+:\/\/\S+$/i.test(w) ? {...seg(w, 'blue'), open: w} : file ? {...seg(w, 'blue'), open: file.path} : seg(w, 'blue')));
    out.push(...fact(file ? 'report' : 'ref', words));
  }
  const mine = lane.recent.filter((l) => new RegExp(`(^|[^\\w-])${n.node.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')}([^\\w-]|$)`).test(l));
  if (mine.length) {
    out.push([seg('history', 'grey')]);
    for (const line of mine.slice(-HISTORY_SHOWN).reverse()) {
      const {time, text} = splitRecent(line);
      out.push(...fitSegs([seg(`  ${time || '     '} `, 'dim'), seg(text)], width, 8));
    }
  }
  return out;
}

/** Lines of the report tab above the file's text: the file line (‹ 1/2 › node path) and a blank line. */
export const REPORT_HEAD = 2;

const KIB = 1024;
/** "256 KiB", "4.0 GiB": a size for the cut marker. */
export function bytes(n: number): string {
  if (n < KIB) return `${n} B`;
  if (n < KIB ** 2) return `${Math.round(n / KIB)} KiB`;
  if (n < KIB ** 3) return `${(n / KIB ** 2).toFixed(1)} MiB`;
  return `${(n / KIB ** 3).toFixed(1)} GiB`;
}

const isMarkdown = (path: string): boolean => /\.(md|markdown|mdx)$/i.test(path) || !/\.[a-z0-9]{1,8}$/i.test(basename(path));

/** A text that is not Markdown: each line as it is, cut into pieces of the width. */
function plainLines(text: string, width: number): Line[] {
  const w = Math.max(4, width);
  const out: Line[] = [];
  for (const l of cleanText(text).split('\n')) {
    if (out.length >= MAX_DOC_LINES) break;
    if (!l) { out.push([]); continue; }
    for (let i = 0; i < l.length && out.length < MAX_DOC_LINES; i += w) out.push([seg(l.slice(i, i + w))]);
  }
  return out;
}

const bodies = new WeakMap<object, Map<string, Rendered>>();

/** The shown file's text as lines, once per doc and width (a 256 KiB file renders once, not on each key). */
function docBody(doc: Extract<ReportDoc, {state: 'ok'}>, width: number, source = false): Rendered {
  let byWidth = bodies.get(doc);
  if (!byWidth) { byWidth = new Map(); bodies.set(doc, byWidth); }
  const key = `${width}:${source ? 'source' : 'draw'}`;
  const hit = byWidth.get(key);
  if (hit) return hit;
  const r: Rendered = isMarkdown(doc.path) ? renderMarkdown(doc.text, width, {dir: dirname(doc.path), mermaid: source ? 'source' : 'draw'}) : {lines: plainLines(doc.text, width), headings: []};
  const lines = doc.cut ? [...r.lines, [seg(`… cut at ${bytes(REPORT_MAX)} of ${bytes(doc.size)}; Enter opens the whole file`, 'dim')]] : r.lines;
  const out = {lines, headings: r.headings};
  byWidth.set(key, out);
  return out;
}

/** The file line: ‹ 1/2 › (arrows only with more than one file), the node, the path (a click opens it). */
function fileLine(files: readonly ReportFile[], at: number, width: number): Line {
  const f = files[at] as ReportFile;
  const place = `${at + 1}/${files.length}`;
  const head: Seg[] = files.length > 1
    ? [{...seg('‹', 'blue'), step: -1}, seg(` ${place} `, 'grey'), {...seg('›', 'blue'), step: 1}]
    : [seg(place, 'grey')];
  const used = head.reduce((n, s) => n + s.text.length, 0);
  const node = fit(f.node, Math.max(1, Math.min(12, width - used - 4)));
  const room = Math.max(1, width - used - node.length - 4);
  // the path keeps its end (the file name) when it is cut
  const path = f.path.length <= room ? f.path : `…${f.path.slice(f.path.length - room + 1)}`;
  return [...head, seg(`  ${node}  `, 'grey'), {...seg(path, 'blue'), open: f.path}];
}

/**
 * The report tab: the selected file's line (‹ 1/2 › node path), then its text, rendered as
 * Markdown (another kind of file as plain text). `cursor` is the file cursor (#730); `doc`
 * the reader's doc, used only when it is the selected file's. Headings are in tab lines.
 */
export function reportView(lane: Lane, width: number, cursor: number, doc: ReportDoc | null, opts: DetailOpts = {}): Rendered {
  // the approval banners first (model/approval.ts): the same lines a click is tested against
  const banner = reportBanner(lane, width, opts);
  const view = fileView(lane, width, cursor, doc, opts.mermaidSource ?? false);
  if (!banner.length) return view;
  return {lines: [...banner, ...view.lines], headings: view.headings.map((h) => ({...h, line: h.line + banner.length}))};
}

/** The approval banners of the report tab as lines (model/approval.ts bannerLines). */
function reportBanner(lane: Lane, width: number, opts: DetailOpts): Line[] {
  return bannerLines(lane, width, opts.real ?? NO_REAL, opts.pending ?? NO_MARKS, opts.outcomes ?? NO_MARKS).map((b): Line => {
    if (!b.buttons) return b.text ? [seg(b.text, b.tone, b.bold)] : [];
    const out: Seg[] = [];
    let x = 0;
    for (const p of b.buttons) {
      if (p.from > x) out.push(seg(' '.repeat(p.from - x)));
      out.push(seg(p.text, p.text.includes('✗') ? 'red' : p.text.includes('✓') ? 'green' : 'blue'));
      x = p.to;
    }
    return out;
  });
}

/** The selected file's line, then its text; headings in these lines. */
function fileView(lane: Lane, width: number, cursor: number, doc: ReportDoc | null, source = false): Rendered {
  const files = reportFiles(lane);
  if (!files.length) return {lines: [[seg('No report file recorded yet.', 'grey')]], headings: []};
  const at = Math.max(0, Math.min(cursor, files.length - 1));
  const file = files[at] as ReportFile;
  const head: Line[] = [fileLine(files, at, width), []];
  const name = basename(file.path);
  if (!doc || doc.path !== file.path || doc.state === 'reading') return {lines: [...head, [seg(`reading ${name} …`, 'grey')]], headings: []};
  if (doc.state === 'error') return {lines: [...head, ...fitSegs([seg(`could not read ${name}: ${doc.reason}`, 'red')], width, 2)], headings: []};
  const body = docBody(doc, width, source);
  return {lines: [...head, ...body.lines], headings: body.headings.map((h) => ({...h, line: h.line + REPORT_HEAD}))};
}

function activityLines(lane: Lane, width: number): Line[] {
  if (!lane.recent.length) return [[seg('No activity recorded.', 'grey')]];
  return [...lane.recent].reverse().flatMap((line) => {
    const {time, text} = splitRecent(line);
    return fitSegs([seg(`${time || '     '} `, 'dim'), seg(text)], width, 6);
  });
}

function infoLines(lane: Lane, now: string, width: number): Line[] {
  const fact = (k: string, v: string, color?: Parameters<typeof seg>[1]): Line[] =>
    fitSegs([seg(k.padEnd(8), 'grey'), seg(v, color)], width, 8);
  const out: Line[] = [
    ...fact('state', `${lane.section} for ${duration(lane.state_since, now) || '?'}`),
    ...fact('pattern', lane.pattern_name),
    ...fact('branch', lane.branch),
    ...fact('repo', lane.repo),
    ...fact('owner', lane.owner),
  ];
  for (const p of lane.prs) out.push(...fact('PR', `${prLabel(p)}  ${p.url}${p.error ? `  (${p.error})` : ''}`, PR_COLOR[prTone(p)]));
  for (const a of lane.attention) out.push(...fact('!', a, 'amber'));
  out.push([], [seg('idea', 'grey')], ...fitSegs([seg(`  ${lane.idea}`)], width, 2));
  return out;
}

const NO_REAL: ReadonlyMap<string, string> = new Map<string, string>();
const NO_MARKS: ReadonlyMap<string, never> = new Map<string, never>();

export function detailLines(lane: Lane, tab: DetailTab, now: string, width: number, fileCursor = 0, opts: DetailOpts = {}): Line[] {
  switch (tab) {
    case 'graph': return graphLines(lane, now, width, opts);
    case 'report': return reportView(lane, width, fileCursor, opts.report ?? null, opts).lines as Line[];
    case 'activity': return activityLines(lane, width);
    case 'info': return infoLines(lane, now, width);
  }
}
