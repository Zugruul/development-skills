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

function walk(node: InkNode, out: string[]): void {
  if (node.nodeName === '#text') {
    out.push('"', node.nodeValue ?? '');
    return;
  }
  if (node.internal_static) return; // the renderer skips <Static> in the frame (the panel has none)
  out.push('<', node.nodeName, JSON.stringify(node.style ?? null), attributes(node.attributes));
  const y = node.yogaNode;
  if (y) out.push(`@${y.getComputedLeft()},${y.getComputedTop()},${y.getComputedWidth()}x${y.getComputedHeight()}`);
  if (typeof node.internal_transform === 'function') out.push('~', node.internal_transform(PROBE, 0));
  for (const child of node.childNodes ?? []) walk(child, out);
  out.push('>');
}

/** What Ink's renderer would draw from this node, as one string: equal strings, equal frames. */
export function frameSignature(node: DOMElement): string {
  const out: string[] = [];
  walk(node as unknown as InkNode, out);
  return out.join('');
}

/** The root of Ink's tree (ink-root) above a node, or null. */
function rootOf(node: InkNode): InkNode | null {
  let n: InkNode | undefined = node;
  while (n && n.nodeName !== 'ink-root') n = n.parentNode;
  return n ?? null;
}

export interface FrameGate {
  /** Frames drawn and commits skipped since the gate was put in. */
  readonly drawn: () => number;
  readonly skipped: () => number;
  /** Takes the gate out: Ink draws after every commit again. */
  readonly remove: () => void;
}

/**
 * Puts the gate in front of Ink's frame for the tree that holds `node` (any
 * node of the App). The frame on screen now counts as drawn. Null when the
 * node is not in an Ink tree.
 */
export function gateFrames(node: DOMElement): FrameGate | null {
  const root = rootOf(node as unknown as InkNode);
  const draw = root?.onRender;
  if (!root || typeof draw !== 'function') return null;
  let last = frameSignature(root as unknown as DOMElement);
  let drawn = 0;
  let skipped = 0;
  const gated = (): void => {
    const sig = frameSignature(root as unknown as DOMElement);
    if (sig === last) { skipped += 1; return; }
    last = sig;
    drawn += 1;
    draw();
  };
  root.onRender = gated;
  return {
    drawn: () => drawn,
    skipped: () => skipped,
    remove: () => { if (root.onRender === gated) root.onRender = draw; },
  };
}
