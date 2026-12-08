// Mermaid in the terminal (panel UX plan, PR 3, decision D2: an own renderer). Pure: a
// ```mermaid fence's text and a width in, Line[] out; no process, no package. The
// `flowchart`/`graph` subset is drawn as boxes; a sequence diagram as lines; any other
// type, a block over the limits or a line this parser does not know shows as framed
// source with the reason, never as a wrong picture. The same drawing shows a lane's graph
// (the graph tab's boxes under its map, model/detail-lines.ts). Text is cleaned before layout (model/clean.ts).

import {cleanText} from './clean.js';
import {nodeMark} from './derive.js';
import {fitSegs, seg, type ColorName, type Line, type Seg} from './lines.js';
import {STATUS_COLOR} from './tones.js';
import type {GraphNode} from './types.js';
import {platform} from '../platform/index.js';

/** At most this many nodes and bytes are drawn (the limits of the removed src/graphview.sh). */
export const MAX_NODES = 30;
export const MAX_BYTES = 8 * 1024;
/** Columns of text in a box, and its lines; a longer label wraps, then ends in …. */
const TEXT_MAX = 24;
const TEXT_LINES = 3;
const EDGE_LABEL_MAX = 20;

export type Dir = 'TD' | 'LR' | 'BT' | 'RL';
export type Shape = 'rect' | 'round' | 'diamond' | 'circle' | 'stadium';
export type EdgeStyle = 'solid' | 'dotted' | 'thick';
/** The mark at one end of a link: > (or <), x, o, or none. */
export type End = 'none' | 'arrow' | 'cross' | 'circle';

export interface GNode {
  readonly id: string;
  readonly text: string;
  readonly shape: Shape;
  /** The box's colour (the lane graph: the status colour); none for a report's diagram. */
  readonly color?: ColorName;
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

// ---- layout ----

interface Box {
  readonly id: string;
  /** The label's lines, then the notes (↺ to X). */
  readonly text: readonly string[];
  readonly notes: number;
  readonly shape: Shape;
  readonly color?: ColorName;
  readonly dummy: boolean;
  /** Size across the layers (cross) and along them (main). */
  readonly cross: number;
  readonly main: number;
  readonly w: number;
  readonly h: number;
  layer: number;
  pos: number;
}

interface Link { readonly from: number; readonly to: number; readonly edge: GEdge; readonly first: boolean; readonly last: boolean }

/** A text wrapped by words into lines of at most `max` columns; a longer word is split; nothing is dropped. */
function wrapWords(text: string, max: number): string[] {
  const out: string[] = [];
  for (const raw of cleanText(text).split('\n')) {
    let line = '';
    for (const word of raw.split(/\s+/).filter(Boolean)) {
      for (let w = word; w;) {
        if (!line && w.length > max) { out.push(w.slice(0, max)); w = w.slice(max); continue; }
        if (line && line.length + 1 + w.length > max) { out.push(line); line = ''; continue; }
        line = line ? `${line} ${w}` : w;
        w = '';
      }
    }
    if (line || !out.length) out.push(line);
  }
  return out;
}

/** A label's lines: at most TEXT_LINES of TEXT_MAX columns; more ends in …. */
function boxText(text: string): string[] {
  const out = wrapWords(text, TEXT_MAX);
  if (out.length <= TEXT_LINES) return out;
  const last = out[TEXT_LINES - 1] ?? '';
  return [...out.slice(0, TEXT_LINES - 1), `${last.slice(0, TEXT_MAX - 1)}…`];
}

const fitText = (s: string, n: number): string => (s.length <= n ? s : `${s.slice(0, n - 1)}…`);

/** The marks of a link's ends: at its start (pointing back) and at its end. */
const START_MARK: Readonly<Record<End, string>> = {none: '', arrow: '◀', cross: '✕', circle: '○'};
const END_MARK: Readonly<Record<End, string>> = {none: '', arrow: '▶', cross: '✕', circle: '○'};

/** A link as one symbol for a note or the list: → for a plain link, else its line and both ends (◀┄✕). */
function linkSymbol(e: GEdge): string {
  if (e.style === 'solid' && e.head === 'arrow' && e.tail === 'none') return '→';
  return `${START_MARK[e.tail]}${e.style === 'dotted' ? '┄' : e.style === 'thick' ? '━' : '─'}${END_MARK[e.head]}`;
}

const sameLink = (a: GEdge, b: GEdge): boolean => a.style === b.style && a.head === b.head && a.tail === b.tail && a.label === b.label;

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

const SIDES: Readonly<Record<Shape, readonly [string, string, string, string, string, string]>> = {
  // top-left, top-right, bottom-left, bottom-right, left side, right side
  rect: ['┌', '┐', '└', '┘', '│', '│'],
  round: ['╭', '╮', '╰', '╯', '│', '│'],
  diamond: ['╱', '╲', '╲', '╱', '│', '│'],
  circle: ['╭', '╮', '╰', '╯', '(', ')'],
  stadium: ['╭', '╮', '╰', '╯', '(', ')'],
};

// bits of a line cell: the neighbours it joins
const U = 1;
const D = 2;
const L = 4;
const R = 8;
const SOLID: Readonly<Record<number, string>> = {
  [U]: '│', [D]: '│', [U | D]: '│', [L]: '─', [R]: '─', [L | R]: '─', [D | R]: '┌', [D | L]: '┐', [U | R]: '└', [U | L]: '┘',
  [U | D | R]: '├', [U | D | L]: '┤', [D | L | R]: '┬', [U | L | R]: '┴', [U | D | L | R]: '┼',
};
const THICK: Readonly<Record<number, string>> = {
  [U]: '┃', [D]: '┃', [U | D]: '┃', [L]: '━', [R]: '━', [L | R]: '━', [D | R]: '┏', [D | L]: '┓', [U | R]: '┗', [U | L]: '┛',
  [U | D | R]: '┣', [U | D | L]: '┫', [D | L | R]: '┳', [U | L | R]: '┻', [U | D | L | R]: '╋',
};
const RANK: Readonly<Record<EdgeStyle, number>> = {solid: 0, dotted: 1, thick: 2};

/** A grid of cells with an offset, so a frame may start left of the first box; cropped at the end. */
class Grid {
  readonly mask: number[][];
  readonly style: number[][];
  readonly chars: (string | null)[][];
  readonly colors: (ColorName | undefined)[][];
  constructor(readonly w: number, readonly h: number) {
    this.mask = Array.from({length: h}, () => new Array<number>(w).fill(0));
    this.style = Array.from({length: h}, () => new Array<number>(w).fill(0));
    this.chars = Array.from({length: h}, () => new Array<string | null>(w).fill(null));
    this.colors = Array.from({length: h}, () => new Array<ColorName | undefined>(w).fill(undefined));
  }

  inside(x: number, y: number): boolean { return x >= 0 && y >= 0 && x < this.w && y < this.h; }

  put(x: number, y: number, ch: string, color?: ColorName): void {
    if (!this.inside(x, y)) return;
    (this.chars[y] as (string | null)[])[x] = ch;
    (this.colors[y] as (ColorName | undefined)[])[x] = color;
  }

  text(x: number, y: number, s: string, color?: ColorName, overLines = true): void {
    for (let k = 0; k < s.length; k += 1) if (overLines || !this.mask[y]?.[x + k]) this.put(x + k, y, s[k] as string, color);
  }

  /** A line through the points (each step along one axis), joining each cell to the next. */
  path(points: readonly (readonly [number, number])[], style: EdgeStyle): void {
    const mark = (x: number, y: number, bit: number): void => {
      if (!this.inside(x, y)) return;
      (this.mask[y] as number[])[x] = (this.mask[y]?.[x] ?? 0) | bit;
      (this.style[y] as number[])[x] = Math.max(this.style[y]?.[x] ?? 0, RANK[style]);
    };
    for (let k = 1; k < points.length; k += 1) {
      let [x, y] = points[k - 1] as readonly [number, number];
      const [tx, ty] = points[k] as readonly [number, number];
      while (x !== tx || y !== ty) {
        const dx = Math.sign(tx - x);
        const dy = dx ? 0 : Math.sign(ty - y);
        mark(x, y, dx > 0 ? R : dx < 0 ? L : dy > 0 ? D : U);
        x += dx;
        y += dy;
        mark(x, y, dx > 0 ? L : dx < 0 ? R : dy > 0 ? U : D);
      }
    }
  }

  cell(x: number, y: number): {ch: string; color?: ColorName} {
    const ch = this.chars[y]?.[x];
    if (ch) return {ch, color: this.colors[y]?.[x]};
    const m = this.mask[y]?.[x] ?? 0;
    if (!m) return {ch: ' '};
    const st = this.style[y]?.[x] ?? 0;
    if (st === 2) return {ch: THICK[m] ?? '╋', color: 'grey'};
    if (st === 1 && (m === (U | D) || m === U || m === D)) return {ch: '┆', color: 'grey'};
    if (st === 1 && (m === (L | R) || m === L || m === R)) return {ch: '┄', color: 'grey'};
    return {ch: SOLID[m] ?? '┼', color: 'grey'};
  }

  /** The used cells as lines, blank columns on the left and trailing spaces cut. */
  lines(): Line[] {
    let left = this.w;
    const rows: {ch: string; color?: ColorName}[][] = [];
    for (let y = 0; y < this.h; y += 1) {
      const row = Array.from({length: this.w}, (_, x) => this.cell(x, y));
      rows.push(row);
      const first = row.findIndex((c) => c.ch !== ' ');
      if (first >= 0) left = Math.min(left, first);
    }
    while (rows.length && rows[rows.length - 1]?.every((c) => c.ch === ' ')) rows.pop();
    while (rows.length && rows[0]?.every((c) => c.ch === ' ')) rows.shift();
    return rows.map((row) => {
      const out: Seg[] = [];
      let end = row.length;
      while (end > left && row[end - 1]?.ch === ' ') end -= 1;
      for (let x = left; x < end; x += 1) {
        const c = row[x] as {ch: string; color?: ColorName};
        const last = out[out.length - 1];
        if (last && last.color === c.color) out[out.length - 1] = {...last, text: last.text + c.ch};
        else out.push(c.color ? {text: c.ch, color: c.color} : {text: c.ch});
      }
      return out;
    });
  }
}

const OFF = 48;

/** The graph drawn in one direction; its lines and their width. */
function layout(g: Graph, dir: Dir): {lines: Line[]; width: number; notes: Line[]} | {fail: string} {
  const across = dir === 'LR' || dir === 'RL';
  const rev = dir === 'BT' || dir === 'RL';
  const back = backEdges(g);
  const byId = new Map(g.nodes.map((n, k) => [n.id, k]));
  const text = (id: string): string => (g.nodes[byId.get(id) ?? -1]?.text ?? id).split('\n')[0] ?? id;
  const notes = new Map<string, string[]>();
  // a note keeps its whole text (wrapped over lines), so two labels with one prefix never read the same
  for (const e of back) notes.set(e.from, [...(notes.get(e.from) ?? []), ...wrapWords(`↺ ${linkSymbol(e) === '→' ? 'to' : linkSymbol(e)} ${cleanText(text(e.to))}${e.label ? ` (${cleanText(e.label).replace(/\n/g, ' ')})` : ''}`, TEXT_MAX)]);

  // boxes: one a node, then the dummies of long links
  const boxes: Box[] = g.nodes.map((n) => {
    const lines = [...boxText(n.text), ...(notes.get(n.id) ?? [])];
    const w = Math.max(...lines.map((l) => l.length)) + 4;
    const h = lines.length + 2;
    return {id: n.id, text: lines, notes: (notes.get(n.id) ?? []).length, shape: n.shape, ...(n.color ? {color: n.color} : {}),
      dummy: false, cross: across ? h : w, main: across ? w : h, w, h, layer: 0, pos: 0};
  });
  // forward links, one a pair; drawn from the layer of `from` to the layer of `to`. The same
  // link twice is drawn once; two different links on one pair would share one line: a list.
  // Bottom up and right to left swap the ends, so the head is always at `to` here.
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
  boxes.forEach((b, k) => { b.layer = layerOf(k); });
  const links: Link[] = [];
  for (const e of fwd) {
    let from = byId.get(e.from) as number;
    const to = byId.get(e.to) as number;
    const span = (boxes[to] as Box).layer - (boxes[from] as Box).layer;
    for (let s = 1; s < span; s += 1) {
      boxes.push({id: '', text: [], notes: 0, shape: 'rect', dummy: true, cross: 1, main: 0, w: 1, h: 1, layer: (boxes[from] as Box).layer + 1, pos: 0});
      links.push({from, to: boxes.length - 1, edge: e, first: s === 1, last: false});
      from = boxes.length - 1;
    }
    links.push({from, to, edge: e, first: span <= 1, last: true});
  }
  const depth = Math.max(0, ...boxes.map((b) => b.layer)) + 1;
  const layers: number[][] = Array.from({length: depth}, () => []);
  boxes.forEach((b, k) => layers[b.layer]?.push(k));

  // groups: frames need room around them; members of one group stay together in a layer
  const groups = g.groups;
  const framed = groups.length > 0;
  const groupOf = new Map<number, number>();
  groups.forEach((gr, gi) => { for (const id of gr.ids) groupOf.set(byId.get(id) ?? -1, gi); });
  const gap = across ? (framed ? 2 : 1) : (framed ? 4 : 2);

  // order in a layer: two barycentre passes, down then up
  const outs = new Map<number, number[]>();
  const ins = new Map<number, number[]>();
  for (const l of links) { outs.set(l.from, [...(outs.get(l.from) ?? []), l.to]); ins.set(l.to, [...(ins.get(l.to) ?? []), l.from]); }
  const index = new Map<number, number>();
  const reindex = (row: readonly number[]): void => row.forEach((k, i) => index.set(k, i));
  layers.forEach(reindex);
  const sortBy = (row: number[], near: Map<number, number[]>): void => {
    const key = new Map(row.map((k, i) => {
      const n = near.get(k) ?? [];
      return [k, n.length ? n.reduce((a, b) => a + (index.get(b) ?? 0), 0) / n.length : i] as const;
    }));
    row.sort((a, b) => (key.get(a) ?? 0) - (key.get(b) ?? 0));
    if (framed) {
      const out: number[] = [];
      const done = new Set<number>();
      for (const k of row) {
        if (done.has(k)) continue;
        const gi = groupOf.get(k);
        for (const m of gi === undefined ? [k] : row.filter((x) => groupOf.get(x) === gi)) { out.push(m); done.add(m); }
      }
      row.splice(0, row.length, ...out);
    }
    reindex(row);
  };
  for (let i = 1; i < depth; i += 1) sortBy(layers[i] as number[], ins);
  for (let i = depth - 2; i >= 0; i -= 1) sortBy(layers[i] as number[], outs);

  // positions across: each box near the middle of its neighbours, in order, `gap` apart
  const centre = (k: number): number => { const b = boxes[k] as Box; return b.pos + Math.floor(b.cross / 2); };
  const place = (row: readonly number[], near: Map<number, number[]>, only?: (k: number) => boolean): void => {
    let end = -Infinity;
    for (const k of row) {
      const b = boxes[k] as Box;
      const n = near.get(k) ?? [];
      const want = n.length && (!only || only(k)) ? Math.round(n.reduce((a, x) => a + centre(x), 0) / n.length) - Math.floor(b.cross / 2) : b.pos;
      b.pos = Math.max(want, end + gap + 1);
      end = b.pos + b.cross - 1;
    }
  };
  for (const row of layers) { let at = 0; for (const k of row) { (boxes[k] as Box).pos = at; at += (boxes[k] as Box).cross + gap + 1; } }
  for (let i = 1; i < depth; i += 1) place(layers[i] as number[], ins);
  for (let i = depth - 2; i >= 0; i -= 1) place(layers[i] as number[], outs, (k) => !(ins.get(k) ?? []).length);
  const minPos = Math.min(...boxes.map((b) => b.pos));
  for (const b of boxes) b.pos -= minPos;

  // positions along: a band a layer, then a gap of rows (or columns) for the links
  // a label too long for its link is never cut (two labels with one prefix would read the same): the list shows it whole
  const labelOf = (l: Link): string => (l.last && l.edge.label ? cleanText(l.edge.label).replace(/\n/g, ' ') : '');
  if (links.some((l) => labelOf(l).length > EDGE_LABEL_MAX)) return {fail: `a link label over ${EDGE_LABEL_MAX} columns`};
  const bandStart: number[] = [];
  const bandSize: number[] = [];
  // a row (or column) before the tracks: for a frame's border, and for a mark at a link's start
  const lead: number[] = [];
  const tracksOf: Map<Link, number>[] = [];
  const trackCount: number[] = [];
  const labelRoom: number[] = [];
  const labelAt = new Map<Link, {x: number; row: number}>();
  for (let i = 0; i < depth; i += 1) {
    // tracks: the links out of one box share a track; tracks that overlap take another row
    const out = links.filter((l) => (boxes[l.from] as Box).layer === i);
    const bySrc = new Map<number, Link[]>();
    for (const l of out) bySrc.set(l.from, [...(bySrc.get(l.from) ?? []), l]);
    const spans = [...bySrc.values()].map((ls) => {
      const cs = [centre(ls[0]?.from as number), ...ls.map((l) => centre(l.to))];
      return {ls, lo: Math.min(...cs), hi: Math.max(...cs), targets: new Set(ls.map((l) => centre(l.to)))};
    }).sort((a, b) => a.lo - b.lo);
    const rows: (typeof spans)[] = [];
    const map = new Map<Link, number>();
    for (const sp of spans) {
      const clash = (o: (typeof spans)[number]): boolean => sp.lo <= o.hi && o.lo <= sp.hi
        && !(sp.lo === o.hi && sp.targets.has(sp.lo) && o.targets.has(sp.lo)) && !(o.lo === sp.hi && sp.targets.has(sp.hi) && o.targets.has(sp.hi));
      let t = rows.findIndex((r) => !r.some(clash));
      if (t < 0) { rows.push([]); t = rows.length - 1; }
      rows[t]?.push(sp);
      for (const l of sp.ls) map.set(l, t);
    }
    tracksOf.push(map);
    trackCount.push(Math.max(1, rows.length));
    lead.push(framed || out.some((l) => l.first && !(boxes[l.from] as Box).dummy && l.edge.tail !== 'none') ? 1 : 0);
    // links into one box share their last cells, links out of one box their first: one end
    // mark and no label there, or the drawing would give one link's mark or label to another
    const into = new Map<number, Link[]>();
    for (const l of out) into.set(l.to, [...(into.get(l.to) ?? []), l]);
    for (const ls of into.values()) {
      if (ls.length < 2) continue;
      if (ls.some((l) => labelOf(l))) return {fail: 'labels on links that join'};
      if (ls.some((l) => l.last && (boxes[l.to] as Box).dummy === false && l.edge.head !== (ls[0] as Link).edge.head)) return {fail: 'links that join end differently'};
    }
    for (const ls of bySrc.values()) {
      const firsts = ls.filter((l) => l.first);
      if (firsts.some((l) => l.edge.tail !== (firsts[0] as Link).edge.tail)) return {fail: 'links that fork start differently'};
    }
    const labels = out.map(labelOf).filter(Boolean);
    if (across) { labelRoom.push(!labels.length ? 0 : Math.max(...labels.map((s) => s.length)) + 2); continue; }
    // top down: a label is centred on its link's line, else right or left of it, never over
    // another link's line; labels that would touch take another row
    const lines = new Set(out.map((l) => centre(l.to)));
    const taken: [number, number][][] = [];
    for (const l of [...out].sort((a, b) => centre(a.to) - centre(b.to))) {
      const lab = labelOf(l);
      if (!lab) continue;
      const tc = centre(l.to);
      const n = lab.length;
      const x = [tc - Math.floor(n / 2), tc + 2, tc - 1 - n].find((x0) => ![...lines].some((c) => c !== tc && c >= x0 - 1 && c <= x0 + n));
      if (x === undefined) return {fail: 'labels do not fit'};
      let r = taken.findIndex((row) => !row.some(([a, b]) => x <= b + 1 && a <= x + n));
      if (r < 0) { taken.push([]); r = taken.length - 1; }
      taken[r]?.push([x, x + n - 1]);
      labelAt.set(l, {x, row: r});
    }
    labelRoom.push(taken.length);
  }
  let at = framed ? 2 : 0;
  for (let i = 0; i < depth; i += 1) {
    bandStart.push(at);
    const size = Math.max(1, ...(layers[i] ?? []).map((k) => (boxes[k] as Box).main));
    bandSize.push(size);
    at += size;
    if (i < depth - 1) at += (lead[i] ?? 0) + (trackCount[i] ?? 1) + (labelRoom[i] ?? 0) + (framed ? 1 : 0) + 1;
  }
  const mainTotal = at + (framed ? 1 : 0);
  const crossTotal = Math.max(...boxes.map((b) => b.pos + b.cross));
  // a box's cells: main from its band's start, cross from its pos; a dummy fills its band
  const mainStart = (b: Box): number => bandStart[b.layer] ?? 0;
  const mainEnd = (b: Box): number => (b.dummy ? (bandStart[b.layer] ?? 0) + (bandSize[b.layer] ?? 1) - 1 : mainStart(b) + b.main - 1);
  const xy = (m: number, c: number): readonly [number, number] => (across ? [m + OFF, c + 4] : [c + OFF, m + 4]);

  const grid = new Grid((across ? mainTotal : crossTotal) + OFF + EDGE_LABEL_MAX + 8, (across ? crossTotal : mainTotal) + 8);
  // links
  const heads: {at: readonly [number, number]; ch: string}[] = [];
  const joins: {at: readonly [number, number]; ch: string}[] = [];
  const labels: {at: readonly [number, number]; text: string}[] = [];
  for (const l of links) {
    const a = boxes[l.from] as Box;
    const b = boxes[l.to] as Box;
    const i = a.layer;
    const gapStart = mainEnd(a) + 1;
    const route = (bandStart[i] ?? 0) + (bandSize[i] ?? 0) + (lead[i] ?? 0) + (tracksOf[i]?.get(l) ?? 0);
    const sc = centre(l.from);
    const tc = centre(l.to);
    // a mark at the end sits in the cell before the box, a mark at the start in the cell after it
    const endMark = l.last && !b.dummy ? l.edge.head : 'none';
    const startMark = l.first && !a.dummy ? l.edge.tail : 'none';
    const endM = b.dummy ? mainEnd(b) : endMark !== 'none' ? mainStart(b) - 1 : mainStart(b);
    grid.path([xy(mainEnd(a), sc), xy(route, sc), xy(route, tc), xy(endM, tc)], l.edge.style);
    if (!a.dummy && startMark === 'none') joins.push({at: xy(mainEnd(a), sc), ch: across ? '├' : '┬'});
    if (!b.dummy && endMark === 'none') joins.push({at: xy(mainStart(b), tc), ch: across ? '┤' : '┴'});
    if (endMark !== 'none') heads.push({at: xy(mainStart(b) - 1, tc), ch: endMark === 'arrow' ? (across ? '▶' : '▼') : END_MARK[endMark]});
    if (startMark !== 'none') heads.push({at: xy(gapStart, sc), ch: startMark === 'arrow' ? (across ? '◀' : '▲') : START_MARK[startMark]});
    const lab = labelOf(l);
    if (lab) {
      const room = (bandStart[i] ?? 0) + (bandSize[i] ?? 0) + (lead[i] ?? 0) + (trackCount[i] ?? 1);
      const at = labelAt.get(l) ?? {x: tc - Math.floor(lab.length / 2), row: 0};
      // across: after the last track, on the link's row; top down: in its label row
      labels.push(across ? {at: xy(room + 1, tc), text: lab} : {at: [at.x + OFF, room + at.row + 4], text: lab});
    }
  }
  for (const j of joins) grid.put(j.at[0], j.at[1], j.ch, 'grey');
  // boxes
  const rects: {x: number; y: number; w: number; h: number; k: number}[] = [];
  boxes.forEach((b, k) => {
    if (b.dummy) return;
    const [x, y] = xy(mainStart(b), b.pos);
    rects.push({x, y, w: b.w, h: b.h, k});
    const [tl, tr, bl, br, ls, rs] = SIDES[b.shape];
    const keep = (cx: number, cy: number): boolean => grid.chars[cy]?.[cx] === null || grid.chars[cy]?.[cx] === undefined;
    const edge = (cx: number, cy: number, ch: string): void => { if (keep(cx, cy)) grid.put(cx, cy, ch, b.color); };
    edge(x, y, tl);
    edge(x + b.w - 1, y, tr);
    edge(x, y + b.h - 1, bl);
    edge(x + b.w - 1, y + b.h - 1, br);
    for (let c = 1; c < b.w - 1; c += 1) { edge(x + c, y, '─'); edge(x + c, y + b.h - 1, '─'); }
    b.text.forEach((t, r) => {
      const row = y + 1 + r;
      edge(x, row, ls);
      edge(x + b.w - 1, row, rs);
      grid.text(x + 1, row, ` ${t.padEnd(b.w - 4)} `, r >= b.text.length - b.notes ? 'dim' : b.color);
    });
  });
  for (const h of heads) grid.put(h.at[0], h.at[1], h.ch, 'grey');
  for (const lab of labels) grid.text(lab.at[0], lab.at[1], lab.text, 'amber');

  // frames: around a group's boxes (and its nested groups'), when no other box or frame is inside
  const noted: Line[] = [];
  const drawn: {x0: number; y0: number; x1: number; y1: number}[] = [];
  const nest = g.nest ?? [];
  const within = (gi: number, of: number): boolean => { for (let p = gi; p >= 0; p = nest[p] ?? -1) if (p === of) return true; return false; };
  const box = (b: Box): {x0: number; y0: number; x1: number; y1: number} => {
    const [ax, ay] = xy(mainStart(b), b.pos);
    const [bx, by] = xy(mainEnd(b), b.pos + b.cross - 1);
    return {x0: Math.min(ax, bx), y0: Math.min(ay, by), x1: Math.max(ax, bx), y1: Math.max(ay, by)};
  };
  groups.forEach((gr, gi) => {
    const members = new Set<number>();
    groups.forEach((o, oi) => { if (within(oi, gi)) for (const id of o.ids) members.add(byId.get(id) ?? -1); });
    const mine = rects.filter((r) => members.has(r.k));
    const title = fitText(gr.title, 40);
    const list = (): void => { noted.push(...fitSegs([seg(`subgraph ${title || '(untitled)'}: `, 'dim'), seg([...members].map((k) => text(g.nodes[k]?.id ?? '')).join(', '), 'dim')], 1000)); };
    if (!mine.length) return;
    const layersIn = mine.map((r) => (boxes[r.k] as Box).layer);
    const lo = Math.min(...layersIn);
    const hi = Math.max(...layersIn);
    const m0 = (bandStart[lo] ?? 0) - 2;
    const m1 = (bandStart[hi] ?? 0) + (bandSize[hi] ?? 0);
    const c0 = Math.min(...mine.map((r) => (boxes[r.k] as Box).pos)) - (across ? 1 : 2);
    const c1 = Math.max(...mine.map((r) => (boxes[r.k] as Box).pos + (boxes[r.k] as Box).cross - 1)) + (across ? 1 : 2);
    const [ax, ay] = xy(m0, c0);
    const [bx, by] = xy(m1, c1);
    let x0 = Math.min(ax, bx);
    let x1 = Math.max(ax, bx);
    const y0 = Math.min(ay, by);
    const y1 = Math.max(ay, by);
    // room for the title: wider on the right, then left of any line that crosses the top border
    x1 = Math.max(x1, x0 + title.length + 5);
    const crossing = (): number => { for (let x = x0 + 1; x <= x0 + title.length + 4; x += 1) if (grid.mask[y0]?.[x]) return x; return -1; };
    for (let c = crossing(); c >= 0; c = crossing()) x0 = c - title.length - 5;
    const hits = (r: {x0: number; y0: number; x1: number; y1: number}): boolean => r.x0 <= x1 && x0 <= r.x1 && r.y0 <= y1 && y0 <= r.y1;
    // another box, or a long link passing through a layer, inside the frame: it would read as a member
    const stranger = rects.some((r) => !members.has(r.k) && hits({x0: r.x, y0: r.y, x1: r.x + r.w - 1, y1: r.y + r.h - 1}))
      || boxes.some((b) => b.dummy && hits(box(b)));
    if (x0 < 0 || stranger || drawn.some(hits)) { list(); return; }
    drawn.push({x0, y0, x1, y1});
    const free = (x: number, y: number): boolean => !grid.mask[y]?.[x] && !grid.chars[y]?.[x];
    const put = (x: number, y: number, ch: string): void => { if (free(x, y)) grid.put(x, y, ch, 'dim'); };
    for (let x = x0 + 1; x < x1; x += 1) { put(x, y0, '─'); put(x, y1, '─'); }
    for (let y = y0 + 1; y < y1; y += 1) { put(x0, y, '│'); put(x1, y, '│'); }
    put(x0, y0, '┌'); put(x1, y0, '┐'); put(x0, y1, '└'); put(x1, y1, '┘');
    if (title) grid.text(x0 + 2, y0, ` ${title} `, 'cyan', false);
  });
  const lines = grid.lines();
  return {lines, width: Math.max(0, ...lines.map((l) => l.reduce((n, s) => n + s.text.length, 0))), notes: noted};
}

/** The graph as a list, one line a node with links out: `a → b (label), c`. */
function listLines(g: Graph, width: number, why: string): Line[] {
  const byId = new Map(g.nodes.map((n) => [n.id, n]));
  const name = (id: string): string => cleanText(byId.get(id)?.text ?? id).replace(/\n/g, ' ');
  const out: Line[] = fitSegs([seg(`(${why}: shown as a list)`, 'dim')], width, 1);
  const linked = new Set(g.edges.flatMap((e) => [e.from, e.to]));
  for (const n of g.nodes) {
    // the links out, grouped by their symbol: a → b (yes), c; ┄▶ d
    const bySym = new Map<string, string[]>();
    for (const e of g.edges.filter((x) => x.from === n.id)) {
      const k = linkSymbol(e);
      bySym.set(k, [...(bySym.get(k) ?? []), `${name(e.to)}${e.label ? ` (${cleanText(e.label).replace(/\n/g, ' ')})` : ''}`]);
    }
    if (!bySym.size && linked.has(n.id)) continue;
    const head: Seg = n.color ? {text: name(n.id), color: n.color} : {text: name(n.id)};
    const segs: Seg[] = [head];
    [...bySym].forEach(([k, to], j) => { segs.push(seg(`${j ? ';' : ''} ${k} `, 'grey'), seg(to.join(', '))); });
    out.push(...fitSegs(segs, width, 2));
  }
  return out;
}

/**
 * A graph drawn to fit `width`: in its direction; an LR (RL) graph too wide is drawn TD
 * (BT); a graph still too wide, or with more than 30 nodes, is a list with the reason.
 */
export function drawGraph(g: Graph, width: number): Line[] {
  const w = Math.max(10, width);
  if (g.nodes.length > MAX_NODES) return listLines(g, w, `${g.nodes.length} nodes, over ${MAX_NODES}`);
  if (!g.nodes.length) return [[seg('(no nodes)', 'dim')]];
  const dirs: Dir[] = g.dir === 'LR' ? ['LR', 'TD'] : g.dir === 'RL' ? ['RL', 'BT'] : [g.dir];
  let why = `too wide for ${w} columns`;
  for (const d of dirs) {
    const r = layout(g, d);
    if ('fail' in r) { why = r.fail; continue; }
    if (r.width <= w) return [...r.lines, ...r.notes.flatMap((l) => fitSegs(l, w, 2))];
  }
  return listLines(g, w, why);
}

// ---- other diagram types ----

/** A framed block of source lines, as the report tab draws a code fence. */
export function codeFrame(label: string, body: readonly string[], width: number): Line[] {
  const w = Math.max(4, width);
  const cw = Math.max(1, w - 4);
  const head = label ? `┌─ ${label.slice(0, Math.max(0, w - 6))} ` : '┌';
  const out: Line[] = [[seg(head + '─'.repeat(Math.max(0, w - head.length - 1)) + '┐', 'grey')]];
  for (const b of body) {
    const t = cleanText(b);
    const parts = t ? Array.from({length: Math.ceil(t.length / cw)}, (_, k) => t.slice(k * cw, (k + 1) * cw)) : [''];
    for (const c of parts) out.push([seg('│ ', 'grey'), seg(c.padEnd(cw)), seg(' │', 'grey')]);
  }
  out.push([seg(`└${'─'.repeat(Math.max(0, w - 2))}┘`, 'grey')]);
  return out;
}

/** A sequence diagram as lines: `A → B: message`, notes and blocks (loop, alt, …) dim. */
function sequenceLines(src: string, width: number): Line[] {
  const names = new Map<string, string>();
  const name = (id: string): string => names.get(id.trim()) ?? cleanText(id.trim());
  const out: Line[] = [[seg('mermaid sequenceDiagram (as lines; v: source)', 'dim')]];
  let depth = 0;
  for (const raw of src.replace(/\r\n?/g, '\n').split('\n').slice(1)) {
    const l = raw.trim();
    if (!l || l.startsWith('%%') || /^(autonumber|activate|deactivate|create|destroy)\b/.test(l)) continue;
    const pad = '  '.repeat(Math.min(depth, 4));
    const p = /^(?:participant|actor)\s+(\S+)(?:\s+as\s+(.+))?$/.exec(l);
    if (p) { names.set(p[1] ?? '', cleanText(p[2] ?? p[1] ?? '')); continue; }
    const m = /^([^\s:<>-][^:<>]*?)\s*(?:<<)?-{1,2}(?:>>|>|x|\))\s*[+-]?\s*([^:]+?)\s*:\s*(.*)$/.exec(l);
    if (m) { out.push(...fitSegs([seg(`${pad}${name(m[1] ?? '')} → ${name(m[2] ?? '')}: `), seg(cleanText(m[3] ?? ''), 'grey')], width, pad.length + 4)); continue; }
    const n = /^note\s+(over|left of|right of)\s+([^:]+):\s*(.*)$/i.exec(l);
    if (n) { out.push(...fitSegs([seg(`${pad}note ${(n[1] ?? '').toLowerCase()} ${(n[2] ?? '').split(',').map(name).join(', ')}: ${cleanText(n[3] ?? '')}`, 'dim')], width, pad.length + 2)); continue; }
    if (l === 'end') { depth = Math.max(0, depth - 1); out.push([seg(`${'  '.repeat(Math.min(depth, 4))}end`, 'dim')]); continue; }
    const block = /^(loop|alt|else|opt|par|and|critical|option|break|rect)\b\s*(.*)$/.exec(l);
    if (block) {
      const opens = !['else', 'and', 'option'].includes(block[1] ?? '');
      const at = opens ? pad : '  '.repeat(Math.max(0, Math.min(depth, 4) - 1));
      out.push(...fitSegs([seg(`${at}${block[1]} ${cleanText(block[2] ?? '')}`.trimEnd(), 'dim')], width, at.length + 2));
      if (opens) depth += 1;
      continue;
    }
    if (/^title\b/.test(l)) { out.push([seg(cleanText(l.slice(5).trim()), undefined, true)]); continue; }
    out.push(...fitSegs([seg(`${pad}${cleanText(l)}`)], width, pad.length + 2));
  }
  return out;
}

const cache = new Map<string, Line[]>();
const CACHE_MAX = 64;

/**
 * A ```mermaid fence's text as lines of at most `width` columns: a flowchart drawn, a
 * sequence diagram as lines, anything else as framed source that says why. Memoised by
 * text and width: a report renders once, not on each key.
 */
export function mermaidLines(src: string, width: number): Line[] {
  const key = `${width}\0${src}`;
  const hit = cache.get(key);
  if (hit) return hit;
  const out = mermaidUncached(src, width);
  if (cache.size >= CACHE_MAX) cache.delete(cache.keys().next().value as string);
  cache.set(key, out);
  return out;
}

function mermaidUncached(src: string, width: number): Line[] {
  const body = src.replace(/\r\n?/g, '\n').replace(/\n+$/, '').split('\n');
  const frame = (why: string): Line[] => codeFrame(`mermaid ${why}`, body, width);
  if (platform().utf8Bytes(src) > MAX_BYTES) return frame(`(over ${MAX_BYTES / 1024} KiB: source)`);
  const first = body.find((l) => l.trim() && !l.trim().startsWith('%%') && l.trim() !== '---')?.trim() ?? '';
  const type = /^[A-Za-z][\w-]*/.exec(first)?.[0] ?? '';
  if (!type) return frame('(empty)');
  if (type === 'sequenceDiagram') return sequenceLines(body.join('\n').slice(body.join('\n').indexOf('sequenceDiagram')), width);
  if (!/^(flowchart|graph)$/i.test(type)) return frame(`${cleanText(type)} (source)`);
  const parsed = parseFlowchart(src);
  if (!parsed) return frame(`${cleanText(type)} (source)`);
  if ('error' in parsed) return frame(`(${parsed.error}: source)`);
  const n = parsed.graph.nodes.length;
  if (n > MAX_NODES) return frame(`(${n} nodes, over ${MAX_NODES}: source)`);
  return drawGraph(parsed.graph, width);
}

// ---- the lane graph ----

/** A lane's nodes as a graph: `needs` as edges, the status mark in each box and its colour. */
export function laneGraph(nodes: readonly GraphNode[]): Graph {
  const ids = new Set(nodes.map((n) => n.node));
  return {
    dir: 'TD',
    nodes: nodes.map((n) => ({id: n.node, text: `${nodeMark(n)} ${n.node}${n.retries ? ` ↺${n.retries}` : ''}`, shape: 'rect', color: STATUS_COLOR[n.status]})),
    edges: nodes.flatMap((n) => n.needs.filter((p) => ids.has(p)).map((p) => ({from: p, to: n.node, style: 'solid' as const, head: 'arrow' as const, tail: 'none' as const, label: ''}))),
    groups: [],
  };
}

type Cell = {ch: string; s: Seg};

const sameSeg = (a: Seg, b: Seg): boolean =>
  a.color === b.color && Boolean(a.bold) === Boolean(b.bold) && Boolean(a.inverse) === Boolean(b.inverse) && a.node === b.node;

function cellsOf(l: Line): Cell[] {
  return l.flatMap((s) => Array.from(s.text).map((ch) => ({ch, s})));
}

function segsOf(cells: readonly Cell[]): Line {
  const out: Seg[] = [];
  for (const c of cells) {
    const last = out[out.length - 1];
    if (last && sameSeg(last, c.s)) out[out.length - 1] = {...last, text: last.text + c.ch};
    else out.push({...c.s, text: c.ch});
  }
  return out;
}

/**
 * The lane graph drawn as boxes (the graph tab, under its node list), or null when it does
 * not fit `width` top down (or has over MAX_NODES nodes): the node list is the graph then.
 * Each box's cells carry its node (a click selects it); the selected box is bold, its label inverse.
 */
export function laneBoxes(nodes: readonly GraphNode[], width: number, selected: string | null): Line[] | null {
  if (!nodes.length || nodes.length > MAX_NODES) return null;
  const g = laneGraph(nodes);
  const r = layout(g, 'TD');
  if ('fail' in r || r.width > Math.max(10, width)) return null;
  const rows = r.lines.map(cellsOf);
  for (const n of g.nodes) {
    const label = boxText(n.text)[0] ?? '';
    const key = `│ ${label}`;
    for (let y = 0; y < rows.length; y += 1) {
      const text = (rows[y] as Cell[]).map((c) => c.ch).join('');
      const x0 = text.indexOf(key);
      if (x0 < 0 || ![' ', '│'].includes(text[x0 + key.length] ?? '')) continue;
      const x1 = text.indexOf('│', x0 + key.length);
      if (x1 < 0) continue;
      let bottom = y + 1;
      while ((rows[bottom]?.[x0]?.ch ?? '') === '│') bottom += 1;
      const on = n.id === selected;
      for (let yy = Math.max(0, y - 1); yy <= Math.min(rows.length - 1, bottom); yy += 1) {
        const row = rows[yy] as Cell[];
        for (let x = x0; x <= x1 && x < row.length; x += 1) {
          const c = row[x] as Cell;
          const inside = yy === y && x > x0 && x < x1;
          row[x] = {ch: c.ch, s: {...c.s, node: n.id, ...(on ? {bold: true} : {}), ...(on && inside ? {inverse: true} : {})}};
        }
      }
      break;
    }
  }
  return rows.map(segsOf);
}
