// The mouse pointer shape, by OSC 22 (ESC ] 22 ; <shape> ESC \), with CSS cursor
// names: 'pointer' over a cell a click acts on, 'default' elsewhere. kitty, foot,
// WezTerm, Ghostty and xterm change the pointer; a terminal without it ignores the
// OSC as a whole (an OSC never prints text). HERDR_GRAPH_PANEL_POINTER=off sends nothing.

import type {PointerShape} from '../state/update.js';

export const pointerSeq = (shape: PointerShape): string => `\x1b]22;${shape}\x1b\\`;

/** False when the env turns the pointer shape off (HERDR_GRAPH_PANEL_POINTER=off, 0, false or no). */
export function pointerEnabled(env: NodeJS.ProcessEnv): boolean {
  return !/^(off|0|false|no)$/i.test(env['HERDR_GRAPH_PANEL_POINTER'] ?? '');
}

export interface Pointer {
  /** Sends the shape only when it differs from the last one sent: no write per mouse move. */
  set(shape: PointerShape): void;
  /** Gives the terminal its default pointer back, when another one was sent (exit, mouse off). */
  reset(): void;
}

/** A pointer that writes through `write`; the terminal's pointer starts as 'default'. */
export function createPointer(write: (s: string) => void): Pointer {
  let last: PointerShape = 'default';
  const set = (shape: PointerShape): void => {
    if (shape === last) return;
    last = shape;
    write(pointerSeq(shape));
  };
  return {set, reset: () => set('default')};
}
