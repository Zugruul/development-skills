// The state in two parts for the Ink panel: the screen, and the text typed in the answer box. A key in
// the box changes only the text, so only the box draws (ui/DraftView.tsx); the App, with every row
// behind the box, draws again when anything else changed or when the box needs another height.

import type {Store} from './store.js';
import type {PanelState, Popup} from './update.js';

type Answer = Extract<Popup, {kind: 'answer'}>;

/** The answer box as typed since the screen was drawn with the popup `of`. */
export interface Typed {
  readonly of: Popup;
  readonly popup: Answer;
}

export interface ScreenState {
  readonly subscribe: (listener: () => void) => () => void;
  /** The state the App draws: the same object while only the text changes. */
  readonly screen: () => PanelState;
  readonly typed: () => Typed | null;
}

const same = (a: object, b: object, but: readonly string[]): boolean =>
  Object.keys({...a, ...b}).every((k) => but.includes(k) || (a as Record<string, unknown>)[k] === (b as Record<string, unknown>)[k]);

/** shape: what the App draws from the text itself (its rows, whether there is any); equal shapes need no App. */
export function createScreenState(store: Pick<Store, 'getState' | 'subscribe'>, shape: (popup: Answer) => string): ScreenState {
  let last = store.getState();
  let screen = last;
  let typed: Typed | null = null;
  const sync = (): void => {
    const now = store.getState();
    if (now === last) return;
    last = now;
    const was = screen.popup;
    const is = now.popup;
    if (was?.kind === 'answer' && is?.kind === 'answer' && same(screen, now, ['popup']) && same(was, is, ['draft', 'cursor']) && shape(was) === shape(is)) typed = {of: was, popup: is};
    else screen = now;
  };
  return {
    subscribe: store.subscribe,
    screen: () => { sync(); return screen; },
    typed: () => { sync(); return typed; },
  };
}
