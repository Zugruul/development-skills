// The panel's state outside React. dispatch() runs update() at once on the
// current state, so each intent sees the result of the one before it, even
// when several arrive before React renders. The effect update() returns is
// run here, never inside a React state updater, so it cannot be lost.

import {reconcile} from '../model/addressed.js';
import {reconcileStandupShared} from '../model/standup.js';
import {cleanText} from '../model/clean.js';
import {laneKey, laneSignature} from '../model/derive.js';
import type {ViewSnapshot} from '../model/types.js';
import type {Effects} from '../source/effects.js';
import {closeInPlace} from './in-place.js';
import type {Intent} from './intent.js';
import {ARM_MS, editDraft, effectTarget, openHanded, settle, update, type Context, type Effect, type PanelState} from './update.js';
import {noEpics} from '../model/epics.js';
import {afkTargets} from '../model/afk.js';
import {alertFixKey} from '../model/alert-why.js';
import {checkFailed, checkFixKey} from '../model/monitor-check.js';
import {closedAvailable, ID_SEP} from '../model/row-model.js';
import {isServerRowId, serverName, serverRowId} from '../model/servers.js';
import {endWaiting} from '../model/targets.js';
import {platform} from '../platform/index.js';

export interface StoreOptions {
  /** How long a ✓ mark stays (2 s). */
  readonly markMs?: number;
  /** How long a CLOSED button stays armed with no second press (ARM_MS, 5 s). */
  readonly armMs?: number;
  /** The transition each intent runs: the data update (state/update.ts) unless the front end gives its
   * own; the Ink panel gives state/hit.ts update, which also maps clicks and hovers at terminal cells. */
  readonly update?: (state: PanelState, intent: Intent, ctx: Context) => [PanelState, Effect | null];
}

export interface Store {
  getState(): PanelState;
  subscribe(listener: () => void): () => void;
  dispatch(intent: Intent): void;
  /** Resolves when every effect started so far has reported (tests). */
  settled(): Promise<void>;
  /** A new snapshot: drop the addressed entries the engine now agrees on. */
  reconcile(snap: ViewSnapshot): void;
}

/** `contextOf` gives the rows and lanes for a state; it must be cheap (rowsFor caches). */
export function createStore(
  initial: PanelState,
  contextOf: (state: PanelState) => Context,
  effects: Effects,
  onEffect?: (effect: Effect) => void,
  options: StoreOptions = {},
): Store {
  let state = initial;
  const listeners = new Set<() => void>();
  let running: Promise<void> = Promise.resolve();
  let seenOf: Context['lanes'] | null = null;
  let seenMap: ReadonlyMap<string, string> | null = initial.seen;

  const set = (next: PanelState): void => {
    if (next === state) return;
    const was = state.armed;
    const wasCard = state.cardArmed;
    state = next;
    // a new arm: its timer disarms it after ARM_MS unless a second press or another key came first
    const armed = next.armed;
    if (armed && armed !== was) platform().later(options.armMs ?? ARM_MS, () => store.dispatch({type: 'disarm', seq: armed.seq}));
    // the next move card's [x] the same (state.cardArmed)
    const card = next.cardArmed;
    if (card && card !== wasCard) platform().later(options.armMs ?? ARM_MS, () => store.dispatch({type: 'disarm', seq: card.seq}));
    for (const l of listeners) l();
  };

  /** Starts an effect unless one on the same target still runs; its target is pending until it exits. */
  const run = (effect: Effect): void => {
    const key = effectTarget(effect);
    if (state.pending.has(key)) { set({...state, message: 'already running'}); return; }
    const outcomes = new Map(state.outcomes);
    outcomes.delete(key);
    // the outcome rule: a refresh or an opener says it runs, never its success, until it exits
    const said = effect.type === 'refresh' ? 'refreshing …' : effect.type === 'openUrl' ? `opening ${effect.url} …`
      : effect.type === 'openFiles' ? `opening ${effect.paths.length === 1 ? cleanText(effect.paths[0] ?? '') : `${effect.paths.length} files`} …` : null;
    set({...state, pending: new Map(state.pending).set(key, effect.type), outcomes, ...(said ? {message: said} : {})});
    onEffect?.(effect);
    const done = effects
      .run(effect)
      .catch((err: unknown) => ({ok: false, message: `failed: ${err instanceof Error ? err.message : String(err)}`}))
      .then((outcome) => {
        set(settle(state, effect, outcome));
        if (outcome.ok) {
          // the ✓ mark goes after a while; a ✗ stays until the next action on the target
          platform().later(options.markMs ?? 2000, () => {
            const o = state.outcomes.get(key);
            if (!o?.ok) return;
            const next = new Map(state.outcomes);
            next.delete(key);
            set({...state, outcomes: next});
          });
        }
      });
    running = running.then(() => done);
  };

  // a line that comes later, without a key (a waiting prompt typed at last)
  // the session's waiting prompt ended: its [waiting] goes, the line (typed, or why not) is said
  effects.listen?.((message, session) => set({...state, outcomes: session ? endWaiting(state.outcomes, session) : state.outcomes, ...(message ? {message} : {})}));

  const store: Store = {
    getState: () => state,
    subscribe(listener) {
      listeners.add(listener);
      return () => listeners.delete(listener);
    },
    dispatch(intent) {
      // a key in the answer box changes only its text: the rows behind it are not built for it
      const edited = editDraft(state, intent);
      if (edited) { set(edited); return; }
      const ctx = contextOf(state);
      const [next, effect] = (options.update ?? update)(state, intent, ctx);
      // a key press or a click is a look: what is on screen now is seen (built once per lanes map)
      if (intent.type !== 'wheel' && intent.type !== 'hover' && ctx.lanes !== seenOf) {
        seenOf = ctx.lanes;
        seenMap = new Map([...ctx.lanes].map(([k, l]) => [k, laneSignature(l)]));
      }
      set(intent.type === 'wheel' || intent.type === 'hover' || next.seen === seenMap ? next : {...next, seen: seenMap});
      if (effect) run(effect);
    },
    settled: () => running,
    reconcile(snap) {
      const kept = reconcile(state.addressed, snap);
      if (kept !== state.addressed) set({...state, addressed: kept});
      const handed = openHanded(state.handed, snap.lanes, Date.now(), noEpics(snap.epics), [...snap.needs.filter((n) => n.alert).map(alertFixKey), ...snap.lanes.flatMap((l) => { const f = checkFailed(l); return f ? [checkFixKey(l, f)] : []; })], afkTargets(snap.lanes, '', snap.repos).length > 0);
      if (handed !== state.handed) set({...state, handed});
      // the panel's own standup marker, until the view agrees
      const shared = reconcileStandupShared(state.standupShared, snap);
      if (shared !== state.standupShared) set({...state, standupShared: shared});
      // the details open on the epics or the standup screen: their lane is gone, so they close and say why
      const key = state.inPlace?.key;
      if (key !== undefined && !snap.lanes.some((l) => laneKey(l) === key)) set({...closeInPlace(state), message: `${key.slice(key.lastIndexOf('#') + 1)} was cleared: its details closed`});
      // the server under the cursor left the list (deleted, ended, its lane closed): an open detail gives the list back
      const gone = state.cursorId;
      if (isServerRowId(gone) && snap.servers && !snap.servers.servers.some((s) => serverRowId(s) === gone)) {
        const [type = '', id = ''] = gone.split(ID_SEP);
        set({...state, cursorId: null, noteArmed: null, serverAt: 0, ...(state.mode === 'detail' ? {mode: 'list' as const, message: `${serverName({type: type.slice(1), id})} left the list`} : {})});
      }
      // a refresh keeps an armed CLOSED button while it still acts (whatever the lane count), else disarms it
      if (state.armed && !closedAvailable(snap.lanes, state.armed.button, snap.repos)) set({...state, armed: null});
    },
  };
  return store;
}
