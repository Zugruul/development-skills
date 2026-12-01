// SGR mouse reports (ESC [ < b ; x ; y M|m) → intents. Herdr passes them to a
// pane app that asks for them (ui.mouse_capture), as the bash panel does today.

import type {Intent} from '../state/intent.js';

export const MOUSE_ON = '\x1b[?1000h\x1b[?1006h';
export const MOUSE_OFF = '\x1b[?1000l\x1b[?1006l';

const REPORT = /\x1b?\[<(\d+);(\d+);(\d+)([mM])/g;

/**
 * Every intent in one chunk of stdin. `top` is the screen line of the list's first
 * row and `left` the screen column of its first cell (both 1-based).
 */
export function mouseIntents(chunk: string, top: number, left = 2): Intent[] {
  const out: Intent[] = [];
  let wheel = 0;
  for (const m of chunk.matchAll(REPORT)) {
    const button = Number(m[1]);
    const x = Number(m[2]);
    const y = Number(m[3]);
    const press = m[4] === 'M';
    if (button === 64) wheel -= 1;
    else if (button === 65) wheel += 1;
    else if (button === 0 && press) out.push({type: 'click', line: y - top, col: x - left});
  }
  // A burst of wheel notches in one chunk is one scroll: one render, not one per notch.
  if (wheel !== 0) out.unshift({type: 'wheel', lines: wheel});
  return out;
}
