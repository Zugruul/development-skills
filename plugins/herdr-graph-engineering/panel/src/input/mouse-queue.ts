// A burst of mouse reports, applied as few intents. Ink gives the panel one input event for each report,
// also when many come in one write, so without this each motion would cost a hit test and a click or a
// key behind them would wait. One turn of the event loop (all the input that is there) gives:
//   motion  only the last one, after everything else of the turn;
//   wheel   one scroll, the sum of the notches, done before the click or the key that came after them;
//   click   at once, in its order.

import type {Intent} from '../state/intent.js';

export interface MouseQueue {
  push(intent: Intent): void;
  /** Runs the waiting scroll now: a key that came after it acts on the scrolled view. */
  flushWheel(): void;
  /** Drops what waits (the mouse goes off). */
  stop(): void;
}

export function createMouseQueue(apply: (intent: Intent) => void): MouseQueue {
  let motion: Intent | null = null;
  let notches = 0;
  let turn: NodeJS.Immediate | null = null;
  const flushWheel = (): void => {
    const lines = notches;
    notches = 0;
    if (lines !== 0) apply({type: 'wheel', lines});
  };
  const flush = (): void => {
    turn = null;
    flushWheel();
    const last = motion;
    motion = null;
    if (last) apply(last);
  };
  return {
    push(intent) {
      if (intent.type === 'hover') motion = intent;
      else if (intent.type === 'wheel') notches += intent.lines;
      else { flushWheel(); apply(intent); return; }
      turn ??= setImmediate(flush);
    },
    flushWheel,
    stop() {
      if (turn) clearImmediate(turn);
      turn = null;
      motion = null;
      notches = 0;
    },
  };
}
