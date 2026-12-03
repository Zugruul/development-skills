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
import {drawGraph, laneGraph} from './mermaid.js';
import {mapLines, viewSwitch} from './flow.js';
import {REPORT_MAX} from '../source/bounded-read.js';

/** The graph tab's view: the lane flow map (model/flow.ts, the default), the time view (key t, model/time-lines.ts) or the boxes (key v, model/mermaid.ts). */
export type GraphView = 'map' | 'time' | 'boxes';

/** What a detail tab needs besides the lane: the graph tab's view, and the lanes shown (the slow-node median). */
export interface DetailOpts {
  readonly graphView?: GraphView;
  readonly peers?: readonly Lane[];
  /** The detail's body rows: the tall map drops lines in its order to fit them. */
  readonly height?: number;
  /** The map's station cursor (an index into flowOf(lane).stations). */
  readonly station?: number;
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
  const out = graphHead(lane, width);
  if (opts.graphView === 'time') return [...out, [seg(' '.repeat(Math.max(0, width - 10))), ...viewSwitch('time')], ...timeLines(lane, now, width, opts.peers ?? [])];
  if (opts.graphView === 'boxes') return [...out, [seg('boxes (v: the map)', 'dim')], ...drawGraph(laneGraph(lane.nodes), width)];
  // the map: the lane flow, every station of its state machine (the node rows of before are its stations)
  return [...out, ...mapLines(lane, now, width, mapHeight(out.length, opts.height), opts.station ?? -1)];
}

/** The rows the map may use: the body rows under the goal and the questions, at least 8. */
export function mapHeight(head: number, height: number | undefined): number {
  return Math.max(8, (height ?? 40) - head);
}

/** The goal line and the questions in full: the lines above the graph tab's view. */
export function graphHead(lane: Lane, width: number): Line[] {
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
  return out;
}

/** The node rows of the list before PR 6, kept for the boxes' fallback and tests. */
export function nodeListLines(lane: Lane, now: string, width: number, peers: readonly Lane[] = []): Line[] {
  const d = depths(lane.nodes);
  return lane.nodes.flatMap((n) => nodeLines(n, d.get(n.node) ?? 0, now, width, slowNode(lane, n, peers, now) !== null));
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
  out.push(...reviewLines(lane, width));
  out.push([], [seg('idea', 'grey')], ...fitSegs([seg(`  ${lane.idea}`)], width, 2));
  return out;
}

type Tone = Parameters<typeof seg>[1];
const SEVERITY_TONE: Record<string, Tone> = {critical: 'red', major: 'amber', minor: 'grey'};
const VERDICT_TONE: Record<string, Tone> = {pass: 'green', changes: 'amber', fail: 'red'};

/**
 * "Last review": the lane's newest review summary (view.json "review", the reviewer's summary
 * file): node and round, verdict and counts, what was reviewed, one line per finding, then the
 * earlier rounds' findings with their verdict. None: no lines.
 */
export function reviewLines(lane: Lane, width: number): Line[] {
  const r = lane.review;
  if (!r) return [];
  const count = (s: 'critical' | 'major' | 'minor'): number => r.counts?.[s] ?? r.findings.filter((f) => f.severity.toLowerCase() === s).length;
  const head = `${r.node || 'review'}${r.round !== null ? `, round ${r.round}` : ''}`;
  const out: Line[] = [[], [seg('Last review', 'grey', true)]];
  out.push(...fitSegs([seg(`  ${head} · `), seg(r.verdict || '?', VERDICT_TONE[r.verdict]),
    seg(` · ${count('critical')} critical, ${count('major')} major, ${count('minor')} minor`, 'grey')], width, 4));
  const target = r.pr || r.file;
  if (target) out.push(...fitSegs([seg(`  ${target}`, 'blue'), seg(r.head ? ` at ${r.head.slice(0, 8)}` : '', 'grey')], width, 4));
  if (!r.findings.length) out.push([seg('  No findings.', 'green')]);
  r.findings.forEach((f, i) => {
    const n = `${f.n ?? i + 1}`.padStart(3);
    const sev = (f.severity || '?').padEnd(9);
    out.push(...fitSegs([seg(`${n} `, 'dim'), seg(sev, SEVERITY_TONE[f.severity.toLowerCase()]), seg(` ${f.title}`)], width, 14));
  });
  if (r.earlier.length) {
    out.push([seg('  Earlier rounds', 'grey')]);
    r.earlier.forEach((f, i) => {
      const n = `${f.n ?? i + 1}`.padStart(3);
      const tone: Tone = f.verdict === 'fixed' ? 'green' : f.verdict === 'not fixed' ? 'red' : 'amber';
      out.push(...fitSegs([seg(`${n} `, 'dim'), seg((f.verdict || '?').padEnd(12), tone), seg(` ${f.title}`)], width, 17));
    });
  }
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
