// Fewer full Ink frames. Ink 6.8 draws a whole frame after every React
// commit: Output.get() makes one object per cell, and ansi-tokenize makes a
// Set and strings per character (about 20 MB of garbage per frame at
// 120x50). Many commits change nothing on screen: a clock tick whose
// durations keep their minute, a view.json rewrite with the same lanes, the
// approval paths resolved again, a hover over plain text.
//
// The gate sits between the commit and Ink's frame. After each commit (and
// Ink's layout) it builds a signature of everything Ink's renderer reads:
// each node's name, style, attributes, its computed place and size, the text
// and each text style (its transform applied to a probe). When the signature
// equals the one of the last drawn frame, Ink is not called: the screen
// already shows it. Otherwise Ink draws as before.
//
// A key, a new snapshot or a resize changes what is on screen, so it still
// draws, at once. Ink's own resize handler calls its renderer directly and
// never passes the gate.
//
// One part of the tree can be live (markLive: the text of the answer box). When only that part changed,
// the gate writes its rows at their place and Ink draws nothing: a key costs a row or two, not the
// screen. It does so only on a terminal whose frame starts at its first line; else Ink draws.

import type {DOMElement} from 'ink';

interface InkNode {
  readonly nodeName: string;
  readonly nodeValue?: string;
  readonly style?: unknown;
  readonly attributes?: Record<string, unknown>;
  readonly childNodes?: readonly InkNode[];
  readonly internal_transform?: (children: string, index: number) => string;
  readonly internal_static?: boolean;
  readonly yogaNode?: {getComputedLeft(): number; getComputedTop(): number; getComputedWidth(): number; getComputedHeight(): number};
  parentNode?: InkNode;
  onRender?: () => void;
}

const PROBE = 'x';

/** The attributes the renderer can read: Ink's DOMNodeAttribute values (boolean, string, number); a ref or a function is no part of the frame. */
function attributes(attrs: Record<string, unknown> | undefined): string {
  let s = '';
  for (const k in attrs) {
    const v = attrs[k];
    if (typeof v === 'string' || typeof v === 'number' || typeof v === 'boolean') s += `${k}=${JSON.stringify(v)};`;
  }
  return s;
}

function walk(node: InkNode, out: string[], live?: InkNode): void {
  if (node.nodeName === '#text') {
    out.push('"', node.nodeValue ?? '');
    return;
  }
  if (node.internal_static) return; // the renderer skips <Static> in the frame (the panel has none)
  out.push('<', node.nodeName, JSON.stringify(node.style ?? null), attributes(node.attributes));
  const y = node.yogaNode;
  if (y) out.push(`@${y.getComputedLeft()},${y.getComputedTop()},${y.getComputedWidth()}x${y.getComputedHeight()}`);
  if (node === live) { out.push('live>'); return; }
  if (typeof node.internal_transform === 'function') out.push('~', node.internal_transform(PROBE, 0));
  for (const child of node.childNodes ?? []) walk(child, out, live);
  out.push('>');
}

/** What Ink's renderer would draw from this node, as one string: equal strings, equal frames. */
export function frameSignature(node: DOMElement, live?: InkNode): string {
  const out: string[] = [];
  walk(node as unknown as InkNode, out, live);
  return out.join('');
}

/** The root of Ink's tree (ink-root) above a node, or null. */
function rootOf(node: InkNode): InkNode | null {
  let n: InkNode | undefined = node;
  while (n && n.nodeName !== 'ink-root') n = n.parentNode;
  return n ?? null;
}

const LIVE = new WeakMap<InkNode, InkNode>();
const LEARN = new WeakMap<InkNode, () => void>();

/** Makes a box of one-row texts the live part of its tree, as drawn now. */
export function markLive(node: DOMElement): void {
  const n = node as unknown as InkNode;
  const root = rootOf(n);
  if (!root) return;
  LIVE.set(root, n);
  LEARN.get(root)?.();
}

/** A text node as Ink writes it: its pieces with their styles. */
function styled(node: InkNode): string {
  const inner = (node.childNodes ?? []).map((c, i) => {
    if (c.nodeName === '#text') return c.nodeValue ?? '';
    const t = styled(c);
    return t && c.internal_transform ? c.internal_transform(t, i) : t;
  });
  return inner.join('');
}

/** The rows of the live part, each written at its place on the screen. */
function liveRows(live: InkNode): string {
  let left = 0;
  let top = 0;
  for (let n: InkNode | undefined = live; n; n = n.parentNode) {
    left += n.yogaNode?.getComputedLeft() ?? 0;
    top += n.yogaNode?.getComputedTop() ?? 0;
  }
  const width = live.yogaNode?.getComputedWidth() ?? 0;
  return (live.childNodes ?? []).map((row) => {
    const t = styled(row);
    const at = (row.yogaNode?.getComputedTop() ?? 0) + top + 1;
    // the row is cleared with its own background first, then its text
    const draw = (s: string): string => row.internal_transform?.(s, 0) ?? s;
    return `\x1b[${at};${left + 1}H${draw(' '.repeat(width))}\x1b[${left + 1}G${draw(t)}`;
  }).join('');
}

export interface FrameGate {
  /** Frames drawn and commits skipped since the gate was put in. */
  readonly drawn: () => number;
  readonly skipped: () => number;
  /** Commits that wrote only the live part. */
  readonly painted: () => number;
  /** Takes the gate out: Ink draws after every commit again. */
  readonly remove: () => void;
}

/**
 * Puts the gate in front of Ink's frame for the tree that holds `node` (any
 * node of the App). The frame on screen now counts as drawn. Null when the
 * node is not in an Ink tree.
 */
export function gateFrames(node: DOMElement, stdout?: NodeJS.WriteStream): FrameGate | null {
  const root = rootOf(node as unknown as InkNode);
  const draw = root?.onRender;
  if (!root || typeof draw !== 'function') return null;
  const read = (): {sig: string; live: string} => {
    const marked = LIVE.get(root);
    const live = marked && rootOf(marked) === root ? marked : undefined;
    return {sig: frameSignature(root as unknown as DOMElement, live), live: live ? liveRows(live) : ''};
  };
  let last = read();
  let drawn = 0;
  let skipped = 0;
  let painted = 0;
  const gated = (): void => {
    const now = read();
    const was = last;
    if (now.sig === was.sig && now.live === was.live) { skipped += 1; return; }
    last = now;
    // the panel's frame is one row shorter than the pane (model/layout.ts frameRows), so it starts at its first line
    if (now.sig === was.sig && stdout?.isTTY && root.yogaNode?.getComputedHeight() === stdout.rows - 1) {
      painted += 1;
      stdout.write(`\x1b7${now.live}\x1b[0m\x1b8`);
      return;
    }
    drawn += 1;
    draw();
  };
  const learn = (): void => { last = read(); };
  root.onRender = gated;
  LEARN.set(root, learn);
  return {
    drawn: () => drawn,
    skipped: () => skipped,
    painted: () => painted,
    remove: () => { if (root.onRender === gated) { root.onRender = draw; LEARN.delete(root); } },
  };
}
