// A detail tab as lines (model/lines.ts): every word of the lane's graph,
// question, goal, activity and facts, wrapped to the width. DetailView shows
// a window of them and scrolls; nothing is cut.

import {lifecycleLines} from './lifecycle-lines.js';
import {duration, fit, nodeMark, nodeTime, prLabel, prParts, prTone, seconds, splitRecent} from './derive.js';
import {lanePrs} from './epics.js';
import {prLine} from './epics-cells.js';
import {hasLiveRequest, laneReason, openRequests, requestLine} from './requests.js';
import {fileSegs} from './file-cells.js';
import {pauseFacts, isPaused, resultText, shownLane, statusText} from './pause.js';
import {fitSegs, MARK_SEG, seg, type Line, type Seg} from './lines.js';
import {flagNumbers, withMarks} from './pr-mark.js';
import {PR_COLOR, PR_NUM_COLOR, STATUS_COLOR} from './tones.js';
import type {EpicsShow, GateView, GraphNode, Lane} from './types.js';
import type {DetailTab} from '../state/intent.js';
import {dataTabLines, type TabData} from './data-tab.js';
import {platform} from '../platform/index.js';
import {cleanText, MAX_DOC_LINES} from './markdown.js';
import {linkSegs, renderMarkdown, type Rendered} from './markdown-cells.js';
import type {ReportDoc} from './report-doc.js';
import {reportFiles, type ReportFile} from './targets.js';
import {bannerLines} from './approval-cells.js';
import {clockText, laneOverDay, slowNode} from './stats.js';
import {timeLines} from './time-lines.js';
import {laneBoxes} from './mermaid-cells.js';
import {mapLines, viewSwitch} from './flow-cells.js';
import {selectedNode, type GraphView} from './flow.js';
import {REPORT_MAX} from '../source/bounded-read.js';
import {MAP_LAYOUTS, type MapLayout} from '../source/ui-state.js';
import {type AuditFilter, type ObsTab} from './observe.js';
import {observeLines} from './observe-cells.js';
import {standupLines} from './standup-cells.js';
import {sourceLines} from './monitor.js';
import {NO_FILES, shortPath, type NodeFile} from './node-file.js';
import {keepLast} from './keep.js';
import {drawLook, lookKey} from './look-cells.js';
import {boardLines} from './ingest-board-cells.js';
import {NO_BOARD_UI, type BoardUi} from './ingest-board.js';

/** What a detail tab needs besides the lane: the graph tab's view, and the lanes shown (the slow-node median). */
export interface DetailOpts {
  /** The snapshot's now, for reportView (detailLines has it as an argument). */
  readonly now?: string;
  readonly graphView?: GraphView;
  /** The map's layout (auto, tall or wide), set with the control at the bottom of the map view. */
  readonly mapLayout?: MapLayout;
  /** The node the user selected in the graph tab's boxes (click, < >); null: the current or last-run node. */
  readonly graphNode?: string | null;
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
  /** The observability tab: its sub-tab, the audit filter, and the notification log as read. */
  readonly obsTab?: ObsTab;
  readonly auditFilter?: AuditFilter;
  readonly events?: ReportDoc | null;
  /** The graph tab: the selected node's files (source/node-files.ts), each with its key. */
  readonly files?: readonly NodeFile[];
  /** The data tab of a monitor: its streams as read (source/lane-streams.ts) and the time window. */
  readonly streams?: TabData | null | undefined;
  readonly dataWindowMs?: number | undefined;
  /** The graph tab of an ingest lane: what the user opened or chose on its board. */
  readonly board?: BoardUi;
  /** The epics as read (the epic and initiative names of a board task). */
  readonly epics?: EpicsShow | null;
}

/** What the board of an ingest lane needs above the map: the user's folds and choices, every lane and the epics (the epic of a task). */
export interface BoardOpts {
  readonly ui: BoardUi;
  readonly lanes: readonly Lane[];
  readonly epics?: EpicsShow | null;
}
const NO_BOARD: BoardOpts = {ui: NO_BOARD_UI, lanes: []};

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
    seg(`  ${statusText(n)}${n.result ? `${resultText(n) === n.result ? ':' : ' ·'} ${resultText(n)}` : ''}${t ? `  ${t}` : ''}${n.retries ? `  ↺${n.retries}` : ''}`, 'grey'),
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
const drawGraph = (lane: Lane, now: string, width: number, opts: DetailOpts): Line[] => {
  const out = graphHead(lane, width, now, {ui: opts.board ?? NO_BOARD_UI, lanes: opts.peers ?? [], epics: opts.epics ?? null});
  if (opts.graphView === 'time') out.push([seg(' '.repeat(Math.max(0, width - 10))), ...viewSwitch('time')], ...timeLines(lane, now, width, opts.peers ?? []));
  // the map: the lane flow, every station of its state machine (the node rows of before are its stations)
  else out.push(...mapLines(lane, now, width, mapHeight(out.length, opts.height), opts.station ?? -1, opts.mapLayout ?? 'auto'));
  const tail = opts.graphView === 'time' ? [] : [[], ...fitSegs(mapLayoutLine(opts.mapLayout ?? 'auto'), width, 2)];
  return [...out, ...boxesAndNode(lane, now, width, opts), ...tail];
};

/** The graph tab's lines, kept for the context, the view and the hit test of one input; a new Look (lookKey) draws again. */
export const graphLines = keepLast(3, (lane: Lane, now: string, width: number, graphView: GraphView, mapLayout: MapLayout, peers: readonly Lane[], height: number | undefined,
  station: number, graphNode: string | null, files: readonly NodeFile[], board: BoardUi, epics: EpicsShow | null, _look: unknown): Line[] => drawGraph(lane, now, width, {graphView, mapLayout, peers, height, station, graphNode, files, board, epics}));

/** The map view's last line (wrapped in a narrow detail): the map layout control, the current choice highlighted; a click on a choice sets it (no key). */
export function mapLayoutLine(active: MapLayout): Line {
  const out: Seg[] = [seg('map layout: ', 'dim')];
  MAP_LAYOUTS.forEach((l, i) => {
    if (i) out.push(seg('  '));
    out.push({text: l === active ? `[${l}]` : l, color: 'blue', bold: l === active, inverse: l === active, layout: l});
  });
  return out;
}

/** Under the map or the time view: a blank margin, the lane graph as boxes, a blank margin, the selected node's details. */
function boxesAndNode(lane: Lane, now: string, width: number, opts: DetailOpts): Line[] {
  const sel = selectedNode(lane, opts.graphNode ?? null);
  if (!sel) return [];
  const boxes = laneBoxes(lane.nodes, width, sel.node);
  const out: Line[] = [[]];
  if (boxes) out.push(...fitSegs([seg('graph (click a box or < > to select a node)', 'dim')], width, 2), ...boxes);
  else out.push(...fitSegs([seg(`the boxes do not fit ${width} columns: the graph as text`, 'dim')], width, 2), ...nodeListLines(lane, now, width, opts.peers ?? []));
  return [...out, [], ...nodeDetail(lane, sel, now, width, opts.files ?? [])];
}

/** The rows the map may use: the body rows under the goal and the questions, at least 8. */
export function mapHeight(head: number, height: number | undefined): number {
  return Math.max(8, (height ?? 40) - head);
}

/** The first lines of every tab of a paused lane: since when and who, the whole reason, what ends it, a blank line. None for any other lane. */
export function pauseLines(lane: Lane, width: number, now: string): Line[] {
  if (!isPaused(lane)) return [];
  const p = pauseFacts(lane, now);
  const fact = (key: string, v: Seg): Line[] => fitSegs([seg(`  ${key}: `, 'grey'), v], width, width < 40 ? 2 : key.length + 4);
  return [
    ...fitSegs([seg(`‖ PAUSED${p.age ? ` ${p.age}` : ''}`, 'amber', true), ...(p.by ? [seg(`  ${p.by}`, 'grey')] : [])], width, 2),
    ...fact('Reason', seg(p.reason, 'amber', true)),
    ...fact('Goes on', seg(p.goesOn, 'grey')),
    [],
  ];
}

/** The open pull requests of the lane, one a line as in the lists, and a blank line; with only merged and closed ones, one grey line of them, each number in its colour. None for a lane with no pull request. */
function prLines(lane: Lane, width: number): Line[] {
  const prs = lanePrs(lane);
  if (!prs.length) return [];
  // a pull request whose state could not be read is not known to be closed: it stays in the list
  const open = prs.filter((p) => p.tone !== 'merged' && p.tone !== 'closed');
  const ended = prs.flatMap((p, i): Seg[] => [seg(i ? ' · ' : '  ', 'grey'), {...seg(prParts(p.label).num, PR_NUM_COLOR[p.tone]), ...(p.url ? {open: p.url} : {})}, seg(` ${p.tone}`, 'grey')]);
  return [[seg('PULL REQUESTS', 'grey', true)], ...(open.length ? open.map((p) => prLine(p, 2, width)) : fitSegs(ended, width, 2)), []];
}

/** The pause, the pull requests, the goal line, the questions in full and an ingest lane's board: the lines above the graph tab's view. */
export function graphHead(lane: Lane, width: number, now = '', board: BoardOpts = NO_BOARD): Line[] {
  const out: Line[] = [...pauseLines(lane, width, now), ...prLines(lane, width)];
  if (lane.goal) out.push(...fitSegs([seg(`◎ ${lane.goal.node}: ${lane.goal.text}`, 'cyan')], width, 2), []);
  const requests = openRequests(lane);
  if (requests.length) {
    out.push([seg(`${requests.every((r) => r.ref.kind === 'block') ? 'Waits for you' : requests.length > 1 ? `Questions (${requests.length})` : 'Question'}${hasLiveRequest(lane) ? ' (live, a: answer)' : ''}`, 'red', true)]);
    for (const r of requests) {
      // each request in full, with its identity: a live ask names its node and agent
      const [first = '', ...rest] = (r.ref.kind === 'live' ? requestLine(r) : r.ref.kind === 'block' ? `${r.title}\n${r.text}` : r.text).split('\n');
      const lead = requests.length > 1 ? '? ' : '';
      out.push(...fitSegs([seg(`${lead}${first}`, 'red')], width, lead.length));
      for (const line of rest) out.push(...(line.trim() ? fitSegs([seg(`${' '.repeat(lead.length)}${line}`, 'grey')], width, lead.length) : [[]]));
      out.push(...fileSegs(r.files, r.options, width));
    }
    out.push([]);
  } else if (laneReason(lane)) {
    out.push([seg('Needs you', 'red', true)], ...fitSegs([seg(laneReason(lane), 'red')], width), []);
  }
  // a lane under a lifecycle: every stage, when and by whom, and the user's next step as a button
  out.push(...lifecycleLines(lane, width, now));
  // an ingest lane's tasks by status, under its question (a proposal) and above its map: what the user reads first
  const tasks = boardLines(lane, width, board.ui, board.lanes, board.epics);
  if (tasks.length) out.push(...tasks, []);
  return out;
}

const HISTORY_SHOWN = 10;

/** "Node: impl": the selected node's facts, its links (a click opens them) and its last history lines. */
function nodeDetail(lane: Lane, n: GraphNode, now: string, width: number, files: readonly NodeFile[] = []): Line[] {
  // a narrow pane: the key, then its value, with no column for the keys
  const key = width < 30 ? 0 : 9;
  const fact = (k: string, v: Seg[]): Line[] => fitSegs([seg(key ? k.padEnd(key) : `${k} `, 'grey'), ...v], width, key || 2);
  const out: Line[] = fitSegs([seg('Node: ', 'grey', true), seg(n.node, STATUS_COLOR[n.status], true)], width, 2);
  out.push(...fact('status', [seg(`${nodeMark(n)} ${statusText(n)}`, STATUS_COLOR[n.status])]));
  if (n.result) out.push(...fact('result', [seg(resultText(n))]));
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
  if (files.length) {
    // the key row: one button per file (its key or a click opens it), then each path, short, to copy
    const keys = files.flatMap((f, i): Seg[] => [...(i ? [seg(' ')] : []), {...seg(`[${f.key} ${f.label}]`, 'blue'), open: f.path}]);
    out.push(...fact('files', keys));
    for (const f of files) {
      out.push(...fitSegs([seg(`  ${f.key} `, 'grey'), {...seg(shortPath(lane, f.path), 'blue'), open: f.path}, ...(f.note ? [seg(`  ${f.note}`, 'dim')] : [])], width, 4));
    }
  }
  // the lane history the view sends (audit: the last 200 lines; an older view: the last 10), newest first
  const lines = lane.audit ?? lane.recent;
  const mine = lines.filter((l) => new RegExp(`(^|[^\\w-])${n.node.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')}([^\\w-]|$)`).test(l));
  const long = laneOverDay(lane, now);
  if (mine.length) {
    out.push([seg('history', 'grey')]);
    const blank = long ? '           ' : '     ';
    for (const line of mine.slice(-HISTORY_SHOWN).reverse()) {
      const {iso, text} = splitRecent(line);
      out.push(...fitSegs([seg(`  ${iso ? clockText(iso, long) : blank} `, 'dim'), ...linkSegs(text)], width, long ? 14 : 8));
    }
    const older = mine.length - HISTORY_SHOWN;
    if (older > 0) out.push(...fitSegs([seg(`  … ${older} older line${older === 1 ? '' : 's'}: tab 3 activity`, 'dim')], width, 4));
  }
  // a monitor's pushes and check results go to its data streams, never to the lane history
  if (lane.monitor) out.push(...fitSegs([seg(`  pushes and check data: its data streams${lane.monitor.streams ? ` (${lane.monitor.streams})` : ''}, not this history · D on its row opens the data pane`, 'dim')], width, 4));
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

const isMarkdown = (path: string): boolean => /\.(md|markdown|mdx)$/i.test(path) || !/\.[a-z0-9]{1,8}$/i.test(platform().basename(path));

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
  // the diagrams style draws Mermaid boxes (model/mermaid-cells.ts), so a change of it draws the body again
  const key = `${width}:${source ? 'source' : 'draw'}:${drawLook().diagrams}`;
  const hit = byWidth.get(key);
  if (hit) return hit;
  const r: Rendered = isMarkdown(doc.path) ? renderMarkdown(doc.text, width, {dir: platform().dirname(doc.path), mermaid: source ? 'source' : 'draw'}) : {lines: plainLines(doc.text, width), headings: []};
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
  // the pause, then the approval banners (model/approval.ts, drawn by model/approval-cells.ts): the same lines a click is tested against
  const banner = [...pauseLines(lane, width, opts.now ?? ''), ...reportBanner(lane, width, opts)];
  const view = fileView(lane, width, cursor, doc, opts.mermaidSource ?? false);
  if (!banner.length) return view;
  return {lines: [...banner, ...view.lines], headings: view.headings.map((h) => ({...h, line: h.line + banner.length}))};
}

/** The approval banners of the report tab as lines (model/approval-cells.ts bannerLines). */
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
  const name = platform().basename(file.path);
  if (!doc || doc.path !== file.path || doc.state === 'reading') return {lines: [...head, [seg(`reading ${name} …`, 'grey')]], headings: []};
  if (doc.state === 'error') return {lines: [...head, ...fitSegs([seg(`could not read ${name}: ${doc.reason}`, 'red')], width, 2)], headings: []};
  const body = docBody(doc, width, source);
  return {lines: [...head, ...body.lines], headings: body.headings.map((h) => ({...h, line: h.line + REPORT_HEAD}))};
}

function activityLines(lane: Lane, now: string, width: number): Line[] {
  // the lane history the view sends (audit: the last 200 lines; an older view: the last 10), newest first
  const lines = lane.audit ?? lane.recent;
  if (!lines.length) return [[seg('No activity recorded.', 'grey')]];
  const long = laneOverDay(lane, now);
  return [...lines].reverse().flatMap((line) => {
    const {iso, text} = splitRecent(line);
    return fitSegs([seg(`${iso ? clockText(iso, long) : long ? '           ' : '     '} `, 'dim'), seg(text)], width, long ? 12 : 6);
  });
}

function infoLines(lane: Lane, now: string, width: number): Line[] {
  const fact = (k: string, v: string, color?: Parameters<typeof seg>[1]): Line[] =>
    fitSegs([seg(k.padEnd(8), 'grey'), seg(v, color)], width, 8);
  const out: Line[] = [
    ...fact('state', `${lane.section} for ${duration(lane.state_since, now) || '?'}`),
    // the lane type with its reason, then the words of the user that name it
    ...fact('type', `${lane.pattern ?? lane.pattern_name}${lane.type_why ? `: ${lane.type_why}` : ''}`),
    ...(lane.type_words ? fact('words', lane.type_words) : []),
    ...fact('branch', lane.branch),
    ...fact('repo', lane.repo),
    ...fact('owner', lane.owner),
  ];
  // a monitor's base file (src/view.sh monitor_source), and on WSL its Windows form: file links
  if (lane.monitor) {
    for (const s of sourceLines(lane.monitor)) {
      out.push(...fitSegs([seg(s.label.padEnd(8), 'grey'), {...seg(s.path, 'blue'), ...(s.open ? {open: s.open} : {})}], width, 8));
    }
  }
  for (const p of lane.prs) out.push(...fact('PR', `${prLabel(p)}  ${p.url}${p.error ? `  (${p.error})` : ''}`, PR_COLOR[prTone(p)])
    .map((l, i) => (p.conflict && !i ? withMarks(flagNumbers(l, [`#${p.number}`]), width, MARK_SEG) : l)));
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

const NO_PEERS: readonly Lane[] = [];
const NO_REAL: ReadonlyMap<string, string> = new Map<string, string>();
const NO_MARKS: ReadonlyMap<string, never> = new Map<string, never>();

/** The lines of a detail tab; a paused lane's start with its pause (pauseLines). */
export function detailLines(given: Lane, tab: DetailTab, now: string, width: number, fileCursor = 0, opts: DetailOpts = {}): Line[] {
  const lane = shownLane(given);
  if (tab === 'graph') return graphLines(lane, now, width, opts.graphView ?? 'map', opts.mapLayout ?? 'auto', opts.peers ?? NO_PEERS, opts.height, opts.station ?? -1, opts.graphNode ?? null, opts.files ?? NO_FILES, opts.board ?? NO_BOARD_UI, opts.epics ?? null, lookKey());
  if (tab === 'report') return reportView(lane, width, fileCursor, opts.report ?? null, {...opts, now}).lines as Line[];
  return [...pauseLines(lane, width, now), ...tabLines(lane, tab, now, width, opts)];
}

function tabLines(lane: Lane, tab: Exclude<DetailTab, 'graph' | 'report'>, now: string, width: number, opts: DetailOpts): Line[] {
  switch (tab) {
    case 'activity': return activityLines(lane, now, width);
    case 'info': return infoLines(lane, now, width);
    case 'observe': return observeLines(lane, now, width, {obsTab: opts.obsTab ?? 'metrics', auditFilter: opts.auditFilter ?? 'all', events: opts.events ?? null, peers: opts.peers ?? []});
    case 'standup': return standupLines(lane, now, width, {pending: opts.pending ?? NO_MARKS, outcomes: opts.outcomes ?? NO_MARKS});
    case 'data': return dataTabLines(lane, opts.streams, opts.dataWindowMs ?? Number.POSITIVE_INFINITY, now, width, opts.height ?? 40);
  }
}
