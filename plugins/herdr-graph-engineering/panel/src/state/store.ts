// The panel's state outside React. dispatch() runs update() at once on the
// current state, so each intent sees the result of the one before it, even
// when several arrive before React renders. The effect update() returns is
// run here, never inside a React state updater, so it cannot be lost.

import type {Effects} from '../source/effects.js';
import type {Intent} from './intent.js';
import {update, type Context, type Effect, type PanelState} from './update.js';

export interface Store {
  getState(): PanelState;
  subscribe(listener: () => void): () => void;
  dispatch(intent: Intent): void;
  /** Resolves when every effect started so far has reported (tests). */
  settled(): Promise<void>;
}

/** `contextOf` gives the rows and lanes for a state; it must be cheap (rowsFor caches). */
export function createStore(
  initial: PanelState,
  contextOf: (state: PanelState) => Context,
  effects: Effects,
  onEffect?: (effect: Effect) => void,
): Store {
  let state = initial;
  const listeners = new Set<() => void>();
  let running: Promise<void> = Promise.resolve();

  const set = (next: PanelState): void => {
    if (next === state) return;
    state = next;
    for (const l of listeners) l();
  };

  const run = (effect: Effect): void => {
    onEffect?.(effect);
    const done = effects
      .run(effect)
      .catch((err: unknown) => `failed: ${err instanceof Error ? err.message : String(err)}`)
      .then((message) => set({...state, message}));
    running = running.then(() => done);
  };

  // a line that comes later, without a key (a waiting prompt typed at last)
  effects.listen?.((message) => set({...state, message}));

  return {
    getState: () => state,
    subscribe(listener) {
      listeners.add(listener);
      return () => listeners.delete(listener);
    },
    dispatch(intent) {
      const [next, effect] = update(state, intent, contextOf(state));
      set(next);
      if (effect) run(effect);
    },
    settled: () => running,
  };
}
