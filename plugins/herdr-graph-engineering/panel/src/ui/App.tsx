// The panel: one long-lived process. It holds the state, maps input to
// intents, and draws. Data arrives from the ViewSource; nothing here spawns
// a process or reads a file in the render path.

import {Box, useInput, useStdin, useStdout} from 'ink';
import {useCallback, useEffect, useLayoutEffect, useMemo, useRef, useState, useSyncExternalStore} from 'react';
import {laneKey} from '../model/derive.js';
import {factsStatus} from '../model/facts.js';
import {createRowsCache} from '../model/rows-cache.js';
import type {Lane, ViewSnapshot} from '../model/types.js';
import {keysToIntents, type KeyMode} from '../input/keys.js';
import {MOUSE_OFF, MOUSE_ON, mouseIntents} from '../input/mouse.js';
import type {Effects} from '../source/effects.js';
import type {ViewSource} from '../source/view-source.js';
import type {Intent} from '../state/intent.js';
import {contextFor, type Inputs} from '../state/context.js';
import {createStore} from '../state/store.js';
import {cursorIndex, INITIAL, selectedLane, type Effect, type PanelState} from '../state/update.js';
import {DetailView} from './DetailView.js';
import {Footer} from './Footer.js';
import {ListView} from './ListView.js';
import {Popup} from './Popup.js';
import {useTermSize, type Size} from './useTermSize.js';

export interface AppProps {
  readonly source: ViewSource;
  readonly effects: Effects;
  readonly size?: Size;
  readonly initial?: Partial<PanelState>;
  readonly mouse?: boolean;
  readonly showTimings?: boolean;
  /** Called with each effect as it starts (tests). */
  readonly onEffect?: (effect: Effect) => void;
}

const WIDE_AT = 110;

/** List and preview widths: a wide pane shows the selected lane beside the list. */
export function splitWidth(columns: number): {list: number; preview: number} {
  if (columns < WIDE_AT) return {list: columns - 2, preview: 0};
  const list = Math.max(48, Math.floor(columns * 0.46));
  return {list, preview: columns - list - 5};
}

export function App({source, effects, size: fixedSize, initial, mouse = true, showTimings = false, onEffect}: AppProps) {
  const size = useTermSize(fixedSize);
  const [snap, setSnap] = useState<ViewSnapshot>(() => source.current());
  useEffect(() => source.subscribe(setSnap), [source]);

  const {list: listWidth, preview: previewWidth} = splitWidth(size.columns);

  // What the store needs on every intent, kept current without a render.
  const rowsFor = useMemo(() => createRowsCache(), []);
  const lanes = useMemo(() => new Map<string, Lane>(snap.lanes.map((l) => [laneKey(l), l])), [snap]);
  const inputs: Inputs = {snap, lanes, columns: size.columns, paneRows: size.rows, listWidth, rowsFor};
  const live = useRef(inputs);
  live.current = inputs;

  const store = useMemo(() => createStore({...INITIAL, ...initial}, (st) => contextFor(st, live.current), effects, onEffect),
    [effects]); // eslint-disable-line react-hooks/exhaustive-deps -- one store for the app's life
  const state = useSyncExternalStore(store.subscribe, store.getState);
  const ctx = contextFor(state, inputs);
  const {rows, listHeight, alerts, alertsAll} = ctx;

  // --timings: input to React layout only. Ink writes the frame after this
  // and at most 60 times a second; bench/pty-bench.mjs measures to terminal output.
  const t0 = useRef<number | null>(null);
  const [layoutMs, setLayoutMs] = useState<number | null>(null);
  useLayoutEffect(() => {
    if (t0.current === null) return;
    const ms = performance.now() - t0.current;
    t0.current = null;
    if (showTimings) setLayoutMs(ms);
  });

  const apply = useCallback((intent: Intent) => {
    t0.current = performance.now();
    store.dispatch(intent);
  }, [store]);

  const mode: KeyMode = state.filterEditing || state.popup?.kind === 'answer' ? 'text' : state.popup ? 'popup' : 'list';
  // A stdin that is not a terminal (a pipe, /dev/null) has no raw mode: the panel draws and reads no input.
  const {stdin, internal_eventEmitter: events, isRawModeSupported: rawMode} = useStdin();
  const isRawModeSupported = rawMode === true; // stdin.isTTY is undefined, not false, for a pipe
  useInput((input, key) => {
    for (const intent of keysToIntents(input, key, mode)) apply(intent);
  }, {isActive: isRawModeSupported});

  // The mouse: SGR reports straight from stdin, one batch per chunk.
  const {stdout} = useStdout();
  useEffect(() => {
    if (!mouse || !stdout.isTTY || !isRawModeSupported) return undefined;
    stdout.write(MOUSE_ON);
    const onInput = (chunk: string): void => {
      for (const i of mouseIntents(String(chunk), 1)) apply(i);
    };
    events.on('input', onInput);
    return () => {
      events.off('input', onInput);
      stdout.write(MOUSE_OFF);
    };
  }, [mouse, stdin, stdout, events, apply, isRawModeSupported]);

  const cursor = cursorIndex(state, rows);
  const lane = selectedLane(state, ctx);
  const popupLane = state.popup && 'key' in state.popup ? lanes.get(state.popup.key) ?? null : null;
  const needCount = snap.lanes.filter((l) => l.section === 'needs').length + snap.needs.length;
  const facts = useMemo(() => factsStatus(snap.lanes, snap.now), [snap.lanes, snap.now]);

  return (
    <Box flexDirection="column" width={size.columns} height={size.rows} paddingX={1}>
      {state.mode === 'detail' ? (
        <DetailView lane={lane} tab={state.tab} now={snap.now} width={size.columns - 2} height={listHeight} preview={false} scroll={state.detailScroll} />
      ) : (
        <Box flexDirection="row" height={listHeight}>
          <ListView rows={rows} scroll={state.scroll} height={listHeight} cursor={cursor} width={listWidth} />
          {previewWidth > 0 && (
            <Box marginLeft={1} paddingLeft={1} borderStyle="single" borderTop={false} borderBottom={false} borderRight={false} borderColor="gray">
              <DetailView lane={lane} tab={state.tab} now={snap.now} width={previewWidth} height={listHeight} preview scroll={0} />
            </Box>
          )}
        </Box>
      )}
      <Footer width={size.columns - 2} message={state.message} filter={state.filter} filterEditing={state.filterEditing}
        writtenAt={snap.writtenAt} facts={facts} needs={needCount} alerts={alerts} more={alertsAll.length > alerts.length || state.message.length > size.columns - 4}
        layoutMs={showTimings ? layoutMs : null} />
      {state.popup && <Popup popup={state.popup} lane={popupLane} columns={size.columns} listHeight={listHeight}
        alertsAll={alertsAll} message={state.message} />}
    </Box>
  );
}
