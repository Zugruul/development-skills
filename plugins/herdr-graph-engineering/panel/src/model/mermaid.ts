// Mermaid as data (panel UX plan, PR 3, decision D2: an own renderer). Pure: a
// ```mermaid flowchart's text in, a graph out (nodes, links, subgraphs), and the graph's layers
// (the longest path; the links that close a cycle); a lane's nodes as the same graph. No process,
// no package. model/mermaid-cells.ts draws them in terminal cells: the `flowchart`/`graph` subset
// as boxes, a sequence diagram as lines, any other type, a block over the limits or a line this
// parser does not know as framed source with the reason, never as a wrong picture. Text is cleaned
// before layout (model/clean.ts).

import {cleanText} from './clean.js';
import {nodeMark} from './derive.js';
import type {GraphNode, NodeStatus} from './types.js';

/** At most this many nodes and bytes are drawn (the limits of the removed src/graphview.sh). */
export const MAX_NODES = 30;
export const MAX_BYTES = 8 * 1024;

export type Dir = 'TD' | 'LR' | 'BT' | 'RL';
export type Shape = 'rect' | 'round' | 'diamond' | 'circle' | 'stadium';
export type EdgeStyle = 'solid' | 'dotted' | 'thick';
/** The mark at one end of a link: > (or <), x, o, or none. */
export type End = 'none' | 'arrow' | 'cross' | 'circle';

export interface GNode {
  readonly id: string;
  readonly text: string;
  readonly shape: Shape;
  /** The lane graph: the node's status (its box has the status colour); none for a report's diagram. */
  readonly status?: NodeStatus;
}

export interface GEdge {
  readonly from: string;
  readonly to: string;
  readonly style: EdgeStyle;
  /** The mark at `to`, and at `from`. */
  readonly head: End;
  readonly tail: End;
  readonly label: string;
}

export interface Group {
  readonly title: string;
  /** The nodes first mentioned inside this subgraph (not in one nested in it). */
  readonly ids: readonly string[];
}

export interface Graph {
  readonly dir: Dir;
  readonly nodes: readonly GNode[];
  readonly edges: readonly GEdge[];
  readonly groups: readonly Group[];
  /** The group each group is nested in, or -1, by index. */
  readonly nest?: readonly number[];
}

// ---- parse ----

const SKIP = /^(?:classDef|class|style|linkStyle|click|direction|accTitle|accDescr)\b/;
const ID = /^[\p{L}\p{N}_]+/u;
const SHAPES: readonly (readonly [string, string, Shape])[] = [
  ['((', '))', 'circle'], ['([', '])', 'stadium'], ['[[', ']]', 'rect'], ['[(', ')]', 'rect'], ['[/', '/]', 'rect'],
  ['[\\', '\\]', 'rect'], ['{{', '}}', 'diamond'], ['[', ']', 'rect'], ['(', ')', 'round'], ['{', '}', 'diamond'], ['>', ']', 'rect'],
];

/** A label as text: quotes off, <br> a new line, other tags out. */
const labelText = (s: string): string => s.trim().replace(/^"([\s\S]*)"$/, '$1').replace(/<br\s*\/?>/gi, '\n').replace(/<\/?[a-z][^>]*>/gi, '');

/** Statements of one line: split at ; outside quotes and brackets. */
function statements(line: string): string[] {
  const out: string[] = [];
  let depth = 0;
  let quote = false;
  let at = 0;
  for (let i = 0; i < line.length; i += 1) {
    const c = line[i];
    if (c === '"') quote = !quote;
    else if (!quote && (c === '[' || c === '(' || c === '{')) depth += 1;
    else if (!quote && (c === ']' || c === ')' || c === '}')) depth = Math.max(0, depth - 1);
    else if (!quote && depth === 0 && c === ';') { out.push(line.slice(at, i)); at = i + 1; }
  }
  out.push(line.slice(at));
  return out.map((s) => s.trim()).filter(Boolean);
}

interface Op { readonly len: number; readonly style: EdgeStyle; readonly head: End; readonly tail: End; readonly label: string }

const endOf = (c: string | undefined): End => (c === 'x' ? 'cross' : c === 'o' ? 'circle' : c === '>' || c === '<' ? 'arrow' : 'none');
// a head: > or (before a space or the end) x or o; a tail: <, x or o
const HEAD = '(>|[xo](?=\\s|$))';
const TAIL = '([<xo]?)';

/** The link at the start of `s`: --> --- -.-> ==> <--> --x --o x--x with |label|, or -- label -->. */
function edgeOp(s: string): Op | null {
  const plain: readonly (readonly [RegExp, EdgeStyle])[] = [
    [new RegExp(`^${TAIL}-\\.+-${HEAD}?`), 'dotted'],
    [new RegExp(`^${TAIL}-{2,}${HEAD}`), 'solid'],
    [new RegExp(`^${TAIL}-{3,}()`), 'solid'],
    [new RegExp(`^${TAIL}={2,}${HEAD}`), 'thick'],
    [new RegExp(`^${TAIL}={3,}()`), 'thick'],
  ];
  for (const [re, style] of plain) {
    const m = re.exec(s);
    if (!m) continue;
    const lab = /^\s*\|([^|]*)\|/.exec(s.slice(m[0].length));
    return {len: m[0].length + (lab ? lab[0].length : 0), style, head: endOf(m[2]), tail: endOf(m[1]), label: lab ? labelText(lab[1] ?? '') : ''};
  }
  const texts: readonly (readonly [RegExp, EdgeStyle])[] = [
    [new RegExp(`^${TAIL}--\\s+(.+?)\\s+-{2,}${HEAD}`), 'solid'],
    [new RegExp(`^${TAIL}--\\s+(.+?)\\s+-{3,}()`), 'solid'],
    [new RegExp(`^${TAIL}-\\.\\s*(.+?)\\s*\\.-+${HEAD}?`), 'dotted'],
    [new RegExp(`^${TAIL}==\\s+(.+?)\\s+={2,}${HEAD}?`), 'thick'],
  ];
  for (const [re, style] of texts) {
    const m = re.exec(s);
    if (m) return {len: m[0].length, style, head: endOf(m[3]), tail: endOf(m[1]), label: labelText(m[2] ?? '')};
  }
  return null;
}

/**
 * A flowchart's graph; `{error}` names the first line it cannot read; null when the text
 * is not a flowchart. Comments (%%), classDef, style and the like are skipped.
 */
export function parseFlowchart(src: string): {readonly graph: Graph} | {readonly error: string} | null {
  const lines = src.replace(/\r\n?/g, '\n').split('\n');
  let dir: Dir | null = null;
  const nodes = new Map<string, {text: string; shape: Shape}>();
  const edges: GEdge[] = [];
  const groups: {title: string; ids: string[]}[] = [];
  const nest: number[] = [];
  const stack: number[] = [];
  const inGroup = new Set<string>();
  let i = 0;
  // front matter (--- … ---) is not part of the graph
  if (lines[0]?.trim() === '---') { i = 1; while (i < lines.length && lines[i]?.trim() !== '---') i += 1; i += 1; }

  const mention = (id: string, text?: string, shape?: Shape): void => {
    const known = nodes.get(id);
    if (!known) nodes.set(id, {text: text ?? id, shape: shape ?? 'rect'});
    else if (text !== undefined) nodes.set(id, {text, shape: shape ?? known.shape});
    const g = stack[stack.length - 1];
    if (g !== undefined && !inGroup.has(id)) { inGroup.add(id); groups[g]?.ids.push(id); }
  };

  /** One statement: node lists joined by links; false when it does not read. */
  const statement = (s: string): boolean => {
    let p = 0;
    const ws = (): void => { while (p < s.length && /\s/.test(s[p] ?? '')) p += 1; };
    const nodeRef = (): string | null => {
      ws();
      const m = ID.exec(s.slice(p));
      if (!m) return null;
      const id = m[0];
      p += id.length;
      let shaped = false;
      for (const [open, close, shape] of SHAPES) {
        if (!s.startsWith(open, p)) continue;
        let q = p + open.length;
        // a quoted label may hold the closing characters
        if (s[q] === '"') { const e = s.indexOf('"', q + 1); if (e < 0) return null; q = e + 1; }
        const end = s.indexOf(close, q);
        if (end < 0) return null;
        mention(id, labelText(s.slice(p + open.length, end)), shape);
        p = end + close.length;
        shaped = true;
        break;
      }
      if (!shaped) mention(id);
      const cls = /^:::[\w-]+/.exec(s.slice(p));
      if (cls) p += cls[0].length;
      return id;
    };
    const nodeList = (): string[] | null => {
      const ids: string[] = [];
      for (;;) {
        const id = nodeRef();
        if (!id) return null;
        ids.push(id);
        ws();
        if (s[p] !== '&') return ids;
        p += 1;
      }
    };
    let from = nodeList();
    if (!from) return false;
    for (;;) {
      ws();
      const op = edgeOp(s.slice(p));
      if (!op) break;
      p += op.len;
      const to = nodeList();
      if (!to) return false;
      for (const a of from) for (const b of to) edges.push({from: a, to: b, style: op.style, head: op.head, tail: op.tail, label: op.label});
      from = to;
    }
    ws();
    return p >= s.length;
  };

  for (; i < lines.length; i += 1) {
    const line = (lines[i] ?? '').trim();
    if (!line || line.startsWith('%%')) continue;
    for (const st of statements(line)) {
      if (dir === null) {
        const h = /^(?:flowchart|graph)(?:\s+([A-Za-z]{2}))?$/i.exec(st);
        if (!h) return null;
        const d = (h[1] ?? 'TD').toUpperCase();
        dir = d === 'LR' || d === 'RL' || d === 'BT' ? d : 'TD';
        continue;
      }
      if (SKIP.test(st)) continue;
      if (st === 'end') { stack.pop(); continue; }
      const sub = /^subgraph\s+(.+)$/.exec(st);
      if (sub) {
        const rest = (sub[1] ?? '').trim();
        const named = /^[\p{L}\p{N}_-]+\s*\[(.*)\]$/u.exec(rest);
        nest.push(stack[stack.length - 1] ?? -1);
        stack.push(groups.length);
        groups.push({title: cleanText(labelText(named ? named[1] ?? '' : rest)).replace(/\n/g, ' '), ids: []});
        continue;
      }
      if (!statement(st)) return {error: `could not read line ${i + 1}`};
    }
  }
  if (dir === null) return null;
  return {graph: {dir, nodes: [...nodes].map(([id, n]) => ({id, text: n.text, shape: n.shape})), edges, groups, nest}};
}

export const sameLink = (a: GEdge, b: GEdge): boolean => a.style === b.style && a.head === b.head && a.tail === b.tail && a.label === b.label;

/** The edges that close a cycle (a link back to a node on the walk), found in node order. */
function backEdges(g: Graph): Set<GEdge> {
  const out = new Set<GEdge>();
  const next = new Map<string, GEdge[]>();
  for (const e of g.edges) next.set(e.from, [...(next.get(e.from) ?? []), e]);
  const state = new Map<string, 1 | 2>();
  const walk = (id: string): void => {
    state.set(id, 1);
    for (const e of next.get(id) ?? []) {
      const s = state.get(e.to);
      if (s === 1) out.add(e);
      else if (s === undefined) walk(e.to);
    }
    state.set(id, 2);
  };
  for (const n of g.nodes) if (!state.has(n.id)) walk(n.id);
  return out;
}

/**
 * The layers of a graph drawn in direction `dir`: the links that close a cycle (back), the links
 * drawn forward, one a pair (bottom up and right to left swap the ends, so the head is always at
 * `to`), and each node's layer by the longest path of forward links, in node order. The same link
 * twice is drawn once; two different links on one pair would share one line: they fail.
 */
export function graphLayers(g: Graph, dir: Dir): {readonly back: Set<GEdge>; readonly fwd: readonly GEdge[]; readonly layer: readonly number[]} | {readonly fail: string} {
  const rev = dir === 'BT' || dir === 'RL';
  const back = backEdges(g);
  const byId = new Map(g.nodes.map((n, k) => [n.id, k]));
  const seen = new Map<string, GEdge>();
  const fwd: GEdge[] = [];
  for (const e of g.edges) {
    if (back.has(e) || e.from === e.to) continue;
    const had = seen.get(`${e.from}\0${e.to}`);
    if (had) { if (sameLink(had, e)) continue; return {fail: 'parallel links'}; }
    seen.set(`${e.from}\0${e.to}`, e);
    fwd.push(rev ? {...e, from: e.to, to: e.from, head: e.tail, tail: e.head} : e);
  }
  // layers by the longest path
  const preds = new Map<number, number[]>();
  for (const e of fwd) {
    const t = byId.get(e.to) as number;
    preds.set(t, [...(preds.get(t) ?? []), byId.get(e.from) as number]);
  }
  const memo = new Map<number, number>();
  const layerOf = (k: number): number => {
    const known = memo.get(k);
    if (known !== undefined) return known;
    memo.set(k, 0);
    const v = Math.max(0, ...(preds.get(k) ?? []).map((p) => layerOf(p) + 1));
    memo.set(k, v);
    return v;
  };
  return {back, fwd, layer: g.nodes.map((_, k) => layerOf(k))};
}

// ---- the lane graph ----

/** A lane's nodes as a graph: `needs` as edges, the status mark in each box and its status. */
export function laneGraph(nodes: readonly GraphNode[]): Graph {
  const ids = new Set(nodes.map((n) => n.node));
  return {
    dir: 'TD',
    nodes: nodes.map((n) => ({id: n.node, text: `${nodeMark(n)} ${n.node}${n.retries ? ` ↺${n.retries}` : ''}`, shape: 'rect', status: n.status})),
    edges: nodes.flatMap((n) => n.needs.filter((p) => ids.has(p)).map((p) => ({from: p, to: n.node, style: 'solid' as const, head: 'arrow' as const, tail: 'none' as const, label: ''}))),
    groups: [],
  };
}
