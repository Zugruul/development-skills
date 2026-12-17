// New data waits while the user types in a text box: a view of real size takes a tenth of a second and
// more to parse and draw, and a key that arrives meanwhile shows only after it. Nothing is lost: the
// newest snapshot shows once no key came for TYPING_REST_MS.

import type {ViewSnapshot} from '../model/types.js';
import type {ViewSource} from './view-source.js';

export const TYPING_REST_MS = 500;

export interface Held {
  /** A key came in a text box. */
  typed(): void;
  stop(): void;
}

/** Subscribes to the source: onSnap gets each snapshot, or the newest one when the typing rests. */
export function holdSnapshots(source: ViewSource, onSnap: (snap: ViewSnapshot) => void, restMs = TYPING_REST_MS): Held {
  let until = 0;
  let held: ViewSnapshot | null = null;
  let timer: NodeJS.Timeout | null = null;
  const give = (): void => {
    timer = null;
    if (!held) return;
    const left = until - Date.now();
    if (left > 0) { timer = setTimeout(give, left); return; }
    const snap = held;
    held = null;
    onSnap(snap);
  };
  const off = source.subscribe((snap) => {
    held = snap;
    if (!timer) give();
  });
  return {
    typed() { until = Date.now() + restMs; source.hold?.(restMs); },
    stop() { off(); if (timer) clearTimeout(timer); },
  };
}
