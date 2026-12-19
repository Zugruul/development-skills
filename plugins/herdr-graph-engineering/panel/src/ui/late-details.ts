// A click on another task while details are open (the epics and the standup screen): its details cost
// more than its selection, so the first frame shows the new selection beside the details that were
// there, and the next one its own details. A newer click before that takes their place: the details
// between are never made. Details that open or close are drawn at once.

import {useEffect, useMemo, useRef, useState} from 'react';
import {inPlaceLane, sameInPlace} from '../state/in-place.js';
import type {Lane} from '../model/types.js';
import type {PanelState} from '../state/update.js';

/** How long the selection stands alone: one frame of Ink, and a newer click can still come. */
export const DETAILS_REST_MS = 25;

/** The state to draw: `state`, or for one frame `state` with the details of the last lane. */
export function useLateDetails(state: PanelState, lanes: ReadonlyMap<string, Lane>): PanelState {
  const last = useRef(state);
  const due = useRef<string | null>(null);
  const [, draw] = useState(0);
  const key = state.inPlace?.key ?? null;
  const old = last.current;
  const waits = key !== null && key !== due.current && old.inPlace !== null && old.inPlace.key !== key && old.screen === state.screen && !state.zoom && inPlaceLane(old, lanes) !== null;
  useEffect(() => {
    if (waits) return;
    last.current = state;
    due.current = null;
  }, [waits, state]);
  useEffect(() => {
    if (!waits) return undefined;
    const t = setTimeout(() => { due.current = key; draw((n) => n + 1); }, DETAILS_REST_MS);
    return () => clearTimeout(t);
  }, [waits, key]);
  return useMemo(() => (waits ? sameInPlace(state, old) : state), [waits, state, old]);
}
